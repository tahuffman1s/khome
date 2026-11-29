--[[
Inside a book: khome's reading menu, Contents, Bookmarks, Text, and the line at the
bottom of the page. Taps go through the real touch handling.

    mkdir -p /tmp/khomeui-lib && cp spec/unit/data/{juliet,leaves}.epub spec/unit/data/sample.pdf /tmp/khomeui-lib/
    tools/khome-tests/emu.sh -o /tmp/khomeui-shots -e KHOME_LIBRARY_DIR=/tmp/khomeui-lib \
        tools/khome-tests/emu/khomeui_reading.lua /tmp/khomeui-lib
--]]
local function load_helpers()
    local dir = os.getenv("KHOME_EMU_SCRIPT"):match("(.*)/")
    local chunk = assert(loadfile(dir .. "/khomeui_common.lua"))
    setfenv(chunk, getfenv(2))
    return chunk()
end
local H = load_helpers().start()
local Kit = H.Kit
local Reader = require("khomeui_reader")
local dir = assert(os.getenv("KHOME_LIBRARY_DIR"), "set KHOME_LIBRARY_DIR")

H.waitForLibrary()
H.shell:openBook(dir .. "/juliet.epub")
wait(4)
local reader = ui()
assert(reader.document, "the book should be open")
for _ = 1, 12 do event("GotoViewRel", 1) end
wait(1)

-- The line at the bottom of the page is khome's.
local footer = reader.view.footer
local line = footer.footer_text.text or ""
assert(line:find("^Page %d+ of %d+ · %d+%%$"), "the bottom of the page should say where you are, got: " .. line)
assert(reader.view.footer_visible, "and it should be showing")
shot("reading_page")

-- A named button of the panel on top.
local function button(text)
    local panel = assert(Kit._panels[#Kit._panels], "no panel is open")
    local found = H.find(panel, function(w) return rawget(w, "text") == text and rawget(w, "on_tap") ~= nil end)
    return assert(found[1], "no button called " .. text)
end
local function openMenu()
    tap(Reader.menuTapPoint())
    assert(#Kit._panels == 1, "a tap at the top of the page should open khome's reading menu")
    assert(not reader.menu.menu_container, "KOReader's own menu should stay closed")
    assert(not reader.config.config_dialog, "and so should its settings panel")
end

-- The menu, from the top of the page and from the bottom.
openMenu()
shot("reading_menu")
H.closePanels()
tap(0.5, 0.96)
assert(#Kit._panels == 1, "a tap at the bottom of the page should open the same menu")
H.closePanels()
swipe("south", 0.5, 0.03)
assert(#Kit._panels == 1, "so should a swipe down from the top")
H.closePanels()

-- Contents: opens at the chapter being read; a tap goes to a chapter.
openMenu()
tap(H.centre(button("Contents")))
wait(0.5)
local contents = assert(Kit.topPage(), "Contents should open a page")
assert(contents.title == "Contents")
local list = contents.list
assert(#list.rows > 3, "the book has chapters")
local current = assert(contents.current_row, "one chapter is the one being read")
local range = list.page_ranges[list.page]
assert(current >= range[1] and current <= range[2], "the list should open where the reader is")
shot("reading_contents")
local target = current < range[2] and current + 1 or current - 1
local target_page = reader.toc.toc[target].page
tap(H.centre(list.rows[target]))
wait(1.5)
assert(not Kit.topPage(), "choosing a chapter should close Contents")
assert(reader:getCurrentPage() == target_page,
    "and go to it: on page " .. tostring(reader:getCurrentPage()) .. ", wanted " .. tostring(target_page))

-- Bookmark this page, then find it under Bookmarks.
openMenu()
local toggles = H.find(Kit._panels[1], function(w) return rawget(w, "kind") == nil and w.kind == "toggle" end)
assert(#toggles == 1, "the menu should have the bookmark switch")
-- (The book may carry bookmarks from an earlier run: its notes are kept beside it.)
if reader.bookmark:isPageBookmarked() then reader.bookmark:onToggleBookmark() end
local marks_before = #reader.annotation.annotations
tap(H.centre(toggles[1]))
assert(reader.bookmark:isPageBookmarked(), "the switch should bookmark the page")
local mark = reader.bookmark:getDogearBookmarkIndex(reader.bookmark:getCurrentPageNumber())
shot("reading_menu_bookmarked")
tap(H.centre(button("Bookmarks")))
wait(0.5)
local bookmarks = assert(Kit.topPage(), "Bookmarks should open a page")
assert(#bookmarks.list.rows == marks_before + 2, "the new bookmark is listed, above the line of help")
shot("reading_bookmarks")
for _ = 1, 3 do event("GotoViewRel", 1) end -- read on, underneath
tap(H.centre(bookmarks.list.rows[mark]))
wait(1.5)
assert(not Kit.topPage(), "choosing a bookmark should close the list")
assert(reader:getCurrentPage() == target_page, "and go back to the bookmarked page")

-- Text: bigger letters, for this book and as the starting point for others.
openMenu()
tap(H.centre(button("Text")))
wait(0.5)
local text_page = assert(Kit.topPage(), "Text should open a page")
shot("reading_text")
local size = reader.font.configurable.font_size
local plus = H.find(text_page, function(w) return rawget(w, "text") == "+" end)
tap(H.centre(plus[1]))
wait(1)
assert(reader.font.configurable.font_size == size + 1, "+ should make the text one size bigger")
assert(G_reader_settings:readSetting("copt_font_size") == size + 1, "and other books start with it")
shot("reading_text_bigger")
tap(math.floor(H.ts * 0.8), math.floor(H.ts * 0.5)) -- Back, at the top left of a page that fills the screen
wait(1)
assert(not Kit.topPage(), "Back should return to the book")
shot("reading_page_bigger")

-- More: KOReader's own menus are still there.
openMenu()
tap(H.centre(button("More")))
wait(1)
assert(#Kit._panels == 0, "More closes khome's menu")
assert(reader.menu.menu_container, "and opens KOReader's")
shot("reading_more")
reader.menu:onTapCloseMenu()
wait(1)

-- A book of fixed pages has "Page view" instead of "Text".
event("KhomeHome")
wait(3)
H.shell = ui().khomeui.shell
assert(H.shell.shown, "Home should be back")
H.shell:openBook(dir .. "/sample.pdf")
wait(4)
reader = ui()
tap(Reader.menuTapPoint())
assert(#Kit._panels == 1, "the menu opens in a PDF too")
button("Page view")
shot("reading_menu_pdf")

-- Home, from the menu.
tap(H.centre(button("Home")))
wait(3)
local shell = ui().khomeui.shell
assert(shell.shown and shell.current == "home", "Home in the menu should leave the book")
io.stdout:write("khome-emu: reading ok\n")
