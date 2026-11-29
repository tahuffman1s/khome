--[[
khome on a PocketBook: starting with the device, and proving a start was usable.

Nothing of the PocketBook's own software is changed. The firmware looks for a home
screen of the owner's choosing at system/bin/bookshelf.app on the internal storage
(USERBOOKSHELF in PocketBook's inkview.h) and runs it instead of its own. Turning
"Start khome when the PocketBook starts" on puts khome's forwarder there; turning it
off takes it away. The forwarder hands over to the launcher (khome.app --boot), which
falls back to the PocketBook's own home screen by itself: see platform/pocketbook/khome.

    local PB = require("khome_pocketbook")
    PB.startsAtBoot()         -- "on" | "off" | "other" (someone else's home screen is
                              --   installed there) | "not_installed" (not a khome package)
    PB.setStartsAtBoot(true)  -- true, or false and one sentence saying why not
    PB.isHomeScreen()         -- was khome started by the PocketBook as its home screen?
    PB.watchForUse(input)     -- the first tap or button clears the count of failed starts
    PB.markUsable()

A start as the home screen counts as failed until somebody has used khome: a khome
that draws but can't be operated must not keep the device. The launcher adds one to
khome.fails before every start; markUsable() sets it back to 0.
--]]

local C = require("khome_common")
local lfs = require("libs/libkoreader-lfs")
local logger = require("logger")
local _ = require("gettext")

local P = C.paths

local PB = {}

-- The first lines of khome's forwarder carry this, so it is never mistaken for
-- someone else's home screen (and someone else's is never removed or replaced).
PB.MARK = "# khome-boot-forwarder"

-- Paths. Tests replace these.
PB.slot = P.us .. "/system/bin/bookshelf.app"   -- where the firmware looks
PB.engine_dir = os.getenv("KHOME_KOREADER_DIR") or "."
PB.kill_switch = P.kill_switch

local function forwarderSource()
    return PB.engine_dir .. "/khome/boot-forwarder.sh"
end

local function failsFile()
    return PB.engine_dir .. "/khome.fails"
end

--- "empty", "ours" or "other": what is in the firmware's slot for a home screen.
function PB.slotState()
    if lfs.attributes(PB.slot, "mode") == nil then return "empty" end
    local head = (C.readAll(PB.slot) or ""):sub(1, 400)
    for line in head:gmatch("[^\r\n]+") do
        if line:sub(1, #PB.MARK) == PB.MARK then return "ours" end
    end
    return "other"
end

function PB.isHomeScreen()
    return C.iskhomeSession() and os.getenv("KHOME_BOOT") == "1"
end

--- Whether khome starts when the PocketBook starts.
function PB.startsAtBoot()
    if not C.exists(forwarderSource()) then return "not_installed" end
    local state = PB.slotState()
    if state == "other" then return "other" end
    if state == "ours" and not C.exists(PB.kill_switch) then return "on" end
    return "off"
end

local function copyVerified(from, to)
    local data = C.readAll(from)
    if not data or data == "" then return false end
    local tmp = to .. ".khome-new"
    if not C.writeFile(tmp, data) then return false end
    if C.readAll(tmp) ~= data then
        os.remove(tmp)
        return false
    end
    os.remove(to)
    if not os.rename(tmp, to) then
        os.remove(tmp)
        return false
    end
    return C.readAll(to) == data
end

--- Turn starting with the PocketBook on or off. Returns true, or false and a sentence.
function PB.setStartsAtBoot(on)
    local state = PB.slotState()
    if state == "other" then
        return false, _("Another home screen is installed on this PocketBook. khome leaves it alone; remove it first.")
    end
    if not on then
        if state == "ours" and not os.remove(PB.slot) then
            return false, _("That couldn't be turned off. Try again.")
        end
        logger.info("khome: no longer starts with the PocketBook")
        return true
    end
    if not C.exists(forwarderSource()) then
        return false, _("This copy of khome can't start with the PocketBook. Install khome again.")
    end
    local dir = PB.slot:match("^(.*)/[^/]*$")
    if dir and lfs.attributes(dir, "mode") ~= "directory" then
        require("util").makePath(dir)
    end
    if not copyVerified(forwarderSource(), PB.slot) then
        os.remove(PB.slot)
        return false, _("That couldn't be turned on. Free some space and try again.")
    end
    -- A fresh start: no switch-off file left from before, no old count of failures.
    if C.exists(PB.kill_switch) then os.execute("rm -rf " .. C.shellQuote(PB.kill_switch)) end
    os.remove(failsFile())
    logger.info("khome: starts with the PocketBook from now on")
    return true
end

--- Somebody used khome: this start counts as good. Returns true when the count was cleared.
function PB.markUsable()
    if PB._marked then return false end
    PB._marked = true
    local path = failsFile()
    local count = C.readFirstLine(path)
    if count == nil or count:match("^%s*0%s*$") then return false end
    if not C.writeFile(path, "0\n") then return false end
    logger.info("khome: in use; the count of failed starts is back to 0")
    return true
end

local EV_KEY, EV_ABS = 1, 3

--- Clears the count at the first tap or button press. System events (the screen
-- coming to the front, the cover closing) are not somebody using khome.
-- `input` is Device.input.
function PB.watchForUse(input)
    if PB._watching or not (input and input.registerEventAdjustHook) then return false end
    PB._watching = true
    input:registerEventAdjustHook(function(_input, ev)
        if PB._marked then return end
        if ev and (ev.type == EV_KEY or ev.type == EV_ABS) then
            PB.markUsable()
        end
    end)
    return true
end

return PB
