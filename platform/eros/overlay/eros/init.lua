--[[
eros: start-up hook for khome on the eros system (PocketBook PB970, own kernel).

Run by LuaJIT before reader.lua through the environment (the launcher sets
LUA_INIT=@eros/init.lua). The device and the platform need nothing from here: khome
knows eros itself (frontend/device/eros/, "eros" in khome_platform.lua). What is left
is the cache of compiled Lua, which only exists in the eros package.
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
