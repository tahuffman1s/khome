--[[
khome's device layer for eros: the PocketBook InkPad Lite (PB970) running the eros
kernel and root filesystem instead of PocketBook's firmware. No InkView: everything
goes through plain Linux interfaces.

  screen      /dev/fb0 of the eros e-ink driver          device/eros/framebuffer.lua
  input       /dev/input/event* (touch, keys, power)     device/eros/input.lua
  light,      sysfs                                      device/eros/powerd.lua
  battery
  Wi-Fi,      the root helper started by the launcher    eros/helper.sh
  clock                                                  (khome runs unprivileged)
  power off,  left to the launcher: a word in $KHOME_VAR_TMP/khome.action, then quit
  restart

Chosen by frontend/device.lua when /etc/eros/release exists (the eros root
filesystem's own file; EROS_RELEASE moves it for tests): eros runs the same build as
a PocketBook, so the build's platform word cannot tell them apart.

Environment (all optional; the launcher eros/khome.sh documents and sets them):
  EROS_FB            "native" (default) or "mxcfb": see device/eros/framebuffer.lua
  EROS_FB_DEV        framebuffer device (default /dev/fb0)
  EROS_INPUT_DIR     where the event devices are (default /dev/input)
  EROS_TOUCH         corrections to touch positions, comma separated:
                     swap, mirror_x, mirror_y (default: none)
  EROS_HELPER_DIR    where the root helper listens (default /run/khome)
  EROS_WIFI_SCRIPT   the Wi-Fi control script (default /sbin/eros-wifi); Wi-Fi is
                     offered only when it and the wlan0 interface exist
  EROS_STORAGE       the reader's storage (default /mnt/ext1)
--]]

local Generic = require("device/generic/device")
local ffi = require("ffi")
local lfs = require("libs/libkoreader-lfs")
local logger = require("logger")
local C = ffi.C

require("ffi/posix_h")
require("ffi/linux_input_h")

local function yes() return true end
local function no() return false end

local function env(name, default)
    local v = os.getenv(name)
    if v == nil or v == "" then return default end
    return v
end

local INPUT_DIR = env("EROS_INPUT_DIR", "/dev/input")
local HELPER_DIR = env("EROS_HELPER_DIR", "/run/khome")
local WIFI_SCRIPT = env("EROS_WIFI_SCRIPT", "/sbin/eros-wifi")
local WIFI_IF = "wlan0"
local NET_DIR = env("EROS_NET_DIR", "/sys/class/net")

local function exists(path)
    return lfs.attributes(path, "mode") ~= nil
end

local function isKhomeSession()
    return os.getenv("KHOME") == "1"
end

local function hasWifi()
    return exists(WIFI_SCRIPT) and exists(NET_DIR .. "/" .. WIFI_IF)
end

-- ---------------------------------------------------------------------------
-- The root helper (eros/helper.sh). khome runs as an ordinary user; the few things
-- that need root are asked for by name through a pipe, and the helper only knows
-- those few. One request per line, fields separated by the unit separator (0x1f):
--     <id> US <command> [US <argument>]...
-- The answer is the file reply.<id> next to the pipe: the exit code on the first
-- line, then whatever the command printed.

local US = "\031"
local helper_seq = 0

--- Returns ok, output. ok is nil when the helper is not there or did not answer.
local function helper(timeout_s, ...)
    local args = { ... }
    for _, a in ipairs(args) do
        if type(a) ~= "string" or a:find("[%z\n\r\031]") then
            return nil, "bad argument"
        end
    end
    helper_seq = helper_seq + 1
    local id = string.format("%d-%d", C.getpid(), helper_seq)
    local line = id .. US .. table.concat(args, US) .. "\n"

    -- Never block on a pipe nobody reads.
    local fd = C.open(HELPER_DIR .. "/ctl", bit.bor(C.O_WRONLY, C.O_NONBLOCK, C.O_CLOEXEC))
    if fd < 0 then
        return nil, "the helper is not running"
    end
    local written = C.write(fd, line, #line)
    C.close(fd)
    if written ~= #line then
        return nil, "the helper did not take the request"
    end

    local reply = HELPER_DIR .. "/reply." .. id
    local waited = 0
    while waited < timeout_s * 1000 do
        local f = io.open(reply, "r")
        if f then
            local code = tonumber(f:read("*l") or "")
            local output = f:read("*a") or ""
            f:close()
            os.remove(reply)
            return code == 0, output
        end
        C.usleep(50 * 1000)
        waited = waited + 50
    end
    return nil, "the helper did not answer"
end

-- ---------------------------------------------------------------------------

local Eros = Generic:extend{
    model = "PB970",
    isEros = yes,
    isKhomeSession = isKhomeSession,
    -- khome's own updater has no package for this layout yet; KOReader's must never run.
    hasOTAUpdates = no,
    isTouchDevice = yes,
    hasMultitouch = yes,
    hasKeys = yes,
    hasFrontlight = yes,
    hasNaturalLight = yes,
    hasWifiToggle = hasWifi,
    hasFastWifiStatusQuery = yes,
    display_dpi = 150,
    -- The framebuffer is the panel as it is wired, 1200 wide; the device is held with
    -- the 825 side up. KOReader turns its drawing a quarter turn (ffi/framebuffer.lua).
    isAlwaysPortrait = yes,
    canHWInvert = no,
    canReboot = yes,
    canPowerOff = yes,
    -- TODO(eros): suspend. The kernel has no CONFIG_SUSPEND and mainline has no
    -- suspend support for the B288; until both exist the device stays awake.
    canSuspend = no,
    canStandby = no,
    home_dir = env("EROS_STORAGE", "/mnt/ext1"),
}

-- Linux key codes (kernel/dts/pb970-input.dtsi in the eros repository) to KOReader's
-- names. The page keys are the two bezel keys on GPIOs; the rest sit on the key
-- ladder, where it is not yet known which of the nine positions have a button.
-- settings/event_map.lua (KOReader's own mechanism) overrides any of these.
local event_map = {
    [104] = "LPgBack",   -- KEY_PAGEUP      gpio-keys, PB14
    [109] = "LPgFwd",    -- KEY_PAGEDOWN    gpio-keys, PB11
    [102] = "Home",      -- KEY_HOME        ladder
    [139] = "Menu",      -- KEY_MENU
    [158] = "Back",      -- KEY_BACK        ladder
    [28]  = "Press",     -- KEY_ENTER       ladder
    [115] = "LPgBack",   -- KEY_VOLUMEUP    ladder
    [114] = "LPgFwd",    -- KEY_VOLUMEDOWN  ladder
    [402] = "RPgBack",   -- KEY_CHANNELUP   ladder
    [403] = "RPgFwd",    -- KEY_CHANNELDOWN ladder
    [116] = "Power",     -- KEY_POWER       axp20x-pek
}

-- Touch positions arrive in portrait coordinates already: the kernel's touch node
-- carries the stock driver's "flip Y, then swap" (touchscreen-inverted-y,
-- touchscreen-swapped-x-y). EROS_TOUCH is for the case that this turns out wrong on
-- the device: it can be put right from the launcher's configuration, without a build.
local function touchAdjust(spec, width, height)
    local swap = spec:find("swap", 1, true) ~= nil
    local mirror_x = spec:find("mirror_x", 1, true) ~= nil
    local mirror_y = spec:find("mirror_y", 1, true) ~= nil
    if not (swap or mirror_x or mirror_y) then return nil end
    local X, Y = C.ABS_MT_POSITION_X, C.ABS_MT_POSITION_Y
    return function(_, ev)
        if ev.type ~= C.EV_ABS then return end
        if swap then
            if ev.code == X then ev.code = Y elseif ev.code == Y then ev.code = X end
        end
        if mirror_x and ev.code == X then
            ev.value = width - 1 - ev.value
        elseif mirror_y and ev.code == Y then
            ev.value = height - 1 - ev.value
        end
    end
end

local function deviceName(event_name)
    local f = io.open(env("EROS_INPUT_SYSFS", "/sys/class/input") .. "/" .. event_name .. "/device/name", "r")
    if not f then return nil end
    local name = f:read("*l")
    f:close()
    return name
end

function Eros:init()
    self.screen = require("device/eros/framebuffer"):new{
        device = self,
        debug = logger.dbg,
        device_node = env("EROS_FB_DEV", "/dev/fb0"),
        is_always_portrait = self.isAlwaysPortrait(),
        update_api = env("EROS_FB", "native"),
        -- 1: taps and menus with the quick black-and-white waveform, pages with GC16.
        wf_level = G_reader_settings:readSetting("wf_level") or 1,
    }

    self.powerd = require("device/eros/powerd"):new{ device = self }

    self.input = require("device/input"):new{
        device = self,
        -- Given here, frontend/device/input.lua does not go looking for a backend.
        input = require("device/eros/input"),
        event_map = event_map,
    }

    -- Every event device there is: touch, the two kinds of keys, the power key. They
    -- are told apart by what they send, not by their numbers, which depend on the
    -- order the kernel found them in.
    local opened = 0
    for i = 0, 15 do
        local name = "event" .. i
        local path = INPUT_DIR .. "/" .. name
        if exists(path) then
            local ok, err = pcall(self.input.open, self.input, path, deviceName(name))
            if ok then
                opened = opened + 1
                logger.info("eros: input device", path, deviceName(name) or "")
            else
                logger.warn("eros:", err)
            end
        end
    end
    if opened == 0 then
        logger.warn("eros: no input device could be opened in", INPUT_DIR)
    end

    local adjust = touchAdjust(env("EROS_TOUCH", ""), self.screen:getWidth(), self.screen:getHeight())
    if adjust then
        self.input:registerEventAdjustHook(adjust)
    end

    Generic.init(self)
end

function Eros:setEventHandlers(uimgr)
    -- TODO(eros): suspend. A short press of the power key does nothing yet; holding it
    -- for two seconds powers off (the launcher does the powering off, see powerOff).
    uimgr.event_handlers.Suspend = function() end
    uimgr.event_handlers.Resume = function() end
    uimgr.event_handlers.PowerPress = function()
        uimgr:scheduleIn(2, uimgr.poweroff_action)
    end
    uimgr.event_handlers.PowerRelease = function()
        if not uimgr._entered_poweroff_stage then
            uimgr:unschedule(uimgr.poweroff_action)
        end
    end
end

-- TODO(eros): suspend. Nothing to call until the kernel can sleep.
function Eros:suspend() end
function Eros:resume() end

-- Power off and restart need root; the launcher does them once khome has quit.
local function scheduleAction(action)
    local f = io.open(env("KHOME_VAR_TMP", "/tmp") .. "/khome.action", "w")
    if not f then return false end
    f:write(action, "\n")
    f:close()
    logger.info("eros: scheduling", action)
    return true
end

function Eros:powerOff()
    scheduleAction("poweroff")
end

function Eros:reboot()
    scheduleAction("reboot")
end

--- khome asks its launcher for things with this; none of the Kindle's or the
-- PocketBook's requests (recovery, update, stock) mean anything here.
function Eros:khomeRequest(action) -- luacheck: ignore 212
    return false
end

function Eros:saveSettings()
    self.powerd:saveSettings()
end

function Eros:setDateTime(year, month, day, hour, min, sec)
    if hour == nil or min == nil then return true end
    local when
    if year and month and day then
        when = string.format("%04d-%02d-%02d %02d:%02d:%02d", year, month, day, hour, min, sec or 0)
    else
        when = string.format("%02d:%02d", hour, min)
    end
    return helper(5, "clock", when) == true
end

-- ---------------------------------------------------------------------------
-- Wi-Fi, through /sbin/eros-wifi (docs/wifi.md), which the root helper runs.

local function readFile(path)
    local f = io.open(path, "r")
    if not f then return nil end
    local s = f:read("*l")
    f:close()
    return s
end

-- wpa_cli scan_results: a header line, then
--   bssid <tab> frequency <tab> signal level <tab> flags <tab> ssid
local function parseScan(output)
    local list = {}
    for line in output:gmatch("[^\n]+") do
        local bssid, freq, level, flags, ssid =
            line:match("^(%x%x:%x%x:%x%x:%x%x:%x%x:%x%x)\t(%d+)\t(-?%d+)\t([^\t]*)\t(.*)$")
        if bssid and ssid ~= "" then
            level = tonumber(level)
            -- dBm to percent, as lj-wpaclient does: -100 is nothing, -50 is everything.
            local quality = math.max(0, math.min(100, 2 * (level + 100)))
            table.insert(list, {
                bssid = bssid,
                frequency = tonumber(freq),
                signal_level = level,
                signal_quality = quality,
                flags = flags,
                ssid = ssid,
            })
        end
    end
    return list
end

local function parseStatus(output)
    local status = {}
    for key, value in output:gmatch("([%w_]+)=([^\n]*)") do
        status[key] = value
    end
    return status
end

Eros._parseScan = parseScan
Eros._parseStatus = parseStatus
Eros._helper = helper

function Eros:initNetworkManager(NetworkMgr)
    function NetworkMgr:getNetworkInterfaceName()
        return WIFI_IF
    end

    function NetworkMgr:isWifiOn()
        -- IFF_UP: eros-wifi switches the interface off when it is told "down".
        local flags = tonumber(readFile(NET_DIR .. "/" .. WIFI_IF .. "/flags") or "")
        return flags ~= nil and bit.band(flags, 1) == 1
    end
    NetworkMgr.isConnected = NetworkMgr.ifHasAnAddress

    function NetworkMgr:turnOnWifi(complete_callback, interactive)
        logger.info("eros: Wi-Fi on")
        -- Scanning brings the interface and wpa_supplicant up; joining follows from
        -- the list (a known network is joined without asking).
        return self:reconnectOrShowNetworkMenu(complete_callback, interactive)
    end

    function NetworkMgr:turnOffWifi(complete_callback)
        logger.info("eros: Wi-Fi off")
        helper(15, "wifi", "down")
        if complete_callback then complete_callback() end
    end

    function NetworkMgr:getCurrentNetwork()
        local ok, output = helper(5, "wifi", "status")
        if not ok then return nil end
        local status = parseStatus(output)
        if status.wpa_state ~= "COMPLETED" or not status.ssid then return nil end
        return { ssid = status.ssid, bssid = status.bssid or "any" }
    end

    function NetworkMgr:getNetworkList()
        local ok, output = helper(30, "wifi", "scan")
        if not ok then
            return nil, output ~= "" and output or "Wi-Fi could not be switched on."
        end
        local list = parseScan(output)
        local saved = self:getAllSavedNetworks()
        local current = self:getCurrentNetwork()
        for _, network in ipairs(list) do
            local known = saved:readSetting(network.ssid)
            if known then
                network.password = known.password
                network.psk = known.psk
            end
            if current and current.ssid == network.ssid then
                network.connected = true
            end
        end
        return list
    end

    function NetworkMgr:authenticateNetwork(network)
        local ok, output
        if network.password and #network.password > 0 then
            ok, output = helper(60, "wifi", "up", network.ssid, network.password)
        else
            ok, output = helper(60, "wifi", "up", network.ssid)
        end
        if ok then return true end
        return false, (output or ""):match("eros%-wifi: ([^\n]*)") or output or "Connection failed"
    end

    function NetworkMgr:disconnectNetwork(network) -- luacheck: ignore 212
        helper(15, "wifi", "down")
    end

    -- eros-wifi asks for an address itself when it joins, and lets go of it on "down".
    function NetworkMgr:obtainIP() end
    function NetworkMgr:releaseIP() end
    function NetworkMgr:restoreWifiAsync() end
end

return Eros
