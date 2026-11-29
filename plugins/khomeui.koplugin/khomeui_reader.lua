--[[
Reading: what khome puts around a book.

Tap the top or the bottom of a page (or swipe down from the top, or press Menu) and
khome's reading menu opens, in place of KOReader's two menus:

    status bar           the same as everywhere in khome; tap it for Quick settings
    the book             its title, where you are in it, the chapter
    Home  Contents  Bookmarks
    Search  Text  More
    Bookmark this page

Contents, Bookmarks and Text are khome pages. "More" opens KOReader's own menus, so
nothing KOReader can do in a book is out of reach.

At the bottom of every page is a thin line that fills as the book is read, and
"Page 26 of 253 · 10%" (KOReader's status bar, set up once to look that way).

    Reader.attach(ui)        -- for one open book: called by main.lua
    Reader.setUpFooter()     -- once per device: the look of the line at the bottom
    Reader.showMenu(ui)

No KOReader file is changed for any of this. attach() replaces, on that one reader, the
functions KOReader's own touch zones and keys call to open its menus.
--]]

local Device = require("device")
local Event = require("ui/event")
local UIManager = require("ui/uimanager")
local VerticalGroup = require("ui/widget/verticalgroup")
local VerticalSpan = require("ui/widget/verticalspan")
local logger = require("logger")
local util = require("util")
local T = require("ffi/util").template
local _ = require("gettext")
local Screen = Device.screen

local Kit = require("khomekit")
local Quick = require("khomeui_quick")
local Shell = require("khomeui_shell")

local floor, max, min = math.floor, math.max, math.min

local Reader = {}

-- ----------------------------------------------------------------------------
-- Words and numbers (tested without a book)

--- How far along, as a whole number of percent.
function Reader.percent(page, pages)
    page, pages = tonumber(page), tonumber(pages)
    if not page or not pages or pages < 1 then return 0 end
    return max(0, min(100, floor(page / pages * 100 + 0.5)))
end

--- "Page 26 of 253 · 10%". `pos` is { page =, pages =, label =, last_label = } (the
-- labels are the printed book's page numbers, when the book has them).
function Reader.pageLine(pos)
    if not pos or not pos.page or not pos.pages or pos.pages < 1 then return nil end
    return T(_("Page %1 of %2 · %3%"), pos.label or pos.page, pos.last_label or pos.pages,
        Reader.percent(pos.page, pos.pages))
end

-- Everything KOReader's status bar can show; khome shows its own line instead.
Reader.FOOTER_ITEMS = {
    "page_progress", "pages_left_book", "time", "pages_left", "battery", "percentage",
    "book_time_to_read", "chapter_time_to_read", "frontlight", "frontlight_warmth", "mem_usage",
    "wifi_status", "page_turning_inverted", "book_author", "book_title", "book_chapter",
    "bookmark_count", "chapter_progress", "custom_text", "dynamic_filler", "dynamic_filler2",
}

--- Change KOReader's status-bar settings to khome's look: one thin line across the
-- page, one plain line of text under it, nothing that changes when it is touched.
function Reader.footerLook(settings)
    for _i, item in ipairs(Reader.FOOTER_ITEMS) do settings[item] = false end
    settings.additional_content = true   -- khome's own line (see attach)
    settings.all_at_once = true
    settings.disable_progress_bar = false
    settings.chapter_progress_bar = false
    settings.progress_bar_position = "above"
    settings.progress_style_thin = true
    settings.toc_markers = false
    settings.initial_marker = false
    settings.lock_tap = true
    settings.align = "center"
    settings.text_font_size = 16
    settings.container_height = 22       -- room for text of that size
    settings.container_bottom_padding = 2
    settings.progress_style_thin_height = 4
    return settings
end

-- Margins at the sides of the text: the choices, and their sizes in KOReader's units.
Reader.MARGINS = {
    { _("Narrow"), "narrow" }, { _("Normal"), "normal" }, { _("Wide"), "wide" }, { _("Widest"), "widest" },
}
Reader.MARGIN_SIZES = { narrow = 5, normal = 10, wide = 20, widest = 30 }

--- Which of Reader.MARGINS a side margin is closest to.
function Reader.marginName(size)
    size = tonumber(size) or Reader.MARGIN_SIZES.normal
    local best, distance
    for _i, item in ipairs(Reader.MARGINS) do
        local d = math.abs(Reader.MARGIN_SIZES[item[2]] - size)
        if not distance or d < distance then best, distance = item[2], d end
    end
    return best
end

function Reader.marginSize(name)
    return Reader.MARGIN_SIZES[name] or Reader.MARGIN_SIZES.normal
end

--[[--
The table of contents as rows to show. `toc` is KOReader's list ({ title =, page =,
depth = }, in reading order); `page` the page being read.
Returns the rows ({ title =, page =, depth =, current = }) and the index of the chapter
being read (nil before the first one).
--]]
function Reader.contents(toc, page)
    local rows, current = {}, nil
    for i, item in ipairs(toc or {}) do
        local title = tostring(item.title or ""):gsub("%s+", " "):gsub("^ ", ""):gsub(" $", "")
        if title == "" then title = T(_("Page %1"), item.page or "?") end
        rows[i] = { title = title, page = item.page, depth = max(1, tonumber(item.depth) or 1) }
        if page and item.page and item.page <= page then current = i end
    end
    if current then rows[current].current = true end
    return rows, current
end

--- What a bookmark or a highlight is called in the list: { title =, subtitle = }.
function Reader.bookmarkText(item, page_text)
    local is_highlight = item.drawer ~= nil or item.pos0 ~= nil
    local title, subtitle
    if is_highlight then
        title = tostring(item.text or ""):gsub("%s+", " ")
        subtitle = item.note and item.note ~= "" and item.note or item.chapter
        if page_text then
            subtitle = subtitle and subtitle ~= "" and T(_("Page %1 · %2"), page_text, subtitle)
                or T(_("Page %1"), page_text)
        end
    else
        title = page_text and T(_("Page %1"), page_text) or _("Bookmark")
        subtitle = item.note and item.note ~= "" and item.note or item.chapter
    end
    return { title = title, subtitle = subtitle, highlight = is_highlight }
end

-- ----------------------------------------------------------------------------
-- The book that is open

--- Where the reader is: { page =, pages =, label =, last_label =, chapter = }.
function Reader.position(ui)
    local pos = {}
    local ok, err = pcall(function()
        pos.page = ui:getCurrentPage()
        pos.pages = ui.document:getPageCount()
        if ui.pagemap and ui.pagemap:wantsPageLabels() then
            pos.label = ui.pagemap:getCurrentPageLabel(true)
            pos.last_label = ui.pagemap:getLastPageLabel(true)
        end
        if ui.toc and pos.page then
            local chapter = ui.toc:getTocTitleByPage(pos.page)
            if chapter and chapter ~= "" then pos.chapter = chapter end
        end
    end)
    if not ok then logger.warn("khomeui: reading the place in the book failed:", err) end
    return pos
end

function Reader.title(ui)
    local props = ui.doc_props or {}
    local title = props.display_title or props.title
    if not title or title == "" then
        title = ui.document and ui.document.file and ui.document.file:gsub(".*/", ""):gsub("%.[^.]+$", "") or ""
    end
    return title
end

-- Go somewhere else in the book, so that KOReader's "back" still knows the way here.
local function go(ui, how)
    if ui.link then pcall(ui.link.addCurrentLocationToStack, ui.link) end
    how()
end

-- KOReader's own menus, as a tap on the page used to open them.
function Reader.showStockMenus(ui)
    if ui.config and Device:isTouchDevice() then ui:handleEvent(Event:new("ShowConfigMenu")) end
    if ui.menu then ui.menu:onShowMenu() end
end

-- ----------------------------------------------------------------------------
-- Contents

local function goToPageDialog(ui, pages)
    Kit.input{
        title = _("Go to page"),
        hint = T(_("1 to %1"), pages),
        number = true,
        on_done = function(text)
            local n = tonumber(text)
            if not n then return end
            n = max(1, min(pages, floor(n)))
            Kit.pop()
            go(ui, function() ui:handleEvent(Event:new("GotoPage", n)) end)
        end,
    }
end

function Reader.contentsPage(ui)
    local pos = Reader.position(ui)
    local toc = {}
    if ui.toc then
        local ok, err = pcall(function()
            ui.toc:fillToc()
            toc = ui.toc.toc or {}
        end)
        if not ok then logger.warn("khomeui: reading the table of contents failed:", err) end
    end
    local items, current = Reader.contents(toc, pos.page)
    local page = Kit.Page:new{
        title = _("Contents"),
        right = pos.pages and pos.pages > 1 and {
            text = _("Go to page"), on_tap = function() goToPageDialog(ui, pos.pages) end,
        } or nil,
        rows = function()
            if #items == 0 then
                return { Kit.textRow(_("This book has no list of chapters. Use Go to page to move around in it.")) }
            end
            local rows = {}
            for i, item in ipairs(items) do
                -- Chapters inside a part stand a little to the right.
                local indent = string.rep("\u{00A0}\u{00A0}\u{00A0}", item.depth - 1)
                rows[i] = Kit.row{
                    title = indent .. item.title,
                    subtitle = item.current and indent .. _("You are here") or nil,
                    value = item.page and tostring(item.page) or nil,
                    bold = item.current,
                    on_tap = function()
                        Kit.pop()
                        go(ui, function() ui:handleEvent(Event:new("GotoPage", item.page)) end)
                    end,
                }
            end
            return rows
        end,
    }
    page.current_row = current
    return page
end

-- Turn a page's list to the page that holds row `index`.
local function showRow(page, index)
    local list = page.list
    if not list or not index or not list.page_ranges then return end
    for n, range in ipairs(list.page_ranges) do
        if index >= range[1] and index <= range[2] then
            if n ~= list.page then list:turn(n - list.page) end
            return
        end
    end
end

function Reader.showContents(ui)
    local page = Kit.push(Reader.contentsPage(ui))
    showRow(page, page.current_row)
    return page
end

-- ----------------------------------------------------------------------------
-- Bookmarks and highlights

function Reader.bookmarksPage(ui)
    local page
    page = Kit.Page:new{
        title = _("Bookmarks"),
        rows = function()
            local list = ui.annotation and ui.annotation.annotations or {}
            if #list == 0 then
                return { Kit.textRow(_("No bookmarks yet. To add one, open the menu and turn on Bookmark this page. To mark some words, hold a word and drag.")) }
            end
            local rows = {}
            for i, item in ipairs(list) do
                local ok, page_text = pcall(ui.bookmark.getBookmarkPageString, ui.bookmark, item.page)
                local words = Reader.bookmarkText(item, ok and page_text or nil)
                rows[i] = Kit.row{
                    title = words.title, subtitle = words.subtitle, chevron = true,
                    on_tap = function()
                        Kit.pop()
                        go(ui, function() ui.bookmark:gotoBookmark(item.page, item.pos0) end)
                    end,
                    on_hold = function()
                        Kit.confirm{
                            text = words.highlight and _("Remove this highlight? The book itself isn't changed.")
                                or _("Remove this bookmark?"),
                            ok_text = _("Remove"),
                            on_ok = function()
                                local removed, err = pcall(ui.bookmark.removeItem, ui.bookmark, item)
                                if not removed then logger.warn("khomeui: removing a bookmark failed:", err) end
                                page:update()
                            end,
                        }
                    end,
                }
            end
            table.insert(rows, Kit.textRow(_("Tap one to go there. Hold one to remove it."), { role = "small" }))
            return rows
        end,
    }
    return page
end

-- ----------------------------------------------------------------------------
-- Text: size, font, spacing, margins (books whose text can be laid out again)

-- A change made here is for this book and becomes the starting point for books
-- opened for the first time, like the text size on a Kindle.
local function setDefault(key, value)
    G_reader_settings:saveSetting(key, value)
end

function Reader.fontItems(current)
    local items, seen = {}, {}
    local ok, err = pcall(function()
        local cre = require("document/credocument"):engineInit()
        for _i, face in ipairs(cre.getFontFaces()) do
            if not seen[face] then
                seen[face] = true
                items[#items + 1] = { face, face }
            end
        end
    end)
    if not ok then logger.warn("khomeui: listing fonts failed:", err) end
    if current and not seen[current] then table.insert(items, 1, { current, current }) end
    return items
end

function Reader.textPage(ui)
    local font, typeset = ui.font, ui.typeset
    return Kit.Page:new{
        title = _("Text"),
        rows = function()
            local rows = {
                Kit.stepper{
                    title = _("Text size"), subtitle = _("How big the words in the book are."),
                    min = 12, max = 60, step = 1,
                    value_func = function() return floor((font.configurable.font_size or 22) + 0.5) end,
                    on_change = function(value)
                        ui:handleEvent(Event:new("SetFontSize", value))
                        setDefault("copt_font_size", value)
                    end,
                },
                Kit.choiceRow{
                    title = _("Font"), subtitle = _("The shape of the letters."),
                    items = Reader.fontItems(font.font_face),
                    value_func = function() return font.font_face end,
                    on_choose = function(face)
                        ui:handleEvent(Event:new("SetFont", face))
                        setDefault("cre_font", face)
                    end,
                },
                Kit.stepper{
                    title = _("Line spacing"), subtitle = _("The space between one line and the next."),
                    min = 70, max = 160, step = 5,
                    value_func = function() return font.configurable.line_spacing or 100 end,
                    format = function(value) return value .. "%" end,
                    on_change = function(value)
                        ui:handleEvent(Event:new("SetLineSpace", value))
                        setDefault("copt_line_spacing", value)
                    end,
                },
            }
            if typeset and typeset.unscaled_margins then
                table.insert(rows, Kit.choiceRow{
                    title = _("Margins"), subtitle = _("The empty space at the sides of the page."),
                    items = Reader.MARGINS,
                    value_func = function() return Reader.marginName(typeset.unscaled_margins[1]) end,
                    on_choose = function(name)
                        local size = Reader.marginSize(name)
                        ui:handleEvent(Event:new("SetPageHorizMargins", { size, size }))
                        ui.document.configurable.h_page_margins = { size, size }
                        setDefault("copt_h_page_margins", { size, size })
                    end,
                })
            end
            table.insert(rows, Kit.row{
                title = _("More text settings"),
                subtitle = _("Bold, alignment, word spacing and the rest of KOReader's settings."),
                chevron = true,
                on_tap = function()
                    Kit.pop()
                    ui:handleEvent(Event:new("ShowConfigMenu"))
                end,
            })
            table.insert(rows, Kit.textRow(
                _("These are used for this book, and for books you open for the first time."), { role = "small" }))
            return rows
        end,
    }
end

-- ----------------------------------------------------------------------------
-- The reading menu

function Reader.showMenu(ui)
    if Reader.panel and Reader.panel.shown then return Reader.panel end
    if ui.keyselection then pcall(ui.keyselection.stopHighlightIndicator, ui.keyselection, true) end
    local reflowable = ui.rolling ~= nil
    Reader.panel = Kit.Panel:new{
        position = "top",
        close_text = _("Back to the book"),
        build = function(panel, width)
            local pad = Kit.pad()
            local pos = Reader.position(ui)
            local function act(fn)
                return function()
                    panel:close()
                    fn()
                end
            end
            -- The status bar, as on every khome screen. Quick settings opens over this
            -- menu; when it closes, the bar shows what was changed.
            local status = Shell:buildStatusBar(width)
            status.on_tap = function()
                local quick = Quick.show(Shell)
                quick.on_close = function()
                    if panel.shown then panel:update() end
                end
            end
            local group = VerticalGroup:new{
                align = "center",
                status,
                VerticalSpan:new{ width = pad },
                Kit.text(Reader.title(ui), "heading", { width = width }),
            }
            local line = Reader.pageLine(pos)
            if line then table.insert(group, Kit.text(line, "body", { width = width })) end
            if pos.chapter then table.insert(group, Kit.text(pos.chapter, "small", { width = width })) end
            table.insert(group, VerticalSpan:new{ width = pad })
            table.insert(group, Kit.buttonRow{
                width = width,
                { text = _("Home"), role = "small", on_tap = act(function()
                    UIManager:nextTick(function() UIManager:broadcastEvent(Event:new("KhomeHome")) end)
                end) },
                { text = _("Contents"), role = "small", on_tap = act(function() Reader.showContents(ui) end) },
                { text = _("Bookmarks"), role = "small", on_tap = act(function() Kit.push(Reader.bookmarksPage(ui)) end) },
            })
            table.insert(group, VerticalSpan:new{ width = floor(pad / 2) })
            table.insert(group, Kit.buttonRow{
                width = width,
                { text = _("Search"), icon = "appbar.search", role = "small", enabled = ui.search ~= nil,
                    on_tap = act(function() ui.search:onShowFulltextSearchInput() end) },
                reflowable and { text = _("Text"), role = "small", on_tap = act(function() Kit.push(Reader.textPage(ui)) end) }
                    or { text = _("Page view"), role = "small",
                        on_tap = act(function() ui:handleEvent(Event:new("ShowConfigMenu")) end) },
                { text = _("More"), role = "small", on_tap = act(function() Reader.showStockMenus(ui) end) },
            })
            if ui.bookmark then
                local row = Kit.toggleRow{
                    title = _("Bookmark this page"),
                    subtitle = _("Marks the page so you can find it again under Bookmarks."),
                    separator = false,
                    checked_func = function() return ui.bookmark:isPageBookmarked() end,
                    on_change = function() ui.bookmark:onToggleBookmark() end,
                }
                row:layout(width)
                table.insert(group, VerticalSpan:new{ width = floor(pad / 2) })
                table.insert(group, row)
            end
            return group
        end,
    }
    return Reader.panel:show()
end

-- ----------------------------------------------------------------------------
-- Fitting into KOReader

--- Once per device: make the line at the bottom of the page look like khome's.
-- (After that it is the reader's to change, in More.)
function Reader.setUpFooter()
    if G_reader_settings:isTrue("khome_reader_footer") then return false end
    local ok, err = pcall(function()
        local settings = G_reader_settings:readSetting("footer")
        if type(settings) ~= "table" then
            local ReaderFooter = require("apps/reader/modules/readerfooter")
            settings = util.tableDeepCopy(ReaderFooter.default_settings)
        end
        G_reader_settings:saveSetting("footer", Reader.footerLook(settings))
    end)
    if not ok then
        logger.warn("khomeui: setting up the reading status line failed:", err)
        return false
    end
    G_reader_settings:makeTrue("khome_reader_footer")
    return true
end

--- For a book that is being opened: khome's menu instead of KOReader's, and khome's
-- line of text in the status bar at the bottom.
function Reader.attach(ui)
    if not ui or not ui.document or ui.khome_reader then return end
    ui.khome_reader = true
    local function open()
        Reader.showMenu(ui)
        return true
    end
    if ui.menu then
        ui.menu.onTapShowMenu = open
        ui.menu.onPressMenu = open
        ui.menu.onKeyPressShowMenu = open
        ui.menu.onSwipeShowMenu = function(_menu, ges)
            if ges and ges.direction == "south" then
                ui:handleEvent(Event:new("HandledAsSwipe")) -- as KOReader does: no scrolling from this swipe
                return open()
            end
        end
    end
    if ui.config then
        ui.config.onTapShowConfigMenu = open
        ui.config.onSwipeShowConfigMenu = function(_config, ges)
            if ges and ges.direction == "north" then return open() end
        end
    end
    local footer = ui.view and ui.view.footer
    if footer and footer.addAdditionalFooterContent then
        footer:addAdditionalFooterContent(function()
            return Reader.pageLine(Reader.position(ui))
        end)
    end
end

-- Sizes other screens may want (the emulator scripts do).
function Reader.menuTapPoint()
    return floor(Screen:getWidth() / 2), floor(Screen:getHeight() / 16)
end

return Reader
