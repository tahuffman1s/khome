--[[
eros: compile khome's Lua into cache/eros-bc/ (see eros/bytecode.lua). Run by the
launcher, in khome's folder, with the LuaJIT that will load the result:

    ./luajit eros/precompile.lua [check]

With "check" it does nothing when the cache is already the one for this version.

Compiles every .lua file under frontend/, ffi/, common/ and plugins/. A file that
does not compile is left out (khome then loads its source and reports the error
itself). STAMP is written last, so a run that was cut short leaves no usable cache.
Prints one line: how many files, how many bytes, how long.
--]]

require("setupkoenv")
local lfs = require("libs/libkoreader-lfs")
local Bytecode = dofile("eros/bytecode.lua")

local out = Bytecode.dir
local started = os.clock()

-- "check": nothing to do if the cache is already the one for this version.
if arg[1] == "check" then
    local f = io.open(out .. "/STAMP", "rb")
    local have = f and f:read("*a")
    if f then f:close() end
    if have == Bytecode.stamp() then os.exit(0) end
end

local function mkdirs(path)
    local at = ""
    for part in path:gmatch("[^/]+") do
        at = at == "" and part or (at .. "/" .. part)
        lfs.mkdir(at)
    end
end

os.remove(out .. "/STAMP")
local index, files, bytes = {}, 0, 0
local function walk(dir)
    local names = {}
    for name in lfs.dir(dir) do
        if name ~= "." and name ~= ".." then names[#names + 1] = name end
    end
    table.sort(names)
    for _, name in ipairs(names) do
        local path = dir .. "/" .. name
        local mode = lfs.attributes(path, "mode")
        if mode == "directory" then
            walk(path)
        elseif mode == "file" and name:sub(-4) == ".lua" then
            local chunk = loadfile(path)
            if chunk then
                local code = string.dump(chunk)
                mkdirs((out .. "/" .. path):match("^(.*)/[^/]+$"))
                local f = io.open(out .. "/" .. path, "wb")
                if f then
                    f:write(code)
                    f:close()
                    index[#index + 1] = string.format("%d %s\n", lfs.attributes(path, "size"), path)
                    files = files + 1
                    bytes = bytes + #code
                end
            end
        end
    end
end

for _, dir in ipairs({ "frontend", "ffi", "common", "plugins" }) do
    if lfs.attributes(dir, "mode") == "directory" then walk(dir) end
end

local f = assert(io.open(out .. "/INDEX", "wb"))
f:write(table.concat(index))
f:close()
f = assert(io.open(out .. "/STAMP", "wb"))
f:write(Bytecode.stamp())
f:close()
print(string.format("eros: compiled %d Lua files into %s (%d bytes) in %.1f s", files, out, bytes, os.clock() - started))
