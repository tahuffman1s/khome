--[[
Reader Backdrop (readerbackdrop.com): a free community gallery of sleep-screen pictures.

khome talks to it only through the feed the site offers for KOReader plugins:

    GET https://www.readerbackdrop.com/api/koreader/images?page=N
    Authorization: Bearer <the user's own API key, from their Profile, Settings>

    -> { "images": [ { "title": "...", "url": "https://utfs.io/f/..." }, ... 20 of them ],
         "has_next": true, "next_page": 2 }                   (seen on 2026-11-28)

The feed only answers KOReader: a request must carry KOReader's own client string
(anything else gets 403 "Unrecognised KOReader client string"). So the request is made
with KOReader's own network code, which sends that string by itself; khome is KOReader,
and does not dress the request up as anything else.

The site's Terms of Service forbid scraping and bulk downloading, and say keys are
personal. So: one page is fetched when the user asks for it, pages are remembered for
the session, requests are spaced out, and the key leaves this device only in that
header, over HTTPS with the certificate and host name checked. The key is kept in a
file only its owner can read and is never logged.

    local RB = require("khome_readerbackdrop")
    RB.hasKey(), RB.setKey(text), RB.clearKey()
    RB.importKeyFile()          -- read the key from a text file copied over USB
    RB.fetch(page, cb)          -- cb({ items = { { title, url }, ... }, next = N|nil }) or cb(nil, sentence)
--]]

local C = require("khome_common")
local lfs = require("libs/libkoreader-lfs")
local logger = require("logger")
local util = require("util")
local T = require("ffi/util").template
local _ = require("gettext")

local P = C.paths

local RB = {}

RB.NAME = "Reader Backdrop"
RB.SITE = "readerbackdrop.com"
RB.BASE = "https://www.readerbackdrop.com"
RB.FEED = "/api/koreader/images"
RB.MIN_GAP = 2 -- seconds between requests to the feed
RB.KEY_FILES = { "readerbackdrop.key", "readerbackdrop.txt", "readerbackdrop.key.txt" }
-- The certificate authorities KOReader ships with.
RB.CA_FILE = "data/ca-bundle.crt"

-- ----------------------------------------------------------------------------
-- The key

--[[
Where the key is kept: never on storage a computer can read. On a Kindle, /var/local;
on a PocketBook only its rooted private folder (khome_pbterminals.privateDir), and
nowhere at all without root: there the gallery isn't offered (RB.canKeepKey()).
`create` false: don't make the PocketBook's folder, only find it.
--]]
function RB.keyPath(create)
    if os.getenv("KHOME_RB_KEY_FILE") then return os.getenv("KHOME_RB_KEY_FILE") end
    if require("khome_platform").isPocketBook() then
        local dir = require("khome_pbterminals").privateDir(create)
        return dir and (dir .. "/readerbackdrop.key") or nil
    end
    if C.exists(P.var_local) and C.exists(P.us) then
        return P.var_local .. "/khome/readerbackdrop.key"
    end
    return require("datastorage"):getSettingsDir() .. "/khome-readerbackdrop.key"
end

--- A key as the site hands it out: one run of ordinary characters, nothing that could
-- break out of a header. Returns the tidied key, or nil.
function RB.cleanKey(text)
    if type(text) ~= "string" then return nil end
    local key = text:gsub("^%s+", ""):gsub("%s+$", "")
    key = key:gsub("^[Bb]earer%s+", "")
    if #key < 8 or #key > 256 then return nil end
    if key:find("[^%w%-%._~%+/=]") then return nil end
    return key
end

-- Write `data` to `path` so that only the owner can ever read it.
local function writePrivate(path, data)
    util.makePath(path:match("^(.*)/[^/]*$") or ".")
    os.remove(path)
    -- Make the empty file private first, then put the secret in.
    local f = io.open(path, "w")
    if not f then return false end
    f:close()
    os.execute("chmod 600 " .. C.shellQuote(path))
    f = io.open(path, "w")
    if not f then return false end
    f:write(data)
    f:close()
    return true
end

--- Is there a private place for the key here? (A PocketBook without root has none.)
function RB.canKeepKey()
    if not require("khome_platform").isPocketBook() then return true end
    local Terms = require("khome_pbterminals")
    return Terms.privateDir(false) ~= nil or Terms.offered()
end

function RB.getKey()
    local path = RB.keyPath(false)
    return path and RB.cleanKey(C.readFirstLine(path) or "") or nil
end

function RB.hasKey()
    return RB.getKey() ~= nil
end

--- Remember the key. Returns true, or false when it doesn't look like a key.
function RB.setKey(text)
    local key = RB.cleanKey(text)
    if not key then return false end
    RB._pages = nil
    local path = RB.keyPath()
    if not path then return false end
    return writePrivate(path, key .. "\n")
end

function RB.clearKey()
    RB._pages = nil
    local path = RB.keyPath(false)
    if path then os.remove(path) end
end

--- Folders where a key file copied over USB may be.
function RB.importDirs()
    local dirs = {}
    if C.exists(P.us) then
        table.insert(dirs, P.us)
        table.insert(dirs, P.us .. "/documents")
    else
        local Device = require("device")
        local home = G_reader_settings:readSetting("home_dir") or Device.home_dir
        if home then table.insert(dirs, home) end
    end
    return dirs
end

--- Looks for a text file holding the key (copied over USB, since typing it on e-ink is
-- no fun), stores the key, and deletes the file. Returns true when a key was taken.
function RB.importKeyFile(dirs)
    for _i, dir in ipairs(dirs or RB.importDirs()) do
        for _j, name in ipairs(RB.KEY_FILES) do
            local path = dir .. "/" .. name
            if lfs.attributes(path, "mode") == "file" then
                if RB.setKey(C.readFirstLine(path) or "") then
                    os.remove(path)
                    return true
                end
            end
        end
    end
    return false
end

-- ----------------------------------------------------------------------------
-- Reading the feed's answer

--[[
Turns the feed's answer (decoded JSON) into { items = { { title, url }, ... }, next = N|nil }.
Returns nil when it isn't the answer described at the top of this file.
Entries without a usable https address are left out.
--]]
function RB.parse(data, asked)
    if type(data) ~= "table" or type(data.images) ~= "table" then return nil end
    local items = {}
    for _i, raw in ipairs(data.images) do
        if type(raw) == "table" and type(raw.url) == "string" and raw.url:match("^https://[^%s\"'\\]+$") then
            local title = type(raw.title) == "string" and raw.title:gsub("%c", " "):gsub("^%s+", ""):gsub("%s+$", "") or ""
            if title == "" then title = _("Untitled") end
            table.insert(items, { title = title, url = raw.url })
        end
    end
    local following
    if data.has_next == true then
        following = tonumber(data.next_page) or ((tonumber(asked) or 1) + 1)
    end
    return { items = items, next = following }
end

--- One sentence for an answer that isn't pictures. `detail` is the feed's own error text.
function RB.problem(http_code, detail)
    detail = type(detail) == "string" and detail:lower() or ""
    if http_code == 403 and detail:find("client", 1, true) then
        return _("Reader Backdrop didn't recognise khome as a reader app. Please report this.")
    elseif http_code == 401 or http_code == 403 then
        return _("Reader Backdrop didn't accept the key. Check it in your Reader Backdrop profile and enter it again.")
    elseif http_code == 429 then
        return _("Reader Backdrop asked khome to slow down. Try again in a few minutes.")
    elseif type(http_code) == "number" and http_code >= 500 then
        return _("Reader Backdrop is having trouble right now. Try again later.")
    elseif type(http_code) ~= "number" then
        return _("Reader Backdrop couldn't be reached. Check Wi-Fi and try again.")
    end
    return _("Reader Backdrop answered in a way khome doesn't understand. Please report this.")
end

-- ----------------------------------------------------------------------------
-- Asking the feed

function RB.feedUrl(page)
    return string.format("%s%s?page=%d", RB.BASE, RB.FEED, math.max(1, math.floor(tonumber(page) or 1)))
end

--[[
The request itself, made with KOReader's own network code. Returns http_code, body.
Replaceable for tests (RB.request = function(url, key) ... end).
The certificate must chain to an authority KOReader ships, and match the host name.
--]]
function RB.request(url, key)
    local https = require("ssl.https")
    local ltn12 = require("ltn12")
    local socketutil = require("socketutil")
    local chunks = {}
    socketutil:set_timeout(15, 30)
    local ok, code = https.request{
        url = url,
        method = "GET",
        headers = { ["Authorization"] = "Bearer " .. key, ["Accept"] = "application/json" },
        sink = ltn12.sink.table(chunks),
        verify = "peer",
        cafile = RB.CA_FILE,
    }
    socketutil:reset_timeout()
    if not ok then return nil, nil end
    return tonumber(code), table.concat(chunks)
end

--[[
Fetch one page of the feed. cb(result) with { items, next }, or cb(nil, sentence).
Pages already fetched this session are answered from memory; requests are at least
MIN_GAP seconds apart. The request blocks for a moment: show a "one moment" first.
--]]
function RB.fetch(page, cb)
    page = math.max(1, math.floor(tonumber(page) or 1))
    local key = RB.getKey()
    if not key then
        cb(nil, _("Enter your Reader Backdrop key first."))
        return
    end
    RB._pages = RB._pages or {}
    if RB._pages[page] then
        cb(RB._pages[page])
        return
    end
    local UIManager = require("ui/uimanager")
    local wait = RB.MIN_GAP - (os.time() - (RB._last or 0))
    if wait > 0 then
        UIManager:scheduleIn(wait, function() RB.fetch(page, cb) end)
        return
    end
    RB._last = os.time()

    local ok_req, http_code, body = pcall(RB.request, RB.feedUrl(page), key)
    if not ok_req then
        logger.info("khome: Reader Backdrop feed: request failed")
        http_code, body = nil, nil
    end
    local data
    if body then
        local ok_json, json = pcall(require, "rapidjson")
        if ok_json then
            local ok, decoded = pcall(json.decode, body)
            if ok then data = decoded end
        end
    end
    if http_code ~= 200 then
        logger.info("khome: Reader Backdrop feed answered", http_code)
        cb(nil, RB.problem(http_code, type(data) == "table" and (data.detail or data.error) or nil))
        return
    end
    local result = RB.parse(data, page)
    if not result then
        logger.info("khome: Reader Backdrop feed: answer not understood,", body and #body or 0, "bytes")
        cb(nil, RB.problem(200))
        return
    end
    RB._pages[page] = result
    cb(result)
end

--- Forget what was fetched (to look for new pictures).
function RB.refresh()
    RB._pages = nil
end

--- How to get a key, in plain words.
function RB.keyHelp()
    return T(require("khome_platform").text(_("Reader Backdrop is a free gallery of sleep-screen pictures, made by its community. To browse it here you need your own key:\n\n1. On a phone or computer, make a free account at %1.\n2. Open your profile, then Settings, and copy the API key.\n3. Type it here. Or save it in a text file named readerbackdrop.key, copy that file to the Kindle, and choose \"Read the key from a file\".")), RB.SITE)
end

return RB
