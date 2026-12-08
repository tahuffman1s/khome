--[[
Which kind of device khome is running on: what to call it, where its storage is, and
what khome can do there. Everything that differs between a Kindle and a PocketBook is
answered here, so the screens don't ask "is this a Kindle?" themselves.

    local Platform = require("khome_platform")
    Platform.id()                 -- "kindle" | "pocketbook" | "eros" | "other"
    Platform.name()               -- "Kindle" | "PocketBook"
    Platform.text(_("Restart the Kindle"))   -- "Restart the PocketBook" on one
    Platform.has("recovery")      -- can khome do this here? (see FEATURES)
    Platform.paths()              -- { us, var_tmp, var_local, books }

khome's strings are written for a Kindle and say "Kindle"; text() swaps in the name of
the device in hand. Only wrap strings that are shown on other devices too: the ones
about things only a Kindle has (the Kindle Store, Amazon's updates) stay as they are.

"other" is the emulator and plain KOReader on some other device. It is treated as a
Kindle with nothing installed (the name included), which is what the emulator stands
in for. KHOME_PLATFORM=kindle|pocketbook|eros|other overrides the detection, for tests
and for looking at another device's wording in the emulator.

"eros" is its owner's own system for the PocketBook InkPad Lite (PB970): its own kernel
and e-ink driver, no PocketBook firmware, khome the only interface
(platform/eros/README.md). It is called a PocketBook, which it is, but none of the
PocketBook firmware's features (InkView, its home-screen slot, its Wi-Fi agent) are
there.
--]]

local Platform = {}

Platform.NAMES = {
    kindle = "Kindle",
    pocketbook = "PocketBook",
    eros = "PocketBook",
    other = "Kindle",
}

--[[
What khome can do, by device.

  boot             khome can start in place of the device's own interface (on a Kindle
                   through the boot job and supervisor; on a PocketBook through the
                   firmware's slot for a home screen: khome_pocketbook.lua)
  recovery         a Recovery menu outside khome
  kpm              apps from the Kindle's package manager
  jobman           Jobman (KindleTweaks)
  vendor_updates   the maker's own software updates can be blocked
  own_clock        nothing else keeps the clock and time zone right: khome must
  sleep_screen     khome draws what the screen shows while the device sleeps
  kindle_store     copy-protected books from the device's own shop may be in the library
  firewall         incoming connections are dropped unless khome opens the port
  network_list     khome can list the Wi-Fi networks nearby and join one
  staged_updates   khome downloads its own update and the launcher unpacks it at the
                   next start (elsewhere the supervisor's updater does all of it)

A feature can also be a function, asked each time: for what depends on how the device
was put together rather than on its kind.
--]]
Platform.FEATURES = {
    kindle = {
        boot = true, recovery = true, kpm = true, jobman = true, vendor_updates = true,
        own_clock = true, sleep_screen = true, kindle_store = true, firewall = true,
        network_list = true,
    },
    pocketbook = {
        boot = true, staged_updates = true,
    },
    eros = {
        own_clock = true,
        -- The Wi-Fi control script is only in the eros root filesystem built with Wi-Fi.
        network_list = function()
            local f = io.open(os.getenv("EROS_WIFI_SCRIPT") or "/sbin/eros-wifi", "r")
            if f then f:close() end
            return f ~= nil
        end,
    },
    other = {
        boot = true, recovery = true, kpm = true, jobman = true, vendor_updates = true,
        own_clock = true, sleep_screen = true, kindle_store = true, network_list = true,
    },
}

Platform.PATHS = {
    kindle = { us = "/mnt/us", var_tmp = "/var/tmp", var_local = "/var/local", books = "documents" },
    pocketbook = { us = "/mnt/ext1", var_tmp = "/tmp", var_local = "/var/local" },
    -- The launcher says where the card is (EROS_STORAGE), as it does to the device layer.
    eros = { us = os.getenv("EROS_STORAGE") or "/mnt/ext1", var_tmp = "/tmp", var_local = "/var/local" },
    other = { us = "/mnt/us", var_tmp = "/var/tmp", var_local = "/var/local", books = "documents" },
}

local function known(id)
    return id ~= nil and Platform.NAMES[id] ~= nil
end

--- "kindle", "pocketbook", "eros" or "other". `getenv` and `device` are for tests.
function Platform.id(getenv, device)
    local forced = (getenv or os.getenv)("KHOME_PLATFORM")
    if known(forced) then return forced end
    if device == nil then
        local ok, dev = pcall(require, "device")
        device = ok and dev or nil
    end
    if type(device) == "table" then
        if device.isEros and device:isEros() then return "eros" end
        if device.isKindle and device:isKindle() then return "kindle" end
        if device.isPocketBook and device:isPocketBook() then return "pocketbook" end
    end
    return "other"
end

function Platform.isKindle() return Platform.id() == "kindle" end
function Platform.isPocketBook() return Platform.id() == "pocketbook" end
function Platform.isEros() return Platform.id() == "eros" end

--- What to call the device in a sentence: "Kindle", "PocketBook".
function Platform.name(id)
    return Platform.NAMES[id or Platform.id()] or Platform.NAMES.other
end

--- A string written for a Kindle, reworded for the device in hand.
-- Only the word "Kindle" by itself is touched: "KindleTweaks" and the like are names.
function Platform.text(text, id)
    local name = Platform.name(id)
    if name == "Kindle" or type(text) ~= "string" then return text end
    return (text:gsub("%f[%a]Kindle%f[%A]", name))
end

--- Can khome do this on the device in hand? See FEATURES.
function Platform.has(feature, id)
    local set = Platform.FEATURES[id or Platform.id()] or Platform.FEATURES.other
    local value = set[feature]
    if type(value) == "function" then value = value() end
    return value == true
end

--- Where things are on this kind of device (before any KHOME_* override).
function Platform.paths(id)
    return Platform.PATHS[id or Platform.id()] or Platform.PATHS.other
end

return Platform
