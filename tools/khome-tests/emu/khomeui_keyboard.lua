--[[
khome's on-screen keyboard in a text box: typing as a finger does (down, then up),
Shift, symbols, the other characters of a held key. A screenshot of each.

    tools/khome-tests/emu.sh -o /tmp/khomeui-shots tools/khome-tests/emu/khomeui_keyboard.lua <library folder>

Also run with -W 825 -H 1200 -D 150 (a PocketBook InkPad Lite).
--]]
local function load_helpers()
    local dir = os.getenv("KHOME_EMU_HELPERS") or "../../tools/khome-tests/emu"
    local chunk = assert(loadfile(dir .. "/khomeui_common.lua"))
    setfenv(chunk, getfenv(2))
    return chunk()
end
local H = load_helpers().start()
local Kit = H.Kit
local Device = require("device")
local Event = require("ui/event")
local Geom = require("ui/geometry")
local UIManager = require("ui/uimanager")
local time = require("ui/time")

local function check(what, ok)
    print("khome-emu: " .. (ok and "ok   " or "FAIL ") .. what)
    if not ok then error(what) end
end

-- The emulator has a keyboard of its own (the computer's), so KOReader keeps the
-- on-screen one away unless told otherwise. A Kindle has none.
G_reader_settings:makeTrue("virtual_keyboard_enabled")
G_reader_settings:saveSetting("keyboard_layout", "en")

local done
local dialog = Kit.input{ title = "Name of the list", hint = "A name", on_done = function(text) done = text end }
wait(0.8)
local kb = dialog._input_widget.keyboard
check("the text box has khome's keyboard", kb.Layout ~= nil and kb:isVisible())
check("it is the top of the screen's stack", UIManager:getTopmostVisibleWidget() == kb)
shot("keyboard_1_letters")

local function gesture(kind, x, y)
    UIManager:sendEvent(Event:new("Gesture", { ges = kind, pos = Geom:new{ x = x, y = y, w = 0, h = 0 }, time = time.now() }))
end
local function centre(label)
    local r = assert(kb:findKey(label), "no key " .. label)
    return r.x + r.w / 2, r.y + r.h / 2
end
-- A finger: down, and up a moment later.
local function finger(label)
    local x, y = centre(label)
    gesture("touch", x, y)
    wait(0.05)
    gesture("tap", x, y)
end

-- Every key is big enough for a finger: 9 mm wide at least, on this screen.
local narrowest = math.huge
for _, row in ipairs(kb.layer.rows) do
    for _, k in ipairs(row) do narrowest = math.min(narrowest, k.w, k.h) end
end
check("the smallest key is " .. narrowest .. " px, 9 mm is " .. Kit.mm(9), narrowest >= Kit.mm(9) - 1)

finger(kb.SHIFT)
shot("keyboard_2_shift")
for _, label in ipairs{ "M", "y", " ", "l", "i", "s", "t" } do finger(label) end
check("typed “My list” (got “" .. dialog:getInputText() .. "”)", dialog:getInputText() == "My list")

-- A pressed key is black while the finger is on it.
local x, y = centre("s")
gesture("touch", x, y)
UIManager:forceRePaint()
Device.screen:shot((os.getenv("KHOME_EMU_OUT") or ".") .. "/keyboard_3_pressed.png")
print("khome-emu: wrote keyboard_3_pressed.png")
gesture("tap", x, y)
wait(0.4)
check("it typed once", dialog:getInputText() == "My lists")

-- Two thumbs: the second lands before the first has left.
local ax, ay = centre("o")
local bx, by = centre("k")
gesture("touch", ax, ay)
gesture("touch", bx, by)
gesture("tap", ax, ay)
gesture("tap", bx, by)
check("two fingers down at once are two letters", dialog:getInputText() == "My listsok")
finger(kb.BACKSPACE) finger(kb.BACKSPACE) finger(kb.BACKSPACE)
check("Backspace deletes", dialog:getInputText() == "My list")

finger("⌥")
wait(0.3)
check("symbols and digits", kb.symbolmode)
shot("keyboard_4_symbols")
finger("2")
finger("⌥")
wait(0.3)

-- Hold "e": its other characters; the one picked replaces the "e".
finger(" ")
x, y = centre("e")
gesture("touch", x, y)
gesture("hold", x, y)
wait(0.5)
check("holding a key shows its other characters", kb.popup ~= nil)
shot("keyboard_5_held")
gesture("hold_release", x, y)
local cell
for _, c in ipairs(kb.popup.cells) do
    if c.item.key == "é" then cell = c end
end
x, y = kb.popup.dimen.x + cell.x + cell.w / 2, kb.popup.dimen.y + cell.y + cell.h / 2
gesture("touch", x, y)
gesture("tap", x, y)
wait(0.5)
check("the one picked takes the place of the one typed (got “" .. dialog:getInputText() .. "”)",
    dialog:getInputText() == "My list2 é" and kb.popup == nil)
shot("keyboard_6_picked")

-- Enter is OK.
finger("⮠")
wait(0.8)
check("Enter finishes (got “" .. tostring(done) .. "”)", done == "My list2 é")
check("the keyboard is gone", not kb:isVisible())
shot("keyboard_7_closed")

-- A box for a number starts on the digits.
dialog = Kit.input{ title = "Minutes", number = true }
wait(0.8)
kb = dialog._input_widget.keyboard
check("a box for numbers starts on digits", kb.symbolmode)
finger("4") finger("5")
check("typed 45", dialog:getInputText() == "45")
shot("keyboard_8_number")
UIManager:close(dialog)
wait(0.5)
