--[[
Visits the Store, Apps and Settings tabs and every Settings page, with a screenshot of
each. Fails if any of them can't be built.

    tools/khome-tests/emu.sh -o /tmp/khomeui-shots tools/khome-tests/emu/khomeui_sections.lua <library folder>

    Add -e KHOME_SLEEP_DIR=<a folder with a PNG or JPEG in it> to also visit the
    sleep-screen picture pages, and -e KHOME_EXPECT_KINDLE_STORE=<n> to check the count
    of Kindle Store books.
--]]
wait(2)
local Kit = require("khomekit")
local shell = ui().khomeui and ui().khomeui.shell or require("khomeui_shell")
assert(shell and shell.showTab, "the khome shell is not on screen")

for _, tab in ipairs({ "store", "apps", "settings" }) do
    shell:showTab(tab)
    wait(0.5)
    shot("tab_" .. tab)
end

local Settings = require("khomeui_settings")
local sections = Settings.sections()
assert(#sections == 11, "expected 11 settings sections, found " .. #sections)
for _, section in ipairs(sections) do
    local page = section.page(shell)
    Kit.push(page)
    wait(1.5) -- some pages ask the system something and redraw
    shot("settings_" .. section.id)
    Kit.pop()
    wait(0.3)
end

-- Dictionaries: the languages come from the reading engine's own list.
local languages = Settings.dictionaryLanguages(ui())
assert(#languages > 5, "dictionary languages should be listed, found " .. #languages)
Kit.push(Settings.dictionariesPage(shell))
wait(0.5)
shot("settings_dictionaries")
Kit.pop()

-- Kindle Store books that can't be opened are counted and explained, not just missing.
local Books = require("khomeui_books")
local expect = tonumber(os.getenv("KHOME_EXPECT_KINDLE_STORE") or "")
if expect then
    assert(Books.Library.kindle_store == expect,
        "expected " .. expect .. " Kindle Store books, counted " .. tostring(Books.Library.kindle_store))
    shell:showTab("library")
    wait(0.5)
    shot("library_kindle_store_note")
    Kit.push(Settings.storagePage(shell))
    wait(0.5)
    shot("settings_storage_kindle_store")
    Kit.pop()
end

-- Sleep-screen pictures (no network here: the gallery itself is checked by hand with a key).
local sleep_dir = os.getenv("KHOME_SLEEP_DIR")
if sleep_dir then
    local Sleep = require("khomeui_sleeppics")
    local Pics = require("khome_sleeppics")
    assert(Pics.dir() == sleep_dir)
    assert(#Pics.list() >= 1, "put at least one picture in KHOME_SLEEP_DIR")
    Pics.use()
    Kit.push(Settings.sleepPage(shell))
    wait(0.5)
    shot("settings_sleep_with_pictures")
    Kit.push(Sleep.myPicturesPage())
    wait(1)
    shot("sleep_my_pictures")
    Kit.pop()
    Kit.push(Sleep.keyPage())
    wait(0.5)
    shot("sleep_readerbackdrop_key")
    Kit.pop()
    Kit.pop()
    local columns, rows = Sleep.gridFor(1236, 1300)
    assert(columns == 3 and rows >= 2, "a Paperwhite shows three pictures across")
    G_reader_settings:saveSetting("screensaver_type", "disable")
end

local Apps = require("khomeui_apps")
Kit.push(Apps.addonsPage())
wait(0.5)
shot("apps_addons")
Kit.pop()
local addons = Apps.addons()
assert(#addons > 5, "add-ons should be listed")
for _, addon in ipairs(addons) do
    if addon.name == "khomeui" then assert(addon.own, "khome's own parts can't be turned off here") end
end

local Store = require("khomeui_store")
local catalogs = Store.catalogs(shell)
assert(#catalogs >= 1, "the Store should list free libraries")
for _, catalog in ipairs(catalogs) do
    assert(not catalog.url:find("ebooks.com", 1, true) or catalog.url:find("standardebooks", 1, true), "only free libraries belong in the Store")
end
io.stdout:write("khome-emu: sections ok\n")
