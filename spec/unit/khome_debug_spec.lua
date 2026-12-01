describe("khome debug mode", function()
    local Debug, ffi, lfs, tmp

    local function write(path, data)
        local f = assert(io.open(path, "w"))
        f:write(data)
        f:close()
    end
    local function read(path)
        local f = io.open(path, "r")
        if not f then return nil end
        local d = f:read("*a")
        f:close()
        return d
    end

    setup(function()
        require("commonrequire")
        package.path = "plugins/khome.koplugin/?.lua;" .. package.path
        ffi = require("ffi")
        pcall(ffi.cdef, "int setenv(const char *name, const char *value, int overwrite); int unsetenv(const char *name);")
        lfs = require("libs/libkoreader-lfs")
        tmp = os.tmpname()
        os.remove(tmp)
        ffi.C.setenv("KHOME_DEBUG_DIR", tmp, 1)
        ffi.C.setenv("KHOME_SSH_DIR", tmp .. "/nowhere", 1) -- no dropbear: remote access can't start
        package.loaded["khome_debug"] = nil
        Debug = require("khome_debug")
    end)

    teardown(function()
        Debug.stopWatching()
        ffi.C.unsetenv("KHOME_DEBUG_DIR")
        ffi.C.unsetenv("KHOME_SSH_DIR")
        G_reader_settings:delSetting("khome_debug")
        package.loaded["khome_debug"] = nil
        os.execute("rm -rf '" .. tmp .. "'")
    end)

    it("only takes plain names as requests", function()
        assert.are.same("dev123-a_b", Debug.requestId("dev123-a_b.lua"))
        assert.is_nil(Debug.requestId("dev123.lua.tmp"))
        assert.is_nil(Debug.requestId("../x.lua"))
        assert.is_nil(Debug.requestId("a b.lua"))
        assert.is_nil(Debug.requestId("notes.txt"))
    end)

    it("makes its folder private to khome when it starts watching", function()
        Debug.startWatching()
        assert.is_true(Debug.isWatching())
        assert.are.equal("rwx------", lfs.attributes(tmp, "permissions"))
        assert.are.equal("directory", lfs.attributes(tmp .. "/in", "mode"))
        assert.are.equal("directory", lfs.attributes(tmp .. "/out", "mode"))
        Debug.stopWatching()
    end)

    it("runs a script, writes what it printed, and removes the request", function()
        write(tmp .. "/in/a1.lua", 'print("hello", 42)\nprint(sh("echo from-shell"))\n')
        Debug.run("a1", tmp .. "/in/a1.lua")
        assert.are.same("hello\t42\nfrom-shell\n\n-- ok\n", read(tmp .. "/out/a1.txt"))
        assert.is_nil(read(tmp .. "/in/a1.lua"))
    end)

    it("reports a script's error instead of failing", function()
        write(tmp .. "/in/a2.lua", 'print("before")\nerror("boom")\n')
        Debug.run("a2", tmp .. "/in/a2.lua")
        local out = read(tmp .. "/out/a2.txt")
        assert.truthy(out:find("^before\n%-%- error: .*boom"))
        write(tmp .. "/in/a3.lua", "this is not lua (")
        Debug.run("a3", tmp .. "/in/a3.lua")
        assert.truthy(read(tmp .. "/out/a3.txt"):find("%-%- error:"))
    end)

    it("says why when remote access can't come on, and remembers the choice", function()
        local ok, why = Debug.setEnabled(true)
        assert.is_false(ok)
        assert.is_string(why)
        assert.is_true(Debug.enabled())
        assert.is_true(Debug.setEnabled(false))
        assert.is_false(Debug.enabled())
        assert.is_false(Debug.isWatching())
    end)

    it("keeps the device awake while on, and lets it sleep again after", function()
        local PluginShare = require("pluginshare")
        local UIManager = require("ui/uimanager")
        local before = UIManager._prevent_standby_count
        Debug.startWatching()
        assert.is_true(Debug.isAwake())
        assert.is_true(PluginShare.pause_auto_suspend)
        -- The firmware's sleep stays reachable for the power button.
        assert.are.equal(before, UIManager._prevent_standby_count)
        Debug.stopWatching()
        assert.is_false(Debug.isAwake())
        assert.is_nil(PluginShare.pause_auto_suspend)
    end)
end)
