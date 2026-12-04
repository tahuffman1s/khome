--[[
The Apps tab: every app as a tile (a rounded square with an icon and the name under it,
like a phone's home screen): the tools that come with khome, the apps installed with
the Kindle's package manager (KPM), add-ons, and "Get apps" for the rest.

The logic lives in the khome plugin (khome_kpm, khome_common); this file is the screens.
Everything is visible to everyone; nothing here is needed for reading.
--]]

local CenterContainer = require("ui/widget/container/centercontainer")
local Event = require("ui/event")
local Geom = require("ui/geometry")
local UIManager = require("ui/uimanager")
local VerticalGroup = require("ui/widget/verticalgroup")
local lfs = require("libs/libkoreader-lfs")
local T = require("ffi/util").template
local _ = require("gettext")

local Kit = require("khomekit")
local Shell = require("khomeui_shell")

local Apps = {}

-- Modules of the khome plugin. Its folder is only on the path once every plugin has
-- loaded, so they are fetched when first needed. Returns nil when it is turned off.
local function mod(name)
    local ok, m = pcall(require, name)
    return ok and m or nil
end

local function khomePlugin(shell)
    return shell and shell.ui and shell.ui.khome
end

-- ----------------------------------------------------------------------------
-- Tools

--- Can a terminal run here? A PocketBook doesn't let programs open a terminal (its
-- /dev/ptmx is there, but only root may open it), and there the terminal is left out
-- of the menus. So ask whether khome itself can open it. `can_open(path)` is for tests.
function Apps.terminalAvailable(can_open)
    if not Kit.deviceIs("pocketbook") then return true end
    can_open = can_open or function(path)
        local f = io.open(path, "r+")
        if f then f:close() end
        return f ~= nil
    end
    return can_open("/dev/ptmx") == true
end

function Apps.openTerminal(shell)
    if not Apps.terminalAvailable() then
        Kit.error(Kit.deviceText(_("The terminal can't start on this Kindle.")), _("Its own software doesn't allow one. Nothing is wrong with khome."))
        return
    end
    if shell.ui and shell.ui.inkterm then
        UIManager:broadcastEvent(Event:new("InkTermOpen"))
    else
        Kit.error(_("The terminal is turned off."), _("Turn it on under Add-ons below and restart."))
    end
end

--- Jobman (by KindleTweaks) draws on the screen by itself, so khome steps aside for it.
function Apps.jobmanState()
    local C = mod("khome_common")
    if not C then return "unavailable" end
    if not C.exists(C.paths.us .. "/jobman/jobman") then return "missing" end
    if not C.iskhomeSession() then return "unavailable" end
    return "ready"
end

function Apps.openJobman(shell)
    local state = Apps.jobmanState()
    if state == "missing" then
        Kit.message(_("Jobman isn't installed on this Kindle. It is a separate tool by KindleTweaks for looking after a jailbroken Kindle."))
        return
    elseif state ~= "ready" then
        Kit.message(_("Jobman opens on a Kindle running khome."))
        return
    end
    Kit.confirm{
        text = _("Open Jobman?\n\nkhome closes while Jobman is open, and comes back when you leave it."),
        ok_text = _("Open"),
        on_ok = function()
            local C = mod("khome_common")
            C.writeFile(C.paths.handoff, "fb:jobman\n")
            shell.ui:handleEvent(Event:new("Exit"))
        end,
    }
end

-- ----------------------------------------------------------------------------
-- Apps from KPM

--- One short phrase for a package's row.
function Apps.packageState(pkg)
    if pkg.protected then return _("Separate from khome") end
    if pkg.upgradable then return _("Update ready") end
    if pkg.installed then return _("Installed") end
    return _("Not installed")
end

function Apps.packagePage(shell, pkg)
    local plugin = khomePlugin(shell)
    return Kit.Page:new{
        title = pkg.name,
        rows = function()
            local rows = {}
            if pkg.description and pkg.description ~= "" then
                table.insert(rows, Kit.textRow(pkg.description))
            end
            table.insert(rows, Kit.row{ title = _("Made by"), value = pkg.author or _("unknown") })
            table.insert(rows, Kit.row{ title = _("Installed version"), value = pkg.installed or _("not installed") })
            if pkg.latest then
                table.insert(rows, Kit.row{ title = _("Newest version"), value = pkg.latest })
            end
            if pkg.protected then
                table.insert(rows, Kit.textRow(_("This is its own app, separate from khome. khome doesn't install, update or remove it.")))
                return rows
            end
            if not plugin then return rows end
            if not pkg.installed then
                table.insert(rows, Kit.row{
                    title = _("Install"), subtitle = _("Downloads the app. Needs Wi-Fi."), chevron = true,
                    on_tap = function() Kit.pop() plugin:installPackage(pkg, _("Installing")) end,
                })
            else
                if pkg.upgradable then
                    table.insert(rows, Kit.row{
                        title = T(_("Update to %1"), pkg.latest), subtitle = _("Needs Wi-Fi."), chevron = true,
                        on_tap = function() Kit.pop() plugin:installPackage(pkg, _("Updating")) end,
                    })
                end
                if pkg.launchable then
                    table.insert(rows, Kit.row{
                        title = _("Open"), subtitle = _("khome steps aside while the app is open."), chevron = true,
                        on_tap = function() plugin:openApp(pkg) end,
                    })
                end
                if pkg.id == "kpm" then
                    table.insert(rows, Kit.textRow(_("This is the app manager itself. It can't be removed from here, because this list depends on it.")))
                else
                    table.insert(rows, Kit.row{
                        title = _("Remove"), subtitle = _("Takes the app off this Kindle."), chevron = true,
                        on_tap = function() Kit.pop() plugin:uninstallPackage(pkg) end,
                    })
                end
            end
            return rows
        end,
    }
end

--- How many apps have a newer version waiting.
function Apps.updatesWaiting(list)
    local n = 0
    for _i, pkg in ipairs(list or {}) do
        if pkg.upgradable and not pkg.protected then n = n + 1 end
    end
    return n
end

--- One row per app the Kindle's app manager knows about: nothing else, so as many as
-- possible fit on a screen. When there is nothing to list, one sentence says why.
function Apps.kpmRows(shell, rows)
    local KPM = mod("khome_kpm")
    local plugin = khomePlugin(shell)
    if not Kit.deviceHas("kpm") then
        -- No app manager on this kind of device: its own apps are on its own screen.
        table.insert(rows, Kit.textRow(Kit.deviceText(_("The Kindle's own apps are on its own screen. To get there, open Settings, Restart and power, and choose Show the Kindle's own screen."))))
        return
    end
    if not (KPM and plugin) then
        table.insert(rows, Kit.textRow(_("More apps are available on a Kindle running khome.")))
        return
    end
    if not KPM.isInstalled() then
        table.insert(rows, Kit.textRow(_("This Kindle has no app manager. Recent jailbreaks include one, called KPM; older ones don't.")))
        return
    end
    local list, err = KPM.list()
    if not list then
        table.insert(rows, Kit.textRow(err))
        return
    end
    for _i, pkg in ipairs(list) do
        table.insert(rows, Kit.row{
            title = pkg.name,
            subtitle = pkg.description,
            value = Apps.packageState(pkg),
            chevron = true,
            on_tap = function() Kit.push(Apps.packagePage(shell, pkg)) end,
        })
    end
    if #list == 0 then
        table.insert(rows, Kit.textRow(_("The list of apps is empty. Tap \"Look for new apps\" above. It needs Wi-Fi.")))
    end
end

-- ----------------------------------------------------------------------------
-- Add-ons (KOReader plugins)

-- Add-ons that are part of khome itself: turning these off takes away whole screens.
local OWN = { khome = true, khomeui = true, khomestore = true, inkterm = true }

--- Sorted list of { name, title, description, enabled, own } for every add-on found.
function Apps.addons()
    local PluginLoader = require("pluginloader")
    local enabled, disabled = PluginLoader:loadPlugins()
    local list = {}
    local function add(plugins, is_enabled)
        for _i, p in ipairs(plugins or {}) do
            if p.name then
                table.insert(list, {
                    name = p.name,
                    title = p.fullname or p.name,
                    description = p.description,
                    enabled = is_enabled,
                    own = OWN[p.name] or false,
                })
            end
        end
    end
    add(enabled, true)
    add(disabled, false)
    table.sort(list, function(a, b) return a.title:lower() < b.title:lower() end)
    return list
end

--- Turns an add-on on or off for the next start.
function Apps.setAddon(name, on)
    local disabled = G_reader_settings:readSetting("plugins_disabled") or {}
    disabled[name] = (not on) or nil
    G_reader_settings:saveSetting("plugins_disabled", disabled)
end

function Apps.addonsPage()
    local changed = false
    local pending = {}
    return Kit.Page:new{
        title = _("Add-ons"),
        rows = function(page)
            local rows = {
                Kit.textRow(_("Add-ons are extra features. Turning one off or on takes effect the next time khome starts.")),
            }
            if changed then
                table.insert(rows, Kit.row{
                    title = _("Restart khome now"), subtitle = _("Applies your changes."), chevron = true,
                    on_tap = function() UIManager:restartKOReader() end,
                })
            end
            for _i, addon in ipairs(Apps.addons()) do
                local on = pending[addon.name]
                if on == nil then on = addon.enabled end
                if addon.own then
                    table.insert(rows, Kit.row{
                        title = addon.title, subtitle = addon.description, value = _("Part of khome"),
                    })
                else
                    table.insert(rows, Kit.toggleRow{
                        title = addon.title,
                        subtitle = addon.description,
                        checked_func = function() return on end,
                        on_change = function(checked)
                            pending[addon.name] = checked
                            Apps.setAddon(addon.name, checked)
                            local first = not changed
                            changed = true
                            if first then page:update() end
                        end,
                    })
                end
            end
            return rows
        end,
    }
end

-- ----------------------------------------------------------------------------
-- Remote access (SSH)

--- Is remote access possible here? (The server program ships with khome.)
function Apps.remoteAccessAvailable()
    local SSH = mod("khome_ssh")
    return SSH ~= nil and SSH.available()
end

function Apps.remoteAccessPage()
    local SSH = mod("khome_ssh")
    local System = mod("khome_system")
    return Kit.Page:new{
        title = _("Remote access (SSH)"),
        rows = function(page)
            local running = SSH.isRunning()
            local keys = SSH.keys()
            local rows = {
                Kit.textRow(Kit.deviceText(_("Log in to this Kindle from a computer on the same Wi-Fi, with an SSH key. There is no password."))),
                Kit.toggleRow{
                    title = _("Remote access"),
                    subtitle = _("Turn on only while you use it."),
                    checked_func = function() return SSH.isRunning() end,
                    on_change = function(on)
                        if on then
                            local ok, why, todo = SSH.start()
                            if not ok then Kit.error(why, todo or _("Restart khome and try again.")) end
                        else
                            SSH.stop()
                        end
                        page:update()
                    end,
                },
                Kit.toggleRow{
                    title = _("Turn on when khome starts"),
                    subtitle = _("Off: you turn it on here each time."),
                    checked_func = function() return SSH.autostart() end,
                    on_change = function(on) SSH.setAutostart(on) end,
                },
            }
            if running then
                local ip = System and System.ipAddress()
                if ip and SSH.port() == 22 then
                    table.insert(rows, Kit.textRow(T(_("On your computer, type:\nssh %1@%2"), SSH.user(), ip)))
                elseif ip then
                    table.insert(rows, Kit.textRow(T(_("On your computer, type:\nssh -p %1 %2@%3"), SSH.port(), SSH.user(), ip)))
                else
                    table.insert(rows, Kit.textRow(_("Turn on Wi-Fi to connect.")))
                end
                if #keys == 0 then
                    table.insert(rows, Kit.textRow(_("No keys yet, so nobody can log in. Add one below.")))
                end
            end

            table.insert(rows, Kit.sectionHeader(_("Keys that can log in")))
            for _i, key in ipairs(keys) do
                table.insert(rows, Kit.row{
                    title = key.label,
                    subtitle = key.type,
                    value = _("Remove"),
                    on_tap = function()
                        Kit.confirm{
                            text = T(_("Stop \"%1\" from logging in?"), key.label),
                            ok_text = _("Remove"),
                            on_ok = function()
                                if not SSH.removeKey(key.blob) then
                                    Kit.error(_("The key couldn't be removed."), _("Restart khome and try again."))
                                end
                                page:update()
                            end,
                        }
                    end,
                })
            end
            if #keys == 0 then
                table.insert(rows, Kit.textRow(_("None yet.")))
            end

            local files = SSH.keyFiles()
            local waiting = 0
            for _i, file in ipairs(files) do
                if file.new > 0 then
                    waiting = waiting + 1
                    table.insert(rows, Kit.row{
                        title = T(_("Add the key in \"%1\""), file.name),
                        subtitle = _("Found on this device. Tap to let it log in."),
                        chevron = true,
                        on_tap = function()
                            local added, why = SSH.addKeyFile(file.path)
                            if not added then
                                Kit.error(why, _("Copy your public key file (it ends in .pub) and try again."))
                            end
                            page:update()
                        end,
                    })
                end
            end
            if waiting == 0 then
                table.insert(rows, Kit.textRow(Kit.deviceText(_("To add a key, connect the Kindle to your computer and copy your public key file (it ends in .pub) into the Kindle's main folder. It shows up here."))))
            end
            return rows
        end,
    }
end

-- ----------------------------------------------------------------------------

--- The app list's rows (also used on its own in tests).
function Apps.rows(shell)
    local rows = {}
    Apps.kpmRows(shell, rows)
    return rows
end

-- ----------------------------------------------------------------------------
-- The tab: every app as a tile, like a phone's home screen

-- How far apart tiles are, in millimetres: four across a 6" Kindle, more on a big screen.
Apps.TILE_MM = 22

--- The page of the app manager: looking for apps, updating, and every app it knows.
function Apps.getAppsPage(shell)
    local KPM = mod("khome_kpm")
    local plugin = khomePlugin(shell)
    return Kit.Page:new{
        title = _("Get apps"),
        rows = function()
            local rows = {}
            if Kit.deviceHas("kpm") and KPM and plugin and KPM.isInstalled() then
                local waiting = Apps.updatesWaiting((KPM.list()))
                table.insert(rows, Kit.row{
                    title = _("Look for new apps"), subtitle = _("Needs Wi-Fi."), chevron = true,
                    on_tap = function() plugin:runKpm(_("Looking for apps"), "update") end,
                })
                table.insert(rows, Kit.row{
                    title = waiting > 0 and T(_("Update all (%1)"), waiting) or _("All up to date"),
                    enabled = waiting > 0, chevron = waiting > 0,
                    on_tap = function() plugin:updateAllApps() end,
                })
            end
            Apps.kpmRows(shell, rows)
            return rows
        end,
    }
end

--[[
The tiles, in order: khome's apps (built-in, then installed from the store; khome_apps),
then apps installed with the Kindle's package manager, then "Get apps" (the store).
Each is { title, icon or icon_file, badge, on_tap, on_hold }.
--]]
--- Adds the tile of a package from the app manager, unless khome already shows that
-- app itself (Jobman is both a khome app and a package): then the one tile there is
-- stays, and takes the package's "Update" note and its page (on hold).
function Apps.addPackageTile(tiles, tile)
    for _i, t in ipairs(tiles) do
        if t.id ~= nil and t.id == tile.id then
            t.badge = t.badge or tile.badge
            t.on_hold = t.on_hold or tile.on_hold
            return t
        end
    end
    table.insert(tiles, tile)
    return tile
end

function Apps.tiles(shell)
    local tiles = {}
    local KApps = mod("khome_apps")
    local Store = mod("khome_appstore")
    for _i, m in ipairs(KApps and KApps.list(shell) or {}) do
        table.insert(tiles, {
            id = m.id,
            title = m.name, icon = m.icon, icon_file = m.icon_file,
            on_tap = function()
                local ok, why = KApps.open(m, shell)
                if not ok then Kit.error(why, _("Update or remove the app in Get apps.")) end
            end,
            on_hold = (not m.builtin and Store) and function()
                Kit.push(require("khomeui_appstore").installedPage(shell, m))
            end or nil,
        })
    end
    local KPM = mod("khome_kpm")
    local plugin = khomePlugin(shell)
    local manager = Kit.deviceHas("kpm") and KPM and plugin and KPM.isInstalled()
    if manager then
        for _i, pkg in ipairs((KPM.list()) or {}) do
            if pkg.installed and not pkg.protected and pkg.id ~= "kpm" then
                local details = function() Kit.push(Apps.packagePage(shell, pkg)) end
                Apps.addPackageTile(tiles, {
                    id = pkg.id,
                    title = pkg.name,
                    badge = pkg.upgradable and _("Update") or nil,
                    -- Tap opens the app when it can be opened; hold (or tap) shows its page.
                    on_tap = pkg.launchable and function() plugin:openApp(pkg) end or details,
                    on_hold = details,
                })
            end
        end
    end
    if Store then
        table.insert(tiles, { title = _("Get apps"), icon = "getapps",
            on_tap = function() Kit.push(require("khomeui_appstore").page(shell)) end })
    elseif Kit.deviceHas("kpm") then
        table.insert(tiles, { title = _("Get apps"), icon = "getapps", on_tap = function() Kit.push(Apps.getAppsPage(shell)) end })
    end
    return tiles
end

-- ----------------------------------------------------------------------------
-- Debug mode (a built-in app)

function Apps.debugAvailable()
    return mod("khome_debug") ~= nil and Apps.remoteAccessAvailable()
end

function Apps.debugPage()
    local Debug = mod("khome_debug")
    local View = mod("khome_view")
    return Kit.Page:new{
        title = _("Debug mode"),
        rows = function(page)
            local rows = {
                Kit.textRow(_("For developers working on khome. A computer with your SSH key can see and use the screen and run checks inside khome.")),
                Kit.toggleRow{
                    title = _("Debug mode"),
                    subtitle = _("Turns Remote access on and keeps the device from switching itself off. Leave it off otherwise: it uses more battery."),
                    checked_func = function() return Debug.enabled() end,
                    on_change = function(on)
                        local ok, why, todo = Debug.setEnabled(on)
                        if not ok then Kit.error(why, todo or _("Open Remote access and turn it on.")) end
                        page:update()
                    end,
                },
            }
            if View and Debug.enabled() then
                table.insert(rows, Kit.toggleRow{
                    title = _("Show the screen in a browser"),
                    subtitle = _("A web page that shows this screen and takes clicks. Anyone on this Wi-Fi who has its address can use the device, so turn it off when you're done."),
                    checked_func = function() return View.isRunning() end,
                    on_change = function(on)
                        local ok, why = View.setWanted(on)
                        if not ok then Kit.error(why, _("Restart khome and try again.")) end
                        page:update()
                    end,
                })
                if View.isRunning() then
                    local address = View.address()
                    if address then
                        table.insert(rows, Kit.textRow(T(_("On a computer on the same Wi-Fi, open:\n%1"), address)))
                    else
                        table.insert(rows, Kit.textRow(_("Turn on Wi-Fi to see the address.")))
                    end
                end
            end
            table.insert(rows, Kit.textRow(_("On the computer: tools/khome-tests/device.sh in khome's source, for example \"device.sh info\".")))
            return rows
        end,
    }
end

--- How many tiles across and down fit in width x height, and how tall a row is. Rows
-- are packed from the top (a short list doesn't spread over the whole screen).
function Apps.tileGrid(width, height, label_lines)
    local columns = math.max(3, math.min(6, math.floor(width / Kit.mm(Apps.TILE_MM))))
    local cell_w = math.floor(width / columns)
    local line_h = Kit.text("Ag", "small"):getSize().h
    -- The square, a little room, and the lines its name and note need.
    local cell_h = math.max(math.floor(cell_w * 0.7) + Kit.pad() + (label_lines or 3) * line_h, Kit.touch_size() * 2)
    local rows = math.max(1, math.floor(height / cell_h))
    return columns, rows, cell_h
end

--- How many lines the tiles' names and notes need: 1, 2 when a name wraps, +1 for a note.
function Apps.labelLines(tiles, width)
    local columns = math.max(3, math.min(6, math.floor(width / Kit.mm(Apps.TILE_MM))))
    local label_w = math.floor(width / columns) - Kit.pad()
    local lines, note = 1, false
    for _i, tile in ipairs(tiles) do
        if tile.badge then note = true end
        if lines < 2 then
            local probe = Kit.text(tile.title, "small", { width = label_w, wrap = true })
            if probe:getAllLineCount() > 1 then lines = 2 end
            probe:free()
        end
    end
    return lines + (note and 1 or 0)
end

function Apps.build(shell, width, height)
    local pad = Kit.pad()
    local tiles = Apps.tiles(shell)
    local lines = Apps.labelLines(tiles, width)
    local columns, rows, cell_h = Apps.tileGrid(width, height - pad, lines)
    local pager = 0
    if #tiles > columns * rows then
        pager = Kit.pagerHeight()
        columns, rows, cell_h = Apps.tileGrid(width, height - pad - pager, lines)
    end
    local group = VerticalGroup:new{ align = "left" }
    table.insert(group, CenterContainer:new{ dimen = Geom:new{ w = width, h = pad }, Kit.text(" ", "small") })
    table.insert(group, Kit.Grid:new{
        width = width, height = (pager > 0) and (height - pad) or math.min(height - pad, rows * cell_h),
        items = tiles, columns = columns, rows = rows,
        cell = function(tile, w, h)
            return Kit.appTile{
                title = tile.title, icon = tile.icon, icon_file = tile.icon_file, badge = tile.badge,
                label_lines = lines,
                width = w, height = h, on_tap = tile.on_tap, on_hold = tile.on_hold,
            }
        end,
    })
    return group
end

Shell:registerTab{
    id = "apps",
    title = _("Apps"),
    icon = "apps",
    order = 40,
    build = Apps.build,
}

return Apps
