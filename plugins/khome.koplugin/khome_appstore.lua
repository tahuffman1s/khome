--[[
The app store: apps from repositories, installed into khome_apps' folder.

A repository is a GitHub repository (or any HTTPS address) that publishes an index,
apps.json, and a zip per app. "owner/repo" means the index of its latest GitHub
release: https://github.com/owner/repo/releases/latest/download/apps.json

    { "format": 1, "name": "khome apps",
      "apps": [ { "id": "sysinfo", "name": "Device status", "version": "1.0.0",
                  "description": "...", "author": "...", "devices": ["kindle", "pocketbook"],
                  "min_khome": "0.3.0", "url": "https://.../sysinfo-1.0.0.zip",
                  "sha256": "<64 hex>", "size": 12345 } ] }

Every request is HTTPS with certificates checked (khome_selfupdate's client); every
download must match its sha256 (and size) before anything is unpacked. A zip holds the
app's files, either at its top or in one folder; its app.json must name the same id and
version as the index. Unpacking refuses absolute paths, "..", links and anything that
isn't a plain file or folder. The new version is unpacked beside the old one and
swapped in only when complete.

khome's own repository is always listed. Others are added by the owner after a warning
(their apps can do anything khome can).

    local Store = require("khome_appstore")
    Store.repositories()             -- { { source, official }, ... }
    Store.addRepository(text)        -- true, or false and a sentence
    Store.removeRepository(source)
    Store.catalog(on_done)           -- fetches every index in the background:
                                     --   on_done({ repos = { { source, name, apps, error } } })
    Store.install(entry, on_done)    -- on_done(ok, sentence); also for updates
    Store.remove(id)                 -- true, or false and a sentence
    Store.state(entry)               -- "install" | "installed" | "update" | "builtin" | "unfit"
--]]

local C = require("khome_common")
local KApps = require("khome_apps")
local SelfUpdate = require("khome_selfupdate")
local lfs = require("libs/libkoreader-lfs")
local logger = require("logger")
local util = require("util")
local _ = require("gettext")

local Store = {}

Store.OFFICIAL = "tahuffman1s/khome-apps"
Store.SETTING = "khome_app_repositories"
Store.MAX_APP = 20 * 1024 * 1024       -- the zip
Store.MAX_UNPACKED = 60 * 1024 * 1024  -- everything in it together
Store.MAX_FILES = 2000
Store.SOURCE_FILE = ".khome-source"    -- in an installed app's folder: where it came from

-- --------------------------------------------------------------------------
-- Repositories

--- "owner/repo" or an https:// address, cleaned up; nil when it is neither.
function Store.normalize(text)
    if type(text) ~= "string" then return nil end
    text = text:gsub("^%s+", ""):gsub("%s+$", "")
    local owner, repo = text:match("^https?://github%.com/([%w_%.%-]+)/([%w_%.%-]+)/?$")
    if owner then text = owner .. "/" .. repo:gsub("%.git$", "") end
    if text:match("^[%w_%.%-]+/[%w_%.%-]+$") and not text:find("%.%.") then return text end
    if text:match("^https://[%w_%.%-]+[%w_%.%-/%%~:@!$&'()*+,;=?#]*$") and #text <= 300 then return text end
    return nil
end

function Store.indexUrl(source)
    if source:match("^https://") then return source end
    return "https://github.com/" .. source .. "/releases/latest/download/apps.json"
end

function Store.repositories()
    local list = { { source = Store.OFFICIAL, official = true } }
    for _i, s in ipairs(G_reader_settings:readSetting(Store.SETTING) or {}) do
        if s ~= Store.OFFICIAL then table.insert(list, { source = s, official = false }) end
    end
    return list
end

function Store.addRepository(text)
    local source = Store.normalize(text)
    if not source then
        return false, _("That isn't a repository. Type it as owner/name, or an https:// address.")
    end
    for _i, r in ipairs(Store.repositories()) do
        if r.source == source then return false, _("That repository is already in the list.") end
    end
    local saved = G_reader_settings:readSetting(Store.SETTING) or {}
    table.insert(saved, source)
    G_reader_settings:saveSetting(Store.SETTING, saved)
    return true, source
end

function Store.removeRepository(source)
    local saved = G_reader_settings:readSetting(Store.SETTING) or {}
    for i, s in ipairs(saved) do
        if s == source then table.remove(saved, i) break end
    end
    G_reader_settings:saveSetting(Store.SETTING, saved)
end

-- --------------------------------------------------------------------------
-- Indexes

--- Checks one index (decoded JSON). Returns { name, apps } with only valid entries.
function Store.parseIndex(data, source)
    if type(data) ~= "table" or type(data.apps) ~= "table" then return nil end
    local out = { name = type(data.name) == "string" and data.name:sub(1, 60) or source, apps = {} }
    local seen = {}
    for _i, a in ipairs(data.apps) do
        if type(a) == "table" and KApps.validId(a.id) and not seen[a.id]
            and type(a.name) == "string" and a.name ~= "" and KApps.validVersion(a.version)
            and type(a.url) == "string" and a.url:match("^https://[^%s]+$")
            and type(a.sha256) == "string" and a.sha256:lower():match("^%x+$") and #a.sha256 == 64 then
            seen[a.id] = true
            local entry = {
                id = a.id, name = a.name:sub(1, 60), version = a.version, url = a.url,
                sha256 = a.sha256:lower(), source = source,
                size = tonumber(a.size) and math.floor(tonumber(a.size)) or nil,
                description = type(a.description) == "string" and a.description:sub(1, 500) or "",
                author = type(a.author) == "string" and a.author:sub(1, 80) or nil,
                min_khome = type(a.min_khome) == "string" and KApps.validVersion(a.min_khome) and a.min_khome or nil,
            }
            if type(a.devices) == "table" then
                entry.devices = {}
                for _j, d in ipairs(a.devices) do
                    if type(d) == "string" then entry.devices[d] = true end
                end
            end
            table.insert(out.apps, entry)
        end
    end
    return out
end

-- Blocking: one repository's index (for the background process).
local function fetchIndex(source)
    local code, body = SelfUpdate.fetchText(Store.indexUrl(source))
    if code == nil then return { error = "network" } end
    if code ~= 200 then return { error = "missing" } end
    local ok, json = pcall(require, "rapidjson")
    local ok2, data = pcall(json.decode, body)
    if not ok or not ok2 then return { error = "bad" } end
    local index = Store.parseIndex(data, source)
    if not index then return { error = "bad" } end
    return index
end

Store.ERRORS = {
    network = _("Couldn't reach it. Check Wi-Fi and try again."),
    missing = _("It has no list of apps (apps.json) to offer."),
    bad = _("Its list of apps can't be read."),
}

local cached
--- Every repository's index, fetched in the background. on_done({ repos = {...} }).
function Store.catalog(on_done, use_cache)
    if use_cache and cached then return on_done(cached) end
    local repos = Store.repositories()
    SelfUpdate.background(function()
        local out = { repos = {} }
        for _i, r in ipairs(repos) do
            local index = fetchIndex(r.source)
            table.insert(out.repos, {
                source = r.source, official = r.official, name = index.name or r.source,
                apps = index.apps or {}, error = index.error,
            })
        end
        return out
    end, function(result)
        cached = result or { repos = {}, error = "network" }
        on_done(cached)
    end)
end

-- --------------------------------------------------------------------------
-- Installed apps

--- What the store can do with an entry here.
function Store.state(entry)
    local m = KApps.get(entry.id)
    if m and m.builtin then return "builtin" end
    if not KApps.fits(entry) then return "unfit" end
    if not m then return "install" end
    local Version = require("khome_version")
    if Version.compare("v" .. entry.version, "v" .. m.version) > 0 then return "update" end
    return "installed"
end

--- Where an installed app came from ("owner/repo"), or nil.
function Store.sourceOf(id)
    return C.readFirstLine(KApps.installedDir() .. "/" .. id .. "/" .. Store.SOURCE_FILE)
end

local function purge(path)
    if lfs.attributes(path, "mode") == "directory" then
        require("ffi/util").purgeDir(path)
    else
        os.remove(path)
    end
end

--[[
Unpacks `zip` into the folder `dest` (which must not exist). Returns true, or false and
a reason. Every entry is checked before anything is written.
--]]
function Store.unpack(zip, dest)
    local Archiver = require("ffi/archiver")
    local arc = Archiver.Reader:new()
    if not arc:open(zip) then return false, "unreadable" end
    local files, total, prefix = {}, 0, nil
    for entry in arc:iterate() do
        local path = entry.path
        if path:sub(1, 1) == "/" or path:find("\\", 1, true) or path:find("%z") then arc:close() return false, "path" end
        for part in path:gmatch("[^/]+") do
            if part == ".." then arc:close() return false, "path" end
        end
        if entry.mode ~= "file" and entry.mode ~= "directory" then arc:close() return false, "kind" end
        total = total + (tonumber(entry.size) or 0)
        if total > Store.MAX_UNPACKED or #files >= Store.MAX_FILES then arc:close() return false, "size" end
        table.insert(files, entry)
        local top = path:match("^([^/]+)/")
        if prefix == nil then prefix = top or false elseif prefix ~= top then prefix = false end
    end
    -- All in one folder: that folder is the app.
    local strip = prefix and #prefix + 2 or 1
    util.makePath(dest)
    for _i, entry in ipairs(files) do
        local rel = entry.path:sub(strip):gsub("/$", "")
        if rel ~= "" then
            local target = dest .. "/" .. rel
            if entry.mode == "directory" then
                util.makePath(target)
            else
                util.makePath(target:match("^(.*)/[^/]+$"))
                local data = arc:extractToMemory(entry.path)
                if not data or not C.writeFile(target, data) then arc:close() return false, "write" end
            end
        end
    end
    arc:close()
    return true
end

--[[
The install itself (blocking: for the background process). Returns { ok } or
{ ok = false, why }.
--]]
function Store.fetchAndInstall(entry)
    local root = KApps.installedDir()
    util.makePath(root)
    local work = root .. "/.work-" .. entry.id
    purge(work)
    util.makePath(work)
    local zip = work .. "/app.zip"
    local f
    local size, too_big, write_failed = 0, false, false
    local code = SelfUpdate.get(entry.url, function()
        if f then f:close() end
        f = io.open(zip, "wb")
        size = 0
        return function(chunk)
            if not f then write_failed = true return nil, "cannot write" end
            if not chunk then f:close() f = nil return 1 end
            size = size + #chunk
            if size > Store.MAX_APP then too_big = true f:close() f = nil return nil, "too big" end
            if not f:write(chunk) then write_failed = true return nil, "cannot write" end
            return 1
        end
    end)
    local function fail(why) purge(work) return { ok = false, why = why } end
    if too_big then return fail("size") end
    if code ~= 200 then return fail(write_failed and "write" or "network") end
    local got = lfs.attributes(zip, "size")
    if not got or got == 0 or (entry.size and got ~= entry.size) then return fail("size") end
    if SelfUpdate.sha256File(zip) ~= entry.sha256 then return fail("checksum") end
    local staged = work .. "/" .. entry.id
    local ok, why = Store.unpack(zip, staged)
    if not ok then return fail(why == "write" and "write" or "content") end
    local m = KApps.readManifest(staged)
    if not m or m.id ~= entry.id or m.version ~= entry.version then return fail("content") end
    C.writeFile(staged .. "/" .. Store.SOURCE_FILE, entry.source .. "\n")
    local final = root .. "/" .. entry.id
    local old = work .. "/old"
    if lfs.attributes(final, "mode") and not os.rename(final, old) then return fail("write") end
    if not os.rename(staged, final) then
        if lfs.attributes(old, "mode") then os.rename(old, final) end
        return fail("write")
    end
    purge(work)
    return { ok = true }
end

Store.INSTALL_ERRORS = {
    network = _("The download stopped. Check Wi-Fi and try again."),
    size = _("The download wasn't the size its list says, so nothing was installed."),
    checksum = _("The download didn't match its checksum, so nothing was installed."),
    content = _("The app's files aren't right, so nothing was installed."),
    write = _("The app couldn't be saved. Free some space and try again."),
}

function Store.install(entry, on_done)
    local fits, why = KApps.fits(entry)
    if not fits then return on_done(false, why) end
    logger.info("khome: installing app", entry.id, entry.version, "from", entry.source)
    SelfUpdate.background(function() return Store.fetchAndInstall(entry) end, function(result)
        local m = KApps.get(entry.id)
        if m then KApps.forget(m) end
        if result and result.ok then return on_done(true) end
        on_done(false, Store.INSTALL_ERRORS[result and result.why] or Store.INSTALL_ERRORS.network)
    end)
end

function Store.remove(id)
    local m = KApps.get(id)
    if not m then return true end
    if m.builtin then return false, _("This app is part of khome and can't be removed.") end
    KApps.forget(m)
    purge(m.dir)
    if lfs.attributes(m.dir, "mode") then return false, _("The app couldn't be removed.") end
    return true
end

return Store
