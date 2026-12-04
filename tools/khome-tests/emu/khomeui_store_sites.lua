--[[
The Store tab's websites: the ones the reader added, what a long press offers, and
what is said when a website can't be opened. A screenshot of each.

    tools/khome-tests/emu.sh -o /tmp/khomeui-shots tools/khome-tests/emu/khomeui_store_sites.lua <library folder>

No app but khome's own is there in this run (KHOME_APPS_DIR isn't set), so the Browser
app is missing: opening a website through it is walked in the khome-apps repository
(tools/tests/browser_emu.sh).
--]]
local function load_helpers()
    local dir = os.getenv("KHOME_EMU_HELPERS") or "../../tools/khome-tests/emu"
    local chunk = assert(loadfile(dir .. "/khomeui_common.lua"))
    setfenv(chunk, getfenv(2))
    return chunk()
end
local H = load_helpers().start()
local Kit, shell = H.Kit, H.shell
local Store = require("khomeui_store")
local Sites = assert(Store.sitesOf(shell), "the store add-on should be on")

G_reader_settings:delSetting("khome_store_sites")

-- A painted row of the Store tab with this title; turns pages until it is found.
local function row(title)
    for _ = 1, 5 do
        local found = H.find(shell, function(w)
            return type(w.spec) == "table" and w.dimen and w.spec.title == title
        end)
        if found[1] then return found[1] end
        swipe("west")
        wait(0.5)
    end
    error("no row “" .. title .. "” on the Store tab")
end

shell:showTab("store")
wait(0.5)
row("Add a website")
shot("store_sites_1_none")

-- Add one by typing its address
tap(H.centre(row("Add a website")))
wait(0.8)
local stack = require("ui/uimanager")._window_stack
local dialog = stack[#stack].widget
assert(dialog.setInputText, "the keyboard should be up")
shot("store_sites_2_typing")
dialog:setInputText("www.example.org/books")
dialog.buttons[1][2].callback()
wait(0.8)
assert(#Sites.list() == 1 and Sites.list()[1].url == "https://www.example.org/books", "the website should be added")

assert(Sites.add("shop.example.com", "A shop with a rather long name to see how it wraps"))
assert(Sites.add("example.net/opds", "A catalog"))
shell:updateTab("store")
wait(0.5)
row("example.org")
shot("store_sites_3_some")

-- A long press: open, rename, show the address, remove
hold(H.centre(row("example.org")))
wait(0.5)
assert(#Kit._panels == 1, "a long press should offer choices")
shot("store_sites_4_choices")
H.closePanels()

-- No Browser app here: a tap says so and says where to get it
assert(select(2, Store.siteOpener(shell, Sites.list()[1])) == "no_browser", "the Browser app shouldn't be here")
tap(H.centre(row("example.org")))
wait(0.5)
assert(#Kit._panels == 1, "a website that can't be opened should say why")
shot("store_sites_5_no_browser")
H.closePanels()

-- A book catalog doesn't need the Browser app
assert(Store.siteOpener(shell, Sites.list()[3]) == "catalog", "a catalog opens in the catalog browser")

-- Remove one
Store.siteChoices(shell, Sites.list()[2])
wait(0.5)
local panels = Kit._panels
local remove = H.find(panels[#panels], function(w) return w.text == "Remove from the Store" and w.on_tap and w.dimen end)
tap(H.centre(assert(remove[1], "no Remove button")))
wait(0.5)
shot("store_sites_6_remove")
panels = Kit._panels
local yes = H.find(panels[#panels], function(w) return w.text == "Remove" and w.on_tap and w.dimen end)
tap(H.centre(assert(yes[1], "no button to confirm")))
wait(0.5)
assert(#Sites.list() == 2, "the website should be removed")
shot("store_sites_7_removed")

G_reader_settings:delSetting("khome_store_sites")
print("khomeui_store_sites: all steps passed")
