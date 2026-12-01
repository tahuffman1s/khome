describe("khome terminals on a rooted PocketBook", function()
    local Terms, ffi, lfs, tmp

    local function mode(path) return lfs.attributes(path, "permissions") end

    setup(function()
        require("commonrequire")
        package.path = "plugins/khome.koplugin/?.lua;" .. package.path
        ffi = require("ffi")
        pcall(ffi.cdef, "int setenv(const char *name, const char *value, int overwrite); int unsetenv(const char *name);")
        lfs = require("libs/libkoreader-lfs")
        tmp = os.tmpname()
        os.remove(tmp)
        lfs.mkdir(tmp)
        lfs.mkdir(tmp .. "/init.d")
        -- The jailbreak's su runs its arguments as root; the stand-in just runs them.
        local f = assert(io.open(tmp .. "/su", "w"))
        f:write('#!/bin/sh\nexec "$@"\n')
        f:close()
        os.execute("chmod +x '" .. tmp .. "/su'")
        f = assert(io.open(tmp .. "/ptmx", "w"))
        f:close()
        os.execute("chmod 660 '" .. tmp .. "/ptmx'")
        ffi.C.setenv("KHOME_PB_SU", tmp .. "/su", 1)
        ffi.C.setenv("KHOME_PB_INITD", tmp .. "/init.d", 1)
        ffi.C.setenv("KHOME_PB_PTMX", tmp .. "/ptmx", 1)
        ffi.C.setenv("KHOME_PLATFORM", "pocketbook", 1)
        ffi.C.setenv("KHOME_VAR_TMP", tmp, 1)
        package.loaded["khome_common"] = nil
        package.loaded["khome_pbterminals"] = nil
        Terms = require("khome_pbterminals")
    end)

    teardown(function()
        for _, name in ipairs({ "KHOME_PB_SU", "KHOME_PB_INITD", "KHOME_PB_PTMX", "KHOME_PLATFORM", "KHOME_VAR_TMP" }) do
            ffi.C.unsetenv(name)
        end
        package.loaded["khome_common"] = nil
        package.loaded["khome_pbterminals"] = nil
        os.execute("rm -rf '" .. tmp .. "'")
    end)

    it("is offered on a rooted PocketBook only", function()
        assert.is_true(Terms.offered())
        ffi.C.setenv("KHOME_PLATFORM", "kindle", 1)
        assert.is_false(Terms.offered())
        ffi.C.setenv("KHOME_PLATFORM", "pocketbook", 1)
        ffi.C.setenv("KHOME_PB_SU", tmp .. "/no-su", 1)
        assert.is_false(Terms.offered())
        local ok, why = Terms.setEnabled(true)
        assert.is_false(ok)
        assert.is_string(why)
        assert.is_nil(io.open(Terms.scriptPath(), "r"))
        ffi.C.setenv("KHOME_PB_SU", tmp .. "/su", 1)
    end)

    it("turns on: the start-up script and the setting now", function()
        assert.is_false(Terms.enabled())
        assert.is_true(Terms.setEnabled(true))
        assert.is_true(Terms.enabled())
        assert.are.equal("rw-rw-rw-", mode(tmp .. "/ptmx"))
        assert.are.equal("rwxr-xr-x", mode(Terms.scriptPath()))
        assert.is_nil(io.open(tmp .. "/khome-ptmx.sh", "r")) -- nothing left behind
        -- The script does the same again at the next start.
        os.execute("chmod 660 '" .. tmp .. "/ptmx'")
        os.execute("sh '" .. Terms.scriptPath() .. "'")
        assert.are.equal("rw-rw-rw-", mode(tmp .. "/ptmx"))
    end)

    it("turns off: the script goes and the firmware's setting comes back", function()
        assert.is_true(Terms.setEnabled(false))
        assert.is_false(Terms.enabled())
        assert.is_nil(io.open(Terms.scriptPath(), "r"))
        assert.are.equal("rw-rw----", mode(tmp .. "/ptmx"))
        assert.is_true(Terms.setEnabled(false)) -- already off: fine
    end)

    it("never removes a start-up script that isn't khome's", function()
        local f = assert(io.open(Terms.scriptPath(), "w"))
        f:write("#!/bin/sh\necho someone else's\n")
        f:close()
        assert.is_false(Terms.enabled())
        Terms.setEnabled(false)
        assert.is_not_nil(io.open(Terms.scriptPath(), "r"))
        os.remove(Terms.scriptPath())
    end)
end)
