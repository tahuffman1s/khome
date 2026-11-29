--[[
Walks khome's interface as it is on a PocketBook: every tab, every Settings page and
the first-start steps, with a screenshot of each. Fails if anything on the way still
says "Kindle", shows something only a Kindle has, or can't be built.

    tools/khome-tests/emu.sh -W 825 -H 1200 -D 150 -o <outdir> \
        -e KHOME_PLATFORM=pocketbook -e KHOME_LIBRARY_DIR=<books> \
        tools/khome-tests/emu/khomeui_pocketbook.lua <books>

    (825x1200 at 150 dpi is an InkPad Lite.)

    Add -e KHOME_US=<dir> -e KHOME_KOREADER_DIR=<dir>/applications/koreader, with
    khome/boot-forwarder.sh in that folder, to also try "Start khome when the
    PocketBook starts" against that fake storage.
--]]
wait(2)
assert(os.getenv("KHOME_PLATFORM") == "pocketbook", "run this with -e KHOME_PLATFORM=pocketbook")
local Kit = require("khomekit")
local UIManager = require("ui/uimanager")
local shell = ui().khomeui and ui().khomeui.shell or require("khomeui_shell")
assert(shell and shell.showTab, "the khome shell is not on screen")
assert(Kit.deviceIs("pocketbook"))
assert(Kit.deviceText("About this Kindle") == "About this PocketBook")

-- Every piece of text in a widget and everything inside it.
local function texts(widget, out, seen, depth)
    out, seen, depth = out or {}, seen or {}, depth or 0
    if type(widget) ~= "table" or seen[widget] or depth > 40 then return out end
    seen[widget] = true
    if type(rawget(widget, "text")) == "string" then out[#out + 1] = widget.text end
    for key, child in pairs(widget) do
        if type(child) == "table" and (type(key) == "number" or key == "widget" or key == "rows"
            or key == "content" or key == "body" or key == "label" or key == "list") then
            texts(child, out, seen, depth + 1)
        end
    end
    return out
end

-- Words that must not reach a PocketBook's screen.
local FORBIDDEN = { "Kindle", "Amazon", "Jobman", "KPM", "Recovery", "jailbr" }
local checked = 0
local function check(where, widget)
    for _, text in ipairs(texts(widget)) do
        checked = checked + 1
        for _, word in ipairs(FORBIDDEN) do
            assert(not text:find(word, 1, true), where .. ' says "' .. word .. '": ' .. text)
        end
    end
end
local function checkScreen(where)
    for _, window in ipairs(UIManager._window_stack) do check(where, window.widget) end
end

for _, tab in ipairs({ "home", "library", "store", "apps", "settings" }) do
    shell:showTab(tab)
    wait(0.7)
    shot("pb_tab_" .. tab)
    checkScreen("the " .. tab .. " tab")
end

local Settings = require("khomeui_settings")
local sections = Settings.sections()
local ids = {}
for _, section in ipairs(sections) do ids[#ids + 1] = section.id end
assert(table.concat(ids, " ") == "wifi display reading storage battery about updates backup tools power",
    "unexpected Settings sections on a PocketBook: " .. table.concat(ids, " "))
for _, section in ipairs(sections) do
    check("the Settings list", { text = section.title })
    check("the Settings list", { text = section.subtitle })
    local page = section.page(shell)
    Kit.push(page)
    wait(1.5)
    shot("pb_settings_" .. section.id)
    checkScreen("Settings, " .. section.id)
    Kit.pop()
    wait(0.3)
end

-- What the PocketBook keeps for itself is said, not offered.
local function pageTexts(page)
    Kit.push(page)
    wait(0.5)
    local found = {}
    for _, window in ipairs(UIManager._window_stack) do texts(window.widget, found) end
    Kit.pop()
    wait(0.2)
    return table.concat(found, "\n")
end
local display = pageTexts(Settings.displayPage(shell))
assert(display:find("PocketBook's own settings", 1, true), "Display should say where the clock is set")
assert(not display:find("Time zone", 1, true), "no time zone choice on a PocketBook")
local updates = pageTexts(Settings.updatesPage(shell))
assert(not updates:find("software updates", 1, true), "nothing about the maker's updates on a PocketBook")
local power = pageTexts(Settings.powerPage(shell))
assert(power:find("Restart khome", 1, true))

-- About: the device is described as a PocketBook.
local System = require("khome_system")
assert(System.prettyModel("PB970") == "PocketBook InkPad Lite")
assert(System.about()[1].title == "This PocketBook")

-- The first start: no time zone to choose, and the way back is the PocketBook's own screen.
local FirstRun = require("khomeui_firstrun")
local wizard = FirstRun.start(shell)
wait(0.5)
for index = 1, #FirstRun.STEPS do
    if index > 1 then
        wizard:show(index)
        wait(0.5)
    end
    shot("pb_welcome_" .. index .. "_" .. FirstRun.STEPS[index])
    checkScreen("the welcome, step " .. FirstRun.STEPS[index])
end
wizard:finish()
wait(0.5)

-- Starting with the PocketBook, against a fake storage.
local engine = os.getenv("KHOME_KOREADER_DIR")
if engine then
    local lfs = require("libs/libkoreader-lfs")
    local slot = os.getenv("KHOME_US") .. "/system/bin/bookshelf.app"
    assert(System.startsAtBoot() == "off", "expected the switch to be there and off, got " .. System.startsAtBoot())
    Kit.push(Settings.toolsPage(shell))
    wait(0.5)
    shot("pb_tools_boot_off")
    checkScreen("Apps and tools")
    Kit.pop()
    assert(pageTexts(Settings.toolsPage(shell)):find("Start khome when the PocketBook starts", 1, true))
    assert(System.setStartsAtBoot(true))
    assert(lfs.attributes(slot, "mode") == "file", "the forwarder should be in the firmware's slot")
    assert(System.startsAtBoot() == "on")
    Kit.push(Settings.aboutPage())
    wait(0.5)
    shot("pb_about_boot_on")
    Kit.pop()
    assert(System.setStartsAtBoot(false))
    assert(lfs.attributes(slot, "mode") == nil, "turning it off takes the forwarder away")
    io.stdout:write("khome-emu: start-with-the-PocketBook switch ok\n")
else
    assert(System.startsAtBoot() == "not_installed")
end

assert(checked > 100, "expected to read a lot of text, read " .. checked)
io.stdout:write("khome-emu: pocketbook ok (", checked, " pieces of text read)\n")
