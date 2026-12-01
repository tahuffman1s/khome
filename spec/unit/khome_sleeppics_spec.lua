describe("khome sleep-screen pictures", function()
    local Pics, RB, Transfer, lfs, ffi
    local tmp, pics_dir, cache_dir, key_file

    local PNG = "\137PNG\r\n\26\n" .. string.rep("x", 64)
    local JPG = "\255\216\255\224" .. string.rep("y", 64)

    local function write(path, data)
        local f = assert(io.open(path, "wb"))
        f:write(data)
        f:close()
    end

    setup(function()
        require("commonrequire")
        package.path = "plugins/khome.koplugin/?.lua;" .. package.path
        lfs = require("libs/libkoreader-lfs")
        ffi = require("ffi")
        pcall(ffi.cdef, "int setenv(const char *name, const char *value, int overwrite); int unsetenv(const char *name);")
        tmp = os.tmpname()
        os.remove(tmp)
        lfs.mkdir(tmp)
        pics_dir, cache_dir, key_file = tmp .. "/screensavers", tmp .. "/cache", tmp .. "/private/rb.key"
        lfs.mkdir(pics_dir)
        ffi.C.setenv("KHOME_SLEEP_DIR", pics_dir, 1)
        ffi.C.setenv("KHOME_SLEEP_CACHE", cache_dir, 1)
        ffi.C.setenv("KHOME_RB_KEY_FILE", key_file, 1)
        Pics = require("khome_sleeppics")
        RB = require("khome_readerbackdrop")
        Transfer = require("khome_transfer")
        RB.MIN_GAP = 0
    end)

    teardown(function()
        for _, name in ipairs({ "KHOME_SLEEP_DIR", "KHOME_SLEEP_CACHE", "KHOME_RB_KEY_FILE" }) do ffi.C.unsetenv(name) end
        os.execute("rm -rf '" .. tmp .. "'")
    end)

    describe("the folder", function()
        it("lists pictures, newest first, and nothing else", function()
            write(pics_dir .. "/Moon.png", PNG)
            write(pics_dir .. "/Cat.JPG", JPG)
            write(pics_dir .. "/notes.txt", "hello")
            write(pics_dir .. "/.hidden.png", PNG)
            local names = {}
            for _, item in ipairs(Pics.list()) do names[item.name] = true end
            assert.are.same({ ["Moon.png"] = true, ["Cat.JPG"] = true }, names)
            assert.are.equal("2 pictures", Pics.countText(2))
            assert.are.equal("1 picture", Pics.countText(1))
        end)

        it("judges a picture by what is in it, not by its name", function()
            write(tmp .. "/fake.png", "#!/bin/sh\necho no\n")
            assert.is_nil(Pics.kindOf(tmp .. "/fake.png"))
            assert.are.equal("png", Pics.kindOf(pics_dir .. "/Moon.png"))
            assert.are.equal("jpg", Pics.kindOf(pics_dir .. "/Cat.JPG"))
            assert.is_nil(Pics.kindOf(tmp .. "/missing"))
        end)

        it("only ever removes a picture that is directly in the folder", function()
            write(tmp .. "/outside.png", PNG)
            assert.is_false(Pics.remove(tmp .. "/outside.png"))
            assert.is_false(Pics.remove(pics_dir .. "/../outside.png"))
            assert.is_false(Pics.remove(pics_dir .. "/notes.txt"))
            assert.is_false(Pics.remove(pics_dir))
            assert.is_false(Pics.remove(nil))
            assert.is_not_nil(lfs.attributes(tmp .. "/outside.png"))
            assert.is_true(Pics.remove(pics_dir .. "/Cat.JPG"))
            assert.is_nil(lfs.attributes(pics_dir .. "/Cat.JPG"))
        end)

        it("points the sleep screen at the folder", function()
            G_reader_settings:saveSetting("screensaver_type", "cover")
            assert.is_false(Pics.inUse())
            Pics.use()
            assert.is_true(Pics.inUse())
            assert.are.equal("random_image", G_reader_settings:readSetting("screensaver_type"))
            assert.are.equal(pics_dir, G_reader_settings:readSetting("screensaver_dir"))
        end)
    end)

    describe("downloads", function()
        it("only come from the picture hosts, over https", function()
            assert.is_true(Pics.allowedUrl("https://utfs.io/f/4SyQ4sWOHONJJQ52rLjgzcWq4HFIL3D8A5hw2b69gtOlvEjU"))
            assert.is_true(Pics.allowedUrl("https://abc123.ufs.sh/f/xyz"))
            assert.is_true(Pics.allowedUrl("https://www.readerbackdrop.com/x.png"))
            for _, bad in ipairs({
                "http://utfs.io/f/x", "https://evil.example/f/x", "https://utfs.io.evil.example/f/x",
                "https://evilutfs.io/f/x", "https://user@utfs.io/f/x", "https://utfs.io/f/x y",
                "https://utfs.io/f/x'; reboot", "file:///etc/passwd", "utfs.io/f/x", "",
            }) do
                assert.is_false(Pics.allowedUrl(bad), bad)
            end
            assert.is_false(Pics.allowedUrl(nil))
        end)

        it("quote everything in the command, and refuse plain http", function()
            local cmd = Pics.fetchCommand("https://utfs.io/f/abc", "/tmp/out file")
            assert.truthy(cmd:find("--proto '=https'", 1, true))
            assert.truthy(cmd:find("--proto-redir '=https'", 1, true))
            assert.truthy(cmd:find("--max-filesize " .. Pics.MAX_BYTES, 1, true))
            assert.truthy(cmd:find("-o '/tmp/out file' 'https://utfs.io/f/abc'", 1, true))
        end)

        it("checks certificates with the system's authorities when curl can't load a bundle (NSS)", function()
            local orig = Pics.curlUsesNss
            Pics.curlUsesNss = function() return true end
            local cmd = Pics.fetchCommand("https://utfs.io/f/abc", "/tmp/out")
            Pics.curlUsesNss = orig
            assert.falsy(cmd:find("--cacert", 1, true))
            assert.falsy(cmd:find("-k ", 1, true))
            assert.falsy(cmd:find("--insecure", 1, true))
            assert.truthy(cmd:find("--proto '=https'", 1, true))
        end)

        it("turn a title into a safe file name", function()
            assert.are.equal("Black cat with Sorry I'm Booked text", Pics.safeStem('Black cat with "Sorry I\'m Booked" text'))
            assert.are.equal("etc passwd", Pics.safeStem("../../etc/passwd"))
            assert.are.equal("picture", Pics.safeStem("///"))
            assert.are.equal("picture", Pics.safeStem(nil))
            assert.is_true(#Pics.safeStem(string.rep("é", 100)) <= 60)
            assert.are.equal("Moon (2).png", Pics.freeName(pics_dir, "Moon", "png"))
            assert.are.equal("New.png", Pics.freeName(pics_dir, "New", "png"))
        end)

        it("refuse an address that isn't allowed without running anything", function()
            local path, why
            Pics.install("https://evil.example/x.png", "x", function(p, e) path, why = p, e end)
            assert.is_nil(path)
            assert.is_string(why)
            local got = "unset"
            Pics.fetch("http://utfs.io/f/x", function(p) got = p end)
            assert.is_nil(got)
        end)

        it("use a picture already looked at instead of downloading it again", function()
            local url = "https://utfs.io/f/already-seen"
            lfs.mkdir(cache_dir)
            write(Pics.cachePath(url), PNG)
            local path
            Pics.install(url, "Seen: before", function(p) path = p end)
            assert.are.equal(pics_dir .. "/Seen before.png", path)
            assert.are.equal("png", Pics.kindOf(path))
        end)

        it("keep only the newest looked-at pictures", function()
            for i = 1, 5 do write(cache_dir .. "/old" .. i, PNG) end
            Pics.trimCache(2)
            local n = 0
            for name in lfs.dir(cache_dir) do if name:sub(1, 1) ~= "." then n = n + 1 end end
            assert.are.equal(2, n)
        end)
    end)

    describe("Reader Backdrop", function()
        local real_request
        setup(function() real_request = RB.request end)
        teardown(function() RB.request = real_request end)
        before_each(function()
            RB.clearKey()
            RB.refresh()
        end)

        it("accepts a key and nothing that could break out of a header", function()
            assert.are.equal("rb_AbC-123.x_y", RB.cleanKey("  rb_AbC-123.x_y \n"))
            assert.are.equal("rb_AbC-123.x_y", RB.cleanKey("Bearer rb_AbC-123.x_y"))
            for _, bad in ipairs({ "", "short", "has space inside", 'quote"inside', "new\nline", "semi;colon", string.rep("a", 300) }) do
                assert.is_nil(RB.cleanKey(bad), bad)
            end
            assert.is_nil(RB.cleanKey(nil))
        end)

        it("keeps the key in a file only its owner can read", function()
            assert.is_false(RB.hasKey())
            assert.is_true(RB.setKey("rb_test_key_12345"))
            assert.is_true(RB.hasKey())
            assert.are.equal("rb_test_key_12345", RB.getKey())
            assert.are.equal("rw-------", lfs.attributes(key_file, "permissions"))
            assert.is_false(RB.setKey("not a key"))
            assert.are.equal("rb_test_key_12345", RB.getKey())
            RB.clearKey()
            assert.is_false(RB.hasKey())
        end)

        it("takes the key from a file copied over USB, then deletes that file", function()
            local drop = tmp .. "/usb"
            lfs.mkdir(drop)
            assert.is_false(RB.importKeyFile({ drop }))
            write(drop .. "/readerbackdrop.key", "this is not a key\n")
            assert.is_false(RB.importKeyFile({ drop }))
            write(drop .. "/readerbackdrop.key", "rb_from_usb_98765\n")
            assert.is_true(RB.importKeyFile({ drop }))
            assert.are.equal("rb_from_usb_98765", RB.getKey())
            assert.is_nil(lfs.attributes(drop .. "/readerbackdrop.key"))
        end)

        it("reads the feed's answer", function()
            local result = RB.parse({
                images = {
                    { title = "Moon", url = "https://utfs.io/f/aaa" },
                    { title = "  ", url = "https://utfs.io/f/bbb" },
                    { title = "No address" },
                    { title = "Not secure", url = "http://utfs.io/f/ccc" },
                    "nonsense",
                },
                has_next = true, next_page = 2,
            }, 1)
            assert.are.same({ { title = "Moon", url = "https://utfs.io/f/aaa" }, { title = "Untitled", url = "https://utfs.io/f/bbb" } }, result.items)
            assert.are.equal(2, result.next)
            assert.is_nil(RB.parse({ images = {}, has_next = false }, 3).next)
            assert.is_nil(RB.parse({ error = "Client not allowed" }, 1))
            assert.is_nil(RB.parse("text", 1))
        end)

        it("asks for the right page", function()
            assert.are.equal("https://www.readerbackdrop.com/api/koreader/images?page=1", RB.feedUrl(nil))
            assert.are.equal("https://www.readerbackdrop.com/api/koreader/images?page=3", RB.feedUrl(3))
            assert.are.equal("https://www.readerbackdrop.com/api/koreader/images?page=1", RB.feedUrl("x; rm"))
        end)

        it("fetches a page once and remembers it, sending the key only in the request", function()
            RB.setKey("rb_test_key_12345")
            local calls = {}
            RB.request = function(url, key)
                table.insert(calls, { url = url, key = key })
                return 200, '{"images":[{"title":"Moon","url":"https://utfs.io/f/aaa"}],"has_next":true,"next_page":2}'
            end
            local first, second
            RB.fetch(1, function(r) first = r end)
            RB.fetch(1, function(r) second = r end)
            assert.are.equal(1, #calls)
            assert.are.equal("rb_test_key_12345", calls[1].key)
            assert.is_nil(calls[1].url:find("rb_test", 1, true))
            assert.are.equal("Moon", first.items[1].title)
            assert.are.equal(first, second)
        end)

        it("explains each kind of refusal in one plain sentence", function()
            RB.setKey("rb_test_key_12345")
            local function answer(code, body)
                RB.refresh()
                RB.request = function() return code, body end
                local result, why
                RB.fetch(1, function(r, e) result, why = r, e end)
                assert.is_nil(result)
                return why
            end
            assert.truthy(answer(403, '{"error":"Client not allowed","detail":"Unrecognised KOReader client string"}'):find("didn't recognise khome", 1, true))
            assert.truthy(answer(401, '{"error":"Invalid API key"}'):find("didn't accept the key", 1, true))
            assert.truthy(answer(429, "{}"):find("slow down", 1, true))
            assert.truthy(answer(503, "oops"):find("having trouble", 1, true))
            assert.truthy(answer(nil, nil):find("couldn't be reached", 1, true))
            assert.truthy(answer(200, "<html>not json</html>"):find("doesn't understand", 1, true))
            RB.request = function() error("network exploded") end
            RB.refresh()
            local why
            RB.fetch(1, function(_, e) why = e end)
            assert.truthy(why:find("couldn't be reached", 1, true))
        end)

        it("asks for a key before anything else", function()
            local called = false
            RB.request = function() called = true end
            local why
            RB.fetch(1, function(_, e) why = e end)
            assert.is_false(called)
            assert.truthy(why:find("key", 1, true))
        end)
    end)

    describe("pictures sent over Wi-Fi", function()
        local TOKEN = "ABCDEFGHJKMNPQRS"
        local books_dir

        local function upload(session, name, body)
            local conn = session:newConnection()
            conn:feed(string.format("PUT /upload?name=%s HTTP/1.1\r\nHost: 192.168.1.23:8080\r\nX-Khome-Token: %s\r\nContent-Length: %d\r\n\r\n%s",
                name, TOKEN, #body, body))
            return conn:takeOutput():match("^HTTP/1.1 (%d+)")
        end

        before_each(function()
            books_dir = tmp .. "/books" .. tostring(os.clock()):gsub("%p", "")
            lfs.mkdir(books_dir)
        end)

        it("land in the sleep-screen folder, not among the books", function()
            local events = {}
            local session = Transfer.Session:new{ dir = books_dir, pictures_dir = pics_dir, token = TOKEN,
                on_event = function(kind, info) events[#events + 1] = { kind = kind, info = info } end }
            assert.are.equal("201", upload(session, "Sent.png", PNG))
            assert.are.equal("png", Pics.kindOf(pics_dir .. "/Sent.png"))
            assert.is_nil(lfs.attributes(books_dir .. "/Sent.png"))
            local done = events[#events]
            assert.are.equal("done", done.kind)
            assert.are.equal("picture", done.info.kind)
            -- never overwrite
            assert.are.equal("201", upload(session, "Sent.png", PNG))
            assert.is_not_nil(lfs.attributes(pics_dir .. "/Sent (2).png"))
        end)

        it("are refused when they aren't really pictures", function()
            local session = Transfer.Session:new{ dir = books_dir, pictures_dir = pics_dir, token = TOKEN }
            assert.are.equal("400", upload(session, "Script.png", "#!/bin/sh\necho gotcha\n"))
            assert.is_nil(lfs.attributes(pics_dir .. "/Script.png"))
            local leftovers = 0
            for name in lfs.dir(books_dir) do if name:sub(1, 1) ~= "." or #name > 2 then leftovers = leftovers + (name:match("^%.+$") and 0 or 1) end end
            assert.are.equal(0, leftovers)
        end)

        it("are refused altogether when there is no folder for them", function()
            local session = Transfer.Session:new{ dir = books_dir, token = TOKEN }
            assert.are.equal("400", upload(session, "Sent.png", PNG))
            assert.is_false(Transfer.sanitizeFilename("x.png") ~= nil)
            assert.are.equal("x.png", Transfer.sanitizeFilename("x.png", true))
            local list = table.concat(Transfer.acceptedExtensions(true), " ")
            assert.truthy(list:find("png", 1, true))
            assert.is_nil(table.concat(Transfer.acceptedExtensions(), " "):find("png", 1, true))
        end)
    end)
end)
