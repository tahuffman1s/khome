describe("khome remote access (SSH)", function()
    local SSH, ffi, lfs, tmp, storage

    local ED = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIGxkZXZpY2VrZXlvbmVmb3J0ZXN0c29ubHk1 me@laptop"
    local RSA = "ssh-rsa AAAAB3NzaC1yc2EAAAADAQABAAABAQCtestkeytwoforspecsonlyAAAA work"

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
        lfs.mkdir(tmp)
        storage = tmp .. "/storage"
        lfs.mkdir(storage)
        -- A stand-in for dropbear: notes its arguments, leaves a process running in the
        -- background and writes that process's pid where -P says.
        write(tmp .. "/dropbear", [[#!/bin/sh
echo "$@" > "$(dirname "$0")/args"
while [ $# -gt 0 ]; do [ "$1" = -P ] && pf=$2; shift; done
sleep 60 >/dev/null 2>&1 &
echo $! > "$pf"
]])
        os.execute("chmod +x '" .. tmp .. "/dropbear'")
        ffi.C.setenv("KHOME_SSH_DIR", tmp, 1)
        ffi.C.setenv("KHOME_SSH_PIDFILE", tmp .. "/dropbear.pid", 1)
        ffi.C.setenv("KHOME_US", storage, 1)
        package.loaded["khome_common"] = nil
        package.loaded["khome_ssh"] = nil
        SSH = require("khome_ssh")
    end)

    teardown(function()
        if SSH then SSH.stop() end
        for _, name in ipairs({ "KHOME_SSH_DIR", "KHOME_SSH_PIDFILE", "KHOME_US" }) do ffi.C.unsetenv(name) end
        package.loaded["khome_common"] = nil
        package.loaded["khome_ssh"] = nil
        os.execute("rm -rf '" .. tmp .. "'")
    end)

    before_each(function()
        os.remove(SSH.keysFile())
        for name in lfs.dir(storage) do
            if name ~= "." and name ~= ".." then os.remove(storage .. "/" .. name) end
        end
    end)

    describe("parseKeyLine", function()
        it("reads a key with and without a comment", function()
            local key = SSH.parseKeyLine(ED)
            assert.are.same("ssh-ed25519", key.type)
            assert.are.same("me@laptop", key.comment)
            assert.are.same("", SSH.parseKeyLine("ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIGxk").comment)
        end)
        it("copes with Windows line ends and spaces", function()
            assert.are.same("me@laptop", SSH.parseKeyLine("  " .. ED .. "\r").comment)
        end)
        it("refuses what isn't a key", function()
            assert.is_nil(SSH.parseKeyLine("hello world"))
            assert.is_nil(SSH.parseKeyLine("ssh-dss AAAAB3NzaC1kc3MAAACBAOtestkeyforspecs x"))
            assert.is_nil(SSH.parseKeyLine("-----BEGIN OPENSSH PRIVATE KEY-----"))
            assert.is_nil(SSH.parseKeyLine("ssh-ed25519 short"))
            assert.is_nil(SSH.parseKeyLine("ssh-ed25519 AAAA;rm -rf /;AAAAAAAAAAAA x"))
            assert.is_nil(SSH.parseKeyLine('command="sh" ' .. ED))
        end)
    end)

    describe("keys", function()
        it("finds key files in the top folder and adds them once", function()
            write(storage .. "/laptop.pub", ED .. "\n")
            write(storage .. "/notes.txt", ED .. "\n")
            write(storage .. "/empty.pub", "nothing here\n")
            local files = SSH.keyFiles()
            assert.are.equal(1, #files)
            assert.are.same("laptop.pub", files[1].name)
            assert.are.equal(1, files[1].new)

            assert.are.equal(1, SSH.addKeyFile(files[1].path))
            assert.are.equal(0, SSH.addKeyFile(files[1].path))
            assert.are.equal(0, SSH.keyFiles()[1].new)
            local keys = SSH.keys()
            assert.are.equal(1, #keys)
            assert.are.same("me@laptop", keys[1].label)
            -- the dropped file stays where the owner put it
            assert.is_not_nil(read(storage .. "/laptop.pub"))
        end)

        it("adds every key of a file with several", function()
            write(storage .. "/two.pub", ED .. "\r\n" .. RSA .. "\r\n")
            assert.are.equal(2, SSH.addKeyFile(storage .. "/two.pub"))
            assert.are.equal(2, #SSH.keys())
        end)

        it("refuses a file without a key, or one that is far too big", function()
            write(storage .. "/bad.pub", "-----BEGIN OPENSSH PRIVATE KEY-----\n")
            local n, why = SSH.addKeyFile(storage .. "/bad.pub")
            assert.is_nil(n)
            assert.is_string(why)
            write(storage .. "/big.pub", ED .. "\n" .. string.rep("x", SSH.MAX_KEY_FILE))
            assert.is_nil(SSH.addKeyFile(storage .. "/big.pub"))
        end)

        it("removes a key and keeps lines it doesn't understand", function()
            require("util").makePath(SSH.keysDir())
            write(SSH.keysFile(), "# my keys\n" .. 'from="10.0.0.*" ' .. RSA .. "\n" .. ED .. "\n")
            local keys = SSH.keys()
            assert.are.equal(2, #keys)
            assert.are.same("work", keys[1].label)
            assert.is_true(SSH.removeKey(SSH.parseKeyLine(ED).blob))
            assert.are.same("# my keys\n" .. 'from="10.0.0.*" ' .. RSA .. "\n", read(SSH.keysFile()))
            assert.is_false(SSH.removeKey("nope"))
        end)

        it("labels a key without a comment by its type and ending", function()
            require("util").makePath(SSH.keysDir())
            write(SSH.keysFile(), "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIGxkZXZpY2VrZXlvbmVm\n")
            assert.are.same("ssh-ed25519 …ZXlvbmVm", SSH.keys()[1].label)
        end)
    end)

    describe("server", function()
        it("starts with keys only on the port, and stops", function()
            assert.is_true(SSH.available())
            assert.is_false(SSH.isRunning())
            assert.is_true(SSH.start())
            assert.is_true(SSH.isRunning())
            local args = read(tmp .. "/args")
            assert.truthy(args:find(" %-s "))
            assert.truthy(args:find("%-p 2222"))
            assert.falsy(args:find(" %-n"))
            assert.is_true(SSH.start()) -- already on: nothing more
            assert.is_true(SSH.stop())
            assert.is_false(SSH.isRunning())
            assert.is_nil(read(SSH.pidFile()))
        end)

        it("gives every login the session wrapper", function()
            assert.is_true(SSH.start())
            assert.truthy(read(tmp .. "/args"):find("-c " .. SSH.SESSION, 1, true))
            assert.is_true(SSH.stop())
        end)

        -- Logging in with kitty's "kitten ssh" failed on a PocketBook ("mktemp:
        -- Read-only file system"): root's home there is "/", which can't be written.
        describe("session wrapper", function()
            local function session(home, command)
                local env = string.format("env -u SSH_ORIGINAL_COMMAND HOME='%s' TMPDIR='%s/t' SHELL=/bin/sh ", home, tmp)
                if command then env = env .. "SSH_ORIGINAL_COMMAND='" .. command .. "' " end
                local f = io.popen(env .. "sh -c '" .. SSH.SESSION:gsub("'", "'\\''") .. "' </dev/null 2>&1")
                local out = f:read("*a")
                f:close()
                return out
            end
            before_each(function()
                os.execute("rm -rf '" .. tmp .. "/t' '" .. tmp .. "/home'")
                lfs.mkdir(tmp .. "/t")
                lfs.mkdir(tmp .. "/home")
            end)

            it("leaves a home that can be written alone, and leaves nothing in it", function()
                assert.equals(tmp .. "/home\n", session(tmp .. "/home", "echo $HOME"))
                for _, d in ipairs({ tmp .. "/home", tmp .. "/t" }) do
                    for name in lfs.dir(d) do assert.truthy(name == "." or name == "..") end
                end
            end)

            it("swaps a home that can't be written for a private one", function()
                local out = session(tmp .. "/nowhere", "echo $HOME; pwd; mktemp -d $HOME/x.XXXXXX >/dev/null && echo made")
                local home = out:match("^([^\n]+)\n")
                assert.truthy(home:find(tmp .. "/t/khome-home-", 1, true))
                assert.equals(home .. "\n" .. home .. "\nmade\n", out)
                assert.equals("rwx------", lfs.attributes(home, "permissions"))
                -- And again: the folder is already there.
                assert.equals(home .. "\n", session(tmp .. "/nowhere", "echo $HOME"))
            end)

            it("doesn't move into something that only looks like its folder", function()
                local uid = io.popen("id -u"):read("*l")
                os.execute("ln -s '" .. tmp .. "/home' '" .. tmp .. "/t/khome-home-" .. uid .. "'")
                assert.equals(tmp .. "/nowhere\n", session(tmp .. "/nowhere", "echo $HOME"))
            end)

            it("runs the command it was asked for, quotes and all", function()
                assert.equals("a  b\n", session(tmp .. "/home", [[printf "%s\n" "a  b"]]))
            end)

            it("opens a login shell when no command was asked for", function()
                -- No command and nothing to read: the shell starts and ends quietly.
                assert.falsy(session(tmp .. "/home"):find("not found"))
            end)
        end)

        it("doesn't believe a pid file left by a server that is gone", function()
            write(SSH.pidFile(), "999999\n")
            assert.is_false(SSH.isRunning())
        end)

        it("counts a server that has ended but not been reaped as gone", function()
            -- The child of a shell that then becomes `sleep` is never reaped: a zombie,
            -- like the server after stop() where nothing reaps orphans (CI containers).
            os.execute("sh -c 'true & echo $! > \"" .. SSH.pidFile() .. "\"; exec sleep 3' >/dev/null 2>&1 &")
            local zombie
            for _i = 1, 30 do
                local p = (read(SSH.pidFile()) or ""):match("%d+")
                local stat = p and read("/proc/" .. p .. "/stat")
                if stat and stat:match("%)%s+Z") then zombie = p break end
                os.execute("sleep 0.1")
            end
            assert.is_not_nil(zombie)
            assert.is_false(SSH.isRunning())
            os.remove(SSH.pidFile())
        end)

        it("follows KOReader's port setting, and ignores nonsense", function()
            G_reader_settings:saveSetting("SSH_port", "2022")
            assert.are.equal(2022, SSH.port())
            G_reader_settings:saveSetting("SSH_port", "22; reboot")
            assert.are.equal(2222, SSH.port())
            G_reader_settings:delSetting("SSH_port")
        end)

        it("finds a port that something already listens on", function()
            local tcp = tmp .. "/tcp"
            write(tcp, "  sl  local_address rem_address   st tx_queue\n"
                .. "   0: 00000000:0016 00000000:0000 0A 00000000:00000000\n"
                .. "   1: 3D44A8C0:08AE 4444A8C0:D2F0 01 00000000:00000000\n")
            assert.is_true(SSH.portBusy(22, { tcp }))
            assert.is_false(SSH.portBusy(2222, { tcp })) -- 08AE there is a connection, not listening
            assert.is_false(SSH.portBusy(22, { tmp .. "/missing" }))
        end)

        it("runs as root on port 22 on a rooted PocketBook with terminals allowed", function()
            -- The jailbreak's su, and khome's start-up script that says terminals are allowed.
            write(tmp .. "/su", '#!/bin/sh\nexec "$@"\n')
            os.execute("chmod +x '" .. tmp .. "/su'")
            require("libs/libkoreader-lfs").mkdir(tmp .. "/init.d")
            ffi.C.setenv("KHOME_PLATFORM", "pocketbook", 1)
            ffi.C.setenv("KHOME_PB_SU", tmp .. "/su", 1)
            ffi.C.setenv("KHOME_PB_INITD", tmp .. "/init.d", 1)
            assert.is_false(SSH.rootMode())
            assert.are.equal(2222, SSH.port())
            local Terms = require("khome_pbterminals")
            write(Terms.scriptPath(), Terms.script())
            assert.is_true(SSH.rootMode())
            assert.are.equal(22, SSH.port())
            assert.are.same("root", SSH.user())
            if not SSH.portBusy(22) then
                assert.is_true(SSH.start())
                assert.truthy(read(tmp .. "/args"):find("%-p 22 "))
                assert.is_true(SSH.stop())
            end
            for _, name in ipairs({ "KHOME_PLATFORM", "KHOME_PB_SU", "KHOME_PB_INITD" }) do ffi.C.unsetenv(name) end
            assert.is_false(SSH.rootMode())
        end)

        it("says so when the program isn't there", function()
            ffi.C.setenv("KHOME_SSH_DIR", tmp .. "/storage", 1)
            local ok, why = SSH.start()
            ffi.C.setenv("KHOME_SSH_DIR", tmp, 1)
            assert.is_false(ok)
            assert.is_string(why)
        end)
    end)
end)
