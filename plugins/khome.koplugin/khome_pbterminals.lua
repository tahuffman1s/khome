--[[
Terminals on a rooted PocketBook: an opt-in, never a default.

khome runs on a PocketBook as the user "reader", and the firmware lets only root open
/dev/ptmx, which every terminal needs (khome's Terminal, and an SSH login with a
shell). On a PocketBook opened up with the pbjb jailbreak (which leaves a setuid `su` at
/mnt/secure/su), the owner can turn this on in Settings: khome then, through that `su`,

  - makes /dev/ptmx openable by everyone (mode 666, as on most Linux systems), and
  - adds a one-line start-up script to the jailbreak's own start-up folder
    (/mnt/secure/etc/init.d/95-khome-ptmx.sh) that does the same at every start,
    because the firmware sets it back to root-only each time.

Turning it off removes the script and puts /dev/ptmx back to the firmware's 660. On a
PocketBook without the jailbreak none of this is offered: khome has no way to do it,
and does not try. Nothing of the firmware itself is touched either way.

    local Terms = require("khome_pbterminals")
    Terms.offered()        -- a rooted PocketBook: show the switch
    Terms.enabled()        -- is the start-up script there?
    Terms.setEnabled(on)   -- true, or false and a sentence
    Terms.privateDir()     -- a private folder for secrets (rooted only), or nil

Paths can be overridden for tests: KHOME_PB_SU, KHOME_PB_INITD, KHOME_PB_PTMX.
--]]

local C = require("khome_common")
local Platform = require("khome_platform")
local logger = require("logger")
local _ = require("gettext")

local Terms = {}

Terms.MARK = "# khome-terminals"

local function su() return os.getenv("KHOME_PB_SU") or "/mnt/secure/su" end
local function initd() return os.getenv("KHOME_PB_INITD") or "/mnt/secure/etc/init.d" end
local function ptmx() return os.getenv("KHOME_PB_PTMX") or "/dev/ptmx" end

function Terms.scriptPath()
    return initd() .. "/95-khome-ptmx.sh"
end

--- The start-up script, as it is written.
function Terms.script()
    return table.concat({
        "#!/bin/sh",
        "##Terminals for khome",
        Terms.MARK,
        "# Lets apps that don't run as root (khome runs as \"reader\") open terminals.",
        "# Added when \"Allow terminals\" was turned on in khome; turning it off, or",
        "# deleting this file, undoes it at the next start.",
        "chmod 666 " .. C.shellQuote(ptmx()),
        "",
    }, "\n")
end

function Terms.offered()
    return Platform.isPocketBook() and C.exists(su()) and C.exists(initd())
end

function Terms.enabled()
    local head = C.readAll(Terms.scriptPath())
    return head ~= nil and head:find(Terms.MARK, 1, true) ~= nil
end

-- Runs a shell command as root through the jailbreak's su. True when it worked.
local function asRoot(cmd)
    local rc = os.execute(string.format("%s /bin/sh -c %s >/dev/null 2>&1", C.shellQuote(su()), C.shellQuote(cmd)))
    return rc == 0 or rc == true
end

--[[
A private folder on a rooted PocketBook: /mnt/secure/khome (ext2, not on the storage a
computer sees), owned by khome's own user, mode 700. Made once through the jailbreak's
su. Returns its path, or nil when there is no such place (an unrooted PocketBook): then
khome keeps no secret there at all. `create` false only asks.
--]]
Terms.PRIVATE_DIR = "/mnt/secure/khome"

function Terms.privateDir(create)
    local dir = os.getenv("KHOME_PB_PRIVATE_DIR") or Terms.PRIVATE_DIR
    local lfs = require("libs/libkoreader-lfs")
    local function usable()
        if lfs.attributes(dir, "mode") ~= "directory" then return false end
        local probe = dir .. "/.khome-probe"
        local f = io.open(probe, "w")
        if not f then return false end
        f:close()
        os.remove(probe)
        return true
    end
    if usable() then return dir end
    if create == false or not (Platform.isPocketBook() and C.exists(su())) then return nil end
    local uid = C.popen("id -u"):match("^(%d+)")
    if not uid then return nil end
    asRoot(string.format("mkdir -p %s && chown %s %s && chmod 700 %s",
        C.shellQuote(dir), uid, C.shellQuote(dir), C.shellQuote(dir)))
    if usable() then
        logger.info("khome: private folder made at", dir)
        return dir
    end
    return nil
end

function Terms.setEnabled(on)
    if not Terms.offered() then
        return false, _("This only works on a PocketBook that has been opened up (rooted).")
    end
    local script = Terms.scriptPath()
    local ok
    if on then
        -- Written next to its place, then moved there, so a half-written script never runs.
        local tmp = C.paths.var_tmp .. "/khome-ptmx.sh"
        if not C.writeFile(tmp, Terms.script()) then
            return false, _("The setting couldn't be saved.")
        end
        ok = asRoot(string.format("cp %s %s.new && chmod 755 %s.new && mv -f %s.new %s && chmod 666 %s",
            C.shellQuote(tmp), C.shellQuote(script), C.shellQuote(script), C.shellQuote(script),
            C.shellQuote(script), C.shellQuote(ptmx())))
        os.remove(tmp)
    else
        -- Only ever removes khome's own script.
        if Terms.enabled() then
            ok = asRoot(string.format("rm -f %s && chmod 660 %s", C.shellQuote(script), C.shellQuote(ptmx())))
        else
            ok = true
        end
    end
    logger.info("khome: terminals on a rooted PocketBook", on and "allowed" or "no longer allowed", ok and "" or "(failed)")
    if not ok or Terms.enabled() ~= on then
        return false, _("The PocketBook didn't allow the change.")
    end
    return true
end

return Terms
