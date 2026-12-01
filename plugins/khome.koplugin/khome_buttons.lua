--[[
Button remapping: what the device's buttons do, chosen by the owner.

Every button can do something different when pressed, pressed twice, pressed three
times or held, and differently at home and in a book. Nothing changes until the owner
picks something: "What it normally does" passes the button on untouched.

    local Buttons = require("khome_buttons")
    Buttons.install()                      -- once: starts listening (khome plugin init)
    Buttons.buttons()                      -- { { key = "LPgFwd", label = ..., kinds = {...} }, ... }
    Buttons.get(key, where, kind)          -- action id ("default" when unset)
    Buttons.set(key, where, kind, action)
    Buttons.learn(function(key) ... end)   -- the next button pressed is handed over
    Buttons.ACTIONS, Buttons.KINDS, Buttons.PLACES

    where: "home" | "book"      kind: "press" | "double" | "triple" | "hold"

How presses are told apart: a press counts when the button comes back up; a button
still down when the device starts repeating it is a hold. When a button has a double
or triple press of its own, khome waits Buttons.WINDOW_S after a press for the next one
before deciding; otherwise it acts at once. Keys arrive from KOReader's input as
KeyPress / KeyRepeat / KeyRelease events and are caught before anything else sees
them (UIManager's default input handler), only for buttons the owner has changed.

On a PocketBook the power button's single press reaches khome as the Menu key (its
setting "Application menu"). Its double press reaches khome only when it is set to
"Application menu" too (otherwise the PocketBook keeps it, normally for sleep): then
double and triple press are offered for the power button as well.
--]]

local Platform = require("khome_platform")
local logger = require("logger")
local _ = require("gettext")

local Buttons = {}

Buttons.WINDOW_S = 0.4
Buttons.SETTING = "khome_buttons"
Buttons.EXTRA_SETTING = "khome_buttons_extra"

Buttons.KINDS = { "press", "double", "triple", "hold" }
Buttons.KIND_LABELS = {
    press = _("Press"), double = _("Double press"), triple = _("Triple press"), hold = _("Hold"),
}
Buttons.PLACES = { "home", "book" }
Buttons.PLACE_LABELS = { home = _("At home"), book = _("In a book") }

-- id, label, where it makes sense ("book" only, or both).
Buttons.ACTIONS = {
    { "default", _("What it normally does") },
    { "next_page", _("Next page") },
    { "prev_page", _("Previous page") },
    { "home", _("Go to Home") },
    { "reading_menu", _("Reading menu"), "book" },
    { "quick", _("Quick settings") },
    { "light", _("Frontlight on or off") },
    { "refresh", _("Refresh the screen") },
    { "sleep", _("Sleep") },
    { "nothing", _("Nothing") },
}

function Buttons.actionLabel(id)
    for _i, a in ipairs(Buttons.ACTIONS) do
        if a[1] == id then return a[2] end
    end
    return id
end

--- The actions that make sense here ("home" or "book").
function Buttons.actionsFor(where)
    local list = {}
    for _i, a in ipairs(Buttons.ACTIONS) do
        if not a[3] or a[3] == where then table.insert(list, a) end
    end
    return list
end

-- --------------------------------------------------------------------------
-- Which buttons

local LABELS = {
    Home = _("Home button"),
    LPgFwd = _("Next page button"),
    LPgBack = _("Previous page button"),
    RPgFwd = _("Right next page button"),
    RPgBack = _("Right previous page button"),
    Menu = _("Menu button"),
}

local function label(key)
    if key == "Menu" and Platform.isPocketBook() then return _("Power button") end
    return LABELS[key] or key
end

-- The PocketBook's own setting for the power button's double press (global.cfg,
-- key.power2). `path` is for tests.
function Buttons.pocketbookPowerDouble(path)
    local f = io.open(path or os.getenv("KHOME_PB_GLOBAL_CFG") or "/mnt/ext1/system/config/global.cfg", "r")
    if not f then return nil end
    local data = f:read("*a")
    f:close()
    return data:match("\nkey%.power2=([^\n]*)") or data:match("^key%.power2=([^\n]*)")
end

--- Does khome see every press of the PocketBook's power button? Only when its double
-- press is set to "Application menu" too; otherwise the PocketBook keeps the double
-- press for itself.
function Buttons.powerFullyOurs()
    return Buttons.pocketbookPowerDouble() == "@KA_appm"
end

local function kindsFor(key)
    if key == "Menu" and Platform.isPocketBook() and not Buttons.powerFullyOurs() then
        return { "press", "hold" }
    end
    return Buttons.KINDS
end

--- The buttons this device has, then any the owner added with learn().
-- `device` is for tests.
function Buttons.buttons(device)
    device = device or require("device")
    local keys = {}
    if Platform.isPocketBook() and device:hasKeys() then
        keys = { "Home", "LPgBack", "LPgFwd", "Menu" }
    elseif device.hasKeys and device:hasKeys() then
        keys = { "LPgBack", "LPgFwd" }
    end
    local seen = {}
    for _i, k in ipairs(keys) do seen[k] = true end
    for _i, k in ipairs(G_reader_settings:readSetting(Buttons.EXTRA_SETTING) or {}) do
        if not seen[k] then
            seen[k] = true
            table.insert(keys, k)
        end
    end
    local list = {}
    for _i, k in ipairs(keys) do
        table.insert(list, { key = k, label = label(k), kinds = kindsFor(k) })
    end
    return list
end

function Buttons.addButton(key)
    if type(key) ~= "string" or key == "" then return end
    local extra = G_reader_settings:readSetting(Buttons.EXTRA_SETTING) or {}
    for _i, k in ipairs(extra) do if k == key then return end end
    table.insert(extra, key)
    G_reader_settings:saveSetting(Buttons.EXTRA_SETTING, extra)
end

--- Forgets a button the owner added, and what it was set to do.
function Buttons.removeButton(key)
    local extra = G_reader_settings:readSetting(Buttons.EXTRA_SETTING) or {}
    for i, k in ipairs(extra) do
        if k == key then table.remove(extra, i) break end
    end
    G_reader_settings:saveSetting(Buttons.EXTRA_SETTING, extra)
    local map = G_reader_settings:readSetting(Buttons.SETTING) or {}
    map[key] = nil
    G_reader_settings:saveSetting(Buttons.SETTING, map)
end

-- --------------------------------------------------------------------------
-- What they do

function Buttons.get(key, where, kind)
    local map = G_reader_settings:readSetting(Buttons.SETTING) or {}
    local entry = map[key] and map[key][where]
    return entry and entry[kind] or "default"
end

function Buttons.set(key, where, kind, action)
    local map = G_reader_settings:readSetting(Buttons.SETTING) or {}
    map[key] = map[key] or {}
    map[key][where] = map[key][where] or {}
    map[key][where][kind] = (action ~= "default") and action or nil
    if next(map[key][where]) == nil then map[key][where] = nil end
    if next(map[key]) == nil then map[key] = nil end
    G_reader_settings:saveSetting(Buttons.SETTING, map)
end

--- Has the owner changed anything about this button here?
function Buttons.changed(key, where)
    for _i, kind in ipairs(Buttons.KINDS) do
        if Buttons.get(key, where, kind) ~= "default" then return true end
    end
    return false
end

--- How many presses to wait for before acting: the highest count with an action of
-- its own (1 when only press and hold are set, so a press acts at once).
function Buttons.waitFor(key, where)
    if Buttons.get(key, where, "triple") ~= "default" then return 3 end
    if Buttons.get(key, where, "double") ~= "default" then return 2 end
    return 1
end

-- --------------------------------------------------------------------------
-- Listening

-- Where the owner is: a book open in front, or khome's screens.
function Buttons.where()
    local ReaderUI = package.loaded["apps/reader/readerui"]
    return (ReaderUI and ReaderUI.instance) and "book" or "home"
end

local pass_on -- UIManager's own handler: sends an input event to the widgets

local function sendKey(name)
    local Event = require("ui/event")
    local Key = require("device/key")
    local mods = require("device").input.modifiers or {}
    pass_on(Event:new("KeyPress", Key:new(name, mods)))
    pass_on(Event:new("KeyRelease", Key:new(name, mods)))
end

--- Does an action. `key` and `count` say how to do "what it normally does".
function Buttons.run(action, key, count)
    local UIManager = require("ui/uimanager")
    local Event = require("ui/event")
    local Device = require("device")
    logger.dbg("khome: button", key, "x" .. tostring(count), "->", action)
    if action == "default" then
        for _i = 1, math.max(1, count or 1) do sendKey(key) end
    elseif action == "next_page" then
        sendKey("LPgFwd")
    elseif action == "prev_page" then
        sendKey("LPgBack")
    elseif action == "home" then
        UIManager:broadcastEvent(Event:new("KhomeHome"))
    elseif action == "reading_menu" then
        local ReaderUI = package.loaded["apps/reader/readerui"]
        local ok, Reader = pcall(require, "khomeui_reader")
        if ReaderUI and ReaderUI.instance and ok then Reader.showMenu(ReaderUI.instance) end
    elseif action == "quick" then
        local ok, Quick = pcall(require, "khomeui_quick")
        if ok then
            local FileManager = package.loaded["apps/filemanager/filemanager"]
            local fm = FileManager and FileManager.instance
            Quick.show(fm and fm.khomeui and fm.khomeui.shell or nil)
        end
    elseif action == "light" then
        if Device:hasFrontlight() then Device.powerd:toggleFrontlight() end
    elseif action == "refresh" then
        UIManager:setDirty("all", "full")
    elseif action == "sleep" then
        UIManager:nextTick(function() UIManager:broadcastEvent(Event:new("RequestSuspend")) end)
    end
end

local learning = nil
--- The next button pressed (any button) is given to `callback(key)` instead of acting.
function Buttons.learn(callback)
    learning = callback
end

local state = {} -- key -> { count, down, held, timer }

local function finish(key, where, kind, count)
    state[key] = nil
    Buttons.run(Buttons.get(key, where, kind), key, count)
end

--[[
Looks at one input event. Returns true when it was a button event that has been dealt
with here (and must not reach anything else).
--]]
function Buttons.handle(ev)
    local handler = ev and ev.handler
    if handler ~= "onKeyPress" and handler ~= "onKeyRepeat" and handler ~= "onKeyRelease" then
        return false
    end
    local key = ev.args and ev.args[1] and ev.args[1].key
    if type(key) ~= "string" then return false end

    if learning and handler == "onKeyPress" then
        local callback = learning
        learning = nil
        callback(key)
        return true
    end

    local where = Buttons.where()
    local s = state[key]
    if not s and not Buttons.changed(key, where) then return false end
    local UIManager = require("ui/uimanager")

    if handler == "onKeyPress" then
        s = s or { count = 0 }
        if s.timer then UIManager:unschedule(s.timer) s.timer = nil end
        s.down, s.held, s.where = true, false, where
        state[key] = s
    elseif handler == "onKeyRepeat" then
        if s and s.down and not s.held then
            s.held = true
            if s.timer then UIManager:unschedule(s.timer) s.timer = nil end
            finish(key, s.where, "hold", 1)
            state[key] = { held = true, down = true, count = 0, where = s.where }
        end
    elseif handler == "onKeyRelease" then
        if not s then return true end
        if s.held then state[key] = nil return true end
        s.down = false
        s.count = s.count + 1
        local wait = Buttons.waitFor(key, s.where)
        local kinds = { "press", "double", "triple" }
        if s.count >= wait then
            finish(key, s.where, kinds[math.min(s.count, 3)], s.count)
        else
            local count, place = s.count, s.where
            s.timer = function() finish(key, place, kinds[count], count) end
            UIManager:scheduleIn(Buttons.WINDOW_S, s.timer)
        end
    end
    return true
end

local installed = false
function Buttons.install()
    if installed then return end
    local UIManager = require("ui/uimanager")
    if not (UIManager.event_handlers and UIManager.event_handlers.__default__) then return end
    installed = true
    pass_on = UIManager.event_handlers.__default__
    UIManager.event_handlers.__default__ = function(input_event)
        local ok, done = pcall(Buttons.handle, input_event)
        if not ok then
            logger.warn("khome: buttons:", done)
            done = false
        end
        if not done then return pass_on(input_event) end
    end
end

--- For tests: forget presses in progress and stand-ins.
function Buttons._reset(pass)
    state, learning = {}, nil
    if pass then pass_on = pass end
end

return Buttons
