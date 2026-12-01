--[[
The Buttons app: its tile on the Apps tab, the list of buttons, one button's page,
and a choice made there showing up in the list.

    tools/khome-tests/emu.sh -W 825 -H 1200 -D 150 -e KHOME_PLATFORM=pocketbook \
        -o /tmp/buttons-shots tools/khome-tests/emu/khomeui_buttons.lua <library folder>
--]]
local function load_helpers()
    local dir = os.getenv("KHOME_EMU_SCRIPT"):match("(.*)/")
    local chunk = assert(loadfile(dir .. "/khomeui_common.lua"))
    setfenv(chunk, getfenv(2))
    return chunk()
end
local H = load_helpers().start()
local Kit, shell = H.Kit, H.shell
local Buttons = require("khome_buttons")
local ButtonsApp = require("khomeui_buttons")
G_reader_settings:delSetting(Buttons.SETTING)

shell:showTab("apps")
wait(0.8)
shot("buttons_1_apps")
local list = Buttons.buttons()
assert(#list >= 1, "the emulator should list some buttons")
Kit.push(ButtonsApp.page())
wait(0.8)
shot("buttons_2_list")
Buttons.set(list[1].key, "book", "double", "sleep")
Buttons.set(list[1].key, "home", "hold", "quick")
Kit.push(ButtonsApp.buttonPage(list[1]))
wait(0.8)
shot("buttons_3_button")
Kit.pop()
wait(0.5)
Kit.pop()
Kit.push(ButtonsApp.page())
wait(0.8)
shot("buttons_4_list_changed")
assert(ButtonsApp.summary(list[1]):find("Sleep"), "the summary should name the new action")
G_reader_settings:delSetting(Buttons.SETTING)
print("KHOME_BUTTONS_OK")
quit()
