describe("khome interface logic", function()
    local Kit, FirstRun, Settings, Apps, Store

    setup(function()
        require("commonrequire")
        package.path = "plugins/khomeui.koplugin/?.lua;plugins/khome.koplugin/?.lua;" .. package.path
        Kit = require("khomekit")
        FirstRun = require("khomeui_firstrun")
        Settings = require("khomeui_settings")
        Apps = require("khomeui_apps")
        Store = require("khomeui_store")
    end)

    describe("sizes", function()
        it("never makes a touch target smaller than 9 mm, on any screen", function()
            for _, dpi in ipairs({ 167, 212, 265, 300 }) do
                local nine_mm = 9 / 25.4 * dpi
                assert.is_true(Kit.touch_size(dpi) >= math.floor(nine_mm), "at " .. dpi .. " dpi")
            end
        end)

        it("keeps the size of menus within its limits", function()
            assert.are.equal(0.85, Kit.clampScale(0.1))
            assert.are.equal(1.5, Kit.clampScale(9))
            assert.are.equal(1.2, Kit.clampScale(1.2))
            assert.are.equal(1, Kit.clampScale("nonsense"))
        end)
    end)

    describe("logo", function()
        it("is a drawing made of paths only, since the renderer draws no text", function()
            local f = assert(io.open(Kit.LOGO, "r"))
            local svg = f:read("*a")
            f:close()
            assert.truthy(svg:find("<path", 1, true))
            assert.is_nil(svg:find("<text", 1, true))
        end)

        it("comes at the size asked for, about 18 mm by default", function()
            assert.are.same({ w = 120, h = 120 }, { w = Kit.logo(120):getSize().w, h = Kit.logo(120):getSize().h })
            assert.are.equal(Kit.mm(18), Kit.logo():getSize().w)
        end)
    end)

    describe("time zone", function()
        it("writes offsets the way the system expects them (sign flipped)", function()
            assert.are.equal("UTC0", FirstRun.posixZone(0))
            assert.are.equal("<+0100>-1", FirstRun.posixZone(60))
            assert.are.equal("<-0500>+5", FirstRun.posixZone(-300))
            assert.are.equal("<+0530>-5:30", FirstRun.posixZone(330))
            assert.are.equal("<-0330>+3:30", FirstRun.posixZone(-210))
            assert.are.equal("<+0545>-5:45", FirstRun.posixZone(345))
            assert.are.equal("UTC0", FirstRun.posixZone(nil))
        end)

        it("labels them for people", function()
            assert.are.equal("UTC", FirstRun.zoneLabel(0))
            assert.are.equal("UTC+5:30", FirstRun.zoneLabel(330))
            assert.are.equal("UTC-8", FirstRun.zoneLabel(-480))
        end)

        it("offers every zone once, west to east", function()
            local last = -10000
            for _, zone in ipairs(FirstRun.ZONES) do
                assert.is_true(zone[1] > last)
                assert.is_string(zone[2])
                last = zone[1]
            end
        end)

        it("moves the clock when applied", function()
            local before = os.getenv("TZ")
            assert.are.equal("<+0530>-5:30", FirstRun.applyZone(330))
            local utc, here = os.date("!*t"), os.date("*t")
            assert.are.equal(330, ((here.hour * 60 + here.min) - (utc.hour * 60 + utc.min)) % 1440)
            assert.is_nil(FirstRun.applyZone("soon"))
            FirstRun.applyZone(0)
            if before then require("ffi").C.setenv("TZ", before, 1) end
        end)
    end)

    describe("clock", function()
        local afternoon = os.time({ year = 2026, month = 11, day = 29, hour = 15, min = 45 })
        local morning = os.time({ year = 2026, month = 11, day = 29, hour = 9, min = 5 })

        after_each(function() G_reader_settings:delSetting("twelve_hour_clock") end)

        it("shows 24-hour time until the reader asks for AM and PM", function()
            assert.is_false(Kit.twelveHour())
            assert.are.equal("15:45", Kit.timeText(afternoon))
            assert.are.equal("09:05", Kit.timeText(morning))
        end)

        it("shows AM and PM once chosen, and goes back", function()
            Kit.setTwelveHour(true)
            assert.is_true(Kit.twelveHour())
            assert.are.equal("3:45 PM", Kit.timeText(afternoon))
            assert.are.equal("9:05 AM", Kit.timeText(morning))
            Kit.setTwelveHour(false)
            assert.are.equal("15:45", Kit.timeText(afternoon))
        end)

        it("tells every clock on screen when the choice changes", function()
            local UIManager = require("ui/uimanager")
            local seen = {}
            local broadcast = UIManager.broadcastEvent
            UIManager.broadcastEvent = function(_self, event) table.insert(seen, event.handler) end
            Kit.setTwelveHour(true)
            UIManager.broadcastEvent = broadcast
            assert.are.same({ "onTimeFormatChanged" }, seen)
        end)

        it("names backups with the same clock", function()
            assert.are.equal("2026-11-29  15:45", Settings.backupTitle(afternoon))
            Kit.setTwelveHour(true)
            assert.are.equal("2026-11-29  3:45 PM", Settings.backupTitle(afternoon))
        end)

        it("leaves no 24-hour-only time in khome's screens", function()
            for _, name in ipairs({ "khomeui_shell", "khomeui_settings", "khomeui_firstrun", "khomeui_home",
                                    "khomeui_quick", "khomeui_reader", "khomeui_apps", "khomeui_library" }) do
                local f = assert(io.open("plugins/khomeui.koplugin/" .. name .. ".lua", "r"))
                local source = f:read("*a")
                f:close()
                assert.is_nil(source:find("%H:%M", 1, true), name .. " formats a time by itself")
            end
        end)
    end)

    describe("first start", function()
        local function env(values) return function(name) return values[name] end end

        it("starts by itself only on a Kindle running khome, and only once", function()
            G_reader_settings:delSetting("khome_first_run_done")
            assert.is_true(FirstRun.due(env{ KHOME = "1" }))
            assert.is_true(FirstRun.due(env{ KHOME_FIRST_RUN = "1" }))
            assert.is_false(FirstRun.due(env{}))
            G_reader_settings:saveSetting("khome_first_run_done", true)
            assert.is_false(FirstRun.due(env{ KHOME = "1" }))
            G_reader_settings:delSetting("khome_first_run_done")
        end)

        it("has the steps the brief asks for, ending in a three-screen tour", function()
            assert.are.same({ "language", "wifi", "timezone", "textsize", "tour1", "tour2", "tour3" }, FirstRun.STEPS)
        end)

        it("lists languages by name", function()
            local languages = FirstRun.languages()
            assert.is_true(#languages > 20)
            for i = 2, #languages do
                assert.is_true(languages[i - 1][1]:lower() <= languages[i][1]:lower())
            end
        end)
    end)

    describe("settings", function()
        it("has every section the brief lists, each with a one-line explanation", function()
            local ids = {}
            for _, section in ipairs(Settings.sections()) do
                table.insert(ids, section.id)
                assert.is_string(section.title)
                assert.is_true(#section.subtitle > 10, section.id .. " needs an explanation")
                assert.is_function(section.page)
            end
            assert.are.same({ "wifi", "display", "reading", "sleep", "storage", "battery", "about",
                "updates", "backup", "tools", "power" }, ids)
        end)

        it("keeps the text size in books within sensible limits", function()
            assert.are.equal(Settings.BOOK_TEXT_MIN, Settings.setBookTextSize(1))
            assert.are.equal(Settings.BOOK_TEXT_MAX, Settings.setBookTextSize(500))
            assert.are.equal(24, Settings.setBookTextSize(24))
            assert.are.equal(24, Settings.bookTextSize())
            G_reader_settings:delSetting("copt_font_size")
        end)
    end)

    describe("apps", function()
        it("describes an app's state in a word or two", function()
            assert.are.equal("Separate from khome", Apps.packageState({ protected = true, installed = "1.0.0", upgradable = true }))
            assert.are.equal("Update ready", Apps.packageState({ installed = "1.0.0", upgradable = true }))
            assert.are.equal("Installed", Apps.packageState({ installed = "1.0.0" }))
            assert.are.equal("Not installed", Apps.packageState({}))
        end)

        it("turns add-ons off and on for the next start, without losing other choices", function()
            G_reader_settings:saveSetting("plugins_disabled", { other = true })
            Apps.setAddon("hello", false)
            assert.are.same({ other = true, hello = true }, G_reader_settings:readSetting("plugins_disabled"))
            Apps.setAddon("hello", true)
            assert.are.same({ other = true }, G_reader_settings:readSetting("plugins_disabled"))
            G_reader_settings:delSetting("plugins_disabled")
        end)

        it("offers the terminal on a PocketBook only when khome may open a terminal there", function()
            local ffi = require("ffi")
            pcall(ffi.cdef, "int setenv(const char *name, const char *value, int overwrite); int unsetenv(const char *name);")
            assert.is_true(Apps.terminalAvailable(function() return false end)) -- a Kindle: always
            ffi.C.setenv("KHOME_PLATFORM", "pocketbook", 1)
            local asked
            assert.is_false(Apps.terminalAvailable(function(path) asked = path return false end))
            assert.are.equal("/dev/ptmx", asked)
            assert.is_true(Apps.terminalAvailable(function() return true end))
            ffi.C.unsetenv("KHOME_PLATFORM")
        end)

        it("lays out app tiles four across a Kindle and more across a bigger screen", function()
            local columns = Apps.tileGrid(Kit.mm(105), Kit.mm(140))
            assert.are.equal(4, columns)
            assert.are.equal(6, (Apps.tileGrid(Kit.mm(140), Kit.mm(190))))
            assert.are.equal(3, (Apps.tileGrid(Kit.mm(40), Kit.mm(60))))
        end)

        -- A Kindle with Jobman installed through the app manager showed two Jobman tiles.
        it("shows one tile for an app that is also an installed package", function()
            local own_tap, details = function() end, function() end
            local tiles = { { id = "terminal", title = "Terminal" }, { id = "jobman", title = "Jobman", on_tap = own_tap } }
            Apps.addPackageTile(tiles, { id = "jobman", title = "Jobman", badge = "Update", on_tap = function() end, on_hold = details })
            assert.are.equal(2, #tiles)
            assert.are.equal(own_tap, tiles[2].on_tap) -- khome's own way of opening it stays
            assert.are.equal("Update", tiles[2].badge)
            assert.are.equal(details, tiles[2].on_hold)
            Apps.addPackageTile(tiles, { id = "kterm", title = "kTerm" })
            assert.are.equal(3, #tiles)
            assert.are.equal("kTerm", tiles[3].title)
        end)

        it("says Jobman is unavailable off a Kindle instead of failing", function()
            local state = Apps.jobmanState()
            assert.is_true(state == "unavailable" or state == "missing")
        end)
    end)

    describe("sleep-screen pictures", function()
        local function useButton(page)
            local found
            local function walk(w)
                if type(w) ~= "table" or found then return end
                if rawget(w, "text") == "Use this picture" and w.isEnabled then found = w end
                for _, child in ipairs(w) do walk(child) end
            end
            walk(page)
            return assert(found, "the page should have a Use this picture button")
        end

        it("takes the \"Sleeping\" box off the sleep screen, once", function()
            local Sleep = require("khomeui_sleeppics")
            local keys = { "screensaver_type", "screensaver_show_message", "khome_sleep_message_off" }
            local saved = {}
            for _, key in ipairs(keys) do saved[key] = G_reader_settings:readSetting(key) end
            -- A device where no sleep screen was ever chosen, as KOReader leaves it.
            G_reader_settings:delSetting("screensaver_type")
            G_reader_settings:makeTrue("screensaver_show_message")
            G_reader_settings:delSetting("khome_sleep_message_off")
            assert.is_true(Sleep.hideSleepingMessage())
            assert.is_true(G_reader_settings:isFalse("screensaver_show_message"))
            -- KOReader's own start-up turns the message on when no sleep screen is chosen.
            assert.are.equal("disable", G_reader_settings:readSetting("screensaver_type"))
            -- A sleep screen that was chosen is kept.
            G_reader_settings:delSetting("khome_sleep_message_off")
            G_reader_settings:saveSetting("screensaver_type", "random_image")
            G_reader_settings:makeTrue("screensaver_show_message")
            assert.is_true(Sleep.hideSleepingMessage())
            assert.are.equal("random_image", G_reader_settings:readSetting("screensaver_type"))
            assert.is_true(G_reader_settings:isFalse("screensaver_show_message"))
            -- Turned back on in KOReader's settings: it stays on.
            G_reader_settings:makeTrue("screensaver_show_message")
            assert.is_false(Sleep.hideSleepingMessage())
            assert.is_true(G_reader_settings:isTrue("screensaver_show_message"))
            for _, key in ipairs(keys) do
                if saved[key] == nil then G_reader_settings:delSetting(key) else G_reader_settings:saveSetting(key, saved[key]) end
            end
        end)

        it("can use a picture straight away when the list already fetched it", function()
            local Sleep = require("khomeui_sleeppics")
            local Pics = require("khome_sleeppics")
            local real = Pics.fetch
            Pics.fetch = function(_, cb) cb("/tmp/already-here.png") end -- answers at once
            local page = Sleep.picturePage({ url = "https://example.org/a.png", title = "A" })
            Pics.fetch = real
            page:layout(600, 800)
            assert.is_true(useButton(page):isEnabled())
        end)

        it("waits for a picture that is still on its way, then offers it", function()
            local Sleep = require("khomeui_sleeppics")
            local Pics = require("khome_sleeppics")
            local real = Pics.fetch
            local answer
            Pics.fetch = function(_, cb) answer = cb end
            local page = Sleep.picturePage({ url = "https://example.org/b.png", title = "B" })
            Pics.fetch = real
            page:layout(600, 800)
            assert.is_false(useButton(page):isEnabled())
            answer("/tmp/arrived.png")
            assert.is_true(useButton(page):isEnabled())
        end)

        it("offers nothing when the picture couldn't be fetched", function()
            local Sleep = require("khomeui_sleeppics")
            local Pics = require("khome_sleeppics")
            local real = Pics.fetch
            Pics.fetch = function(_, cb) cb(nil) end
            local page = Sleep.picturePage({ url = "https://example.org/c.png", title = "C" })
            Pics.fetch = real
            page:layout(600, 800)
            assert.is_false(useButton(page):isEnabled())
        end)
    end)

    describe("store", function()
        it("is empty, not broken, when the store add-on is off", function()
            assert.are.same({}, Store.catalogs(nil))
            assert.are.same({}, Store.catalogs({ ui = {} }))
        end)

        it("lists what the store add-on offers", function()
            local shell = { ui = { khomestore = { store = { opdsCatalogs = function()
                return { { id = "a", title = "A library", description = "Free books.", url = "https://a.example/opds" } }
            end } } } }
            assert.are.equal("A library", Store.catalogs(shell)[1].title)
        end)

        it("adds the sign-in note to a library's description", function()
            assert.are.equal("Free classics. May ask you to sign in.",
                Store.describe({ description = "Free classics.", needs_login = true, login_note = "May ask you to sign in." }))
            assert.are.equal("Free classics.", Store.describe({ description = "Free classics." }))
        end)

        describe("websites", function()
            local Sites, KApps, shell, real_get, real_fits, real_open, opened

            local function titles(rows)
                local list = {}
                for _, row in ipairs(rows) do
                    if type(row.spec) == "table" and row.spec.title then table.insert(list, row.spec.title) end
                end
                return list
            end

            setup(function()
                package.path = "plugins/khomestore.koplugin/?.lua;" .. package.path
                Sites = require("khomestore_sites")
                KApps = require("khome_apps")
                real_get, real_fits, real_open = KApps.get, KApps.fits, KApps.open
            end)

            before_each(function()
                G_reader_settings:delSetting("khome_store_sites")
                opened = nil
                shell = { ui = { khomestore = { sites = Sites, store = { opdsCatalogs = function() return {} end } } } }
                KApps.fits = function() return true end
                KApps.open = function(app, _, args)
                    opened = { app = app.id, url = args and args.url }
                    return true
                end
            end)

            after_each(function()
                KApps.get, KApps.fits, KApps.open = real_get, real_fits, real_open
                G_reader_settings:delSetting("khome_store_sites")
            end)

            it("aren't offered when the store add-on is off", function()
                assert.are.same({}, Store.sites(nil))
                for _, title in ipairs(titles(Store.rows({ ui = {} }))) do
                    assert.are_not.equal("Add a website", title)
                end
            end)

            it("are listed on the Store tab, with a row to add one", function()
                Sites.add("example.org/books", "A shop")
                local list = titles(Store.rows(shell))
                local found = {}
                for i, title in ipairs(list) do found[title] = i end
                assert.truthy(found["A shop"])
                assert.truthy(found["Add a website"])
                assert.is_true(found["A shop"] < found["Add a website"])
                -- The reader's own websites come before the free libraries once there are any.
                assert.is_true(found["Add a website"] < found["Send books over Wi-Fi"])
                shell.ui.khomestore.store.opdsCatalogs = function() return { { id = "a", title = "A library", url = "https://a.example/opds" } } end
                local order = {}
                for i, title in ipairs(titles(Store.rows(shell))) do order[title] = i end
                assert.is_true(order["A shop"] < order["A library"])
                Sites.remove("https://example.org/books")
                order = {}
                for i, title in ipairs(titles(Store.rows(shell))) do order[title] = i end
                assert.is_true(order["A library"] < order["Add a website"])
            end)

            it("open in the Browser app, at their address", function()
                KApps.get = function(id) return id == "browser" and { id = "browser", version = "1.2.0" } or nil end
                Store.openSite(shell, { title = "A shop", url = "https://example.org/books" })
                assert.are.same({ app = "browser", url = "https://example.org/books" }, opened)
            end)

            it("need the Browser app, and a new enough one", function()
                local site = { title = "A shop", url = "https://example.org/books" }
                KApps.get = function() return nil end
                assert.are.same({ nil, "no_browser" }, { Store.siteOpener(shell, site) })
                KApps.get = function() return { id = "browser", version = "1.1.1" } end
                assert.are.same({ nil, "old_browser" }, { Store.siteOpener(shell, site) })
                KApps.get = function() return { id = "browser", version = "1.10.0" } end
                assert.are.equal("browser", (Store.siteOpener(shell, site)))
                KApps.fits = function() return false end
                assert.are.same({ nil, "no_browser" }, { Store.siteOpener(shell, site) })
            end)

            it("open in the catalog browser when the address is a book catalog", function()
                KApps.get = function() return nil end
                assert.are.equal("catalog", (Store.siteOpener(shell, { title = "C", url = "https://example.org/opds" })))
            end)
        end)
    end)
end)
