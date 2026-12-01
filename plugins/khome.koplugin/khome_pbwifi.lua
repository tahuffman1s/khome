--[[
Wi-Fi on a PocketBook, done the way the PocketBook's own software does it, so khome can
show its own list of networks and keep its status honest.

    local PBWifi = require("khome_pbwifi")
    PBWifi.available()             -- a PocketBook with what this needs
    PBWifi.networks()              -- { { ssid, quality = 0..5, secure, saved, connected }, ... }
    PBWifi.connect(ssid, password, cb)   -- cb(true) or cb(false, sentence); password nil
                                         --   for a saved network
    PBWifi.forget(ssid)            -- true, or false and a sentence
    PBWifi.openSettings()          -- the PocketBook's own Wi-Fi settings, khome paused
    PBWifi.install(NetworkMgr)     -- keep-alive, honest status, "off" that is off

What the firmware offers (InkView, and its network service `netagent`; learned on a
PB970 with firmware U6.8, see docs/khome/ARCHITECTURE.md):

  - GetWiFiScanResults(NULL): the networks in the air, quality 0..5, security.
  - GetNetList(file): the saved networks, as wifi.N.essid / wifi.N.security lines.
  - `netagent net sel -s SSID`: join a saved network (about 2 s).
  - `netagent net add -s '"SSID"' -k '"password"'`: join a new network and save it if
    that worked. It waits for the result (up to about a minute) and exits with the
    firmware's error number (37 wrong password, 27 timeout, ...). It can't add a network
    without a password (it crashes), so those go to the PocketBook's own settings.
  - `netagent net del -s SSID`: forget one.
  - The firmware turns Wi-Fi off after a few idle minutes unless the app calls
    NetMgrPing(). KOReader only pings when it turned Wi-Fi on itself, so a connection
    the PocketBook made at start-up was dropped behind khome's back, with nothing to
    tell khome: install() pings whenever Wi-Fi is on and reports changes.

netagent prints its arguments, the password included, on its error output: every
command that carries a password sends that output nowhere and is never logged.

Paths can be overridden for tests: KHOME_NETAGENT, KHOME_PB_WIFI_SETTINGS.
--]]

local C = require("khome_common")
local Platform = require("khome_platform")
local bit = require("bit")
local logger = require("logger")
local _ = require("gettext")

local PBWifi = {}

PBWifi.NET_WIFIREADY_MASK = 0x0f00 -- QueryNetwork(): any "ready" bit = the radio is on
PBWifi.STATE_CONNECTED = 2         -- GetNetState()
PBWifi.KEEPALIVE_S = 30
PBWifi.CONNECT_TIMEOUT_S = 90

local function netagent()
    return os.getenv("KHOME_NETAGENT") or "/ebrmain/bin/netagent"
end

local function settingsApp()
    return os.getenv("KHOME_PB_WIFI_SETTINGS") or "/ebrmain/bin/settings_wifi.app"
end

-- --------------------------------------------------------------------------
-- The firmware (InkView). Replaceable in tests: PBWifi.firmware = { ... }

local CDEFS = {
    "typedef struct { char ssid[64]; int mode; int channel; int security; int quality; int level; int noise; unsigned char mac[8]; long timestamp; } khome_wifiapinfo;",
    "typedef struct { int ap_quantity; khome_wifiapinfo apinfo[]; } khome_wifi_ap_list;",
    "typedef struct { int connected; char name[64]; char device[64]; char security[64]; char prefix[64]; int index; int atime; int speed; int reserved; unsigned long bytes_in, bytes_out, packets_in, packets_out; } khome_netinfo;",
    "khome_wifi_ap_list *GetWiFiScanResults(khome_wifi_ap_list *aps);",
    "khome_netinfo *NetInfo();",
    "int GetNetState(void);",
    "int GetNetList(const char *path);",
    "int QueryNetwork();",
    "int NetMgrPing(void);",
    "int WiFiPower(int status);",
    "int NetDisconnect();",
    "void free(void *);",
}

local function realFirmware()
    local ok, fw = pcall(function()
        local ffi = require("ffi")
        local iv = require("ffi/inkview")
        for _i, decl in ipairs(CDEFS) do pcall(ffi.cdef, decl) end
        return {
            query = function() return tonumber(iv.QueryNetwork()) end,
            state = function() return tonumber(iv.GetNetState()) end,
            ping = function() return iv.NetMgrPing() end,
            power = function(on) return iv.WiFiPower(on and 1 or 0) end,
            disconnect = function() return iv.NetDisconnect() end,
            current = function()
                local info = iv.NetInfo()
                if info == nil then return nil end
                return ffi.string(info.name)
            end,
            scan = function()
                local list = iv.GetWiFiScanResults(nil)
                if list == nil then return nil end
                local out = {}
                for i = 0, list.ap_quantity - 1 do
                    local ap = list.apinfo[i]
                    out[#out + 1] = { ssid = ffi.string(ap.ssid), security = tonumber(ap.security), quality = tonumber(ap.quality) }
                end
                ffi.C.free(list)
                return out
            end,
            savedList = function(path)
                iv.GetNetList(path)
                return C.readAll(path)
            end,
        }
    end)
    if not ok then logger.warn("khome: PocketBook Wi-Fi functions not found:", fw) end
    return ok and fw or nil
end

function PBWifi.fw()
    if PBWifi.firmware == nil then PBWifi.firmware = realFirmware() or false end
    return PBWifi.firmware or nil
end

function PBWifi.available()
    return Platform.isPocketBook() and C.exists(netagent()) and PBWifi.fw() ~= nil
end

-- --------------------------------------------------------------------------
-- What is there

--- The saved networks, from GetNetList's file: { [ssid] = { security = n } }.
function PBWifi.parseNetList(text)
    local by_index, saved = {}, {}
    for index, field, value in (text or ""):gmatch("wifi%.(%d+)%.([%w_]+)=([^\n]*)") do
        by_index[index] = by_index[index] or {}
        by_index[index][field] = value
    end
    for _i, net in pairs(by_index) do
        if net.essid and net.essid ~= "" then
            saved[net.essid] = { security = tonumber(net.security) }
        end
    end
    return saved
end

--[[
One list for the screen: what is in the air, which of those are saved, which one is in
use. Saved networks that are not in the air are listed after them (quality 0).
Security 0 is an open network (WIFI_SECURITY in the SDK: 0 none, then WEP and WPA kinds).
--]]
function PBWifi.merge(scan, saved, current)
    local list, seen = {}, {}
    for _i, ap in ipairs(scan or {}) do
        local ssid = ap.ssid
        if ssid ~= "" and not ssid:find("[%z\1-\31]") then
            local entry = seen[ssid]
            if not entry then
                entry = { ssid = ssid, quality = 0, secure = (ap.security or 0) ~= 0 }
                seen[ssid] = entry
                list[#list + 1] = entry
            end
            entry.quality = math.max(entry.quality, math.min(5, math.max(0, ap.quality or 0)))
        end
    end
    for ssid, info in pairs(saved or {}) do
        if not seen[ssid] then
            local entry = { ssid = ssid, quality = 0, secure = (info.security or 1) ~= 0, away = true }
            seen[ssid] = entry
            list[#list + 1] = entry
        end
        seen[ssid].saved = true
    end
    if current and seen[current] then seen[current].connected = true end
    table.sort(list, function(a, b)
        if (a.connected or false) ~= (b.connected or false) then return a.connected or false end
        if (a.away or false) ~= (b.away or false) then return not a.away end
        if a.quality ~= b.quality then return a.quality > b.quality end
        return a.ssid:lower() < b.ssid:lower()
    end)
    return list
end

function PBWifi.isOn()
    local fw = PBWifi.fw()
    return fw ~= nil and bit.band(fw.query() or 0, PBWifi.NET_WIFIREADY_MASK) ~= 0
end

function PBWifi.isConnected()
    local fw = PBWifi.fw()
    return fw ~= nil and fw.state() == PBWifi.STATE_CONNECTED
end

--- The network in use, or nil.
function PBWifi.current()
    local fw = PBWifi.fw()
    if not (fw and PBWifi.isConnected()) then return nil end
    local name = fw.current()
    return name ~= "" and name or nil
end

--- Everything for the list: scan (the radio must be on), saved, current.
function PBWifi.networks()
    local fw = PBWifi.fw()
    if not fw then return {} end
    local tmp = C.paths.var_tmp .. "/khome-netlist.txt"
    local saved = PBWifi.parseNetList(fw.savedList(tmp))
    os.remove(tmp)
    return PBWifi.merge(PBWifi.isOn() and fw.scan() or {}, saved, PBWifi.current())
end

-- --------------------------------------------------------------------------
-- Joining and forgetting

--- Can this name and password be handed to the firmware? nil, or a sentence.
-- The firmware writes both into its configuration between double quotes, one per
-- line, so quotes and line breaks are refused rather than trusted to it.
function PBWifi.checkInput(ssid, password)
    if type(ssid) ~= "string" or ssid == "" or #ssid > 32 or ssid:find('[%z\1-\31"\127]') then
        return _("khome can't join a network with this name.")
    end
    if password ~= nil then
        if #password < 8 or #password > 63 then
            return _("A Wi-Fi password is 8 to 63 characters long.")
        end
        if password:find('[^\32-\126]') or password:find('"') then
            return _("khome can't use a password with this character in it.")
        end
    end
    return nil
end

--- The shell command that joins a network (with a password: a new one).
function PBWifi.joinCommand(ssid, password)
    if password then
        return string.format("%s net add -s %s -k %s", netagent(),
            C.shellQuote('"' .. ssid .. '"'), C.shellQuote('"' .. password .. '"'))
    end
    return string.format("%s net sel -s %s", netagent(), C.shellQuote(ssid))
end

-- The firmware's error numbers (NET_E* in the SDK, as netagent's exit code).
PBWifi.ERRORS = {
    [37] = _("The password is wrong."),
    [38] = _("The network didn't accept the password."),
    [27] = _("The network didn't answer."),
    [22] = _("The network didn't answer."),
    [36] = _("The network didn't give the PocketBook an address."),
    [33] = _("The PocketBook's Wi-Fi isn't ready."),
    [35] = _("Joining was stopped."),
    [39] = _("Flight mode is on."),
}

function PBWifi.errorText(code)
    return PBWifi.ERRORS[code] or _("The PocketBook couldn't join that network.")
end

local job = 0
-- Runs a command in the background with nothing printed anywhere (it may carry a
-- password) and calls done(exit_code). Never logs the command.
local function runSilent(cmd, done, timeout)
    local UIManager = require("ui/uimanager")
    job = job + 1
    local rc_file = string.format("%s/khome-wifi.%d.%d.rc", C.paths.var_tmp, os.time(), job)
    os.execute(string.format("( %s </dev/null >/dev/null 2>&1; echo $? > %s.tmp; mv -f %s.tmp %s ) >/dev/null 2>&1 &",
        cmd, C.shellQuote(rc_file), C.shellQuote(rc_file), C.shellQuote(rc_file), C.shellQuote(rc_file)))
    local waited = 0
    local function poll()
        local code = tonumber(C.readFirstLine(rc_file) or "")
        if code then
            os.remove(rc_file)
            return done(code)
        end
        waited = waited + 1
        if waited > (timeout or PBWifi.CONNECT_TIMEOUT_S) then return done(-1) end
        UIManager:scheduleIn(1, poll)
    end
    UIManager:scheduleIn(1, poll)
end

--- Joins a network. `password` nil: a saved one. cb(true) once it is in use, or
-- cb(false, sentence).
function PBWifi.connect(ssid, password, cb)
    local why = PBWifi.checkInput(ssid, password)
    if why then return cb(false, why) end
    local fw = PBWifi.fw()
    if fw and not PBWifi.isOn() then fw.power(true) end
    logger.info("khome: joining a Wi-Fi network", password and "(new)" or "(saved)")
    runSilent(PBWifi.joinCommand(ssid, password), function(code)
        if code ~= 0 then
            logger.info("khome: joining failed with", code)
            return cb(false, PBWifi.errorText(code))
        end
        -- The command returns once the firmware has it; wait for the connection itself.
        local UIManager = require("ui/uimanager")
        local tries = 0
        local function check()
            if PBWifi.current() == ssid then return cb(true) end
            tries = tries + 1
            if tries > 30 then return cb(false, PBWifi.errorText(27)) end
            UIManager:scheduleIn(1, check)
        end
        check()
    end)
end

function PBWifi.forget(ssid)
    if type(ssid) ~= "string" or ssid == "" then return false, _("There is no such network.") end
    local ok = os.execute(string.format("%s net del -s %s >/dev/null 2>&1", netagent(), C.shellQuote(ssid)))
    if ok == 0 or ok == true then return true end
    return false, _("The network couldn't be forgotten.")
end

--[[
The PocketBook's own Wi-Fi settings (for networks without a password, hidden ones and
the like). khome waits while it is open, so the two never draw or read taps at the same
time; the taps that closed it are dropped, and khome is drawn again.
--]]
function PBWifi.openSettings()
    local Device = require("device")
    local UIManager = require("ui/uimanager")
    if not C.exists(settingsApp()) then return false end
    Device.input:inhibitInput(true)
    os.execute(C.shellQuote(settingsApp()) .. " >/dev/null 2>&1")
    Device.input:inhibitInputUntil(1)
    UIManager:setDirty("all", "full")
    return true
end

-- --------------------------------------------------------------------------
-- Keeping Wi-Fi, and khome's idea of it, right

local installed = false

--[[
  - ping the firmware every 30 s while Wi-Fi is on, whoever turned it on;
  - tell khome (NetworkConnected / NetworkDisconnected) when the connection comes or
    goes behind its back, so the status bar is right;
  - when the connection was lost without the owner turning Wi-Fi off (the PocketBook
    sleeping, or its idle timer), join the same network again, at most every 2 minutes;
  - "Wi-Fi off" turns the radio off (on a PocketBook opened up with pbjb, a plain
    disconnect is put off for as long as anything uses the network).
--]]
function PBWifi.install(NetworkMgr)
    if installed or not PBWifi.available() then return end
    installed = true
    local UIManager = require("ui/uimanager")
    local Event = require("ui/event")
    local fw = PBWifi.fw()
    local state = { was = PBWifi.isConnected(), wanted = false, last = nil, retried = 0 }
    PBWifi._state = state
    if state.was then state.wanted, state.last = true, PBWifi.current() end

    function NetworkMgr:turnOffWifi(complete_callback)
        state.wanted = false
        fw.disconnect()
        fw.power(false)
        if complete_callback then complete_callback() end
    end
    local orig_on = NetworkMgr.turnOnWifi
    function NetworkMgr:turnOnWifi(...)
        state.wanted = true
        return orig_on(self, ...)
    end

    local function tick()
        if PBWifi.isOn() then fw.ping() end
        local now = PBWifi.isConnected()
        if now then
            state.wanted, state.last = true, PBWifi.current() or state.last
        end
        if now ~= state.was then
            state.was = now
            logger.info("khome: Wi-Fi is now", now and "connected" or "not connected")
            UIManager:broadcastEvent(Event:new(now and "NetworkConnected" or "NetworkDisconnected"))
        end
        if not now and state.wanted and state.last and fw.state() ~= 1
                and os.time() - state.retried >= 120 then
            state.retried = os.time()
            logger.info("khome: Wi-Fi was lost; joining the same network again")
            if not PBWifi.isOn() then fw.power(true) end
            runSilent(PBWifi.joinCommand(state.last), function() end)
        end
        UIManager:scheduleIn(PBWifi.KEEPALIVE_S, tick)
    end
    UIManager:scheduleIn(PBWifi.KEEPALIVE_S, tick)
    if state.was then fw.ping() end
end

return PBWifi
