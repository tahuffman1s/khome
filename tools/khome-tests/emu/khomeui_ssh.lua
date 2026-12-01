--[[
Remote access (SSH): the row in Apps and tools, turning it on and off by tapping, a key
file found on the storage and added, and a key removed.

The emulator has no dropbear, so the script puts a stand-in in KHOME_SSH_DIR (it leaves
a process running and writes its pid, like dropbear does), and a key file in KHOME_US.

    mkdir -p /tmp/ssh-emu/bin /tmp/ssh-emu/us
    tools/khome-tests/emu.sh -o /tmp/ssh-shots -e KHOME_SSH_DIR=/tmp/ssh-emu/bin \
        -e KHOME_SSH_PIDFILE=/tmp/ssh-emu/dropbear.pid -e KHOME_US=/tmp/ssh-emu/us \
        tools/khome-tests/emu/khomeui_ssh.lua <library folder>

Add -W 825 -H 1200 -D 150 -e KHOME_PLATFORM=pocketbook to see it as a PocketBook does.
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
local us = assert(os.getenv("KHOME_US"), "set KHOME_US")
local function write(path, data)
    local f = assert(io.open(path, "w"))
    f:write(data)
    f:close()
end
write(bin .. "/dropbear", [[#!/bin/sh
while [ $# -gt 0 ]; do [ "$1" = -P ] && pf=$2; shift; done
sleep 600 >/dev/null 2>&1 &
echo $! > "$pf"
]])
os.execute("chmod +x '" .. bin .. "/dropbear'")
os.execute("rm -rf '" .. bin .. "/settings'")
write(us .. "/laptop.pub", "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIGxkZXZpY2VrZXlvbmVmb3J0ZXN0c29ubHk1 me@laptop\n")

local SSH = require("khome_ssh")
local Apps = require("khomeui_apps")
local Settings = require("khomeui_settings")
SSH.stop()
assert(Apps.remoteAccessAvailable(), "remote access should be offered when the program is there")

-- The row in Apps and tools.
shell:showTab("settings")
wait(0.5)
Kit.push(Settings.toolsPage(shell))
wait(0.5)
shot("ssh_1_tools")
local function rowTitled(title)
    local found = H.find(shell[1], function(w)
        return type(rawget(w, "spec")) == "table" and w.spec.title == title and w.dimen ~= nil
    end)
    return assert(found[1], "no row titled " .. title)
end
tap(H.centre(rowTitled("Remote access (SSH)")))
wait(0.8)
shot("ssh_2_off")
assert(not SSH.isRunning(), "it starts off")

-- Turn it on by tapping, then add the key that was found.
tap(H.centre(rowTitled("Remote access")))
wait(1)
assert(SSH.isRunning(), "tapping the switch should start the server")
shot("ssh_3_on_no_keys")
tap(H.centre(rowTitled('Add the key in "laptop.pub"')))
wait(0.8)
assert(#SSH.keys() == 1, "the key should now be allowed")
shot("ssh_4_key_added")

-- Remove it again (with the question first).
tap(H.centre(rowTitled("me@laptop")))
wait(0.8)
shot("ssh_5_remove_question")
local ok_button = H.find(require("ui/uimanager")._window_stack[#require("ui/uimanager")._window_stack].widget, function(w)
    return rawget(w, "text") == "Remove" and rawget(w, "on_tap") ~= nil and w.dimen ~= nil
end)
assert(ok_button[1], "the question should have a Remove button")
tap(H.centre(ok_button[1]))
wait(0.8)
assert(#SSH.keys() == 0, "the key should be gone")

-- And off.
tap(H.centre(rowTitled("Remote access")))
wait(1)
assert(not SSH.isRunning(), "tapping the switch again should stop the server")
shot("ssh_6_off_again")
print("KHOME_SSH_OK")
quit()
