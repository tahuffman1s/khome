--[[
The Apps tab's apps and the store, against the real khome-apps repository (needs the
internet): the tiles, Get apps, installing an app, opening it, removing it.

    tools/khome-tests/emu.sh -e KHOME_APPS_DIR=/tmp/khome-apps-test -o /tmp/store-shots \
        tools/khome-tests/emu/khomeui_appstore.lua <library folder>
--]]
local function load_helpers()
    local dir = os.getenv("KHOME_EMU_SCRIPT"):match("(.*)/")
    local chunk = assert(loadfile(dir .. "/khomeui_common.lua"))
    setfenv(chunk, getfenv(2))
    return chunk()
end
local H = load_helpers().start()
local Kit, shell = H.Kit, H.shell
local KApps = require("khome_apps")
local Store = require("khome_appstore")
local AppStore = require("khomeui_appstore")
assert(os.getenv("KHOME_APPS_DIR"), "set KHOME_APPS_DIR to an empty folder")
Store.remove("sysinfo")

local builtin = KApps.list(shell)
assert(#builtin >= 3, "built-in apps should be listed, found " .. #builtin)
shell:showTab("apps")
wait(0.8)
shot("store_1_apps")

local page = AppStore.page(shell)
Kit.push(page)
local waited = 0
local catalog
Store.catalog(function(c) catalog = c end, true)
while not catalog and waited < 40 do wait(1) waited = waited + 1 end
assert(catalog, "the catalog should arrive")
assert(not catalog.repos[1].error, "khome's own repository should answer: " .. tostring(catalog.repos[1].error))
local entry
for _, e in ipairs(catalog.repos[1].apps) do if e.id == "sysinfo" then entry = e end end
assert(entry, "Device status should be offered")
wait(2)
page:update()
wait(0.5)
shot("store_2_get_apps")

Kit.push(AppStore.appPage(shell, entry))
wait(0.8)
shot("store_3_app")
local done
Store.install(entry, function(ok, why) done = { ok, why } end)
waited = 0
while not done and waited < 40 do wait(1) waited = waited + 1 end
assert(done and done[1], "install should work: " .. tostring(done and done[2]))
assert(KApps.get("sysinfo"), "the app should be installed")
Kit.pop()
wait(0.3)
Kit.pop()
shell:updateTop()
wait(0.8)
shot("store_4_apps_with_new")
assert(KApps.open(KApps.get("sysinfo"), shell), "the app should open")
wait(1)
shot("store_5_app_open")
Kit.pop()
assert(Store.remove("sysinfo"))
print("KHOME_STORE_OK")
quit()
