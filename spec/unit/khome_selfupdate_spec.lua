describe("khome's own updater (PocketBook)", function()
    local SelfUpdate, Version, lfs
    local tmp, engine
    local real_request, real_current

    local CFG = "# channel\nRELEASE_REPO=someone/khome\nASSET_PREFIX=khome\n"
    local PACKAGE = string.rep("khome package ", 5000)
    local SUM -- sha256 of PACKAGE

    local function write(path, data)
        local f = assert(io.open(path, "wb"))
        f:write(data)
        f:close()
    end
    local function read(path)
        local f = io.open(path, "rb")
        if not f then return nil end
        local data = f:read("*a")
        f:close()
        return data
    end

    -- A fake internet: { [url] = { code, body, headers } }. Every address asked is noted.
    local web, asked
    local function serve(pages)
        web, asked = pages, {}
        SelfUpdate.request = function(url, sink)
            table.insert(asked, url)
            local page = web[url]
            if not page then return nil, nil end
            if page[2] then
                -- In pieces, like a real download.
                for i = 1, #page[2], 4096 do
                    if not sink(page[2]:sub(i, i + 4095)) then return nil, nil end
                end
            end
            sink(nil)
            return page[1], page[3] or {}
        end
    end

    local function release(tag, assets, body)
        local parts = {}
        for _, a in ipairs(assets or {}) do
            table.insert(parts, string.format('{"name":"%s","size":%d%s}', a.name, a.size or 0,
                a.sha and (',"digest":"sha256:' .. a.sha .. '"') or ""))
        end
        return string.format('{"tag_name":"%s","body":"%s","assets":[%s]}', tag, body or "", table.concat(parts, ","))
    end

    local API = "https://api.github.com/repos/someone/khome/releases/latest"
    local LATEST = "https://github.com/someone/khome/releases/latest"
    local DL = "https://github.com/someone/khome/releases/download"

    setup(function()
        require("commonrequire")
        package.path = "plugins/khome.koplugin/?.lua;" .. package.path
        lfs = require("libs/libkoreader-lfs")
        SelfUpdate = require("khome_selfupdate")
        Version = require("khome_version")
        real_request, real_current = SelfUpdate.request, Version.current
        SUM = require("ffi/sha2").sha256(PACKAGE)
        SelfUpdate.flavor = function() return "pocketbook" end
    end)

    teardown(function()
        SelfUpdate.request, Version.current = real_request, real_current
    end)

    before_each(function()
        tmp = os.tmpname()
        os.remove(tmp)
        lfs.mkdir(tmp)
        engine = tmp .. "/koreader"
        os.execute("mkdir -p '" .. engine .. "/khome'")
        write(engine .. "/khome/release.cfg", CFG)
        SelfUpdate.engine_dir = engine
        Version.current = function() return "v0.2.0" end
    end)

    after_each(function()
        os.execute("rm -rf '" .. tmp .. "'")
    end)

    describe("the release channel", function()
        it("comes from the file the build wrote", function()
            assert.are.same({ repo = "someone/khome", prefix = "khome" }, SelfUpdate.channel())
            assert.is_true(SelfUpdate.supported())
        end)

        it("is nothing in a build that was never given one", function()
            assert.is_nil(SelfUpdate.channel("RELEASE_REPO=OWNER/khome\nASSET_PREFIX=khome\n"))
            assert.is_nil(SelfUpdate.channel(""))
        end)

        it("refuses names that could reach somewhere else", function()
            assert.is_nil(SelfUpdate.channel("RELEASE_REPO=a/b/../../c\n"))
            assert.is_nil(SelfUpdate.channel("RELEASE_REPO=a/b?x=1\n"))
            assert.is_nil(SelfUpdate.channel("RELEASE_REPO=a/b\nASSET_PREFIX=kh ome\n"))
        end)

        it("names the package for this device and release", function()
            assert.are.equal("khome-pocketbook-v0.3.0.zip",
                SelfUpdate.assetName({ repo = "a/b", prefix = "khome" }, "pocketbook", "v0.3.0"))
        end)
    end)

    describe("reading what the channel says", function()
        it("finds the tag, the notes and this package's checksum", function()
            local info = SelfUpdate.parseRelease(release("v0.3.0", {
                { name = "khome-kindlehf-v0.3.0.zip", size = 5, sha = string.rep("a", 64) },
                { name = "khome-pocketbook-v0.3.0.zip", size = 7, sha = string.rep("b", 64) },
            }, "Better covers."), "khome-pocketbook-v0.3.0.zip")
            assert.are.equal("v0.3.0", info.tag)
            assert.are.equal("Better covers.", info.notes)
            assert.are.equal(string.rep("b", 64), info.sha256)
            assert.are.equal(7, info.size)
        end)

        it("has no checksum for a package the release doesn't have", function()
            local info = SelfUpdate.parseRelease(release("v0.3.0", {
                { name = "khome-kindlehf-v0.3.0.zip", sha = string.rep("a", 64) },
            }), "khome-pocketbook-v0.3.0.zip")
            assert.is_nil(info.sha256)
        end)

        it("ignores a digest that isn't a sha256", function()
            local text = '{"tag_name":"v0.3.0","assets":[{"name":"x.zip","digest":"md5:abcd"},{"name":"y.zip","digest":"sha256:abc"}]}'
            assert.is_nil(SelfUpdate.parseRelease(text, "x.zip").sha256)
            assert.is_nil(SelfUpdate.parseRelease(text, "y.zip").sha256)
        end)

        it("makes nothing of an answer that isn't a release", function()
            assert.is_nil(SelfUpdate.parseRelease("<html>rate limit</html>", "x.zip"))
            assert.is_nil(SelfUpdate.parseRelease('{"message":"Not Found"}', "x.zip"))
        end)

        it("reads a checksum list", function()
            local sums = string.rep("a", 64) .. "  khome-kindle-v0.3.0.zip\n" .. string.rep("B", 64) .. " *khome-pocketbook-v0.3.0.zip\n"
            assert.are.equal(string.rep("b", 64), SelfUpdate.parseSums(sums, "khome-pocketbook-v0.3.0.zip"))
            assert.is_nil(SelfUpdate.parseSums(sums, "khome-pocketbookhf-v0.3.0.zip"))
            assert.is_nil(SelfUpdate.parseSums("abc  khome-pocketbook-v0.3.0.zip\n", "khome-pocketbook-v0.3.0.zip"))
        end)

        it("only follows a redirect to an https address", function()
            assert.are.equal("https://objects.example/x.zip",
                SelfUpdate.redirectTarget("https://github.com/a/b", "https://objects.example/x.zip"))
            assert.are.equal("https://github.com/a/c", SelfUpdate.redirectTarget("https://github.com/a/b", "/a/c"))
            assert.is_nil(SelfUpdate.redirectTarget("https://github.com/a/b", "http://objects.example/x.zip"))
            assert.is_nil(SelfUpdate.redirectTarget("https://github.com/a/b", "file:///etc/passwd"))
            assert.is_nil(SelfUpdate.redirectTarget("https://github.com/a/b", nil))
        end)

        it("reads the tag out of the release page's redirect", function()
            assert.are.equal("v0.3.0", SelfUpdate.tagFromLocation("https://github.com/a/b/releases/tag/v0.3.0"))
            assert.is_nil(SelfUpdate.tagFromLocation("https://github.com/a/b/releases"))
        end)
    end)

    describe("where things stand", function()
        local asset = "khome-pocketbook-v0.3.0.zip"

        it("offers a newer release that has a checksum for this device", function()
            serve({ [API] = { 200, release("v0.3.0", { { name = asset, size = #PACKAGE, sha = SUM } }, "New things.") } })
            local info = SelfUpdate.survey()
            assert.are.equal("update", info.state)
            assert.are.equal("v0.3.0", info.latest)
            assert.are.equal("v0.2.0", info.installed)
            assert.are.equal(SUM, info.sha256)
            assert.are.equal(DL .. "/v0.3.0/" .. asset, info.url)
            assert.are.equal("New things.", info.notes)
        end)

        it("is up to date when the release is not newer", function()
            serve({ [API] = { 200, release("v0.2.0", { { name = "khome-pocketbook-v0.2.0.zip", sha = SUM } }) } })
            assert.are.equal("uptodate", SelfUpdate.survey().state)
        end)

        it("is offline when nothing answers", function()
            serve({})
            assert.are.equal("offline", SelfUpdate.survey().state)
        end)

        it("falls back to the release page and the checksum list when the API won't answer", function()
            serve({
                [API] = { 403, '{"message":"API rate limit exceeded"}' },
                [LATEST] = { 302, "", { location = "https://github.com/someone/khome/releases/tag/v0.3.0" } },
                [DL .. "/v0.3.0/sha256sums.txt"] = { 200, SUM .. "  " .. asset .. "\n" },
            })
            local info = SelfUpdate.survey()
            assert.are.equal("update", info.state)
            assert.are.equal(SUM, info.sha256)
        end)

        it("never offers a release that isn't khome's", function()
            serve({ [API] = { 200, release("v2026.07", { { name = "koreader-pocketbook-v2026.07.zip", sha = SUM } }) } })
            local info = SelfUpdate.survey()
            assert.are.equal("foreign", info.state)
            assert.is_nil(info.url)
        end)

        it("doesn't offer a release that has no package for this device", function()
            serve({
                [API] = { 200, release("v0.3.0", { { name = "khome-kindlehf-v0.3.0.zip", sha = SUM } }) },
                [DL .. "/v0.3.0/sha256sums.txt"] = { 200, SUM .. "  khome-kindlehf-v0.3.0.zip\n" },
            })
            local info = SelfUpdate.survey()
            assert.are.equal("nobuild", info.state)
            assert.is_nil(info.url)
        end)

        it("doesn't offer a package nobody published a checksum for", function()
            serve({ [API] = { 200, release("v0.3.0", { { name = asset, size = 10 } }) } })
            assert.are.equal("nobuild", SelfUpdate.survey().state)
        end)

        it("has nothing to ask without a channel", function()
            write(engine .. "/khome/release.cfg", "RELEASE_REPO=OWNER/khome\n")
            serve({})
            assert.are.equal("unavailable", SelfUpdate.survey().state)
            assert.are.equal(0, #asked)
        end)
    end)

    describe("downloading", function()
        local asset = "khome-pocketbook-v0.3.0.zip"
        local function info(overrides)
            local i = { state = "update", latest = "v0.3.0", sha256 = SUM, size = #PACKAGE, url = DL .. "/v0.3.0/" .. asset }
            for k, v in pairs(overrides or {}) do i[k] = v end
            return i
        end
        local function zip() return SelfUpdate.stagedPath() end

        it("puts a package that matches its checksum where the launcher looks", function()
            serve({
                [DL .. "/v0.3.0/" .. asset] = { 302, "moved", { location = "https://objects.example/abc" } },
                ["https://objects.example/abc"] = { 200, PACKAGE },
            })
            assert.are.same({ ok = true }, SelfUpdate.fetchPackage(info()))
            assert.are.equal(PACKAGE, read(zip()))
            assert.are.equal(SUM .. "\n", read(zip() .. ".sha256"))
            assert.is_nil(lfs.attributes(zip() .. ".part"))
            assert.are.equal("v0.3.0", SelfUpdate.staged())
        end)

        it("computes the same sha256 as everyone else", function()
            write(tmp .. "/abc", "abc")
            assert.are.equal("ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad",
                SelfUpdate.sha256File(tmp .. "/abc"))
            assert.is_nil(SelfUpdate.sha256File(tmp .. "/missing"))
        end)

        it("stages nothing when the checksum doesn't match", function()
            serve({ [DL .. "/v0.3.0/" .. asset] = { 200, PACKAGE:sub(1, -2) .. "X" } })
            assert.are.same({ ok = false, why = "checksum" }, SelfUpdate.fetchPackage(info()))
            assert.is_nil(lfs.attributes(zip()))
            assert.is_nil(lfs.attributes(zip() .. ".part"))
            assert.is_nil(SelfUpdate.staged())
        end)

        it("stages nothing when the download is cut short", function()
            serve({ [DL .. "/v0.3.0/" .. asset] = { 200, PACKAGE:sub(1, 1000) } })
            assert.are.equal("size", SelfUpdate.fetchPackage(info()).why)
            assert.is_nil(lfs.attributes(zip()))
        end)

        it("stages nothing when the server can't be reached", function()
            serve({})
            assert.are.equal("network", SelfUpdate.fetchPackage(info()).why)
            assert.is_nil(lfs.attributes(zip()))
        end)

        it("won't follow the download to a plain http address", function()
            serve({
                [DL .. "/v0.3.0/" .. asset] = { 302, "", { location = "http://objects.example/abc" } },
                ["http://objects.example/abc"] = { 200, PACKAGE },
            })
            assert.is_false(SelfUpdate.fetchPackage(info()).ok)
            assert.are.equal(1, #asked)
            assert.is_nil(lfs.attributes(zip()))
        end)

        it("gives up on a server that redirects for ever", function()
            serve({ [DL .. "/v0.3.0/" .. asset] = { 302, "", { location = DL .. "/v0.3.0/" .. asset } } })
            assert.is_false(SelfUpdate.fetchPackage(info()).ok)
            assert.is_true(#asked <= SelfUpdate.MAX_REDIRECTS + 1)
        end)

        it("won't download without a checksum to hold it to", function()
            serve({ [DL .. "/v0.3.0/" .. asset] = { 200, PACKAGE } })
            assert.is_false(SelfUpdate.fetchPackage(info({ sha256 = false })).ok)
            assert.is_false(SelfUpdate.fetchPackage(info({ sha256 = "abc" })).ok)
            assert.are.equal(0, #asked)
        end)

        it("won't download something that isn't a khome release", function()
            serve({ [DL .. "/v0.3.0/" .. asset] = { 200, PACKAGE } })
            assert.is_false(SelfUpdate.fetchPackage(info({ latest = "v2026.07" })).ok)
            assert.are.equal(0, #asked)
        end)

        it("replaces a package left from an earlier try", function()
            os.execute("mkdir -p '" .. engine .. "/ota'")
            write(zip(), "old")
            write(zip() .. ".sha256", "old\n")
            serve({})
            SelfUpdate.fetchPackage(info())
            assert.is_nil(lfs.attributes(zip()))
            assert.is_nil(lfs.attributes(zip() .. ".sha256"))
        end)

        it("explains a failure in one sentence", function()
            for _, why in ipairs({ "space", "checksum", "size", "write", "network", "anything" }) do
                local sentence = SelfUpdate.problem(why)
                assert.is_string(sentence)
                assert.is_nil(sentence:find("sha256", 1, true))
            end
        end)
    end)
end)
