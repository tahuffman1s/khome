--[[
The Apps tab with apps from the Kindle's package manager (KPM), against a stand-in
database, since the emulator has no KPM. Run through the wrapper, which builds it:

    sh tools/khome-tests/emu_kpm.sh [-o outdir]
--]]
wait(2)
local Kit = require("khomekit")
local Apps = require("khomeui_apps")
local KPM = require("khome_kpm")
local shell = require("khomeui_shell")

assert(KPM.isInstalled(), "the stand-in kpm should be found")
local list = assert(KPM.list())
assert(#list == 4, "expected four packages, found " .. #list)

shell:showTab("apps")
wait(0.5)
shot("apps_with_kpm")

local by_id = {}
for _, pkg in ipairs(list) do by_id[pkg.id] = pkg end
assert(Apps.packageState(by_id.kterm) == "Update ready")
assert(Apps.packageState(by_id.koreader) == "Part of khome")
assert(Apps.packageState(by_id.jobman) == "Not installed")
assert(Apps.packageState(by_id.mytool) == "Installed")

for _, id in ipairs({ "kterm", "jobman", "koreader" }) do
    Kit.push(Apps.packagePage(shell, by_id[id]))
    wait(0.5)
    shot("apps_kpm_" .. id)
    Kit.pop()
    wait(0.2)
end

-- Installing runs the real command in the background and reports what it said.
ui().khome:installPackage(by_id.jobman, "Installing")
wait(3)
shot("apps_kpm_install_result")
local calls = io.open(os.getenv("KHOME_KPM_CALLS"), "r")
local said = calls and calls:read("*a") or ""
if calls then calls:close() end
assert(said:find("-y install jobman", 1, true), "kpm should have been asked to install jobman, got: " .. said)
io.stdout:write("khome-emu: kpm ok\n")
