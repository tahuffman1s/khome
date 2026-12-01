--[[
Sleep-screen pictures: the pictures khome can show while the Kindle is asleep.

They live in one folder, visible over USB, so pictures can be copied there by hand;
"Send books over Wi-Fi" puts any picture it receives there too. KOReader's sleep
screen already knows how to show a random picture from a folder; this module manages
the folder and points KOReader at it.

    local Pics = require("khome_sleeppics")
    Pics.dir()                 -- the folder
    Pics.list()                -- { { name, path, size, time }, ... } newest first
    Pics.remove(path)          -- true, or false if it isn't one of ours
    Pics.inUse() / Pics.use()  -- is the sleep screen showing these pictures? / make it so
--]]

local C = require("khome_common")
local lfs = require("libs/libkoreader-lfs")
local T = require("ffi/util").template
local _ = require("gettext")

local P = C.paths

local Pics = {}

--- The folder for sleep-screen pictures.
function Pics.dir()
    if os.getenv("KHOME_SLEEP_DIR") then return os.getenv("KHOME_SLEEP_DIR") end
    if C.exists(P.us) then return P.us .. "/screensavers" end
    return require("datastorage"):getDataDir() .. "/screensavers"
end

local function isPictureName(name)
    local ext = name:match("%.([%w]+)$")
    ext = ext and ext:lower()
    return ext == "png" or ext == "jpg" or ext == "jpeg"
end

--- Installed pictures, newest first.
function Pics.list()
    local dir = Pics.dir()
    local list = {}
    if lfs.attributes(dir, "mode") ~= "directory" then return list end
    for name in lfs.dir(dir) do
        if name:sub(1, 1) ~= "." and isPictureName(name) then
            local attr = lfs.attributes(dir .. "/" .. name)
            if attr and attr.mode == "file" then
                table.insert(list, { name = name, path = dir .. "/" .. name, size = attr.size, time = attr.modification })
            end
        end
    end
    table.sort(list, function(a, b)
        if a.time ~= b.time then return a.time > b.time end
        return a.name < b.name
    end)
    return list
end

--- "png" or "jpg" if the file really is one (by its first bytes), else nil.
function Pics.kindOf(path)
    local f = io.open(path, "rb")
    if not f then return nil end
    local head = f:read(8) or ""
    f:close()
    if head:sub(1, 8) == "\137PNG\r\n\26\n" then return "png" end
    if head:sub(1, 3) == "\255\216\255" then return "jpg" end
    return nil
end

-- ----------------------------------------------------------------------------
-- Getting pictures from the internet (Reader Backdrop's pictures are hosted by UploadThing)

Pics.MAX_BYTES = 15 * 1024 * 1024
Pics.TIMEOUT = 60
Pics.CACHE_KEEP = 24 -- pictures can be over a megabyte each
-- The only hosts pictures are downloaded from.
Pics.HOSTS = { "utfs.io", "ufs.sh", "uploadthing.com", "readerbackdrop.com" }

--- Is this an https address on one of those hosts?
function Pics.allowedUrl(url)
    if type(url) ~= "string" or url:find("[%s\"'\\%c]") then return false end
    local host = url:match("^https://([^/:?#@]+)[/?#]") or url:match("^https://([^/:?#@]+)$")
    if not host then return false end
    host = host:lower()
    for _i, allowed in ipairs(Pics.HOSTS) do
        if host == allowed or host:sub(-(#allowed + 1)) == "." .. allowed then return true end
    end
    return false
end

--- A tidy file name stem from a picture's title: no path parts, no odd characters.
function Pics.safeStem(title)
    local stem = tostring(title or ""):gsub("[%c/\\:*?\"<>|]", " "):gsub("%.+", "."):gsub("%s+", " ")
    stem = stem:gsub("^[%s%.]+", ""):gsub("[%s%.]+$", "")
    if #stem > 60 then
        stem = stem:sub(1, 60)
        -- don't cut a multi-byte character in half
        while #stem > 0 and stem:byte(#stem) >= 128 and stem:byte(#stem) < 192 do stem = stem:sub(1, -2) end
        if #stem > 0 and stem:byte(#stem) >= 192 then stem = stem:sub(1, -2) end
        stem = stem:gsub("%s+$", "")
    end
    if stem == "" then stem = "picture" end
    return stem
end

--- A name in `dir` that isn't taken: "Moon.png", "Moon (2).png", ...
function Pics.freeName(dir, stem, ext, exists)
    exists = exists or C.exists
    for i = 1, 999 do
        local name = i == 1 and (stem .. "." .. ext) or string.format("%s (%d).%s", stem, i, ext)
        if not exists(dir .. "/" .. name) then return name end
    end
    return nil
end

--- The command that downloads `url` to `out`: https only, certificates checked (against
-- the authorities KOReader ships, when they are there), limited in time and size.
--[[
Is the curl here built on NSS (a PocketBook's is: "libcurl/7.82.0 NSS/3.30.2")? NSS
can't load a PEM bundle given with --cacert (curl fails with 77), so such a curl checks
certificates against the system's own authorities instead (still checked).
--]]
local nss
function Pics.curlUsesNss()
    if nss == nil then nss = C.popen("curl --version"):find("NSS/", 1, true) ~= nil end
    return nss
end

function Pics.fetchCommand(url, out)
    local ca = ""
    local bundle = lfs.currentdir() .. "/data/ca-bundle.crt"
    if lfs.attributes(bundle, "mode") == "file" and not Pics.curlUsesNss() then
        ca = " --cacert " .. C.shellQuote(bundle)
    end
    return string.format("curl -fsSL --proto '=https' --proto-redir '=https'%s --connect-timeout 20 --max-time %d --max-filesize %d -o %s %s",
        ca, Pics.TIMEOUT, Pics.MAX_BYTES, C.shellQuote(out), C.shellQuote(url))
end

--- Where looked-at pictures are kept for a while, so choosing one doesn't download it twice.
function Pics.cacheDir()
    return os.getenv("KHOME_SLEEP_CACHE") or (require("datastorage"):getDataDir() .. "/cache/khome-sleep-pictures")
end

function Pics.cachePath(url)
    return Pics.cacheDir() .. "/" .. require("ffi/sha2").md5(url)
end

--- Keep only the newest pictures in the cache.
function Pics.trimCache(keep)
    local dir = Pics.cacheDir()
    if lfs.attributes(dir, "mode") ~= "directory" then return end
    local files = {}
    for name in lfs.dir(dir) do
        local attr = name:sub(1, 1) ~= "." and lfs.attributes(dir .. "/" .. name)
        if attr and attr.mode == "file" then table.insert(files, { path = dir .. "/" .. name, time = attr.modification }) end
    end
    table.sort(files, function(a, b) return a.time > b.time end)
    for i = (keep or Pics.CACHE_KEEP) + 1, #files do os.remove(files[i].path) end
end

local queue, working = {}, false

local function pump()
    if working then return end
    local job = table.remove(queue, 1)
    if not job then return end
    working = true
    local function finish(path)
        working = false
        for _i, cb in ipairs(job.callbacks) do cb(path) end
        pump()
    end
    local dest = Pics.cachePath(job.url)
    if Pics.kindOf(dest) then return finish(dest) end
    require("util").makePath(Pics.cacheDir())
    local part = dest .. ".part"
    C.runQuiet(Pics.fetchCommand(job.url, part), function(code)
        local attr = lfs.attributes(part)
        if code ~= 0 or not attr or attr.size == 0 or attr.size > Pics.MAX_BYTES or not Pics.kindOf(part)
            or not os.rename(part, dest) then
            os.remove(part)
            return finish(nil)
        end
        finish(dest)
    end, 0.25)
end

--[[
Fetch one picture to look at. cb(path) with a local copy, or cb(nil) when it couldn't be
fetched or isn't a picture. One download runs at a time; asking twice for the same
picture downloads it once.
--]]
function Pics.fetch(url, cb)
    if not Pics.allowedUrl(url) then
        cb(nil)
        return
    end
    local cached = Pics.cachePath(url)
    if Pics.kindOf(cached) then
        cb(cached)
        return
    end
    for _i, job in ipairs(queue) do
        if job.url == url then
            table.insert(job.callbacks, cb)
            return
        end
    end
    table.insert(queue, { url = url, callbacks = { cb } })
    pump()
end

--- Drop downloads that haven't started (the user moved on to another page).
function Pics.cancelPending()
    queue = {}
end

local function copyFile(from, to)
    local src = io.open(from, "rb")
    if not src then return false end
    local dst = io.open(to, "wb")
    if not dst then
        src:close()
        return false
    end
    local ok = true
    while true do
        local chunk = src:read(65536)
        if not chunk then break end
        if not dst:write(chunk) then
            ok = false
            break
        end
    end
    src:close()
    if not dst:close() then ok = false end
    if not ok then os.remove(to) end
    return ok
end

--- Add a picture from the internet to the sleep-screen pictures.
-- cb(path) or cb(nil, one sentence).
function Pics.install(url, title, cb)
    if not Pics.allowedUrl(url) then
        cb(nil, _("That picture's address isn't one khome downloads from."))
        return
    end
    Pics.fetch(url, function(cached)
        if not cached then
            cb(nil, _("The picture couldn't be downloaded. Check Wi-Fi and try again."))
            return
        end
        local dir = Pics.dir()
        require("util").makePath(dir)
        local name = Pics.freeName(dir, Pics.safeStem(title), Pics.kindOf(cached))
        if not name or not copyFile(cached, dir .. "/" .. name) then
            cb(nil, _("The picture couldn't be saved. Free some space and try again."))
            return
        end
        cb(dir .. "/" .. name)
    end)
end

--- Remove an installed picture. Only files directly inside the folder are touched.
function Pics.remove(path)
    local dir = Pics.dir()
    if type(path) ~= "string" or path:sub(1, #dir + 1) ~= dir .. "/" then return false end
    local name = path:sub(#dir + 2)
    if name == "" or name:find("/", 1, true) or name:find("..", 1, true) or not isPictureName(name) then return false end
    return os.remove(path) and true or false
end

--- Is the sleep screen set to show these pictures?
function Pics.inUse()
    return G_reader_settings:readSetting("screensaver_type") == "random_image"
        and G_reader_settings:readSetting("screensaver_dir") == Pics.dir()
end

--- Show these pictures while asleep (a different one each time).
function Pics.use()
    G_reader_settings:saveSetting("screensaver_type", "random_image")
    G_reader_settings:saveSetting("screensaver_dir", Pics.dir())
end

--- "3 pictures"
function Pics.countText(n)
    local N_ = _.ngettext
    return T(N_("%1 picture", "%1 pictures", n), n)
end

return Pics
