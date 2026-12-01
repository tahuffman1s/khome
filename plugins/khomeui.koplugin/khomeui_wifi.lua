--[[
khome's own list of Wi-Fi networks, for devices where KOReader has none (a PocketBook:
khome_pbwifi does the work). Tap a network to join it; a new one asks for its password.
Saved networks can be forgotten. Tapping a network without a password opens the device's
own Wi-Fi settings (the firmware can't add one any other way).
--]]

local T = require("ffi/util").template
local _ = require("gettext")

local Kit = require("khomekit")

local WifiList = {}

-- The khome plugin's module (its folder is on the path once all plugins have loaded).
local function engine()
    local ok, m = pcall(require, "khome_pbwifi")
    return ok and m or nil
end

--- Does this device use khome's own list?
function WifiList.available()
    local PBWifi = engine()
    return PBWifi ~= nil and PBWifi.available()
end

-- Signal strength in words (0..5 from the firmware).
function WifiList.signalText(quality)
    if quality >= 4 then return _("Strong") end
    if quality >= 2 then return _("Good") end
    if quality >= 1 then return _("Weak") end
    return _("Not in range")
end

function WifiList.subtitle(net)
    if net.connected then return _("Connected") end
    if net.saved and net.away then return _("Saved, not in range") end
    if net.saved then return _("Saved. Tap to join.") end
    if not net.secure then return _("No password. Join it in the Kindle's own Wi-Fi settings.") end
    return _("Tap to join. Asks for the password.")
end

function WifiList.page(shell)
    local PBWifi = engine()
    local nets, scanned = {}, false
    local page
    local function refreshStatus()
        if shell and shell.updateStatus then shell:updateStatus() end
    end
    local function rescan()
        local busy = Kit.busy(_("Looking for networks…"))
        nets = PBWifi.networks()
        scanned = true
        busy:close()
        page:update()
    end
    local function join(net, password)
        local busy = Kit.busy(T(_("Joining %1…"), net.ssid))
        PBWifi.connect(net.ssid, password, function(ok, why)
            busy:close()
            refreshStatus()
            if ok then
                nets = PBWifi.networks()
                page:update()
            elseif password then
                Kit.error(why, _("Check the password and try again."))
            else
                Kit.error(why, _("Move closer to the router, or forget the network and join it again."))
            end
        end)
    end
    local function askPassword(net)
        Kit.input{
            title = net.ssid,
            subtitle = _("The Wi-Fi password"),
            password = true,
            ok_text = _("Join"),
            on_done = function(text)
                local why = PBWifi.checkInput(net.ssid, text)
                if why then
                    Kit.error(why, _("Check the password and try again."))
                else
                    join(net, text)
                end
            end,
        }
    end
    local function forget(net)
        Kit.confirm{
            text = T(_("Forget \"%1\"? To use it again you'll need its password."), net.ssid),
            ok_text = _("Forget"),
            on_ok = function()
                local ok, why = PBWifi.forget(net.ssid)
                if not ok then Kit.error(why, _("Restart the device and try again.")) end
                nets = PBWifi.networks()
                page:update()
                refreshStatus()
            end,
        }
    end
    local function openSettings()
        PBWifi.openSettings()
        nets = PBWifi.networks()
        page:update()
        refreshStatus()
    end
    local function tapped(net)
        if net.connected then
            Kit.sheet{
                title = net.ssid,
                items = { { text = _("Forget this network"), on_tap = function() forget(net) end } },
                close_text = _("Close"),
            }
        elseif net.saved then
            Kit.sheet{
                title = net.ssid,
                items = {
                    { text = _("Join"), primary = true, enabled = not net.away, on_tap = function() join(net) end },
                    { text = _("Forget this network"), on_tap = function() forget(net) end },
                },
                close_text = _("Close"),
            }
        elseif net.secure then
            askPassword(net)
        else
            openSettings()
        end
    end

    page = Kit.Page:new{
        title = _("Choose a network"),
        rows = function()
            if not scanned then
                scanned = true
                nets = PBWifi.networks()
            end
            local rows = {}
            if not PBWifi.isOn() then
                table.insert(rows, Kit.textRow(_("Wi-Fi is off. Tap \"Look again\" to turn it on and look for networks.")))
            end
            for _i, net in ipairs(nets) do
                table.insert(rows, Kit.row{
                    title = net.ssid,
                    bold = net.connected,
                    subtitle = Kit.deviceText(WifiList.subtitle(net)),
                    value = net.away and "" or WifiList.signalText(net.quality),
                    chevron = not net.connected,
                    on_tap = function() tapped(net) end,
                })
            end
            if #nets == 0 and PBWifi.isOn() then
                table.insert(rows, Kit.textRow(_("No networks found nearby.")))
            end
            table.insert(rows, Kit.row{
                title = _("Look again"),
                subtitle = _("Turns Wi-Fi on if needed and looks for networks."),
                chevron = true,
                on_tap = function()
                    if not PBWifi.isOn() then
                        require("ui/network/manager"):turnOnWifi()
                        refreshStatus()
                    end
                    rescan()
                end,
            })
            return rows
        end,
    }
    return page
end

return WifiList
