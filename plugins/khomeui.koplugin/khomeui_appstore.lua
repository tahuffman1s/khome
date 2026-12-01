--[[
"Get apps": the app store's screens (the Apps tab's last tile). The work is done by the
khome plugin (khome_appstore, khome_apps); this file is the screens.

    Get apps              every repository's apps: install, update, open, remove
      an app              what it is, who made it, versions, and what can be done
      Repositories        khome's own, and any the owner added (with a warning)
--]]

local T = require("ffi/util").template
local _ = require("gettext")

local Kit = require("khomekit")

local AppStore = {}

-- The khome plugin's modules (its folder is on the path once all plugins have loaded).
local function mod(name)
    local ok, m = pcall(require, name)
    return ok and m or nil
end

local STATE_TEXT = {
    install = _("Install"),
    installed = _("Installed"),
    update = _("Update"),
    builtin = _("Part of khome"),
    unfit = _("Not for this device"),
}

local function online(go)
    local NetworkMgr = require("ui/network/manager")
    if NetworkMgr:isOnline() then go() else NetworkMgr:runWhenOnline(go) end
end

-- Install or update, with a message while it works. on_done() after a success.
local function install(entry, on_done)
    local Store = mod("khome_appstore")
    local busy = Kit.busy(T(_("Getting %1…"), entry.name))
    Store.install(entry, function(ok, why)
        busy:close()
        if not ok then
            Kit.error(why, _("Nothing was changed."))
            return
        end
        Kit.message(T(_("%1 is ready. It's on the Apps tab."), entry.name))
        if on_done then on_done() end
    end)
end

local function removeApp(name, id, on_done)
    local Store = mod("khome_appstore")
    Kit.confirm{
        text = T(_("Remove %1? Its settings are kept, in case you install it again."), name),
        ok_text = _("Remove"),
        on_ok = function()
            local ok, why = Store.remove(id)
            if not ok then Kit.error(why, _("Restart khome and try again.")) end
            if on_done then on_done() end
        end,
    }
end

--- One app from a repository.
function AppStore.appPage(shell, entry, on_change)
    local Store = mod("khome_appstore")
    local KApps = mod("khome_apps")
    local page
    page = Kit.Page:new{
        title = entry.name,
        rows = function()
            local state = Store.state(entry)
            local installed = KApps.get(entry.id)
            local rows = {}
            if entry.description ~= "" then table.insert(rows, Kit.textRow(entry.description)) end
            table.insert(rows, Kit.row{ title = _("Made by"), value = entry.author or _("unknown") })
            table.insert(rows, Kit.row{ title = _("Version"), value = entry.version })
            if installed and not installed.builtin and installed.version ~= entry.version then
                table.insert(rows, Kit.row{ title = _("Installed version"), value = installed.version })
            end
            table.insert(rows, Kit.row{ title = _("From"), value = entry.source })
            local function changed()
                page:update()
                if on_change then on_change() end
            end
            if state == "install" then
                table.insert(rows, Kit.row{
                    title = _("Install"), subtitle = _("Downloads the app. Needs Wi-Fi."), chevron = true,
                    on_tap = function() install(entry, changed) end,
                })
            elseif state == "update" then
                table.insert(rows, Kit.row{
                    title = T(_("Update to %1"), entry.version), subtitle = _("Needs Wi-Fi."), chevron = true,
                    on_tap = function() install(entry, changed) end,
                })
            elseif state == "builtin" then
                table.insert(rows, Kit.textRow(_("khome already has an app with this name, so this one can't be installed.")))
            elseif state == "unfit" then
                local _ok, why = KApps.fits(entry)
                table.insert(rows, Kit.textRow(why or _("This app doesn't work here.")))
            end
            if installed and not installed.builtin then
                table.insert(rows, Kit.row{
                    title = _("Open"), chevron = true,
                    on_tap = function()
                        local ok, why = KApps.open(installed, shell)
                        if not ok then Kit.error(why, _("Update or remove the app.")) end
                    end,
                })
                table.insert(rows, Kit.row{
                    title = _("Remove"), subtitle = Kit.deviceText(_("Takes the app off this Kindle.")), chevron = true,
                    on_tap = function() removeApp(entry.name, entry.id, changed) end,
                })
            end
            return rows
        end,
    }
    return page
end

--- An installed app, from its tile (hold): version, where it came from, remove.
function AppStore.installedPage(shell, m)
    local Store = mod("khome_appstore")
    return Kit.Page:new{
        title = m.name,
        rows = function()
            local rows = {}
            if m.description ~= "" then table.insert(rows, Kit.textRow(m.description)) end
            table.insert(rows, Kit.row{ title = _("Made by"), value = m.author or _("unknown") })
            table.insert(rows, Kit.row{ title = _("Version"), value = m.version })
            table.insert(rows, Kit.row{ title = _("From"), value = Store.sourceOf(m.id) or _("unknown") })
            table.insert(rows, Kit.row{
                title = _("Remove"), subtitle = Kit.deviceText(_("Takes the app off this Kindle.")), chevron = true,
                on_tap = function()
                    removeApp(m.name, m.id, function()
                        Kit.pop()
                        if shell and shell.updateTop then shell:updateTop() end
                    end)
                end,
            })
            return rows
        end,
    }
end

--- The list of repositories, to add or remove one.
function AppStore.reposPage(on_change)
    local Store = mod("khome_appstore")
    local page
    page = Kit.Page:new{
        title = _("Repositories"),
        rows = function()
            local rows = {
                Kit.textRow(_("Places apps come from. khome's own is always here; you can add others, for example a friend's.")),
            }
            for _i, r in ipairs(Store.repositories()) do
                table.insert(rows, Kit.row{
                    title = r.source,
                    value = r.official and _("khome's own") or _("Remove"),
                    on_tap = (not r.official) and function()
                        Kit.confirm{
                            text = T(_("Remove %1 from the list? Apps you installed from it stay until you remove them."), r.source),
                            ok_text = _("Remove"),
                            on_ok = function()
                                Store.removeRepository(r.source)
                                page:update()
                                if on_change then on_change() end
                            end,
                        }
                    end or nil,
                })
            end
            table.insert(rows, Kit.row{
                title = _("Add a repository"),
                subtitle = _("Type it as owner/name (a GitHub repository), or an https:// address."),
                chevron = true,
                on_tap = function()
                    Kit.input{
                        title = _("Add a repository"),
                        hint = "owner/name",
                        ok_text = _("Add"),
                        on_done = function(text)
                            if not Store.normalize(text) then
                                Kit.error(_("That isn't a repository."), _("Type it as owner/name, or an https:// address."))
                                return
                            end
                            Kit.confirm{
                                text = _("Only add a repository from someone you trust. Its apps run inside khome and can do anything khome can: read your books and settings, use Wi-Fi, and more."),
                                ok_text = _("Add it"),
                                on_ok = function()
                                    local ok, why = Store.addRepository(text)
                                    if not ok then Kit.error(why, _("Check what you typed and try again.")) end
                                    page:update()
                                    if on_change then on_change() end
                                end,
                            }
                        end,
                    }
                end,
            })
            return rows
        end,
    }
    return page
end

--- Get apps: every repository's apps.
function AppStore.page(shell)
    local Store = mod("khome_appstore")
    local catalog, loading = nil, false
    local page
    local function load(fresh)
        if loading then return end
        loading = true
        online(function()
            Store.catalog(function(result)
                catalog, loading = result, false
                page:update()
            end, not fresh)
        end)
    end
    local function refresh()
        page:update()
        if shell and shell.updateTop then shell:updateTop() end
    end
    page = Kit.Page:new{
        title = _("Get apps"),
        rows = function()
            local rows = {}
            if not catalog then
                table.insert(rows, Kit.textRow(_("Looking for apps… This needs Wi-Fi.")))
                load(false)
            else
                local updates = {}
                for _i, repo in ipairs(catalog.repos) do
                    for _j, entry in ipairs(repo.apps) do
                        if Store.state(entry) == "update" then table.insert(updates, entry) end
                    end
                end
                if #updates > 0 then
                    table.insert(rows, Kit.sectionHeader(_("Updates")))
                    for _i, entry in ipairs(updates) do
                        table.insert(rows, Kit.row{
                            title = entry.name, subtitle = T(_("Version %1 is ready."), entry.version),
                            value = _("Update"), chevron = true,
                            on_tap = function() install(entry, refresh) end,
                        })
                    end
                end
                for _i, repo in ipairs(catalog.repos) do
                    table.insert(rows, Kit.sectionHeader(repo.official and _("khome apps") or repo.name))
                    if repo.error then
                        table.insert(rows, Kit.textRow(Store.ERRORS[repo.error] or Store.ERRORS.network))
                    elseif #repo.apps == 0 then
                        table.insert(rows, Kit.textRow(_("No apps here yet.")))
                    end
                    for _j, entry in ipairs(repo.apps) do
                        table.insert(rows, Kit.row{
                            title = entry.name,
                            subtitle = entry.description ~= "" and entry.description or nil,
                            value = STATE_TEXT[Store.state(entry)],
                            chevron = true,
                            on_tap = function() Kit.push(AppStore.appPage(shell, entry, refresh)) end,
                        })
                    end
                end
            end
            table.insert(rows, Kit.sectionHeader(_("More")))
            table.insert(rows, Kit.row{
                title = _("Look again"), subtitle = _("Asks every repository for its latest apps."), chevron = true,
                on_tap = function() catalog = nil page:update() load(true) end,
            })
            table.insert(rows, Kit.row{
                title = _("Repositories"), subtitle = _("Where apps come from. Add a friend's here."), chevron = true,
                on_tap = function() Kit.push(AppStore.reposPage(function() catalog = nil end)) end,
            })
            if Kit.deviceHas("kpm") then
                table.insert(rows, Kit.row{
                    title = Kit.deviceText(_("Kindle apps (KPM)")),
                    subtitle = Kit.deviceText(_("Apps from the Kindle's own package manager.")),
                    chevron = true,
                    on_tap = function() Kit.push(require("khomeui_apps").getAppsPage(shell)) end,
                })
            end
            return rows
        end,
    }
    return page
end

return AppStore
