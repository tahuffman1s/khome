--[[
The Buttons app: choose what each of the device's buttons does, for a press, a double
press, a triple press and a hold, at home and in a book. The work is done by the khome
plugin (khome_buttons); this file is the screens.
--]]

local T = require("ffi/util").template
local _ = require("gettext")

local Kit = require("khomekit")

local ButtonsApp = {}

-- The khome plugin's module (its folder is on the path once all plugins have loaded).
local function engine()
    local ok, m = pcall(require, "khome_buttons")
    return ok and m or nil
end

function ButtonsApp.available()
    return engine() ~= nil
end

--- One line saying what a button has been changed to do, for its row.
function ButtonsApp.summary(button)
    local Buttons = engine()
    local parts = {}
    for _i, where in ipairs(Buttons.PLACES) do
        for _j, kind in ipairs(button.kinds) do
            local action = Buttons.get(button.key, where, kind)
            if action ~= "default" then
                table.insert(parts, T(_("%1, %2: %3"), Buttons.PLACE_LABELS[where],
                    Buttons.KIND_LABELS[kind]:lower(), Buttons.actionLabel(action)))
            end
        end
    end
    if #parts == 0 then return _("Does what it normally does.") end
    return table.concat(parts, " · ")
end

function ButtonsApp.buttonPage(button, extra)
    local Buttons = engine()
    return Kit.Page:new{
        title = button.label,
        rows = function()
            local rows = {}
            for _i, where in ipairs(Buttons.PLACES) do
                table.insert(rows, Kit.sectionHeader(Buttons.PLACE_LABELS[where]))
                local items = {}
                for _j, a in ipairs(Buttons.actionsFor(where)) do table.insert(items, { a[2], a[1] }) end
                for _j, kind in ipairs(button.kinds) do
                    table.insert(rows, Kit.choiceRow{
                        title = Buttons.KIND_LABELS[kind],
                        items = items,
                        value_func = function() return Buttons.get(button.key, where, kind) end,
                        on_choose = function(action) Buttons.set(button.key, where, kind, action) end,
                    })
                end
            end
            if button.key == "Menu" and Kit.deviceIs("pocketbook") and #button.kinds < #Buttons.KINDS then
                table.insert(rows, Kit.textRow(_("The PocketBook keeps the power button's double press for itself. To choose it here too, set the power button's double press to \"Application menu\" in the PocketBook's own settings.")))
            end
            if extra then
                table.insert(rows, Kit.row{
                    title = _("Forget this button"),
                    subtitle = _("It goes back to doing what it normally does."),
                    chevron = true,
                    on_tap = function()
                        Buttons.removeButton(button.key)
                        Kit.pop()
                    end,
                })
            end
            return rows
        end,
    }
end

function ButtonsApp.page()
    local Buttons = engine()
    local page
    page = Kit.Page:new{
        title = _("Buttons"),
        rows = function()
            local rows = {
                Kit.textRow(_("Choose what each button does when you press it once, twice, three times or hold it, at home and in a book.")),
            }
            local known = {}
            local device_buttons = Buttons.buttons()
            local own = {}
            for _i, b in ipairs(Buttons.buttons({ hasKeys = function() return false end })) do own[b.key] = true end
            for _i, button in ipairs(device_buttons) do
                known[button.key] = true
                table.insert(rows, Kit.row{
                    title = button.label,
                    subtitle = ButtonsApp.summary(button),
                    chevron = true,
                    on_tap = function() Kit.push(ButtonsApp.buttonPage(button, own[button.key])) end,
                })
            end
            if #device_buttons == 0 then
                table.insert(rows, Kit.textRow(Kit.deviceText(_("This Kindle has no buttons khome can use. Add one from a keyboard or a page-turner remote below."))))
            end
            table.insert(rows, Kit.row{
                title = _("Add a button"),
                subtitle = _("For a keyboard or a page-turner remote: press the button after tapping here."),
                chevron = true,
                on_tap = function()
                    local panel = Kit.message(_("Press the button you want to add."), {
                        on_close = function() Buttons.learn(nil) end,
                    })
                    Buttons.learn(function(key)
                        if panel and panel.close then panel:close() end
                        if not known[key] then Buttons.addButton(key) end
                        page:update()
                    end)
                end,
            })
            return rows
        end,
    }
    return page
end

return ButtonsApp
