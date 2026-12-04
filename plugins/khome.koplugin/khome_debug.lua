--[[
Debug mode: lets a developer's computer look inside a running khome over SSH.

Off unless the owner turns it on (Settings > Apps and tools > Debug mode). While on:

  - Remote access (khome_ssh) is on, so the computer can log in with its key;
  - the device doesn't go to sleep or switch itself off on its own, so the computer
    can keep working with it (the power button still puts it to sleep);
  - khome runs Lua scripts dropped into its debug folder, inside the running khome
    (where the device's own functions answer: on a PocketBook a separate program
    can't call them), and writes back what they print and the screenshots they take.

The folder is <var_tmp>/khome-debug (/tmp on a PocketBook, /var/tmp on a Kindle), made
by khome with mode 700: only khome's own user and root can put a script there, and
logging in takes an SSH key. tools/khome-tests/device.sh is the computer's side.

    in/<id>.lua      a script to run (write it as <id>.lua.tmp, then rename)
    out/<id>.txt     what it printed, then "-- ok" or "-- error: ..." (written last)
    out/<id>-<name>.png   its screenshots

A script is run as a coroutine with the emulator driver's helpers, so the same script
works on the device and in tools/khome-tests/emu.sh:

    print(...)  wait(seconds)  tap(x, y)  hold(x, y)  swipe(dir, x, y)  key(name)
    event(name, ...)  ui()  shot(name)  sh(command) -> output

x and y between 0 and 1 are fractions of the screen.

The screen can also be shown on a web page the device serves itself (khome_view.lua),
with its own switch on the Debug mode screen.

    local Debug = require("khome_debug")
    Debug.enabled(), Debug.setEnabled(on), Debug.startIfEnabled()
    Debug.gesture(kind, x, y, direction)   -- a tap, hold or swipe
--]]

local C = require("khome_common")
local SSH = require("khome_ssh")
local lfs = require("libs/libkoreader-lfs")
local logger = require("logger")
local _ = require("gettext")

local Debug = {}

Debug.POLL_S = 0.5     -- how often the folder is looked at
Debug.AWAKE_S = 20     -- how often the device is asked again to stay awake

function Debug.dir()
    return os.getenv("KHOME_DEBUG_DIR") or (C.paths.var_tmp .. "/khome-debug")
end

function Debug.enabled()
    return G_reader_settings ~= nil and G_reader_settings:readSetting("khome_debug") == true
end

-- --------------------------------------------------------------------------
-- Touching the screen

--- A tap, hold or swipe, as if a finger did it. x and y between 0 and 1 are fractions
-- of the screen. Doesn't wait for khome to act on it.
function Debug.gesture(kind, x, y, direction)
    local UIManager = require("ui/uimanager")
    local Event = require("ui/event")
    local Geom = require("ui/geometry")
    local Screen = require("device").screen
    local w, h = Screen:getWidth(), Screen:getHeight()
    local function px(v, total)
        if v >= 0 and v <= 1 then return math.floor(v * total) end
        return v
    end
    local ges = { ges = kind, pos = Geom:new{ x = px(x, w), y = px(y, h), w = 0, h = 0 }, time = require("ui/time").now() }
    if kind == "swipe" then
        ges.direction = direction
        ges.distance = math.floor(math.min(w, h) / 2)
    end
    UIManager:sendEvent(Event:new("Gesture", ges))
end

-- --------------------------------------------------------------------------
-- Running one script

-- The helpers a script gets (see the top of this file).
local function helpers(id, lines, resume)
    local UIManager = require("ui/uimanager")
    local Event = require("ui/event")
    local Device = require("device")
    local Screen = Device.screen
    local env = setmetatable({}, { __index = _G })

    function env.print(...)
        local t = {}
        for i = 1, select("#", ...) do t[#t + 1] = tostring((select(i, ...))) end
        lines[#lines + 1] = table.concat(t, "\t")
    end
    function env.wait(seconds)
        UIManager:scheduleIn(seconds or 0.5, resume)
        coroutine.yield()
    end
    function env.tap(x, y)
        Debug.gesture("tap", x, y)
        env.wait(0.5)
    end
    function env.hold(x, y)
        Debug.gesture("hold", x, y)
        env.wait(0.5)
    end
    function env.swipe(direction, x, y)
        Debug.gesture("swipe", x or 0.5, y or 0.5, direction)
        env.wait(0.5)
    end
    function env.key(name)
        UIManager:sendEvent(Event:new("KeyPress", require("device/key"):new(name, Device.input.modifiers)))
        env.wait(0.3)
    end
    function env.event(name, ...)
        UIManager:broadcastEvent(Event:new(name, ...))
        env.wait(0.5)
    end
    function env.ui()
        local ReaderUI = package.loaded["apps/reader/readerui"]
        local FileManager = package.loaded["apps/filemanager/filemanager"]
        return (ReaderUI and ReaderUI.instance) or (FileManager and FileManager.instance)
    end
    function env.shot(name)
        UIManager:forceRePaint()
        env.wait(0.3)
        UIManager:forceRePaint()
        name = tostring(name or "shot"):gsub("[^%w_%-]", "_")
        local path = string.format("%s/out/%s-%s.png", Debug.dir(), id, name)
        Screen:shot(path)
        env.print("shot: " .. path)
        return path
    end
    function env.sh(command)
        return C.popen(command)
    end
    return env
end

--- Runs the script at `path` as request `id`; writes out/<id>.txt when it is done.
function Debug.run(id, path)
    local lines = {}
    local co
    local function finish(ok, err)
        lines[#lines + 1] = ok and "-- ok" or ("-- error: " .. tostring(err))
        local out = string.format("%s/out/%s.txt", Debug.dir(), id)
        if C.writeFile(out .. ".tmp", table.concat(lines, "\n") .. "\n") then
            os.rename(out .. ".tmp", out)
        end
    end
    local function resume()
        local ok, err = coroutine.resume(co)
        if not ok then
            return finish(false, tostring(err) .. "\n" .. debug.traceback(co))
        end
        if coroutine.status(co) == "dead" then finish(true) end
    end
    local chunk, err = loadfile(path)
    os.remove(path)
    if not chunk then return finish(false, err) end
    setfenv(chunk, helpers(id, lines, resume))
    co = coroutine.create(chunk)
    resume()
end

-- --------------------------------------------------------------------------
-- Watching the folder

local watching = false

-- --------------------------------------------------------------------------
-- Staying awake

local awake = false

-- One ask, repeated while debug mode is on: the firmware's own timers count from the
-- last time somebody asked.
local function stayAwakeTick()
    if not awake then return end
    local Platform = require("khome_platform")
    if Platform.isPocketBook() then
        pcall(function()
            local ffi = require("ffi")
            local iv = require("ffi/inkview")
            -- Only the idle timer: BanSleep would also stop the power button from
            -- putting the PocketBook to sleep (seen on a PB970).
            pcall(ffi.cdef, "int PostponeTimedPoweroff(void);")
            iv.PostponeTimedPoweroff()
        end)
    end
    require("ui/uimanager"):scheduleIn(Debug.AWAKE_S, stayAwakeTick)
end

--- Keeps the device from sleeping or switching itself off (on) or lets it again (off).
function Debug.stayAwake(on)
    if on == awake then return end
    awake = on
    local PluginShare = require("pluginshare")
    local Platform = require("khome_platform")
    -- KOReader's own sleep timer (AutoSuspend). Not standby: on a PocketBook that is
    -- the firmware's sleep, which the power button must still reach.
    PluginShare.pause_auto_suspend = on or nil
    -- A Kindle's system sleep (unless the Keep alive add-on already owns that switch).
    if Platform.isKindle() and not PluginShare.keepalive then
        os.execute("lipc-set-prop com.lab126.powerd preventScreenSaver " .. (on and "1" or "0") .. " >/dev/null 2>&1")
    end
    if on then stayAwakeTick() end
end

function Debug.isAwake() return awake end

local function makeDirs()
    local dir = Debug.dir()
    for _i, d in ipairs({ dir, dir .. "/in", dir .. "/out" }) do
        if not lfs.attributes(d, "mode") then lfs.mkdir(d) end
    end
    -- Only khome's own user (and root) may put scripts here.
    os.execute("chmod 700 " .. C.shellQuote(dir) .. " >/dev/null 2>&1")
end

-- Request ids: letters, digits, - and _ (they become file names).
function Debug.requestId(name)
    local id = type(name) == "string" and name:match("^([%w_%-]+)%.lua$")
    return id
end

local function poll()
    if not watching then return end
    local UIManager = require("ui/uimanager")
    local inbox = Debug.dir() .. "/in"
    local ok, iter, state = pcall(lfs.dir, inbox)
    if ok then
        for name in iter, state do
            local id = Debug.requestId(name)
            if id then
                logger.info("khome: debug script", id)
                Debug.run(id, inbox .. "/" .. name)
            end
        end
    end
    UIManager:scheduleIn(Debug.POLL_S, poll)
end

function Debug.startWatching()
    if watching then return end
    makeDirs()
    watching = true
    Debug.stayAwake(true)
    require("ui/uimanager"):scheduleIn(Debug.POLL_S, poll)
    -- The screen in a browser, when its switch is on (khome_view requires this file,
    -- so it is asked for here, not at the top).
    require("khome_view").startIfWanted()
end

function Debug.stopWatching()
    watching = false
    Debug.stayAwake(false)
    require("khome_view").stop()
end

function Debug.isWatching() return watching end

--- Turns debug mode on or off. On: remote access too. Off: remote access stays only
-- if the owner has it come on with khome anyway.
function Debug.setEnabled(on)
    G_reader_settings:saveSetting("khome_debug", on and true or false)
    if on then
        Debug.startWatching()
        local ok, why, todo = SSH.start()
        if not ok then return false, why, todo end
    else
        Debug.stopWatching()
        if not SSH.autostart() then SSH.stop() end
    end
    return true
end

local start_tried = false
--- At khome's start, once.
function Debug.startIfEnabled()
    if start_tried or not Debug.enabled() then return end
    start_tried = true
    Debug.startWatching()
    local ok, why = SSH.start()
    if not ok then logger.warn("khome: debug mode: remote access:", why) end
end

return Debug
