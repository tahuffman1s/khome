--[[
khome apps: small programs that show up as tiles on the Apps tab.

An app is a folder:

    app.json    { "id": "sysinfo", "name": "Device status", "version": "1.0.0",
                  "description": "...", "author": "...", "icon": "icon.svg" or a khome
                  icon name, "devices": ["kindle", "pocketbook"] (optional, default all),
                  "min_khome": "0.3.0" (optional), "main": "main.lua" (optional),
                  "order": 10 (optional: where its tile goes, smaller first) }
    main.lua    returns { open = function(ctx) ... end,
                          available = function(ctx) return true end }  -- optional

ctx (what an app gets): ctx.app (its manifest), ctx.dir (its folder), ctx.shell, ctx.Kit
(khome's UI kit), ctx.setting(name) / ctx.saveSetting(name, value) (its own settings),
ctx.require(name) (a .lua file of its own folder), ctx.args (what the app was opened
with, or nil: the Store opens the Browser with { url = "https://…" }).

Built-in apps ship inside khome (plugins/khomeui.koplugin/apps/<id>/) and can't be
removed; installed ones live in <KOReader data folder>/khome-apps/<id>/ (the store,
khome_appstore, puts them there). An app runs inside khome with khome's rights.

    local KApps = require("khome_apps")
    KApps.list()             -- { app, ... } that can run here, built-in first
    KApps.get(id)            -- one app, or nil
    KApps.open(app, shell)   -- true, or false and a sentence
    KApps.open(app, shell, args)  -- the same, handing the app `args` as ctx.args
    KApps.readManifest(dir)  -- manifest table, or nil and a reason
    KApps.installedDir()

Paths can be overridden for tests: KHOME_BUILTIN_APPS, KHOME_APPS_DIR.
--]]

local Platform = require("khome_platform")
local Version = require("khome_version")
local lfs = require("libs/libkoreader-lfs")
local logger = require("logger")
local _ = require("gettext")

local KApps = {}

KApps.MAX_MANIFEST = 64 * 1024

function KApps.builtinDir()
    return os.getenv("KHOME_BUILTIN_APPS") or ((lfs.currentdir() or ".") .. "/plugins/khomeui.koplugin/apps")
end

function KApps.installedDir()
    if os.getenv("KHOME_APPS_DIR") then return os.getenv("KHOME_APPS_DIR") end
    return require("datastorage"):getDataDir() .. "/khome-apps"
end

--- Is this a usable app id? (It becomes a folder name.)
function KApps.validId(id)
    return type(id) == "string" and id:match("^[a-z0-9][a-z0-9_%-]*$") ~= nil and #id <= 40
end

--- Is this a usable version ("1", "1.2", "1.2.3")?
function KApps.validVersion(v)
    return type(v) == "string" and v:match("^%d+[%.%d]*$") ~= nil and not v:find("%.%.") and #v <= 20
end

local function readJson(path)
    local size = lfs.attributes(path, "size")
    if not size then return nil, "missing" end
    if size > KApps.MAX_MANIFEST then return nil, "too big" end
    local f = io.open(path, "r")
    if not f then return nil, "unreadable" end
    local text = f:read("*a")
    f:close()
    local ok, json = pcall(require, "rapidjson")
    if not ok then return nil, "no json" end
    local ok2, data = pcall(json.decode, text)
    if not ok2 or type(data) ~= "table" then return nil, "not json" end
    return data
end

--[[
Reads and checks <dir>/app.json. Returns the manifest (with .dir) or nil and why.
Only the fields above are kept, each checked; anything else is dropped.
--]]
function KApps.readManifest(dir)
    local data, why = readJson(dir .. "/app.json")
    if not data then return nil, why end
    if not KApps.validId(data.id) then return nil, "id" end
    if type(data.name) ~= "string" or data.name == "" or #data.name > 60 then return nil, "name" end
    if not KApps.validVersion(data.version) then return nil, "version" end
    local main = data.main or "main.lua"
    if type(main) ~= "string" or not main:match("^[%w_%-]+%.lua$") then return nil, "main" end
    local m = {
        id = data.id, name = data.name, version = data.version, main = main, dir = dir,
        description = type(data.description) == "string" and data.description:sub(1, 500) or "",
        author = type(data.author) == "string" and data.author:sub(1, 80) or nil,
    }
    if type(data.icon) == "string" and data.icon:match("^[%w_%-%.]+$") then
        if data.icon:match("%.svg$") or data.icon:match("%.png$") then
            m.icon_file = dir .. "/" .. data.icon
        else
            m.icon = data.icon -- one of khome's own icons
        end
    end
    if type(data.devices) == "table" then
        m.devices = {}
        for _i, d in ipairs(data.devices) do
            if type(d) == "string" then m.devices[d] = true end
        end
    end
    if type(data.min_khome) == "string" and KApps.validVersion(data.min_khome) then m.min_khome = data.min_khome end
    m.order = tonumber(data.order) or 500
    return m
end

--- Can this app run on this device and this khome? false and a sentence when not.
function KApps.fits(m, platform, khome_version)
    platform = platform or Platform.id()
    if m.devices and not m.devices[platform == "other" and "kindle" or platform] then
        return false, Platform.text(_("This app doesn't work on a Kindle."))
    end
    if m.min_khome then
        local current = khome_version or Version.current()
        -- A developer build ("-dev") runs current source: it is never too old.
        if current and not current:find("%-dev") and Version.compare(current, "v" .. m.min_khome) < 0 then
            return false, _("This app needs a newer khome. Update khome first.")
        end
    end
    return true
end

-- The app's main module, loaded once.
local loaded = {}
local function module(m)
    local key = m.dir
    if loaded[key] ~= nil then return loaded[key] or nil end
    local chunk, err = loadfile(m.dir .. "/" .. m.main)
    if not chunk then
        logger.warn("khome: app", m.id, "doesn't load:", err)
        loaded[key] = false
        return nil
    end
    local ok, mod = pcall(chunk)
    if not ok or type(mod) ~= "table" or type(mod.open) ~= "function" then
        logger.warn("khome: app", m.id, "doesn't start:", ok and "no open()" or mod)
        loaded[key] = false
        return nil
    end
    loaded[key] = mod
    return mod
end

--- What an app is handed.
function KApps.context(m, shell, args)
    local ctx = { app = m, dir = m.dir, shell = shell, args = type(args) == "table" and args or nil }
    ctx.Kit = select(2, pcall(require, "khomekit"))
    local key = "khome_app_" .. m.id
    function ctx.setting(name)
        local t = G_reader_settings:readSetting(key) or {}
        return t[name]
    end
    function ctx.saveSetting(name, value)
        local t = G_reader_settings:readSetting(key) or {}
        t[name] = value
        G_reader_settings:saveSetting(key, t)
    end
    function ctx.require(name)
        if type(name) ~= "string" or not name:match("^[%w_]+$") then error("bad module name") end
        local chunk = assert(loadfile(m.dir .. "/" .. name .. ".lua"))
        return chunk()
    end
    return ctx
end

local function scan(dir, builtin, out, seen)
    local ok, iter, state = pcall(lfs.dir, dir)
    if not ok then return end
    local names = {}
    for name in iter, state do
        if name ~= "." and name ~= ".." and name:sub(1, 1) ~= "." then table.insert(names, name) end
    end
    table.sort(names)
    local found = {}
    for _i, name in ipairs(names) do
        local path = dir .. "/" .. name
        if lfs.attributes(path, "mode") == "directory" then
            local m = KApps.readManifest(path)
            if m and m.id == name and not seen[m.id] then
                m.builtin = builtin
                seen[m.id] = true
                table.insert(found, m)
            elseif m and m.id ~= name then
                logger.warn("khome: app folder", name, "says it is", m.id, "- left out")
            end
        end
    end
    table.sort(found, function(a, b)
        if a.order ~= b.order then return a.order < b.order end
        return a.name:lower() < b.name:lower()
    end)
    for _i, m in ipairs(found) do table.insert(out, m) end
end

--- Every app here, built-in ones first (a downloaded app can't take a built-in's id).
-- `all` also lists apps that can't run here.
function KApps.all()
    local out, seen = {}, {}
    scan(KApps.builtinDir(), true, out, seen)
    scan(KApps.installedDir(), false, out, seen)
    return out
end

--- The apps that can run here and now.
function KApps.list(shell)
    local out = {}
    for _i, m in ipairs(KApps.all()) do
        if KApps.fits(m) then
            local mod = module(m)
            local ok, available = true, true
            if mod and mod.available then ok, available = pcall(mod.available, KApps.context(m, shell)) end
            if mod and ok and available then table.insert(out, m) end
        end
    end
    return out
end

function KApps.get(id)
    for _i, m in ipairs(KApps.all()) do
        if m.id == id then return m end
    end
    return nil
end

function KApps.open(m, shell, args)
    local mod = module(m)
    if not mod then return false, _("This app couldn't start.") end
    local ok, err = pcall(mod.open, KApps.context(m, shell, args))
    if not ok then
        logger.warn("khome: app", m.id, "failed:", err)
        return false, _("This app stopped with an error.")
    end
    return true
end

--- After an app was installed, updated or removed: load it fresh next time.
function KApps.forget(m_or_dir)
    loaded[type(m_or_dir) == "table" and m_or_dir.dir or m_or_dir] = nil
end

return KApps
