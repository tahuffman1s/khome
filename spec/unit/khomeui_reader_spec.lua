describe("khome reading screen", function()
    local Reader

    setup(function()
        require("commonrequire")
        package.path = "plugins/khomeui.koplugin/?.lua;" .. package.path
        Reader = require("khomeui_reader")
    end)

    describe("where you are", function()
        it("says the page, the number of pages and how far along", function()
            assert.are.equal("Page 26 of 253 · 10%", Reader.pageLine({ page = 26, pages = 253 }))
            assert.are.equal("Page 253 of 253 · 100%", Reader.pageLine({ page = 253, pages = 253 }))
            assert.are.equal("Page 1 of 1000 · 0%", Reader.pageLine({ page = 1, pages = 1000 }))
        end)

        it("uses the printed book's page numbers when the book has them", function()
            assert.are.equal("Page xii of 310 · 4%",
                Reader.pageLine({ page = 10, pages = 250, label = "xii", last_label = "310" }))
        end)

        it("says nothing before the book has pages", function()
            assert.is_nil(Reader.pageLine(nil))
            assert.is_nil(Reader.pageLine({}))
            assert.is_nil(Reader.pageLine({ page = 1, pages = 0 }))
        end)

        it("keeps the percentage between 0 and 100", function()
            assert.are.equal(0, Reader.percent(nil, 10))
            assert.are.equal(0, Reader.percent(3, 0))
            assert.are.equal(100, Reader.percent(12, 10))
            assert.are.equal(50, Reader.percent("5", "10"))
        end)
    end)

    describe("the line at the bottom of the page", function()
        it("shows khome's own line and nothing of KOReader's", function()
            local ReaderFooter = require("apps/reader/modules/readerfooter")
            local settings = require("util").tableDeepCopy(ReaderFooter.default_settings)
            Reader.footerLook(settings)
            assert.is_true(settings.additional_content)
            assert.is_true(settings.all_at_once)
            assert.is_true(settings.lock_tap) -- a touch doesn't change what it shows
            assert.is_false(settings.toc_markers)
            assert.is_false(settings.disable_progress_bar)
            for _, item in ipairs(Reader.FOOTER_ITEMS) do
                assert.is_false(settings[item], item)
            end
            -- Everything else KOReader's status bar needs is still there.
            for key in pairs(ReaderFooter.default_settings) do
                assert.is_not_nil(settings[key], key)
            end
        end)

        it("is set up once, then left to the reader", function()
            local saved = { G_reader_settings:readSetting("footer"), G_reader_settings:readSetting("khome_reader_footer") }
            G_reader_settings:delSetting("footer")
            G_reader_settings:delSetting("khome_reader_footer")
            assert.is_true(Reader.setUpFooter())
            local footer = G_reader_settings:readSetting("footer")
            assert.is_true(footer.additional_content)
            assert.is_number(footer.container_height)
            footer.time = true -- the reader turns the clock on, in KOReader's own settings
            assert.is_false(Reader.setUpFooter())
            assert.is_true(G_reader_settings:readSetting("footer").time)
            G_reader_settings:saveSetting("footer", saved[1])
            G_reader_settings:saveSetting("khome_reader_footer", saved[2])
        end)
    end)

    describe("contents", function()
        local toc = {
            { title = "Title", page = 2, depth = 1 },
            { title = "Act I", page = 6, depth = 1 },
            { title = "  SCENE I.\nVerona. ", page = 7, depth = 2 },
            { title = "SCENE II. A street.", page = 28, depth = 2 },
            { title = "", page = 40, depth = 0 },
        }

        it("marks the chapter being read", function()
            local rows, current = Reader.contents(toc, 13)
            assert.are.equal(3, current)
            assert.is_true(rows[3].current)
            assert.is_nil(rows[2].current)
            assert.are.equal(4, select(2, Reader.contents(toc, 28)))
            assert.are.equal(5, select(2, Reader.contents(toc, 999)))
        end)

        it("marks nothing before the first chapter", function()
            local rows, current = Reader.contents(toc, 1)
            assert.is_nil(current)
            for _, row in ipairs(rows) do assert.is_nil(row.current) end
        end)

        it("tidies titles, and names a chapter that has none by its page", function()
            local rows = Reader.contents(toc, 1)
            assert.are.equal("SCENE I. Verona.", rows[3].title)
            assert.are.equal("Page 40", rows[5].title)
            assert.are.equal(1, rows[5].depth)
            assert.are.equal(2, rows[4].depth)
        end)

        it("copes with a book that has no list of chapters", function()
            local rows, current = Reader.contents(nil, 5)
            assert.are.same({}, rows)
            assert.is_nil(current)
        end)
    end)

    describe("bookmarks", function()
        it("calls a bookmark by its page and chapter", function()
            assert.are.same({ title = "Page 28", subtitle = "SCENE II. A street.", highlight = false },
                Reader.bookmarkText({ page = 28, chapter = "SCENE II. A street.", text = "in SCENE II. A street." }, "28"))
            assert.are.equal("Bookmark", Reader.bookmarkText({ page = 3 }, nil).title)
        end)

        it("shows the words of a highlight, with its page and note", function()
            local words = Reader.bookmarkText(
                { page = "/body/p[3]", pos0 = "a", pos1 = "b", drawer = "lighten", text = "two households,\n both alike", chapter = "Prologue" }, "6")
            assert.are.same({ title = "two households, both alike", subtitle = "Page 6 · Prologue", highlight = true }, words)
            words = Reader.bookmarkText({ pos0 = "a", text = "x", note = "look this up", chapter = "Prologue" }, "6")
            assert.are.equal("Page 6 · look this up", words.subtitle)
        end)
    end)

    describe("margins", function()
        it("names the closest of the four choices", function()
            assert.are.equal("narrow", Reader.marginName(5))
            assert.are.equal("normal", Reader.marginName(10))
            assert.are.equal("normal", Reader.marginName(12))
            assert.are.equal("wide", Reader.marginName(20))
            assert.are.equal("widest", Reader.marginName(70))
            assert.are.equal("normal", Reader.marginName(nil))
        end)

        it("gives every choice a size, and falls back to normal", function()
            for _, item in ipairs(Reader.MARGINS) do
                assert.are.equal(item[2], Reader.marginName(Reader.marginSize(item[2])))
            end
            assert.are.equal(Reader.marginSize("normal"), Reader.marginSize("nonsense"))
        end)
    end)

    describe("taking over from KOReader's menus", function()
        local function fakeReader()
            local content
            local ui = {
                document = { getPageCount = function() return 253 end },
                getCurrentPage = function() return 26 end,
                menu = {}, config = {},
                view = { footer = { addAdditionalFooterContent = function(_, fn) content = fn end } },
                handleEvent = function() end,
            }
            return ui, function() return content end
        end

        it("opens khome's menu from every way KOReader's were opened", function()
            local ui = fakeReader()
            local opened = 0
            local real = Reader.showMenu
            Reader.showMenu = function(for_ui)
                assert.are.equal(ui, for_ui)
                opened = opened + 1
            end
            Reader.attach(ui)
            assert.is_true(ui.menu.onTapShowMenu(ui.menu, {}))
            assert.is_true(ui.menu.onPressMenu(ui.menu))
            assert.is_true(ui.menu.onKeyPressShowMenu(ui.menu))
            assert.is_true(ui.menu.onSwipeShowMenu(ui.menu, { direction = "south" }))
            assert.is_true(ui.config.onTapShowConfigMenu(ui.config))
            assert.is_true(ui.config.onSwipeShowConfigMenu(ui.config, { direction = "north" }))
            assert.are.equal(6, opened)
            -- Swipes the other way are not ours: pages still turn.
            assert.is_nil(ui.menu.onSwipeShowMenu(ui.menu, { direction = "west" }))
            assert.is_nil(ui.config.onSwipeShowConfigMenu(ui.config, { direction = "south" }))
            assert.are.equal(6, opened)
            Reader.showMenu = real
        end)

        it("puts its line in the status bar, once", function()
            local ui, content = fakeReader()
            Reader.attach(ui)
            local first = content()
            assert.are.equal("Page 26 of 253 · 10%", first())
            Reader.attach(ui)
            assert.are.equal(first, content())
        end)

        it("leaves anything that isn't an open book alone", function()
            local file_browser = { menu = {} }
            Reader.attach(file_browser)
            assert.is_nil(file_browser.menu.onTapShowMenu)
            Reader.attach(nil)
        end)
    end)
end)
