--[[
The Store tab: places to get books.

First the free sources khome knows: public libraries of books that cost nothing and
carry no copy protection. Each one opens in the catalog browser, where a book is
found, downloaded and added to the library.

Then the websites the reader added themselves: any website (a shop, a publisher, a
library). One opens in the Browser app, where the reader looks around and saves books
themselves; an address that is a book catalog opens in the catalog browser. khome
keeps the name and the address and never reads or automates a website on its own.

Below them are the two other ways to get books onto the device.

Nothing is bought through khome: a website that sells books does its own selling.
--]]

local Event = require("ui/event")
local UIManager = require("ui/uimanager")
local T = require("ffi/util").template
local _ = require("gettext")

local Kit = require("khomekit")
local Shell = require("khomeui_shell")

local Store = {}

-- The store plugin (khomestore) of the running app, or nil when it is turned off.
local function storePlugin(shell)
    local ui = shell and shell.ui
    return ui and ui.khomestore
end

--- The free catalogs to show: { { id, title, description, url, needs_login, login_note }, ... }
function Store.catalogs(shell)
    local plugin = storePlugin(shell)
    if not (plugin and plugin.store) then return {} end
    local ok, list = pcall(function() return plugin.store:opdsCatalogs() end)
    return ok and type(list) == "table" and list or {}
end

--- What a catalog's row says under its name.
function Store.describe(catalog)
    local text = catalog.description or ""
    if catalog.needs_login and catalog.login_note then
        text = text ~= "" and (text .. " " .. catalog.login_note) or catalog.login_note
    end
    return text
end

-- The khome plugin's modules (its folder is on the path once all plugins have loaded).
local function mod(name)
    local ok, m = pcall(require, name)
    return ok and m or nil
end

-- The oldest Browser app that opens at an address it is handed.
Store.BROWSER_ID = "browser"
Store.BROWSER_MIN = "1.2.0"

--- The reader's own websites keeper (khomestore_sites), or nil when the store is off.
function Store.sitesOf(shell)
    local plugin = storePlugin(shell)
    return plugin and plugin.sites or nil
end

--- The websites the reader added: { { title, url }, ... }
function Store.sites(shell)
    local Sites = Store.sitesOf(shell)
    if not Sites then return {} end
    local ok, list = pcall(Sites.list)
    return ok and type(list) == "table" and list or {}
end

--- How a website would be opened: "catalog", "browser", or nil and the reason
-- ("no_browser": the Browser app isn't installed; "old_browser": it needs updating).
function Store.siteOpener(shell, site)
    local Sites = Store.sitesOf(shell)
    if Sites and Sites.isCatalog(site.url) then return "catalog" end
    local KApps = mod("khome_apps")
    local app = KApps and KApps.get(Store.BROWSER_ID)
    if not app or not KApps.fits(app) then return nil, "no_browser" end
    local Version = mod("khome_version")
    if Version and Version.compare("v" .. tostring(app.version), "v" .. Store.BROWSER_MIN) < 0 then
        return nil, "old_browser"
    end
    return "browser", app
end

function Store.openSite(shell, site)
    local how, detail = Store.siteOpener(shell, site)
    if how == "catalog" then
        return Store.open(shell, { title = site.title, url = site.url })
    elseif how == "browser" then
        local ok, why = mod("khome_apps").open(detail, shell, { url = site.url })
        if not ok then Kit.error(why, _("Try again, or update the Browser app under Apps, Get apps.")) end
    elseif detail == "old_browser" then
        Kit.error(_("The Browser app is too old to open a website from here."),
            _("Update it under Apps, Get apps."))
    else
        Kit.error(_("Websites open in the Browser app, which isn't installed."),
            _("Install it under Apps, Get apps."))
    end
end

function Store.addSite(shell)
    local Sites = Store.sitesOf(shell)
    if not Sites then return end
    Kit.input{
        title = _("Add a website"),
        subtitle = _("Type the website's address."),
        hint = "example.org",
        ok_text = _("Add"),
        on_done = function(text)
            local site, why = Sites.add(text)
            if site then
                shell:updateTab("store")
            elseif why == "there" then
                Kit.message(_("That website is already in the Store."))
            else
                Kit.error(_("That isn't a website's address."), _("Type it like example.org and try again."))
            end
        end,
    }
end

-- What can be done with a website (a long press on its row).
function Store.siteChoices(shell, site)
    local Sites = Store.sitesOf(shell)
    if not Sites then return end
    Kit.sheet{
        title = site.title,
        close_text = _("Cancel"),
        items = {
            { text = _("Open"), primary = true, on_tap = function() Store.openSite(shell, site) end },
            { text = _("Change its name"), on_tap = function()
                Kit.input{
                    title = _("Change its name"),
                    text = site.title,
                    ok_text = _("Save"),
                    on_done = function(text)
                        if Sites.rename(site.url, text) then shell:updateTab("store") end
                    end,
                }
            end },
            { text = _("Show its address"), on_tap = function() Kit.message(site.url) end },
            { text = _("Remove from the Store"), on_tap = function()
                Kit.confirm{
                    text = T(_("Remove %1 from the Store? Books you saved from it stay in your library."), site.title),
                    ok_text = _("Remove"),
                    on_ok = function()
                        Sites.remove(site.url)
                        shell:updateTab("store")
                    end,
                }
            end },
        },
    }
end

function Store.open(shell, catalog)
    local plugin = storePlugin(shell)
    if not plugin then
        Kit.error(_("The store is turned off."), _("Turn it on under Settings, Apps and tools, Add-ons."))
        return
    end
    local function go()
        -- Downloads go where the library looks.
        local ok_books, Books = pcall(require, "khomeui_books")
        local dir = ok_books and Books.libraryDir() or nil
        local ok, why = plugin:openOpdsCatalog(catalog, { download_dir = dir })
        if not ok then
            Kit.error(why or _("The catalog couldn't be opened."), _("Check Wi-Fi and try again."))
        end
    end
    local NetworkMgr = require("ui/network/manager")
    if NetworkMgr:isOnline() then
        go()
    else
        -- Asks to turn Wi-Fi on first where it can.
        NetworkMgr:runWhenOnline(go)
    end
end

-- The reader's own websites, and the row that adds one.
local function siteRows(shell, rows)
    local Sites = Store.sitesOf(shell)
    if not Sites then return end
    table.insert(rows, Kit.sectionHeader(_("Websites")))
    local sites = Store.sites(shell)
    for _i, site in ipairs(sites) do
        local host = Sites.host(site.url)
        table.insert(rows, Kit.row{
            title = site.title,
            subtitle = host ~= site.title and host or nil,
            chevron = true,
            on_tap = function() Store.openSite(shell, site) end,
            on_hold = function() Store.siteChoices(shell, site) end,
        })
    end
    table.insert(rows, Kit.row{
        title = _("Add a website"),
        subtitle = _("Any website with books: a shop, a publisher, a library."),
        chevron = true,
        on_tap = function() Store.addSite(shell) end,
    })
    if #sites > 0 then
        table.insert(rows, Kit.textRow(_("Hold a website to rename or remove it."), { role = "small" }))
    end
    table.insert(rows, Kit.textRow(
        _("Books sold with copy protection (DRM) can't be opened here. Look for books sold without it."),
        { role = "small" }))
end

local function catalogRows(shell, rows)
    table.insert(rows, Kit.sectionHeader(_("Free books")))
    table.insert(rows, Kit.textRow(_("These libraries give books away. They are free to keep and have no copy protection. You need Wi-Fi.")))
    local catalogs = Store.catalogs(shell)
    for _i, catalog in ipairs(catalogs) do
        table.insert(rows, Kit.row{
            title = catalog.title,
            subtitle = Store.describe(catalog),
            chevron = true,
            on_tap = function() Store.open(shell, catalog) end,
        })
    end
    if #catalogs == 0 then
        table.insert(rows, Kit.textRow(_("No libraries are set up. Turn the store on under Settings, Apps and tools, Add-ons.")))
    end
end

function Store.rows(shell)
    local rows = {}
    -- The reader's own websites come first once there are any: they chose them.
    if #Store.sites(shell) > 0 then
        siteRows(shell, rows)
        catalogRows(shell, rows)
    else
        catalogRows(shell, rows)
        siteRows(shell, rows)
    end
    table.insert(rows, Kit.sectionHeader(_("Books you already have")))
    table.insert(rows, Kit.row{
        title = _("Send books over Wi-Fi"),
        subtitle = _("Scan a code with your phone and pick the books to send."),
        chevron = true,
        on_tap = function() UIManager:broadcastEvent(Event:new("khomeWifiTransfer")) end,
    })
    table.insert(rows, Kit.row{
        title = _("Copy books from a computer"),
        subtitle = _("Plug in the cable and copy books into the documents folder."),
        chevron = true,
        on_tap = function()
            Kit.message(_("Plug this device into a computer with its cable, copy your books into the documents folder, then eject it on the computer. The books appear in your library."))
        end,
    })
    return rows
end

function Store.build(shell, width, height)
    -- The libraries are added to the catalog browser's own list once, here, because
    -- the store plugin loads before the catalog browser does.
    local plugin = storePlugin(shell)
    if plugin and not Store.presets_done then
        Store.presets_done = true
        pcall(function() plugin:ensureOpdsPresets() end)
    end
    return Kit.List:new{ width = width, height = height, rows = Store.rows(shell) }
end

Shell:registerTab{
    id = "store",
    title = _("Store"),
    icon = "store",
    order = 30,
    build = Store.build,
}

return Store
