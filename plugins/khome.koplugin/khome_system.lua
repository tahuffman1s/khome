--[[
What khome knows about, and can do to, the Kindle it runs on. No screens here: the
Settings pages (khomeui) and the old Kindle menu both build on this.

    local System = require("khome_system")
    System.about()                       -- sections of { label, value } for "About this Kindle"
    System.storage()                     -- { free = bytes, total = bytes } or nil
    System.startsAtBoot()                -- "on" | "off" | "not_installed" | "other" (a PocketBook
                                         --   with someone else's home screen installed)
    System.setStartsAtBoot(true)         -- true, or false and a sentence
    System.amazonUpdates(cb)             -- cb("allowed" | "blocked" | "unknown", by_khome)
    System.setAmazonUpdates(block, cb)   -- cb(ok, message)
    System.openRecovery()                -- true when khome will now close and open Recovery
    System.showKindleScreen(ui)          -- close khome and show the Kindle's own interface
    System.logLines(200)                 -- the last lines of khome's log
    System.backup(cb), System.backups(), System.restore(file, cb)

Everything answers politely off a Kindle (the emulator): values are nil, actions return
false with a sentence saying why. On a PocketBook the device facts come from its own
system (InkView), and what only a Kindle has is left out (see khome_platform).
--]]

local C = require("khome_common")
local Device = require("device")
local Event = require("ui/event")
local NetworkMgr = require("ui/network/manager")
local Platform = require("khome_platform")
local UIManager = require("ui/uimanager")
local Version = require("khome_version")
local lfs = require("libs/libkoreader-lfs")
local util = require("util")
local T = require("ffi/util").template
local _ = require("gettext")

local P = C.paths

local System = {}

-- --------------------------------------------------------------------------
-- About

-- What PocketBook calls its models: KOReader knows them by short names (the ones in
-- frontend/device/pocketbook/device.lua, where this list comes from).
System.POCKETBOOK_MODELS = {
    PB515 = "Mini", PB606 = "Basic 4", PB611 = "Basic", PB613B = "Basic", PB614W = "Basic 3",
    PBBLux = "Basic Lux", PBBLux2 = "Basic Lux 2", PBBLux3 = "Basic Lux 3", PBBLux4 = "Basic Lux 4",
    PBVerseLite = "Verse Lite", PBTouch = "Touch", PBTouchLux = "Touch Lux",
    PBBasicTouch = "Basic Touch", PBBasicTouch2 = "Basic Touch 2", PBLux3 = "Touch Lux 3",
    PBLux4 = "Touch Lux 4", PBTouchLux5 = "Touch Lux 5", PB629 = "Verse", PBSense = "Sense",
    PBTouchHD = "Touch HD", PBTouchHDPlus = "Touch HD 3", PBColor = "Color", PB634 = "Verse Pro",
    PBVerseProColor = "Verse Pro Color", PB635 = "Verta", PBAqua = "Aqua", PBAqua2 = "Aqua 2",
    PBUltra = "Ultra", PB700 = "Era", PBEraColor = "Era Color", PB710 = "Era Lite",
    PBInkPad3 = "InkPad 3", PBInkPad3Pro = "InkPad 3 Pro", PBInkPadColor = "InkPad Color",
    PBInkPadColor2 = "InkPad Color 2", PBInkPadColor3 = "InkPad Color 3", PBInkPad4 = "InkPad 4",
    PBColorLux = "Color Lux", PBInkPad = "InkPad", PB970 = "InkPad Lite", PB1030 = "InkPad One",
    PB1040 = "InkPad X",
}

--- "KindlePaperWhite5" -> "Kindle Paperwhite 5"; "PB970" -> "PocketBook InkPad Lite"
function System.prettyModel(model)
    if not model then return nil end
    local pocketbook = System.POCKETBOOK_MODELS[model]
    if pocketbook then return "PocketBook " .. pocketbook end
    if model:match("^PB%d") then return "PocketBook " .. model:sub(3) end
    local s = model:gsub("PaperWhite", "Paperwhite"):gsub("ColorSoft", "Colorsoft")
    s = s:gsub("(%l)(%u)", "%1 %2"):gsub("(%a)(%d)", "%1 %2")
    return s
end

-- Asks the PocketBook's own system (InkView) for a piece of text about the device.
-- nil off a PocketBook, and when this firmware doesn't have the function.
local function inkviewText(func_name)
    if not Platform.isPocketBook() then return nil end
    local ok, value = pcall(function()
        local ffi = require("ffi")
        local inkview = require("ffi/inkview")
        pcall(ffi.cdef, "char *" .. func_name .. "(void);")
        local text = inkview[func_name]()
        return text ~= nil and ffi.string(text) or nil
    end)
    if ok and type(value) == "string" and value ~= "" then return value end
    return nil
end

--- The device's own software version: "5.18.6 (4612440021)" on a Kindle,
-- something like "U970.6.8.2534" on a PocketBook, "eros 6e6d846" on eros (the
-- root filesystem's release: the eros commit it was built from).
function System.firmware()
    if Platform.isPocketBook() then return inkviewText("GetSoftwareVersion") end
    if Platform.isEros() then
        local release = C.readFirstLine(os.getenv("EROS_RELEASE") or "/etc/eros/release")
        return release and ("eros " .. release) or nil
    end
    local line = C.readFirstLine(P.prettyversion)
    return line and (line:gsub("^Kindle%s+", "")) or nil
end

function System.serial()
    if Platform.isPocketBook() then return inkviewText("GetSerialNumber") end
    -- Not known on eros: the serial number is kept by PocketBook's firmware.
    if Platform.isEros() then return nil end
    return C.readFirstLine(P.usid)
end

--- The name of the Wi-Fi interface: the one KOReader uses when it knows, else the
-- first of the usual names that exists.
function System.wifiInterface()
    if NetworkMgr.getNetworkInterfaceName then
        local ok, name = pcall(NetworkMgr.getNetworkInterfaceName, NetworkMgr)
        if ok and type(name) == "string" and name:match("^[%w_%-]+$") then return name end
    end
    for _i, name in ipairs({ "wlan0", "eth0" }) do
        if C.exists("/sys/class/net/" .. name) then return name end
    end
    return "wlan0"
end

function System.ipAddress()
    local interface = System.wifiInterface()
    local out = C.popen("ifconfig " .. interface)
    local ip = out:match("inet addr:(%d+%.%d+%.%d+%.%d+)") or out:match("inet (%d+%.%d+%.%d+%.%d+)")
    if not ip then
        ip = C.popen("ip -4 addr show " .. interface):match("inet (%d+%.%d+%.%d+%.%d+)")
    end
    return ip
end

function System.macAddress()
    return C.readFirstLine("/sys/class/net/" .. System.wifiInterface() .. "/address")
end

function System.uptime()
    local secs = tonumber((C.readFirstLine("/proc/uptime") or ""):match("^(%d+)"))
    if not secs then return nil end
    local d, h, m = math.floor(secs / 86400), math.floor(secs % 86400 / 3600), math.floor(secs % 3600 / 60)
    if d > 0 then return T(_("%1 d %2 h %3 min"), d, h, m) end
    return T(_("%1 h %2 min"), h, m)
end

function System.memory()
    local info = C.readAll("/proc/meminfo") or ""
    local total = tonumber(info:match("MemTotal:%s+(%d+)"))
    local avail = tonumber(info:match("MemAvailable:%s+(%d+)") or info:match("MemFree:%s+(%d+)"))
    if not total or not avail then return nil end
    return T(_("%1 free of %2"), util.getFriendlySize(avail * 1024), util.getFriendlySize(total * 1024))
end

--- Free and total space where books live, in bytes.
function System.storage()
    local du = util.diskUsage(C.exists(P.us) and P.us or (Device.home_dir or "."))
    if du and du.available and du.total then
        return { free = du.available, total = du.total }
    end
    return nil
end

function System.battery()
    local powerd = Device:getPowerDevice()
    local ok_cap, cap = pcall(powerd.getCapacity, powerd)
    local ok_chg, charging = pcall(powerd.isCharging, powerd)
    if not (ok_cap and cap) then return nil end
    return tostring(cap) .. "%" .. ((ok_chg and charging) and (" " .. _("(charging)")) or "")
end

--- Whether khome starts when the Kindle starts.
function System.startsAtBoot()
    if not Platform.has("boot") then return "not_installed" end
    if Platform.isPocketBook() then return require("khome_pocketbook").startsAtBoot() end
    if not C.exists(P.conf) then return "not_installed" end
    if C.exists(P.kill_switch) then return "off" end
    return "on"
end

function System.setStartsAtBoot(on)
    if Platform.isPocketBook() then return require("khome_pocketbook").setStartsAtBoot(on) end
    if not C.exists(P.conf) then return false end
    if on then
        os.execute("rm -rf " .. C.shellQuote(P.kill_switch))
        os.remove(P.fails)
    else
        C.writeFile(P.kill_switch, "")
    end
    return true
end

--[[
Sections for "About this Kindle": a list of { title = ..., rows = { { label, value }, ... } }.
Rows whose value is unknown are left out, except the few a person would look for.
--]]
function System.about()
    local sections = {}
    local function section(title)
        local s = { title = title, rows = {} }
        table.insert(sections, s)
        return function(label, value, always)
            if value ~= nil or always then
                table.insert(s.rows, { label, value or "—" })
            end
        end
    end

    local put = section(Platform.text(_("This Kindle")))
    put(_("Model"), System.prettyModel(Device.model), true)
    put(_("Serial number"), System.serial(), true)
    put(_("Firmware"), System.firmware(), true)

    put = section(_("khome"))
    put(_("khome version"), Version.pretty(Version.current()), true)
    put(_("Reading engine"), T(_("KOReader %1"), Version.engine()), true)
    if Platform.isPocketBook() then
        local boot = System.startsAtBoot()
        if boot ~= "not_installed" then
            put(_("Starts with the PocketBook"), boot == "on" and _("yes") or _("no"), true)
            put(_("Running as the home screen"), require("khome_pocketbook").isHomeScreen() and _("yes") or _("no"), true)
        end
    elseif Platform.has("boot") then
        local boot = System.startsAtBoot()
        put(_("khome at boot"), boot == "on" and _("on") or boot == "off" and _("off") or _("not installed"), true)
        put(_("Running in place of the Kindle UI"), C.iskhomeSession() and _("yes") or _("no"), true)
    end

    put = section(_("Battery and storage"))
    put(_("Battery"), System.battery())
    local storage = System.storage()
    if storage then
        put(_("Storage"), T(_("%1 free of %2"), util.getFriendlySize(storage.free), util.getFriendlySize(storage.total)))
    end
    put(_("Memory"), System.memory())
    put(_("Uptime"), System.uptime())

    put = section(_("Wi-Fi"))
    local wifi_on = NetworkMgr:isWifiOn()
    put(_("Wi-Fi"), wifi_on and (NetworkMgr:isConnected() and _("connected") or _("on, not connected")) or _("off"), true)
    if wifi_on then
        local ok_nw, nw = pcall(NetworkMgr.getCurrentNetwork, NetworkMgr)
        put(_("Network"), ok_nw and nw and nw.ssid or nil)
        put(_("IP address"), System.ipAddress())
    end
    put(_("MAC address"), System.macAddress())
    return sections
end

-- --------------------------------------------------------------------------
-- Amazon's own software updates (an update can remove the jailbreak, and khome with it)

local function ctl(args)
    return "/bin/sh " .. C.shellQuote(P.khomectl) .. " " .. args
end

function System.canManageAmazonUpdates()
    return Platform.has("vendor_updates") and C.exists(P.khomectl) and C.iskhomeSession()
end

--- cb(state, by_khome): state is "allowed", "blocked" or "unknown".
function System.amazonUpdates(cb)
    if not C.exists(P.khomectl) then
        cb("unknown", false)
        return
    end
    C.runQuiet(ctl("ota status"), function(_code, output)
        cb(output:match("state=(%w+)") or "unknown", output:match("by=(%w+)") == "khome")
    end)
end

--- Block (true) or allow (false) them. cb(ok, message): message is the script's last line.
function System.setAmazonUpdates(block, cb)
    if not System.canManageAmazonUpdates() then
        cb(false, _("This can only be changed on a Kindle running khome."))
        return
    end
    C.runQuiet(ctl(block and "ota block" or "ota allow"), function(code, output)
        local last = output:match("([^\n]+)%s*$") or ""
        last = last:gsub("^STOPPED: ", "")
        cb(code == 0, last)
    end)
end

-- --------------------------------------------------------------------------
-- Leaving khome

--- Close khome and open Recovery. Returns true when that is now happening.
function System.openRecovery()
    if not (Platform.has("recovery") and C.iskhomeSession() and Device.khomeRequest and Device:khomeRequest("recovery")) then
        return false, _("Recovery opens on a Kindle running khome.")
    end
    UIManager:broadcastEvent(Event:new("Close"))
    UIManager:flushSettings()
    UIManager:quit(0)
    return true
end

--- Close khome and show the device's own interface (until the next restart).
function System.showKindleScreen(ui)
    -- As a PocketBook's home screen, closing is not enough: the launcher is told to
    -- hand over to the PocketBook's own.
    if Platform.isPocketBook() and Device.khomeRequest then
        Device:khomeRequest("stock")
    end
    ui:handleEvent(Event:new("Exit"))
    return true
end

-- --------------------------------------------------------------------------
-- Log

function System.logLines(max)
    local log = C.readAll(P.log) or ""
    local lines = {}
    for line in log:gmatch("[^\n]+") do table.insert(lines, line) end
    local first = math.max(1, #lines - (max or 200) + 1)
    return table.concat(lines, "\n", first, #lines)
end

-- --------------------------------------------------------------------------
-- Backup and restore: settings, reading history and khome's own settings file.
-- Books are not included (they are already files you can copy), and neither is the
-- reading position kept next to each book: that travels with the book.

function System.backupDir()
    local base = C.exists(P.us) and P.us or require("datastorage"):getDataDir()
    return base .. "/khome-backups"
end

-- What goes in a backup: paths relative to KOReader's data folder.
System.BACKUP_ITEMS = { "settings.reader.lua", "settings", "history.lua", "defaults.custom.lua", "styletweaks" }

--- A list of { name, path, time, size }, newest first.
function System.backups()
    local dir = System.backupDir()
    local list = {}
    if lfs.attributes(dir, "mode") ~= "directory" then return list end
    for entry in lfs.dir(dir) do
        if entry:match("^khome%-backup%-[%d%-]+%.tar%.gz$") then
            local attr = lfs.attributes(dir .. "/" .. entry)
            if attr and attr.mode == "file" then
                table.insert(list, { name = entry, path = dir .. "/" .. entry, time = attr.modification, size = attr.size })
            end
        end
    end
    table.sort(list, function(a, b) return a.name > b.name end)
    return list
end

local function existing(data_dir, items)
    local found = {}
    for _i, item in ipairs(items) do
        if lfs.attributes(data_dir .. "/" .. item, "mode") then
            table.insert(found, C.shellQuote(item))
        end
    end
    return found
end

--- Makes a backup. cb(path) or cb(nil, sentence).
function System.backup(cb)
    local data_dir = require("datastorage"):getDataDir()
    local dir = System.backupDir()
    lfs.mkdir(dir)
    local items = existing(data_dir, System.BACKUP_ITEMS)
    if #items == 0 then
        cb(nil, _("There are no settings to back up yet."))
        return
    end
    UIManager:flushSettings()
    local path = string.format("%s/khome-backup-%s.tar.gz", dir, os.date("%Y%m%d-%H%M%S"))
    local cmd = string.format("cd %s && tar -czf %s %s", C.shellQuote(data_dir), C.shellQuote(path .. ".part"),
        table.concat(items, " "))
    -- khome's own settings file lives outside KOReader's folder.
    C.runQuiet(cmd, function(code)
        if code ~= 0 or not os.rename(path .. ".part", path) then
            os.remove(path .. ".part")
            cb(nil, _("The backup couldn't be saved. Free some space and try again."))
            return
        end
        cb(path)
    end)
end

--- True when every entry of the archive is one of ours (no absolute paths, no "..").
function System.backupLooksSafe(listing)
    local any = false
    for line in (listing or ""):gmatch("[^\n]+") do
        any = true
        if line:sub(1, 1) == "/" or line:find("..", 1, true) then return false end
        local ok = false
        for _i, item in ipairs(System.BACKUP_ITEMS) do
            if line == item or line:sub(1, #item + 1) == item .. "/" then
                ok = true
                break
            end
        end
        if not ok then return false end
    end
    return any
end

--- Puts a backup back. cb(true) (khome should then restart) or cb(false, sentence).
function System.restore(path, cb)
    if not (path and lfs.attributes(path, "mode") == "file") then
        cb(false, _("That backup can't be found."))
        return
    end
    local data_dir = require("datastorage"):getDataDir()
    C.runQuiet("tar -tzf " .. C.shellQuote(path), function(code, listing)
        if code ~= 0 or not System.backupLooksSafe(listing) then
            cb(false, _("That file isn't a khome backup. Nothing was changed."))
            return
        end
        local cmd = string.format("cd %s && tar -xzf %s", C.shellQuote(data_dir), C.shellQuote(path))
        C.runQuiet(cmd, function(code2)
            if code2 ~= 0 then
                cb(false, _("The backup couldn't be put back. Nothing else was changed."))
                return
            end
            cb(true)
        end)
    end)
end

return System
