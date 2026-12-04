describe("khome screen in a browser", function()
    local View, socket

    setup(function()
        require("commonrequire")
        package.path = "plugins/khome.koplugin/?.lua;" .. package.path
        package.loaded["khome_view"] = nil
        View = require("khome_view")
        socket = require("socket")
    end)

    teardown(function()
        View.stop()
        G_reader_settings:delSetting("khome_debug_view")
        package.loaded["khome_view"] = nil
    end)

    describe("actions", function()
        it("reads a tap, a hold, a swipe and Home", function()
            assert.same({ kind = "tap", x = 0.25, y = 0.5 }, View.action({ kind = "tap", x = "0.25", y = ".5" }))
            assert.same({ kind = "hold", x = 0.001, y = 1 }, View.action({ kind = "hold", x = "0.001", y = "1" }))
            assert.same({ kind = "swipe", x = 0.5, y = 0.5, direction = "west" },
                View.action({ kind = "swipe", direction = "west", x = "0.5", y = "0.5" }))
            assert.same({ kind = "home" }, View.action({ kind = "home" }))
        end)

        it("lets nothing through but places on the screen and known words", function()
            assert.is_nil(View.action({ kind = "tap", x = "0.5) os.execute('reboot') --", y = "0.5" }))
            assert.is_nil(View.action({ kind = "tap", x = "1e0", y = "0.5" }))
            assert.is_nil(View.action({ kind = "tap", x = "2", y = "0.5" }))
            assert.is_nil(View.action({ kind = "tap", x = "-0.1", y = "0.5" }))
            assert.is_nil(View.action({ kind = "tap", x = "0.5" }))
            assert.is_nil(View.action({ kind = "swipe", direction = "up", x = "0.5", y = "0.5" }))
            assert.is_nil(View.action({ kind = "sh", x = "0.5", y = "0.5" }))
            assert.is_nil(View.action({}))
        end)
    end)

    describe("requests", function()
        local did
        local function act(action) did = action end
        local function shot() return "PNG" end
        before_each(function() did = nil end)

        it("reads a path and its query", function()
            local path, query = View.parseTarget("/act?k=abc&kind=swipe&direction=east&x=0.5&note=a%20b+c")
            assert.equals("/act", path)
            assert.same({ k = "abc", kind = "swipe", direction = "east", x = "0.5", note = "a b c" }, query)
            assert.equals("/", (View.parseTarget("/")))
        end)

        it("refuses everything without the key", function()
            for _, target in ipairs({ "/", "/?k=", "/?k=wrong", "/shot", "/shot?k=secre", "/act?kind=home", "/?k=secrett" }) do
                assert.equals(403, (View.handle("GET", target, "secret", act, shot)))
                assert.equals(403, (View.handle("POST", target, "secret", act, shot)))
            end
            assert.is_nil(did)
            assert.equals(403, (View.handle("GET", "/", "", act, shot)))
            assert.equals(403, (View.handle("GET", "/?k=", "", act, shot)))
        end)

        it("serves the page and the picture with the key", function()
            local code, kind, body = View.handle("GET", "/?k=secret", "secret", act, shot)
            assert.equals(200, code)
            assert.truthy(kind:find("text/html", 1, true))
            assert.equals(View.PAGE, body)
            code, kind, body = View.handle("GET", "/shot?k=secret&t=1", "secret", act, shot)
            assert.same({ 200, "image/png", "PNG" }, { code, kind, body })
        end)

        it("acts only on a POST", function()
            assert.equals(200, (View.handle("POST", "/act?k=secret&kind=tap&x=0.5&y=0.25", "secret", act, shot)))
            assert.same({ kind = "tap", x = 0.5, y = 0.25 }, did)
            did = nil
            assert.equals(404, (View.handle("GET", "/act?k=secret&kind=tap&x=0.5&y=0.25", "secret", act, shot)))
            assert.equals(400, (View.handle("POST", "/act?k=secret&kind=nonsense", "secret", act, shot)))
            assert.equals(404, (View.handle("GET", "/etc/passwd?k=secret", "secret", act, shot)))
            assert.is_nil(did)
        end)

        it("says why when there is no picture", function()
            local code, _, body = View.handle("GET", "/shot?k=secret", "secret", act, function() return nil, "no picture today" end)
            assert.same({ 502, "no picture today" }, { code, body })
        end)
    end)

    describe("key", function()
        it("is new each time, short enough to type, and only of letters that can't be confused", function()
            local a, b = View.newKey(), View.newKey()
            assert.equals(View.KEY_LENGTH, #a)
            assert.are_not.equal(a, b)
            assert.truthy(a:match("^[abcdefghjkmnpqrstuvwxyz23456789]+$"))
        end)
    end)

    describe("server", function()
        local did
        -- One request over loopback; the server is given turns until it has answered.
        local function request(text)
            local client = assert(socket.connect("127.0.0.1", View.port()))
            client:settimeout(0)
            client:send(text)
            local answer = ""
            for _ = 1, 200 do
                View.poll()
                local data, err, partial = client:receive(65536)
                answer = answer .. (data or partial or "")
                if err == "closed" then break end
                socket.sleep(0.005)
            end
            client:close()
            return tonumber(answer:match("^HTTP/1%.1 (%d+)")), answer:match("\r\n\r\n(.*)$"), answer
        end

        before_each(function()
            did = nil
            View.stop()
            assert.is_true(View.start{
                host = "127.0.0.1", port = 0, manual = true,
                act = function(action) did = action end,
                shot = function() return "\137PNG" .. string.rep("x", 200000) end,
            })
        end)

        it("is off until started, and off again when stopped", function()
            assert.is_true(View.isRunning())
            local port = View.port()
            assert.equals("http://127.0.0.1:" .. port .. "/?k=" .. View.key(), View.address())
            View.stop()
            assert.is_false(View.isRunning())
            assert.is_nil(View.address())
            assert.is_nil(socket.connect("127.0.0.1", port))
        end)

        it("makes a new key each time it is turned on", function()
            local first = View.key()
            View.stop()
            assert.is_true(View.start{ host = "127.0.0.1", port = 0, manual = true })
            assert.are_not.equal(first, View.key())
        end)

        it("serves the page, a whole picture, and passes on a tap", function()
            local key = View.key()
            local code, body, all = request("GET /?k=" .. key .. " HTTP/1.1\r\nHost: x\r\n\r\n")
            assert.equals(200, code)
            assert.equals(View.PAGE, body)
            assert.truthy(all:find("Cache-Control: no-store", 1, true))
            assert.truthy(all:find("X-Content-Type-Options: nosniff", 1, true))
            code, body = request("GET /shot?k=" .. key .. "&t=5 HTTP/1.1\r\nHost: x\r\n\r\n")
            assert.equals(200, code)
            assert.equals(200004, #body)
            code = request("POST /act?k=" .. key .. "&kind=tap&x=0.25&y=0.75 HTTP/1.1\r\nHost: x\r\nContent-Length: 0\r\n\r\n")
            assert.equals(200, code)
            assert.same({ kind = "tap", x = 0.25, y = 0.75 }, did)
        end)

        it("refuses a request without the key, and one that isn't HTTP", function()
            assert.equals(403, (request("POST /act?kind=tap&x=0.25&y=0.75 HTTP/1.1\r\nHost: x\r\n\r\n")))
            assert.equals(403, (request("GET /shot?k=aaaaaaaa HTTP/1.1\r\n\r\n")))
            assert.is_nil(did)
            assert.equals(400, (request("hello there\r\n\r\n")))
        end)

        it("drops a browser that sends too much or never finishes", function()
            local code = request("GET /" .. string.rep("a", View.MAX_REQUEST + 100))
            assert.is_nil(code)
            local old = View.CLIENT_S
            View.CLIENT_S = 0.05
            local client = assert(socket.connect("127.0.0.1", View.port()))
            client:send("GET /?k=")
            View.poll()
            socket.sleep(0.1)
            View.poll()
            client:settimeout(1)
            local _, err = client:receive(1)
            assert.equals("closed", err)
            client:close()
            View.CLIENT_S = old
        end)

        -- A tap from the browser on the page's own switch crashed khome.
        it("answers the action that turns the page off", function()
            View.stop()
            assert.is_true(View.start{ host = "127.0.0.1", port = 0, manual = true, act = function() View.stop() end })
            local port = View.port()
            local client = assert(socket.connect("127.0.0.1", port))
            client:send("POST /act?k=" .. View.key() .. "&kind=home HTTP/1.1\r\n\r\n")
            socket.sleep(0.02)
            View.poll()
            client:settimeout(1)
            assert.equals("HTTP/1.1 200 OK", (client:receive("*l")))
            client:close()
            assert.is_false(View.isRunning())
            assert.is_false(View.poll())
        end)

        it("survives an action that fails", function()
            View.stop()
            assert.is_true(View.start{ host = "127.0.0.1", port = 0, manual = true, act = function() error("boom") end })
            assert.equals(502, (request("POST /act?k=" .. View.key() .. "&kind=home HTTP/1.1\r\n\r\n")))
            assert.is_true(View.isRunning())
        end)
    end)

    describe("switch", function()
        it("is off unless turned on, and Debug mode going off stops the page", function()
            assert.is_false(View.wanted())
            View.stop()
            View.startIfWanted()
            assert.is_false(View.isRunning())
        end)
    end)
end)
