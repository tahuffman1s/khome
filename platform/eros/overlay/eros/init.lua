--[[
eros: start-up hook for khome on the eros system (PocketBook PB970, own kernel).

Run by LuaJIT before reader.lua through the environment (the launcher sets
LUA_INIT=@eros/init.lua), so that nothing in the khome tree has to be edited:

  * require("device") gives the eros device (frontend/device/eros/device.lua) instead
    of going through frontend/device.lua, whose platform word ("pocketbook", from the
    git-rev file of the PocketBook build) would load PocketBook's InkView library.
  * khome's platform table (plugins/khome.koplugin/khome_platform.lua) learns a fourth
    kind of device, "eros", when khome loads it.

Both are done with package.preload, which Lua consults before it searches for files.
Nothing is loaded here: the two functions run when reader.lua and khome first ask.
--]]

-- Compiled Lua instead of source, when the launcher asks for it and a cache made for
-- this version is there (eros/bytecode.lua). Any trouble: carry on with the source.
if os.getenv("EROS_BYTECODE") == "1" then
    local ok, Bytecode = pcall(dofile, "eros/bytecode.lua")
    if ok then
        local n, why = Bytecode.install()
        io.stderr:write(n and ("eros: using " .. n .. " compiled Lua files\n")
            or ("eros: compiled Lua not used: " .. tostring(why) .. "\n"))
    end
end

package.preload["device"] = function()
    local dev = require("device/eros/device")
    dev:init()
    return dev
end

-- What khome can do on eros (the words are explained in khome_platform.lua).
--   own_clock     nothing else sets the clock
--   network_list  only once the Wi-Fi control script and the radio are there
-- Not: boot (khome is the only interface, there is nothing to switch), recovery,
-- sleep_screen (no suspend yet), staged_updates (no updater for this layout yet).
local function erosFeatures()
    local features = { own_clock = true }
    local wifi = io.open(os.getenv("EROS_WIFI_SCRIPT") or "/sbin/eros-wifi", "r")
    if wifi then
        wifi:close()
        features.network_list = true
    end
    return features
end

package.preload["khome_platform"] = function(name)
    -- Load the real file, then add to it.
    package.preload[name] = nil
    local path = assert(package.searchpath(name, package.path))
    local Platform = assert(loadfile(path))(name)

    Platform.NAMES.eros = "PocketBook"
    Platform.FEATURES.eros = erosFeatures()
    Platform.PATHS.eros = {
        us = os.getenv("EROS_STORAGE") or "/mnt/ext1",
        var_tmp = "/tmp",
        var_local = "/var/local",
    }

    local id = Platform.id
    function Platform.id(getenv, device)
        local found = id(getenv, device)
        if found ~= "other" then return found end
        if (getenv or os.getenv)("KHOME_PLATFORM") == "other" then return found end
        if device == nil then
            local ok, dev = pcall(require, "device")
            device = ok and dev or nil
        end
        if type(device) == "table" and device.isEros and device:isEros() then
            return "eros"
        end
        return found
    end
    return Platform
end
