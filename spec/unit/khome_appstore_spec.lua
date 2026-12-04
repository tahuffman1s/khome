describe("khome apps and the app store", function()
    local KApps, Store, SelfUpdate, ffi, lfs, tmp, orig_get

    local function write(path, data)
        local f = assert(io.open(path, "w"))
        f:write(data)
        f:close()
    end

    -- A zip with these files ({ [path] = contents }), made with KOReader's own archiver.
    local function makeZip(path, files)
        local Archiver = require("ffi/archiver")
        local w = Archiver.Writer:new{}
        assert(w:open(path, "zip"))
        for name, data in pairs(files) do assert(w:addFileFromMemory(name, data)) end
        w:close()
        return path
    end

    local MANIFEST = '{"id":"hello","name":"Hello","version":"1.2.0","description":"Says hello","icon":"icon.svg","devices":["kindle","pocketbook"]}'
    local MAIN = 'return { open = function(ctx) _G.__hello_opened = ctx.app.id end }'

    setup(function()
        require("commonrequire")
        package.path = "plugins/khome.koplugin/?.lua;plugins/khomeui.koplugin/?.lua;" .. package.path
        ffi = require("ffi")
        pcall(ffi.cdef, "int setenv(const char *name, const char *value, int overwrite); int unsetenv(const char *name);")
        lfs = require("libs/libkoreader-lfs")
        tmp = os.tmpname()
        os.remove(tmp)
        lfs.mkdir(tmp)
        lfs.mkdir(tmp .. "/builtin")
        lfs.mkdir(tmp .. "/installed")
        ffi.C.setenv("KHOME_BUILTIN_APPS", tmp .. "/builtin", 1)
        ffi.C.setenv("KHOME_APPS_DIR", tmp .. "/installed", 1)
        for _, m in ipairs({ "khome_apps", "khome_appstore" }) do package.loaded[m] = nil end
        KApps = require("khome_apps")
        Store = require("khome_appstore")
        SelfUpdate = require("khome_selfupdate")
        orig_get = SelfUpdate.get
    end)

    teardown(function()
        SelfUpdate.get = orig_get
        ffi.C.unsetenv("KHOME_BUILTIN_APPS")
        ffi.C.unsetenv("KHOME_APPS_DIR")
        G_reader_settings:delSetting(Store.SETTING)
        for _, m in ipairs({ "khome_apps", "khome_appstore" }) do package.loaded[m] = nil end
        os.execute("rm -rf '" .. tmp .. "'")
    end)

    describe("apps", function()
        it("reads a manifest and keeps only checked fields", function()
            local dir = tmp .. "/builtin/hello"
            lfs.mkdir(dir)
            write(dir .. "/app.json", MANIFEST)
            write(dir .. "/main.lua", MAIN)
            local m = assert(KApps.readManifest(dir))
            assert.are.same({ "hello", "Hello", "1.2.0", "main.lua" }, { m.id, m.name, m.version, m.main })
            assert.are.equal(dir .. "/icon.svg", m.icon_file)
            assert.is_true(m.devices.pocketbook)
        end)

        it("refuses manifests with bad ids, versions or main files", function()
            local dir = tmp .. "/bad"
            lfs.mkdir(dir)
            for _, json in ipairs({
                '{"id":"../x","name":"X","version":"1"}',
                '{"id":"Caps","name":"X","version":"1"}',
                '{"id":"x","name":"X","version":"one"}',
                '{"id":"x","name":"X","version":"1","main":"../evil.lua"}',
                '{"id":"x","name":"","version":"1"}',
                'not json',
            }) do
                write(dir .. "/app.json", json)
                assert.is_nil(KApps.readManifest(dir), json)
            end
        end)

        it("lists built-in apps, opens them, and leaves out the ones for other devices", function()
            local m = assert(KApps.get("hello"))
            assert.is_true(m.builtin)
            assert.is_true(KApps.open(m))
            assert.are.equal("hello", _G.__hello_opened)
            -- What an app is opened with reaches it as ctx.args.
            assert.is_nil(KApps.context(m).args)
            assert.is_nil(KApps.context(m, nil, "text").args)
            assert.are.equal("https://example.org", KApps.context(m, nil, { url = "https://example.org" }).args.url)
            assert.is_false((KApps.fits({ devices = { pocketbook = true } }, "kindle")))
            assert.is_true((KApps.fits({ devices = { pocketbook = true } }, "pocketbook")))
            assert.is_false((KApps.fits({ min_khome = "9.0" }, "kindle", "v0.2.0")))
            assert.is_true((KApps.fits({ min_khome = "0.1" }, "kindle", "v0.2.0")))
            assert.is_true((KApps.fits({ min_khome = "9.0" }, "kindle", "v0.1.0-dev-g759d9fd")))
        end)

        it("says so when an app won't start, instead of failing", function()
            local dir = tmp .. "/installed/broken"
            lfs.mkdir(dir)
            write(dir .. "/app.json", '{"id":"broken","name":"Broken","version":"1"}')
            write(dir .. "/main.lua", "return 42")
            local ok, why = KApps.open(KApps.get("broken"))
            assert.is_false(ok)
            assert.is_string(why)
            os.execute("rm -rf '" .. dir .. "'")
        end)
    end)

    describe("repositories", function()
        it("understands owner/name and https addresses, and nothing else", function()
            assert.are.equal("me/apps", Store.normalize("  me/apps "))
            assert.are.equal("me/apps", Store.normalize("https://github.com/me/apps.git"))
            assert.are.equal("https://example.org/apps.json", Store.normalize("https://example.org/apps.json"))
            assert.is_nil(Store.normalize("http://example.org/apps.json"))
            assert.is_nil(Store.normalize("../etc/passwd"))
            assert.is_nil(Store.normalize("me apps"))
            assert.are.equal("https://github.com/me/apps/releases/latest/download/apps.json", Store.indexUrl("me/apps"))
        end)

        it("keeps khome's own first and lets others be added once and removed", function()
            assert.is_true(Store.addRepository("friend/apps"))
            assert.is_false(Store.addRepository("friend/apps"))
            assert.is_false(Store.addRepository(Store.OFFICIAL))
            local list = Store.repositories()
            assert.are.same({ Store.OFFICIAL, "friend/apps" }, { list[1].source, list[2].source })
            assert.is_true(list[1].official)
            Store.removeRepository("friend/apps")
            assert.are.equal(1, #Store.repositories())
        end)

        it("keeps only well-formed apps from an index", function()
            local good = { id = "a", name = "A", version = "1.0", url = "https://x/a.zip", sha256 = string.rep("a", 64) }
            local index = Store.parseIndex({ name = "Friend", apps = {
                good,
                { id = "b", name = "B", version = "1", url = "http://x/b.zip", sha256 = string.rep("b", 64) },
                { id = "c", name = "C", version = "1", url = "https://x/c.zip", sha256 = "short" },
                { id = "A!", name = "D", version = "1", url = "https://x/d.zip", sha256 = string.rep("d", 64) },
                good,
            } }, "friend/apps")
            assert.are.equal("Friend", index.name)
            assert.are.equal(1, #index.apps)
            assert.are.equal("friend/apps", index.apps[1].source)
            assert.is_nil(Store.parseIndex({ apps = "nope" }, "x"))
        end)
    end)

    describe("installing", function()
        local zip_path, entry

        -- Serves a local file as the download.
        local function serve(path)
            SelfUpdate.get = function(_url, make_sink)
                local sink = make_sink()
                local f = io.open(path, "rb")
                local data = f:read("*a")
                f:close()
                sink(data)
                sink(nil)
                return 200, {}, _url
            end
        end

        before_each(function()
            zip_path = makeZip(tmp .. "/hello.zip", {
                ["hello/app.json"] = MANIFEST:gsub('"id":"hello"', '"id":"greeter"'),
                ["hello/main.lua"] = MAIN,
                ["hello/icon.svg"] = "<svg/>",
            })
            entry = { id = "greeter", name = "Greeter", version = "1.2.0", url = "https://x/greeter.zip",
                      sha256 = SelfUpdate.sha256File(zip_path), source = "friend/apps" }
            serve(zip_path)
        end)

        it("downloads, checks, unpacks and records where it came from", function()
            assert.are.equal("install", Store.state(entry))
            local result = Store.fetchAndInstall(entry)
            assert.is_true(result.ok, result.why)
            local m = assert(KApps.get("greeter"))
            assert.is_false(m.builtin)
            assert.are.equal("friend/apps", Store.sourceOf("greeter"))
            assert.are.equal("installed", Store.state(entry))
            assert.are.equal("update", Store.state({ id = "greeter", version = "1.3" }))
            assert.is_nil(lfs.attributes(tmp .. "/installed/.work-greeter", "mode"))
            assert.is_true(Store.remove("greeter"))
            assert.is_nil(KApps.get("greeter"))
        end)

        it("refuses a download that doesn't match its checksum or size", function()
            entry.sha256 = string.rep("0", 64)
            assert.are.equal("checksum", Store.fetchAndInstall(entry).why)
            entry.sha256 = SelfUpdate.sha256File(zip_path)
            entry.size = 1
            assert.are.equal("size", Store.fetchAndInstall(entry).why)
            assert.is_nil(KApps.get("greeter"))
        end)

        it("refuses an app whose files don't say what the list says", function()
            entry.version = "2.0"
            assert.are.equal("content", Store.fetchAndInstall(entry).why)
            assert.is_nil(KApps.get("greeter"))
        end)

        it("never unpacks outside the app's folder", function()
            local evil = makeZip(tmp .. "/evil.zip", { ["../../escaped.txt"] = "x", ["app.json"] = "{}" })
            local ok, why = Store.unpack(evil, tmp .. "/evil-out")
            assert.is_false(ok)
            assert.are.equal("path", why)
            assert.is_nil(lfs.attributes(tmp .. "/escaped.txt", "mode"))
        end)

        it("won't remove a built-in app", function()
            local ok, why = Store.remove("hello")
            assert.is_false(ok)
            assert.is_string(why)
        end)
    end)
end)
