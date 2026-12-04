--[[
Debug mode: its screen, the switch for showing the screen in a browser, and that page
used for real over loopback (curl plays the browser): refused without the key, a
picture of the screen with it, a tap passed on.

The emulator has no dropbear, so the script puts a stand-in in KHOME_SSH_DIR.

    mkdir -p /tmp/debug-emu/bin /tmp/debug-emu/us /tmp/debug-emu/debug
    tools/khome-tests/emu.sh -o /tmp/debug-shots -e KHOME_SSH_DIR=/tmp/debug-emu/bin \
        -e KHOME_SSH_PIDFILE=/tmp/debug-emu/dropbear.pid -e KHOME_US=/tmp/debug-emu/us \
        -e KHOME_DEBUG_DIR=/tmp/debug-emu/debug \
        tools/khome-tests/emu/khomeui_debug.lua <library folder>
--]]
local function load_helpers()
    local dir = os.getenv("KHOME_EMU_SCRIPT"):match("(.*)/")
    local chunk = assert(loadfile(dir .. "/khomeui_common.lua"))
    setfenv(chunk, getfenv(2))
    return chunk()
end
local H = load_helpers().start()
local Kit, shell = H.Kit, H.shell

local bin = assert(os.getenv("KHOME_SSH_DIR"), "set KHOME_SSH_DIR")
local out = assert(os.getenv("KHOME_EMU_OUT"))
local f = assert(io.open(bin .. "/dropbear", "w"))
f:write([[#!/bin/sh
while [ $# -gt 0 ]; do [ "$1" = -P ] && pf=$2; shift; done
sleep 600 >/dev/null 2>&1 &
echo $! > "$pf"
]])
f:close()
os.execute("chmod +x '" .. bin .. "/dropbear'")

local SSH = require("khome_ssh")
local Debug = require("khome_debug")
local View = require("khome_view")
local Apps = require("khomeui_apps")
SSH.stop()
Debug.setEnabled(false)
View.setWanted(false)

local function rowTitled(title)
    local found = H.find(shell[1], function(w)
        return type(rawget(w, "spec")) == "table" and w.spec.title == title and w.dimen ~= nil
    end)
    return found[1]
end
local function read(path)
    local file = io.open(path, "rb")
    if not file then return nil end
    local data = file:read("*a")
    file:close()
    return data
end
-- curl must not be waited for: the page is served by this very program.
local function curl(name, args)
    os.remove(out .. "/" .. name)
    os.execute(string.format("curl -s --max-time 10 -o '%s/%s' -w '%%{http_code}' %s > '%s/%s.code' 2>/dev/null &", out, name, args, out, name))
    for _ = 1, 40 do
        wait(0.25)
        local code = read(out .. "/" .. name .. ".code")
        if code and #code == 3 then return tonumber(code), read(out .. "/" .. name) end
    end
    error("no answer for " .. name)
end

shell:showTab("settings")
wait(0.5)
Kit.push(Apps.debugPage())
wait(0.5)
assert(rowTitled("Debug mode"), "the Debug mode switch")
assert(not rowTitled("Show the screen in a browser"), "the browser switch isn't offered while Debug mode is off")
shot("debug_1_off")

tap(H.centre(rowTitled("Debug mode")))
wait(1)
assert(Debug.enabled(), "tapping should turn Debug mode on")
assert(rowTitled("Show the screen in a browser"), "the browser switch appears with Debug mode")
assert(not View.isRunning(), "the page starts off")
shot("debug_2_on")

tap(H.centre(rowTitled("Show the screen in a browser")))
wait(1)
assert(View.isRunning(), "tapping should start the page")
shot("debug_3_browser_on")
local base = "http://127.0.0.1:" .. View.port()
local key = View.key()
assert(read(Debug.dir() .. "/view-address"):find("?k=" .. key, 1, true), "the address is in Debug mode's folder")

assert(curl("view_nokey.txt", "'" .. base .. "/shot'") == 403, "no key, no picture")
local code, page = curl("view_page.html", "'" .. base .. "/?k=" .. key .. "'")
assert(code == 200 and page == View.PAGE, "the page")
local png
code, png = curl("view_screen.png", "'" .. base .. "/shot?k=" .. key .. "'")
assert(code == 200 and png:sub(1, 8) == "\137PNG\r\n\26\n", "a picture of the screen")

-- A click on the page's picture, where the browser switch is: it turns the page off.
local x, y = H.centre(rowTitled("Show the screen in a browser"))
local Screen = require("device").screen
code = curl("view_tap.txt", string.format("-X POST '%s/act?k=%s&kind=tap&x=%.4f&y=%.4f'", base, key, x / Screen:getWidth(), y / Screen:getHeight()))
assert(code == 200, "a tap is taken")
wait(1)
assert(not View.isRunning(), "the tap from the browser reached the switch")
assert(not read(Debug.dir() .. "/view-address"), "the address is gone with the page")

-- On again, then Debug mode off takes the page with it, and the switch stays on for next time.
tap(H.centre(rowTitled("Show the screen in a browser")))
wait(1)
assert(View.isRunning())
tap(H.centre(rowTitled("Debug mode")))
wait(1)
assert(not Debug.enabled() and not View.isRunning(), "Debug mode off stops the page")
assert(not rowTitled("Show the screen in a browser"))
shot("debug_4_off_again")
View.setWanted(false)
print("KHOME_DEBUG_OK")
quit()
