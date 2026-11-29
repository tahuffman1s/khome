--[[
khome's updater where khome is an app with no supervisor underneath (PocketBooks).

On a Kindle the supervisor's shell updater does everything while khome is stopped. A
PocketBook's own tools can't be counted on for that (no certainty of an HTTPS
downloader or unzip), so here khome does the network half itself, with KOReader's own
network code, and the launcher does the rest:

  1. survey()    ask the release channel for the latest khome release, its notes, and
                 the sha256 published for this device's package
  2. download()  fetch the package in a background process, check it against that
                 sha256, and only then put it where the launcher looks, with the
                 checksum next to it:  ota/khome-update.zip (+ .sha256)
  3. khome restarts; platform/pocketbook/khome/khome.app checks the package again and
     unpacks it before starting khome.

Every request is HTTPS with the certificate checked against the authorities KOReader
ships and the host name checked; redirects are followed by hand and only to HTTPS.
Nothing is ever staged without a published checksum that matches.

    local SelfUpdate = require("khome_selfupdate")
    SelfUpdate.supported()                 -- is there a release channel to ask?
    SelfUpdate.survey()                    -- info table (blocks for the request)
    SelfUpdate.background(func, on_done)   -- run func in a background process
    SelfUpdate.download(info, { on_progress = function(fraction) end,
                                on_done = function(ok, sentence) end })
    SelfUpdate.staged()                    -- "v1.3.0" when that package waits for a restart

`info`: state ("uptodate" | "update" | "offline" | "foreign" | "nobuild" | "unavailable"),
installed, latest, notes, flavor, asset, sha256, size.
--]]

local C = require("khome_common")
local Version = require("khome_version")
local lfs = require("libs/libkoreader-lfs")
local logger = require("logger")
local util = require("util")
local _ = require("gettext")

local P = C.paths

local SelfUpdate = {}

-- The certificate authorities KOReader ships with.
SelfUpdate.CA_FILE = "data/ca-bundle.crt"
SelfUpdate.engine_dir = os.getenv("KHOME_KOREADER_DIR") or "."
SelfUpdate.MAX_REDIRECTS = 5
SelfUpdate.MAX_TEXT = 2 * 1024 * 1024          -- an answer that is text is never bigger
SelfUpdate.MAX_PACKAGE = 400 * 1024 * 1024     -- a release is about 40 MB
SelfUpdate.NEED_FREE = 250 * 1024 * 1024       -- the package, plus room to unpack it
SelfUpdate.POLL = 2                            -- seconds between looks at a background job

local REDIRECTS = { [301] = true, [302] = true, [303] = true, [307] = true, [308] = true }

local function otaDir()
    return SelfUpdate.engine_dir .. "/ota"
end

--- Where the launcher looks for a package to unpack.
function SelfUpdate.stagedPath()
    return otaDir() .. "/khome-update.zip"
end

-- ----------------------------------------------------------------------------
-- The release channel

--- Reads KEY=value lines (a shell-style settings file) into a table.
function SelfUpdate.parseConfig(text)
    local values = {}
    for line in (text or ""):gmatch("[^\r\n]+") do
        local key, value = line:match("^%s*([%u_]+)=(.-)%s*$")
        if key then values[key] = value:gsub("^[\"']", ""):gsub("[\"']$", "") end
    end
    return values
end

--- { repo = "owner/name", prefix = "khome" }, or nil when this build has no channel.
function SelfUpdate.channel(text)
    if text == nil then text = C.readAll(SelfUpdate.engine_dir .. "/khome/release.cfg") end
    local cfg = SelfUpdate.parseConfig(text)
    local repo, prefix = cfg.RELEASE_REPO, cfg.ASSET_PREFIX or "khome"
    if not repo or not repo:match("^[%w_.%-]+/[%w_.%-]+$") or repo:match("^OWNER/") then return nil end
    if not prefix:match("^[%w_.%-]+$") then return nil end
    return { repo = repo, prefix = prefix }
end

function SelfUpdate.supported()
    return SelfUpdate.channel() ~= nil
end

--- The build this device needs: "pocketbook", "pocketbookhf".
function SelfUpdate.flavor()
    local Device = require("device")
    local model = Device.otaModel and Device:otaModel()
    if type(model) == "string" and model:match("^[%w_%-]+$") then return model end
    return "pocketbook"
end

function SelfUpdate.assetName(channel, flavor, tag)
    return string.format("%s-%s-%s.zip", channel.prefix, flavor, tag)
end

local function urls(channel)
    local repo = channel.repo
    return {
        api = os.getenv("KHOME_API_URL") or ("https://api.github.com/repos/" .. repo .. "/releases/latest"),
        latest = os.getenv("KHOME_LATEST_PAGE") or ("https://github.com/" .. repo .. "/releases/latest"),
        download = os.getenv("KHOME_DL_BASE") or ("https://github.com/" .. repo .. "/releases/download"),
    }
end

-- ----------------------------------------------------------------------------
-- The network

--[[
One HTTPS GET, without following redirects. Returns code, headers (or nil when the
server couldn't be reached). `sink` is an ltn12 sink. Replaceable for tests.
--]]
function SelfUpdate.request(url, sink)
    local https = require("ssl.https")
    local socketutil = require("socketutil")
    socketutil:set_timeout(20, 60)
    local ok, code, headers = https.request{
        url = url,
        method = "GET",
        headers = { ["Accept"] = "application/vnd.github+json, */*" },
        sink = sink,
        verify = "peer",
        cafile = SelfUpdate.CA_FILE,
    }
    socketutil:reset_timeout()
    if not ok then return nil, nil end
    return tonumber(code), headers
end

--- The address a redirect points to, or nil when it isn't HTTPS.
function SelfUpdate.redirectTarget(from, location)
    if type(location) ~= "string" or location == "" then return nil end
    local target = require("socket.url").absolute(from, location)
    if type(target) ~= "string" or not target:match("^https://[^%s]+$") then return nil end
    return target
end

--[[
GET that follows redirects by hand, to HTTPS addresses only. `make_sink()` is called
for every attempt and returns a fresh sink (a redirect's own answer is thrown away).
Returns code, headers, final_url.
--]]
function SelfUpdate.get(url, make_sink, follow)
    for _hop = 0, SelfUpdate.MAX_REDIRECTS do
        local ok, code, headers = pcall(SelfUpdate.request, url, make_sink())
        if not ok then
            logger.info("khome: update request failed")
            return nil
        end
        if not (code and REDIRECTS[code]) or follow == false then return code, headers, url end
        local target = SelfUpdate.redirectTarget(url, headers and headers.location)
        if not target then return nil end
        url = target
    end
    return nil
end

--- A sink that keeps what arrives in memory, up to `limit` bytes.
local function textSink(chunks, limit)
    local size = 0
    return function(chunk)
        if chunk then
            size = size + #chunk
            if size > limit then return nil, "too big" end
            chunks[#chunks + 1] = chunk
        end
        return 1
    end
end

--- Fetch a small text. Returns code, body.
function SelfUpdate.fetchText(url, follow)
    local chunks
    local code, headers = SelfUpdate.get(url, function()
        chunks = {}
        return textSink(chunks, SelfUpdate.MAX_TEXT)
    end, follow)
    return code, chunks and table.concat(chunks) or "", headers
end

-- ----------------------------------------------------------------------------
-- Reading the answers

--- From GitHub's description of a release: { tag, notes, sha256, size } for `asset`.
-- sha256 and size are nil when the release doesn't have that file (or no digest).
function SelfUpdate.parseRelease(text, asset)
    local ok_json, json = pcall(require, "rapidjson")
    if not ok_json then return nil end
    local ok, release = pcall(json.decode, text)
    if not ok or type(release) ~= "table" or type(release.tag_name) ~= "string" then return nil end
    local out = { tag = release.tag_name }
    if type(release.body) == "string" then
        local notes = release.body:gsub("\r\n", "\n"):gsub("^%s+", ""):gsub("%s+$", "")
        if notes ~= "" then out.notes = notes end
    end
    if type(release.assets) == "table" then
        for _i, a in ipairs(release.assets) do
            if type(a) == "table" and a.name == asset then
                out.has_asset = true
                out.size = tonumber(a.size)
                if type(a.digest) == "string" then
                    out.sha256 = a.digest:lower():match("^sha256:(%x+)$")
                    if out.sha256 and #out.sha256 ~= 64 then out.sha256 = nil end
                end
            end
        end
    end
    return out
end

--- The checksum of `asset` in a sha256sums.txt ("<64 hex>  <name>" lines), or nil.
function SelfUpdate.parseSums(text, asset)
    for line in (text or ""):gmatch("[^\r\n]+") do
        local sum, name = line:match("^(%x+)%s+%*?(.-)%s*$")
        if sum and #sum == 64 and name == asset then return sum:lower() end
    end
    return nil
end

--- The tag a "/releases/latest" redirect points to, or nil.
function SelfUpdate.tagFromLocation(location)
    if type(location) ~= "string" then return nil end
    return location:match("/releases/tag/([^/%s?#]+)")
end

-- ----------------------------------------------------------------------------
-- Where things stand

--[[
Asks the release channel. Blocks while it does (run it through background()).
Returns an info table; see the top of this file.
--]]
function SelfUpdate.survey()
    local info = { installed = Version.current(), flavor = SelfUpdate.flavor() }
    local channel = SelfUpdate.channel()
    if not channel then
        info.state = "unavailable"
        return info
    end
    local u = urls(channel)
    local release
    local code, body = SelfUpdate.fetchText(u.api)
    if code == 200 then release = SelfUpdate.parseRelease(body, "") end
    local tag = release and release.tag
    if not tag then
        -- The API limits how often it answers; the release page's redirect names the tag too.
        local page_code, _body, headers = SelfUpdate.fetchText(u.latest, false)
        if page_code and REDIRECTS[page_code] then
            tag = SelfUpdate.tagFromLocation(headers and headers.location)
        end
    end
    if not tag then
        info.state = "offline"
        return info
    end
    info.latest = tag
    if not Version.isRelease(tag) then
        info.state = "foreign"
        return info
    end
    info.asset = SelfUpdate.assetName(channel, info.flavor, tag)
    if code == 200 then
        local details = SelfUpdate.parseRelease(body, info.asset) or {}
        info.notes, info.sha256, info.size = details.notes, details.sha256, details.size
    end
    if not info.sha256 then
        local sums_code, sums = SelfUpdate.fetchText(u.download .. "/" .. tag .. "/sha256sums.txt")
        if sums_code == 200 then info.sha256 = SelfUpdate.parseSums(sums, info.asset) end
    end
    if info.installed and Version.compare(tag, info.installed) <= 0 then
        info.state = "uptodate"
    elseif not info.sha256 then
        -- A newer release, but no package for this device with a published checksum.
        info.state = "nobuild"
    else
        info.state = "update"
        info.url = u.download .. "/" .. tag .. "/" .. info.asset
    end
    return info
end

-- ----------------------------------------------------------------------------
-- Background work

--[[
Runs func() in a background process and calls on_done(result) here when it has
finished: result is the table func returned, or nil if it failed. KOReader stays
usable meanwhile. Returns a handle with :cancel(). Replaceable for tests.
--]]
function SelfUpdate.background(func, on_done)
    local ffiutil = require("ffi/util")
    local UIManager = require("ui/uimanager")
    local dump = require("dump")
    local out = string.format("%s/khome-bg.%d.%d", P.var_tmp, os.time(), math.random(1, 1e6))
    local pid = ffiutil.runInSubProcess(function()
        local ok, result = pcall(func)
        local f = io.open(out .. ".tmp", "w")
        if f then
            f:write("return ", dump(ok and type(result) == "table" and result or nil))
            f:close()
            os.rename(out .. ".tmp", out)
        end
    end)
    local handle = { pid = pid, cancelled = false }
    if not pid then
        UIManager:nextTick(function() on_done(nil) end)
        return handle
    end
    local function poll()
        if handle.cancelled then return end
        if not ffiutil.isSubProcessDone(pid) then
            UIManager:scheduleIn(SelfUpdate.POLL, poll)
            return
        end
        local result
        local chunk = loadfile(out)
        if chunk then
            local ok, value = pcall(setfenv(chunk, {}))
            if ok and type(value) == "table" then result = value end
        end
        os.remove(out)
        on_done(result)
    end
    UIManager:scheduleIn(SelfUpdate.POLL, poll)
    function handle:cancel()
        self.cancelled = true
        ffiutil.terminateSubProcess(pid)
        os.remove(out)
        os.remove(out .. ".tmp")
    end
    return handle
end

-- ----------------------------------------------------------------------------
-- Downloading

--- The sha256 of a file as 64 hex digits, or nil.
function SelfUpdate.sha256File(path)
    local f = io.open(path, "rb")
    if not f then return nil end
    local sha2 = require("ffi/sha2")
    local feed = sha2.sha256()
    while true do
        local chunk = f:read(256 * 1024)
        if not chunk then break end
        feed(chunk)
    end
    f:close()
    return feed()
end

--- "v1.3.0" when that release's package is waiting for the next start, else nil.
function SelfUpdate.staged()
    local zip = SelfUpdate.stagedPath()
    if lfs.attributes(zip, "mode") ~= "file" or lfs.attributes(zip .. ".sha256", "mode") ~= "file" then
        return nil
    end
    local tag = C.readFirstLine(zip .. ".tag")
    return tag and tag:match("^(v[%d.]+)%s*$") or nil
end

function SelfUpdate.clearStaged()
    local zip = SelfUpdate.stagedPath()
    for _i, suffix in ipairs({ "", ".sha256", ".tag", ".part" }) do os.remove(zip .. suffix) end
end

--[[
The download itself (blocking: meant for the background process). Fetches info.url to
a ".part" file, checks size and sha256, and only then renames it into place with the
checksum next to it. Returns { ok = true } or { ok = false, why = <code> }:
"space", "network", "size", "checksum", "write".
--]]
function SelfUpdate.fetchPackage(info)
    if type(info) ~= "table" or type(info.url) ~= "string" or type(info.sha256) ~= "string"
        or #info.sha256 ~= 64 or not Version.isRelease(info.latest) then
        return { ok = false, why = "network" }
    end
    local zip = SelfUpdate.stagedPath()
    local part = zip .. ".part"
    util.makePath(otaDir())
    SelfUpdate.clearStaged()
    local du = util.diskUsage(otaDir())
    if du and du.available and du.available < SelfUpdate.NEED_FREE then
        return { ok = false, why = "space" }
    end
    local limit = SelfUpdate.MAX_PACKAGE
    local write_failed = false
    local code = SelfUpdate.get(info.url, function()
        -- Every attempt (each redirect answers too) starts the file again.
        local f = io.open(part, "wb")
        local size = 0
        return function(chunk)
            if not f then
                write_failed = true
                return nil, "cannot write"
            end
            if not chunk then
                f:close()
                f = nil
                return 1
            end
            size = size + #chunk
            if size > limit then
                f:close()
                f = nil
                return nil, "too big"
            end
            if not f:write(chunk) then
                write_failed = true
                f:close()
                f = nil
                return nil, "cannot write"
            end
            return 1
        end
    end)
    if code ~= 200 then
        os.remove(part)
        return { ok = false, why = write_failed and "write" or "network" }
    end
    local size = lfs.attributes(part, "size")
    if not size or size == 0 or (info.size and size ~= info.size) then
        os.remove(part)
        return { ok = false, why = "size" }
    end
    if SelfUpdate.sha256File(part) ~= info.sha256 then
        os.remove(part)
        return { ok = false, why = "checksum" }
    end
    if not (C.writeFile(zip .. ".sha256", info.sha256 .. "\n") and C.writeFile(zip .. ".tag", info.latest .. "\n")
        and os.rename(part, zip)) then
        SelfUpdate.clearStaged()
        return { ok = false, why = "write" }
    end
    return { ok = true }
end

--- One sentence for a download that didn't work out.
function SelfUpdate.problem(why)
    if why == "space" then
        return _("There isn't enough free space for the update. Remove a few books and try again.")
    elseif why == "checksum" or why == "size" then
        return _("The download was damaged, so nothing was changed. Try again.")
    elseif why == "write" then
        return _("The update couldn't be saved. Free some space and try again.")
    end
    return _("The download stopped. Check Wi-Fi and try again.")
end

--[[
Downloads info's package in the background. callbacks.on_progress(fraction) while it
runs (when the size is known), callbacks.on_done(ok, sentence) at the end. Returns a
handle with :cancel().
--]]
function SelfUpdate.download(info, callbacks)
    callbacks = callbacks or {}
    local UIManager = require("ui/uimanager")
    local part = SelfUpdate.stagedPath() .. ".part"
    local finished = false
    local handle
    local function progress()
        if finished or (handle and handle.cancelled) then return end
        if callbacks.on_progress and info.size and info.size > 0 then
            local have = lfs.attributes(part, "size") or 0
            callbacks.on_progress(math.min(1, have / info.size))
        end
        UIManager:scheduleIn(SelfUpdate.POLL, progress)
    end
    handle = SelfUpdate.background(function() return SelfUpdate.fetchPackage(info) end, function(result)
        finished = true
        local ok = type(result) == "table" and result.ok == true
        if not ok then SelfUpdate.clearStaged() end
        if callbacks.on_done then
            callbacks.on_done(ok, not ok and SelfUpdate.problem(type(result) == "table" and result.why or nil) or nil)
        end
    end)
    UIManager:scheduleIn(SelfUpdate.POLL, progress)
    return handle
end

return SelfUpdate
