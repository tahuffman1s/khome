--[[
Sleep-screen pictures: the screens.

    My pictures               the pictures on this device; tap one to remove it
    Pictures from Reader Backdrop
                              browse the gallery a screen at a time, tap a picture to
                              look at it, then "Use this picture"

The logic is in the khome plugin: khome_sleeppics (the folder, downloads) and
khome_readerbackdrop (the gallery's feed and the user's key).

Only the pictures on the screen being looked at are downloaded, one at a time, and a
picture already looked at is not downloaded again when it is chosen.
--]]

local CenterContainer = require("ui/widget/container/centercontainer")
local Geom = require("ui/geometry")
local VerticalGroup = require("ui/widget/verticalgroup")
local T = require("ffi/util").template
local _ = require("gettext")

local Kit = require("khomekit")

local Sleep = {}

-- Modules of the khome plugin: fetched when first needed. nil when it is turned off.
local function mod(name)
    local ok, m = pcall(require, name)
    return ok and m or nil
end

--[[--
The sleep screen without words on it. KOReader starts out writing "Sleeping" in a box
over whatever the sleep screen shows; khome turns that off, once. (After that it is
the reader's: it can be turned back on in KOReader's own screensaver settings.)
Returns true when it changed something.
--]]
function Sleep.hideSleepingMessage()
    if G_reader_settings:isTrue("khome_sleep_message_off") then return false end
    -- KOReader turns the message on when it finds no choice of sleep screen at all, so
    -- make the choice it would have made ("the page you were on") before it looks.
    if G_reader_settings:hasNot("screensaver_type") then
        G_reader_settings:saveSetting("screensaver_type", "disable")
    end
    G_reader_settings:makeFalse("screensaver_show_message")
    G_reader_settings:makeTrue("khome_sleep_message_off")
    return true
end

--- How many pictures fit a screen: { columns, rows }.
function Sleep.gridFor(width, height)
    local columns = width >= Kit.mm(75) and 3 or 2
    local cell_w = math.floor(width / columns)
    -- Sleep-screen pictures are upright, about 3:4.
    local rows = math.max(1, math.floor(height / (cell_w * 4 / 3)))
    return columns, math.min(rows, 3)
end

local function titleOf(name)
    return (name:gsub("%.[%w]+$", ""))
end

-- One picture in a grid: the picture itself, or a placeholder with its title.
local function tile(spec)
    local pad = Kit.pad()
    local w, h = spec.width - pad, spec.height - pad
    local picture = Kit.cover{ book = { title = spec.title }, image = spec.image, width = w, height = h }
    return CenterContainer:new{
        dimen = Geom:new{ w = spec.width, h = spec.height },
        Kit.tappable{ picture, on_tap = spec.on_tap },
    }
end

-- ----------------------------------------------------------------------------
-- My pictures

function Sleep.myPicturesPage()
    local grid_page = 1
    return Kit.Page:new{
        title = _("My sleep-screen pictures"),
        build = function(page, width, height)
            local Pics = mod("khome_sleeppics")
            local pad = Kit.pad()
            local list = Pics and Pics.list() or {}
            if #list == 0 then
                return CenterContainer:new{
                    dimen = Geom:new{ w = width, h = height },
                    Kit.text(_("No pictures yet. Get some from Reader Backdrop, or send your own with Send books over Wi-Fi: pictures you send land here."),
                        "body", { wrap = true, align = "center", width = width - 6 * pad }),
                }
            end
            local note = Kit.text(T(_("%1. Tap a picture to remove it."), Pics.countText(#list)), "small",
                { width = width - 2 * pad, align = "center" })
            local note_h = note:getSize().h + pad
            local columns, rows = Sleep.gridFor(width, height - note_h - Kit.pagerHeight())
            return VerticalGroup:new{
                align = "center",
                CenterContainer:new{ dimen = Geom:new{ w = width, h = note_h }, note },
                Kit.Grid:new{
                    width = width, height = height - note_h,
                    items = list, columns = columns, rows = rows,
                    page = grid_page,
                    on_page_change = function(n) grid_page = n end,
                    cell = function(item, w, h)
                        return tile{
                            title = titleOf(item.name), image = item.path, width = w, height = h,
                            on_tap = function()
                                Kit.confirm{
                                    text = T(_("Remove “%1” from your sleep-screen pictures?"), titleOf(item.name)),
                                    ok_text = _("Remove"),
                                    on_ok = function()
                                        Pics.remove(item.path)
                                        page:update()
                                    end,
                                }
                            end,
                        }
                    end,
                },
            }
        end,
    }
end

-- ----------------------------------------------------------------------------
-- Reader Backdrop: the key

function Sleep.keyPage(on_ready)
    return Kit.Page:new{
        title = _("Reader Backdrop"),
        rows = function(page)
            local RB = mod("khome_readerbackdrop")
            if not RB then
                return { Kit.textRow(_("Reader Backdrop isn't available because the khome add-on is turned off.")) }
            end
            local function ready()
                Kit.pop()
                if on_ready then on_ready() end
            end
            return {
                Kit.textRow(RB.keyHelp()),
                Kit.row{
                    title = _("Type the key"),
                    subtitle = _("Capital and small letters matter."),
                    chevron = true,
                    on_tap = function()
                        Kit.input{
                            title = _("Reader Backdrop key"),
                            hint = _("Your key"),
                            on_done = function(text)
                                if RB.setKey(text) then
                                    ready()
                                else
                                    Kit.error(_("That doesn't look like a key."), _("Copy it again from your Reader Backdrop profile."))
                                end
                            end,
                        }
                    end,
                },
                Kit.row{
                    title = _("Read the key from a file"),
                    subtitle = Kit.deviceText(_("Looks for readerbackdrop.key on the Kindle, takes the key, and deletes the file.")),
                    chevron = true,
                    on_tap = function()
                        if RB.importKeyFile() then
                            ready()
                        else
                            Kit.error(_("No key file was found."), Kit.deviceText(_("Save the key in a text file named readerbackdrop.key and copy it to the Kindle.")))
                        end
                    end,
                },
            }
        end,
    }
end

-- ----------------------------------------------------------------------------
-- Reader Backdrop: browsing

-- Looking at one picture: big, with "Use this picture".
function Sleep.picturePage(item, on_used)
    local state = { path = nil, failed = false, saving = false }
    local page
    page = Kit.Page:new{
        title = item.title,
        build = function(_page, width, height)
            local pad = Kit.pad()
            local body
            if state.failed then
                body = Kit.text(_("This picture couldn't be fetched. Check Wi-Fi, go back and try again."), "body",
                    { wrap = true, align = "center", width = width - 6 * pad })
            else
                body = Kit.cover{ book = { title = state.path and item.title or _("Getting the picture…") },
                    image = state.path, width = width - 4 * pad, height = height - 2 * pad }
            end
            return CenterContainer:new{ dimen = Geom:new{ w = width, h = height }, body }
        end,
        on_close = function(page) page.closed = true end,
        footer = function(page, width)
            return Kit.buttonRow{
                width = width,
                { text = _("Back"), on_tap = function() Kit.pop() end },
                {
                    text = _("Use this picture"), primary = true, enabled = state.path ~= nil and not state.saving,
                    on_tap = function()
                        local Pics = mod("khome_sleeppics")
                        state.saving = true
                        Pics.install(item.url, item.title, function(path, err)
                            state.saving = false
                            if not path then
                                Kit.error(err, _("Then try again."))
                                return
                            end
                            local first = not Pics.inUse()
                            Pics.use()
                            Kit.pop()
                            Kit.message(first
                                and Kit.deviceText(_("Added. Your pictures now show while the Kindle sleeps, a different one each time."))
                                or _("Added to your sleep-screen pictures."))
                            if on_used then on_used() end
                        end)
                    end,
                },
            }
        end,
    }
    -- Ask for the picture before the page is drawn. One that the list already fetched
    -- answers at once, and the page must be built knowing it: asking while building
    -- left "Use this picture" greyed out for good, drawn before the answer came.
    local Pics = mod("khome_sleeppics")
    if Pics then
        Pics.fetch(item.url, function(path)
            state.path, state.failed = path, path == nil
            if not page.closed then page:update() end -- does nothing before the page is first drawn
        end)
    else
        state.failed = true
    end
    return page
end

function Sleep.browsePage()
    local state = {
        items = {},     -- every picture fetched so far
        next = 1,       -- the next page of the feed, or nil at the end
        loading = false,
        error = nil,
        grid_page = 1,
        previews = {},  -- url -> local path, or false when it couldn't be fetched
    }
    local page

    local function load()
        local RB = mod("khome_readerbackdrop")
        if state.loading or not state.next or not RB then return end
        state.loading = true
        state.error = nil
        local busy = Kit.busy(_("Asking Reader Backdrop…"))
        -- Let the "asking" note be drawn before the request holds things up for a moment.
        require("ui/uimanager"):scheduleIn(0.2, function()
            RB.fetch(state.next, function(result, err)
                busy:close()
                state.loading = false
                if result then
                    for _i, item in ipairs(result.items) do table.insert(state.items, item) end
                    state.next = result.next
                    if #result.items == 0 and not result.next and #state.items == 0 then
                        state.error = _("Reader Backdrop has no pictures to show right now.")
                    end
                else
                    state.error = err
                end
                if page and not page.closed then page:update() end
            end)
        end)
    end

    page = Kit.Page:new{
        title = _("Reader Backdrop"),
        right = {
            text = _("Key"),
            on_tap = function()
                local RB = mod("khome_readerbackdrop")
                Kit.confirm{
                    text = Kit.deviceText(_("Forget the Reader Backdrop key on this Kindle?")),
                    ok_text = _("Forget it"),
                    on_ok = function()
                        if RB then RB.clearKey() end
                        Kit.pop()
                    end,
                }
            end,
        },
        build = function(self, width, height)
            local Pics = mod("khome_sleeppics")
            local pad = Kit.pad()
            if #state.items == 0 then
                if not state.loading and not state.error then load() end
                return CenterContainer:new{
                    dimen = Geom:new{ w = width, h = height },
                    Kit.text(state.error or _("One moment…"), "body", { wrap = true, align = "center", width = width - 6 * pad }),
                }
            end
            local columns, rows = Sleep.gridFor(width, height - Kit.pagerHeight())
            local per_screen = columns * rows
            -- Fetch only what is on the screen being looked at, one picture at a time.
            local first = (state.grid_page - 1) * per_screen + 1
            for i = first, math.min(#state.items, first + per_screen - 1) do
                local item = state.items[i]
                if state.previews[item.url] == nil then
                    state.previews[item.url] = false
                    Pics.fetch(item.url, function(path)
                        state.previews[item.url] = path or false
                        -- Pictures arrive one after another: redraw once for a few of them.
                        if path and not state.redraw_due then
                            state.redraw_due = true
                            require("ui/uimanager"):scheduleIn(1.5, function()
                                state.redraw_due = false
                                if not self.closed and Kit.topPage() == self then self:update() end
                            end)
                        end
                    end)
                end
            end
            return Kit.Grid:new{
                width = width, height = height,
                items = state.items, columns = columns, rows = rows,
                page = state.grid_page,
                on_page_change = function(n)
                    state.grid_page = n
                    -- Moving on: drop what hasn't started, and ask again if we come back.
                    Pics.cancelPending()
                    for url, got in pairs(state.previews) do
                        if got == false then state.previews[url] = nil end
                    end
                    self:update()
                end,
                cell = function(item, w, h)
                    return tile{
                        title = item.title, image = state.previews[item.url] or nil, width = w, height = h,
                        on_tap = function() Kit.push(Sleep.picturePage(item)) end,
                    }
                end,
            }
        end,
        footer = function(self, width)
            if #state.items == 0 then
                return Kit.buttonRow{ width = width,
                    { text = _("Try again"), enabled = state.error ~= nil, on_tap = function() load() self:update() end } }
            end
            return Kit.buttonRow{
                width = width,
                { text = _("My pictures"), on_tap = function() Kit.push(Sleep.myPicturesPage()) end },
                { text = state.next and _("Show more pictures") or _("No more pictures"), enabled = state.next ~= nil and not state.loading,
                  on_tap = function() load() end },
            }
        end,
        on_close = function(self)
            self.closed = true
            local Pics = mod("khome_sleeppics")
            if Pics then
                Pics.cancelPending()
                Pics.trimCache()
            end
        end,
    }
    return page
end

--- Open Reader Backdrop: the gallery if there is a key, else the page that asks for one.
function Sleep.openReaderBackdrop()
    local RB = mod("khome_readerbackdrop")
    if not RB then
        Kit.message(_("Reader Backdrop isn't available because the khome add-on is turned off."))
        return
    end
    local function browse()
        local NetworkMgr = require("ui/network/manager")
        local function go() Kit.push(Sleep.browsePage()) end
        if NetworkMgr:isOnline() then go() else NetworkMgr:runWhenOnline(go) end
    end
    if RB.hasKey() then
        browse()
    else
        Kit.push(Sleep.keyPage(browse))
    end
end

return Sleep
