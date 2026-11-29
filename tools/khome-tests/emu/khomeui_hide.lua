--[[
Two things about which books the Library shows:

  - a book opened from outside the library folder (downloaded elsewhere, say) is in the
    Library too, not only under "Continue reading";
  - a book can be hidden, stays hidden across Home and the Library, is listed under
    Sort and filter > Hidden books, and can be brought back.

    mkdir -p /tmp/khomeui-lib /tmp/khomeui-stray
    cp spec/unit/data/{juliet,leaves}.epub /tmp/khomeui-lib/ && cp spec/unit/data/sample.pdf /tmp/khomeui-stray/
    tools/khome-tests/emu.sh -o /tmp/khomeui-shots -e KHOME_LIBRARY_DIR=/tmp/khomeui-lib \
        -e KHOME_STRAY=/tmp/khomeui-stray/sample.pdf tools/khome-tests/emu/khomeui_hide.lua /tmp/khomeui-lib
--]]
local function load_helpers()
    local dir = os.getenv("KHOME_EMU_SCRIPT"):match("(.*)/")
    local chunk = assert(loadfile(dir .. "/khomeui_common.lua"))
    setfenv(chunk, getfenv(2))
    return chunk()
end
local H = load_helpers().start()
local shell, Books = H.shell, H.Books
local Lib = Books.Library
local Library = require("khomeui_library")
local Home = require("khomeui_home")
local Kit = require("khomekit")
local dir = assert(os.getenv("KHOME_LIBRARY_DIR"), "set KHOME_LIBRARY_DIR")
local stray = assert(os.getenv("KHOME_STRAY"), "set KHOME_STRAY to a book outside the library folder")

H.waitForLibrary()
local at_first = #Lib.books
assert(not Lib.by_file[stray], "the stray book should not be known yet")
assert(G_reader_settings:readSetting("download_dir") == dir, "downloads should go to the library folder")

-- Open the book that lives outside the library folder, then come back.
shell:openBook(stray)
wait(4)
event("KhomeHome")
wait(3)
H.shell = ui().khomeui.shell
shell = H.shell
event("KhomeLibraryChanged", stray)
H.waitForLibrary()
wait(1)
assert(Lib.by_file[stray], "a book that was read from elsewhere belongs in the Library")
assert(#Lib.books == at_first + 1, "exactly one book should have been added")
local titles = {}
for _, book in ipairs(Library.books()) do titles[book.file] = true end
assert(titles[stray], "and it is listed, not just known")
shell:showTab("library")
wait(1)
shot("library_with_stray")

-- Hide a book.
local victim = dir .. "/leaves.epub"
assert(titles[victim], "leaves.epub should be in the library")
local before = #Library.books()
Lib:setHidden(victim, true)
Lib:refreshStates()
shell:updateTop()
wait(0.5)
assert(#Library.books() == before - 1, "a hidden book leaves the Library")
for _, book in ipairs(Library.books()) do assert(book.file ~= victim) end
local home = Home.collect()
assert(not (home.continue and home.continue.file == victim), "a hidden book is not offered to continue")
for _, list in ipairs({ home.recent, home.new }) do
    for _, book in ipairs(list) do assert(book.file ~= victim, "a hidden book stays off Home") end
end
assert(#Lib:hiddenBooks() == 1 and Lib:hiddenBooks()[1].file == victim)
shot("library_one_hidden")

Kit.push(Library.hiddenPage(shell))
wait(1)
shot("library_hidden_books")
Kit.pop()

-- The sheet for a hidden book offers to show it again; for others, to hide.
local function sheetTexts(book)
    local panel = Library.bookSheet(shell, book)
    wait(0.3)
    local texts = {}
    H.find(panel, function(w) return type(w.text) == "string" end, texts)
    local set = {}
    for _, w in ipairs(texts) do set[w.text] = true end
    H.closePanels()
    return set
end
assert(sheetTexts(Lib.by_file[victim])["Show this book again"], "a hidden book can be shown again")
assert(sheetTexts(Lib.by_file[stray])["Hide this book"], "any other book can be hidden")

-- Bring it back.
Lib:setHidden(victim, false)
assert(#Library.books() == before and #Lib:hiddenBooks() == 0)
io.stdout:write("khome-emu: hide ok\n")
