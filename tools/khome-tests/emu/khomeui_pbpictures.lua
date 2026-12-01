--[[
The Sleep pictures app as a PocketBook shows it (asleep, switched off, starting), against
fake PocketBook folders: see the KHOME_PB_* variables in khome_pblogos.lua.
--]]
local function load_helpers()
    local dir = os.getenv("KHOME_EMU_SCRIPT"):match("(.*)/")
    local chunk = assert(loadfile(dir .. "/khomeui_common.lua"))
    setfenv(chunk, getfenv(2))
    return chunk()
end
local H = load_helpers().start()
local Kit = H.Kit
local Sleep = require("khomeui_sleeppics")
local Logos = require("khome_pblogos")
-- a picture to choose
local Blitbuffer = require("ffi/blitbuffer")
local bb = Blitbuffer.new(600, 800, Blitbuffer.TYPE_BB8)
bb:fill(Blitbuffer.COLOR_WHITE)
bb:paintRect(100, 200, 400, 400, Blitbuffer.COLOR_BLACK)
bb:writePNG(os.getenv("KHOME_SLEEP_DIR") .. "/square.png")
bb:free()
assert(Sleep.appAvailable(), "the app should be offered")
Kit.push(Sleep.appPage())
wait(1)
shot("pbpics_1_app")
assert(Logos.use("sleep", os.getenv("KHOME_SLEEP_DIR") .. "/square.png"))
Kit.pop()
Kit.push(Sleep.appPage())
wait(1)
shot("pbpics_2_after")
print("KHOME_PBPICS_OK")
quit()
