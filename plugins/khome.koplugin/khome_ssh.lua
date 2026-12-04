--[[
Remote access: a small SSH server (dropbear, the one KOReader ships) that lets someone
log in to the device from a computer on the same Wi-Fi. Logging in takes a key; there
is no password to guess (a PocketBook has no private place to keep one, and the
Kindle's root password is not something khome hands out).

    local SSH = require("khome_ssh")
    SSH.available()            -- is the server program here?
    SSH.isRunning()
    SSH.start()                -- true, or false, a sentence and (maybe) what to do
    SSH.stop()
    SSH.port()                 -- 2222 unless KOReader's SSH add-on was set otherwise;
                               --   22 in root mode
    SSH.user()                 -- the name to log in as ("root" on a Kindle and in root mode)
    SSH.rootMode()             -- a rooted PocketBook with "Allow terminals" on
    SSH.keys()                 -- { { type, blob, comment, label }, ... } allowed to log in
    SSH.keyFiles()             -- { { path, name, new = n }, ... } key files waiting on the storage
    SSH.addKeyFile(path)       -- number of keys added, or nil and a sentence
    SSH.removeKey(blob)
    SSH.autostart(), SSH.setAutostart(on), SSH.startIfWanted()

It shares its files with KOReader's own SSH add-on (plugins/SSH.koplugin): the same
program, the same pid file, the same list of keys (settings/SSH/authorized_keys, which
KOReader's patched dropbear reads relative to its folder) and the same host keys, so
the two never disagree about whether the server is on or who may log in. khome always
starts it with keys only (-s).

Paths can be overridden for tests: KHOME_SSH_DIR (the folder with the dropbear
program, default the current folder, which is KOReader's), KHOME_SSH_PIDFILE.
--]]

local C = require("khome_common")
local Platform = require("khome_platform")
local lfs = require("libs/libkoreader-lfs")
local logger = require("logger")
local util = require("util")
local usleep = require("ffi/util").usleep
local _ = require("gettext")

local SSH = {}

SSH.DEFAULT_PORT = 2222
SSH.MAX_KEY_FILE = 16 * 1024

-- Key types dropbear understands. DSA is left out: dropbear no longer accepts it.
SSH.KEY_TYPES = {
    ["ssh-ed25519"] = true,
    ["ssh-rsa"] = true,
    ["ecdsa-sha2-nistp256"] = true,
    ["ecdsa-sha2-nistp384"] = true,
    ["ecdsa-sha2-nistp521"] = true,
    ["sk-ssh-ed25519@openssh.com"] = true,
    ["sk-ecdsa-sha2-nistp256@openssh.com"] = true,
}

local function dir()
    return os.getenv("KHOME_SSH_DIR") or lfs.currentdir() or "."
end

function SSH.pidFile()
    return os.getenv("KHOME_SSH_PIDFILE") or "/tmp/dropbear_koreader.pid"
end

function SSH.keysDir() return dir() .. "/settings/SSH" end
function SSH.keysFile() return SSH.keysDir() .. "/authorized_keys" end

function SSH.available()
    return C.exists(dir() .. "/dropbear")
end

--[[
Root mode: on a rooted PocketBook where the owner turned on "Allow terminals"
(khome_pbterminals), the server is started through the jailbreak's su, so it runs as
root and listens on the usual port 22 (khome itself runs as "reader", which can do
neither). Otherwise it runs as khome's own user, on 2222.
--]]
function SSH.rootMode()
    local Terms = require("khome_pbterminals")
    return Terms.offered() and Terms.enabled()
end

local function su()
    return os.getenv("KHOME_PB_SU") or "/mnt/secure/su"
end

-- A shell command as root through the jailbreak's su (root mode only).
local function asRoot(cmd)
    return string.format("%s /bin/sh -c %s", C.shellQuote(su()), C.shellQuote(cmd))
end

function SSH.port()
    if SSH.rootMode() then return 22 end
    local port = tonumber(G_reader_settings and G_reader_settings:readSetting("SSH_port"))
    if port and port >= 1 and port <= 65535 and port == math.floor(port) then return port end
    return SSH.DEFAULT_PORT
end

--- The name to log in as: the server can only let in the user it runs as.
-- Asked of the system, not the environment: a PocketBook starts khome as "reader" with
-- USER still saying "root".
function SSH.user()
    if SSH.rootMode() then return "root" end
    local name = C.popen("id -un"):match("^([%w_%.%-]+)")
    if not name then
        name = os.getenv("LOGNAME") or os.getenv("USER")
        if not (name and name:match("^[%w_%.%-]+$")) then name = nil end
    end
    return name or "root"
end

-- --------------------------------------------------------------------------
-- Running

local function pid()
    local n = tonumber((C.readFirstLine(SSH.pidFile()) or ""):match("^%s*(%d+)"))
    if n and n > 1 then return n end
    return nil
end

-- A process that has ended but not been reaped yet (a zombie, state Z or X) still has
-- its /proc entry; it counts as gone. That happens when nothing reaps orphans, as in a
-- container whose first process isn't an init.
local function alive(p)
    if p == nil then return false end
    local stat = C.readFirstLine("/proc/" .. p .. "/stat")
    if not stat then return false end
    local state = stat:match("%)%s+(%a)")
    return state ~= "Z" and state ~= "X"
end

function SSH.isRunning()
    return alive(pid())
end

-- Is something already listening on this TCP port? (/proc/net/tcp and tcp6: the local
-- address ends in the port in hex, state 0A is LISTEN.)
function SSH.portBusy(port, files)
    local hex = string.format(":%04X", port)
    for _i, file in ipairs(files or { "/proc/net/tcp", "/proc/net/tcp6" }) do
        for line in (C.readAll(file) or ""):gmatch("[^\n]+") do
            local addr, state = line:match("^%s*%d+:%s+(%S+)%s+%S+%s+(%x%x)")
            if addr and state == "0A" and addr:sub(-5):upper() == hex then return true end
        end
    end
    return false
end

-- Was the server started as root (so only root can stop it)?
local function ownedByRoot(p)
    local uid = (C.readAll("/proc/" .. p .. "/status") or ""):match("\nUid:%s+(%d+)")
    return uid == "0"
end

-- The Kindle drops incoming connections unless a port is opened (khome_platform
-- "firewall"). The same two rules KOReader's SSH add-on uses.
local function firewall(action)
    if not Platform.has("firewall") then return end
    local port = SSH.port()
    os.execute(string.format("iptables -%s INPUT -p tcp --dport %d -m conntrack --ctstate NEW,ESTABLISHED -j ACCEPT 2>/dev/null", action, port))
    os.execute(string.format("iptables -%s OUTPUT -p tcp --sport %d -m conntrack --ctstate ESTABLISHED -j ACCEPT 2>/dev/null", action, port))
end

-- What every login runs (dropbear's -c), in place of going straight to the shell: the
-- same shell or command, but with a home folder that can be written. A PocketBook's
-- root has "/" for a home, which is read-only, and a Kindle's may not exist yet;
-- programs that keep something there on logging in (kitty's "kitten ssh", a shell's
-- history) fail otherwise. A home that works is left alone; one that doesn't is swapped
-- for a private folder under /tmp, which lasts until the device restarts.
SSH.SESSION = table.concat({
    [[p="$HOME/.khome-w$$";]],
    [[if mkdir "$p" 2>/dev/null; then rmdir "$p"; else]],
    [[h="${TMPDIR:-/tmp}/khome-home-$(id -u)"; mkdir -m 700 "$h" 2>/dev/null;]],
    [[if [ -d "$h" ] && [ ! -L "$h" ] && [ -O "$h" ]; then HOME=$h; export HOME; cd "$h"; fi;]],
    [[fi;]],
    [[if [ "$SSH_ORIGINAL_COMMAND" ]; then exec "${SHELL:-/bin/sh}" -c "$SSH_ORIGINAL_COMMAND"; fi;]],
    [[exec "${SHELL:-/bin/sh}" -l]],
}, " ")

function SSH.start()
    if SSH.isRunning() then return true end
    if not SSH.available() then
        return false, Platform.text(_("Remote access isn't part of khome on this Kindle."))
    end
    local root = SSH.rootMode()
    if root and SSH.portBusy(SSH.port()) then
        return false, _("Another SSH server is already using port 22."),
            _("Turn off the PocketBook's own SSH server in its settings, then try again.")
    end
    os.remove(SSH.pidFile()) -- left from a server that is gone
    util.makePath(SSH.keysDir())
    -- On a Kobo-like system /dev/pts may be missing; on a PocketBook that isn't opened
    -- up it can't be made, and logins then work without a terminal (commands, file copies).
    local cmd = string.format("cd %s && ./dropbear -E -R -s -p %d -P %s -c %s",
        C.shellQuote(dir()), SSH.port(), C.shellQuote(SSH.pidFile()), C.shellQuote(SSH.SESSION))
    if root then cmd = asRoot(cmd) end
    cmd = cmd .. " >/dev/null 2>&1"
    logger.info("khome: starting SSH server on port", SSH.port(), root and "as root" or "")
    firewall("A")
    os.execute(cmd)
    -- dropbear writes its pid file once it has forked into the background.
    for _i = 1, 20 do
        if SSH.isRunning() then return true end
        usleep(100000)
    end
    firewall("D")
    return false, _("Remote access didn't start.")
end

function SSH.stop()
    local p = pid()
    -- A server started as root (root mode) can only be stopped as root.
    local root = alive(p) and ownedByRoot(p) and C.exists(su())
    local function run(cmd)
        os.execute((root and asRoot(cmd) or cmd) .. " >/dev/null 2>&1")
    end
    if alive(p) then
        -- Children too, so open sessions end with the server.
        run(string.format("pkill -TERM -P %d; kill -TERM %d", p, p))
        for _i = 1, 20 do
            if not alive(p) then break end
            usleep(100000)
        end
        if alive(p) then run(string.format("kill -KILL %d", p)) end
    end
    if not os.remove(SSH.pidFile()) and root then run("rm -f " .. C.shellQuote(SSH.pidFile())) end
    firewall("D")
    return not alive(p)
end

-- --------------------------------------------------------------------------
-- Starting with khome

function SSH.autostart()
    return G_reader_settings ~= nil and G_reader_settings:readSetting("khome_ssh_autostart") == true
end

function SSH.setAutostart(on)
    G_reader_settings:saveSetting("khome_ssh_autostart", on and true or false)
end

local start_tried = false
--- Starts the server once per khome start, when the owner asked for that.
function SSH.startIfWanted()
    if start_tried or not SSH.autostart() then return end
    start_tried = true
    local ok, why = SSH.start()
    if not ok then logger.warn("khome: SSH autostart:", why) end
end

-- --------------------------------------------------------------------------
-- Keys

--- One line of a key file -> { type, blob, comment }, or nil if it isn't a key.
-- Lines with options in front ("from=..." etc.) are not accepted from a dropped file,
-- but are kept as they are in the list of allowed keys (see keys()).
function SSH.parseKeyLine(line)
    if type(line) ~= "string" then return nil end
    line = line:gsub("\r$", ""):gsub("^%s+", ""):gsub("%s+$", "")
    local key_type, blob, comment = line:match("^(%S+)%s+(%S+)%s*(.-)$")
    if not key_type or not SSH.KEY_TYPES[key_type] then return nil end
    if #blob < 16 or blob:find("[^%w%+/=]") then return nil end
    comment = comment and comment:gsub("[%z\1-\31\127]", "") or ""
    return { type = key_type, blob = blob, comment = comment }
end

local function label(key)
    if key.comment and key.comment ~= "" then return key.comment end
    return key.type .. " …" .. key.blob:sub(-8)
end

-- Every line of the allowed-keys file, each with the key it holds (or nil).
local function readKeysFile()
    local lines = {}
    local data = C.readAll(SSH.keysFile())
    if not data then return lines end
    for line in data:gmatch("[^\n]+") do
        local key = SSH.parseKeyLine(line)
        if not key then
            -- A key behind options: find the type and blob anywhere on the line.
            local words = {}
            for word in line:gmatch("%S+") do table.insert(words, word) end
            for i = 1, #words - 1 do
                if SSH.KEY_TYPES[words[i]] then
                    key = SSH.parseKeyLine(table.concat(words, " ", i))
                    break
                end
            end
        end
        table.insert(lines, { text = line, key = key })
    end
    return lines
end

local function writeKeysFile(lines)
    util.makePath(SSH.keysDir())
    local out = {}
    for _i, l in ipairs(lines) do table.insert(out, l.text) end
    local data = #out > 0 and (table.concat(out, "\n") .. "\n") or ""
    local tmp = SSH.keysFile() .. ".new"
    if not C.writeFile(tmp, data) then return false end
    local ok = os.rename(tmp, SSH.keysFile())
    if not ok then os.remove(tmp) end
    return ok and true or false
end

--- The keys that may log in.
function SSH.keys()
    local list = {}
    for _i, l in ipairs(readKeysFile()) do
        if l.key then
            l.key.label = label(l.key)
            table.insert(list, l.key)
        end
    end
    return list
end

local function known(blob)
    for _i, key in ipairs(SSH.keys()) do
        if key.blob == blob then return true end
    end
    return false
end

-- The keys in a dropped file (nil if it is too big or unreadable).
local function keysIn(path)
    local size = lfs.attributes(path, "size")
    if not size or size > SSH.MAX_KEY_FILE then return nil end
    local data = C.readAll(path)
    if not data then return nil end
    local list = {}
    for line in data:gmatch("[^\n]+") do
        local key = SSH.parseKeyLine(line)
        if key then table.insert(list, key) end
    end
    return list
end

--- Key files (*.pub) in the top folder of the storage, with how many of their keys
-- are not allowed yet. Files without a key in them are left out.
function SSH.keyFiles(folder)
    folder = folder or C.paths.us
    local list = {}
    local ok, iter, state = pcall(lfs.dir, folder)
    if not ok then return list end
    for name in iter, state do
        if name:lower():match("%.pub$") and name:sub(1, 1) ~= "." then
            local path = folder .. "/" .. name
            if lfs.attributes(path, "mode") == "file" then
                local keys = keysIn(path)
                if keys and #keys > 0 then
                    local new = 0
                    for _i, key in ipairs(keys) do
                        if not known(key.blob) then new = new + 1 end
                    end
                    table.insert(list, { path = path, name = name, new = new })
                end
            end
        end
    end
    table.sort(list, function(a, b) return a.name:lower() < b.name:lower() end)
    return list
end

--- Allows the keys in a key file to log in. Returns how many were new, or nil and a
-- sentence. The file itself is left where it is.
function SSH.addKeyFile(path)
    local keys = keysIn(path)
    if not keys or #keys == 0 then
        return nil, _("That file has no key in it.")
    end
    local lines = readKeysFile()
    local seen = {}
    for _i, l in ipairs(lines) do
        if l.key then seen[l.key.blob] = true end
    end
    local added = 0
    for _i, key in ipairs(keys) do
        if not seen[key.blob] then
            seen[key.blob] = true
            local text = key.type .. " " .. key.blob
            if key.comment ~= "" then text = text .. " " .. key.comment end
            table.insert(lines, { text = text, key = key })
            added = added + 1
        end
    end
    if added > 0 and not writeKeysFile(lines) then
        return nil, _("The key couldn't be saved.")
    end
    return added
end

--- Stops a key from logging in.
function SSH.removeKey(blob)
    local lines, kept, removed = readKeysFile(), {}, false
    for _i, l in ipairs(lines) do
        if l.key and l.key.blob == blob then
            removed = true
        else
            table.insert(kept, l)
        end
    end
    if not removed then return false end
    return writeKeysFile(kept)
end

return SSH
