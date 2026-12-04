--[[--
Websites the reader added to the Store.

Any website can be put on the Store tab: a shop, a publisher, a library. khome keeps
its name and address and nothing else. A website opens in the Browser app, where the
reader browses it themselves; an address that is a book catalog (OPDS) opens in the
catalog browser instead. khome never reads or automates the site on its own.

    local Sites = require("khomestore_sites")
    Sites.list()                 -- { { title = "…", url = "https://…" }, … }
    Sites.add("example.org")     -- the new entry, or nil and why ("address", "there")
    Sites.rename(url, "Name")    -- true when renamed
    Sites.remove(url)            -- true when removed
    Sites.isCatalog(url)         -- does the address look like a book catalog?

The list is the setting `khome_store_sites`.
--]]

local util = require("util")

local KEY = "khome_store_sites"

local Sites = {}

Sites.MAX_TITLE = 60

--- A full address from what was typed, or nil when it isn't one.
-- "example.org/books" becomes "https://example.org/books". Only http and https.
function Sites.normalize(text)
    if type(text) ~= "string" then return nil end
    local url = util.trim(text)
    if url == "" or url:find("[%s%c\"<>]") then return nil end
    local scheme, rest = url:match("^(%a[%w+.-]*)://(.*)$")
    if scheme then
        scheme = scheme:lower()
        if scheme ~= "http" and scheme ~= "https" then return nil end
    else
        scheme, rest = "https", url
    end
    local authority, path = rest:match("^([^/?#]*)(.*)$")
    if authority:find("@", 1, true) then return nil end -- no sign-ins kept in an address
    local host, port = authority:match("^([^:]+):(%d+)$")
    host = (host or authority):lower()
    -- A name with a dot in it (example.org), or this machine's own name for tests.
    local named = host:match("^[%w-]+%.[%w.-]*%w$") or host == "localhost"
    if not named or host:find("..", 1, true) then return nil end
    return scheme .. "://" .. host .. (port and (":" .. port) or "") .. path
end

--- The website's name as written in its address, without "www.".
function Sites.host(url)
    local host = type(url) == "string" and url:match("^%a[%w+.-]*://([^/:?#]+)") or nil
    return host and (host:gsub("^www%.", "")) or nil
end

-- Two addresses are the same place when they differ only by scheme, "www.", case of
-- the name or a trailing slash.
local function key(url)
    local rest = url:gsub("^%a[%w+.-]*://", "")
    local host, path = rest:match("^([^/?#]*)(.*)$")
    return host:lower():gsub("^www%.", "") .. path:gsub("/+$", "")
end

--- Does the address look like a book catalog (OPDS) and not a page for people?
function Sites.isCatalog(url)
    if type(url) ~= "string" then return false end
    local path = url:lower():gsub("^%a[%w+.-]*://[^/?#]*", ""):gsub("[?#].*$", "")
    return path:find("opds", 1, true) ~= nil or path:match("%.atom$") ~= nil
end

local function clean(title)
    if type(title) ~= "string" then return nil end
    title = util.trim(util.fixUtf8(title, "?"):gsub("%c", " "))
    if title == "" then return nil end
    if #title > Sites.MAX_TITLE then
        title = title:sub(1, Sites.MAX_TITLE)
        title = util.fixUtf8(title, ""):gsub("%s+$", "")
    end
    return title
end

--- The websites, in the order they were added.
function Sites.list()
    local saved = G_reader_settings:readSetting(KEY)
    local list = {}
    for _i, site in ipairs(type(saved) == "table" and saved or {}) do
        local url = type(site) == "table" and Sites.normalize(site.url) or nil
        if url then
            table.insert(list, { title = clean(site.title) or Sites.host(url), url = url })
        end
    end
    return list
end

local function save(list)
    G_reader_settings:saveSetting(KEY, list)
end

local function find(list, url)
    local wanted = key(url)
    for i, site in ipairs(list) do
        if key(site.url) == wanted then return i end
    end
end

--- Adds a website. `title` is optional: without one it is named after its address.
-- @treturn table the new entry
-- @treturn string when nil: "address" (that isn't an address) or "there" (already added)
function Sites.add(text, title)
    local url = Sites.normalize(text)
    if not url then return nil, "address" end
    local list = Sites.list()
    if find(list, url) then return nil, "there" end
    local site = { title = clean(title) or Sites.host(url), url = url }
    table.insert(list, site)
    save(list)
    return site
end

function Sites.rename(url, title)
    local list = Sites.list()
    local i = type(url) == "string" and find(list, url) or nil
    title = clean(title)
    if not i or not title then return false end
    list[i].title = title
    save(list)
    return true
end

function Sites.remove(url)
    local list = Sites.list()
    local i = type(url) == "string" and find(list, url) or nil
    if not i then return false end
    table.remove(list, i)
    save(list)
    return true
end

return Sites
