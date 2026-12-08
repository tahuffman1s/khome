--[[
eros: a cache of compiled Lua, so that khome does not parse its own source at every
start. Off unless the launcher is told EROS_BYTECODE=1 (eros/khome.conf).

LuaJIT can save a compiled chunk and load it back much faster than it parses the
source (measured on a computer for the 430 files khome loads to reach its first
screen: 60 ms against 4 ms; on the device both are many times that). The saved form
only fits the kind of LuaJIT that wrote it, so the cache is made on the device, by
the device's own LuaJIT, the first time (eros/precompile.lua, run by the launcher),
and lives with the other caches in cache/eros-bc/:

    cache/eros-bc/INDEX        "<size of the source> <path>" per compiled file
    cache/eros-bc/STAMP        what it was made from and by (see stamp())
    cache/eros-bc/<path>       the compiled chunk, line numbers kept

A compiled file is used only if STAMP matches this khome and this LuaJIT and the
source still has the size it had when it was compiled; otherwise the source is
loaded as always. Deleting cache/eros-bc is always safe.

install() puts this in front of the three ways khome loads Lua: require (the
package loader for Lua files), loadfile and dofile.
--]]

local M = {}

M.dir = "cache/eros-bc"

local function readAll(path)
    local f = io.open(path, "rb")
    if not f then return nil end
    local s = f:read("*a")
    f:close()
    return s
end

--- What a cache has to have been made from to be used.
function M.stamp()
    return table.concat({
        (readAll("git-rev") or "?"):gsub("%s+$", ""),
        (readAll("khome-version") or "?"):gsub("%s+$", ""),
        jit.version, jit.arch, tostring(#string.dump(function() end)),
    }, "|")
end

local function normalize(path)
    path = path:gsub("^%./", "")
    return path
end

--- Returns the number of compiled files now in use, or nil and why not.
function M.install()
    if readAll(M.dir .. "/STAMP") ~= M.stamp() then
        return nil, "no cache for this version"
    end
    local index_text = readAll(M.dir .. "/INDEX")
    if not index_text then return nil, "no index" end
    local index, count = {}, 0
    for size, path in index_text:gmatch("(%d+) ([^\n]+)\n") do
        index[path] = tonumber(size)
        count = count + 1
    end

    local real_loadfile = loadfile
    local function cached(path)
        if type(path) ~= "string" then return nil end
        local rel = normalize(path)
        local size = index[rel]
        if not size then return nil end
        local f = io.open(path, "rb")
        if not f then return nil end
        local now = f:seek("end")
        f:close()
        if now ~= size then
            index[rel] = nil    -- edited since: the source wins from now on
            return nil
        end
        return real_loadfile(M.dir .. "/" .. rel)
    end

    function loadfile(path, ...) -- luacheck: ignore 121
        local chunk = cached(path)
        if chunk then
            -- loadfile(path, mode, env): the environment still applies.
            local env = select(2, ...)
            if env then setfenv(chunk, env) end
            return chunk
        end
        return real_loadfile(path, ...)
    end

    function dofile(path) -- luacheck: ignore 121
        local chunk, err = loadfile(path)
        if not chunk then error(err, 2) end
        return chunk()
    end

    -- require: the second package loader is the one that looks for Lua files.
    local real_lua_loader = package.loaders[2]
    package.loaders[2] = function(name)
        local path = package.searchpath(name, package.path)
        if path then
            local chunk = cached(path)
            if chunk then return chunk end
        end
        return real_lua_loader(name)
    end

    return count
end

return M
