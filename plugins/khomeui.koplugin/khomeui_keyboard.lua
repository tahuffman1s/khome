--[[
khome's on-screen keyboard. It takes the place of KOReader's (ui/widget/virtualkeyboard)
on every device with a touch screen, in every text box and in the terminal.

Why it exists: KOReader's keyboard is one widget per key, drawn again on every change
of layer, and it types on a "tap", which the gesture detector only reports when the
finger has lifted and only if the touch was neat enough to count as one. A finger that
slid a little, or a second thumb landing before the first one left, typed nothing; and
every key stopped the program twice to flash.

What is different here:
  * A key types the moment a finger lands on it (the "touch" gesture), whatever the
    touch turns into afterwards. Two fingers down at once are two keys.
  * Every point of the keyboard belongs to a key: there are no gaps to miss into.
  * A layer (letters, capitals, symbols...) is drawn once into a picture and kept, so
    showing the keyboard or changing layer is one copy.
  * A pressed key is shown by inverting it on the screen, with no waiting.

What is the same: the layouts are KOReader's own (ui/data/keyboardlayouts), with their
languages, layers and input methods; so are the settings (keyboard_layout,
keyboard_layouts, keyboard_key_compact, keyboard_key_font_size, keyboard_key_bold,
keyboard_key_border, flash_keyboard) and the methods a text box calls.

Holding a key shows its other characters (accents, more punctuation); one of them, when
picked, takes the place of the character the key typed. Holding Backspace or an arrow
repeats it for as long as the finger stays down. Shift: a touch is for one letter,
holding it locks capitals.

How it is put in place: this module sets VirtualKeyboard.khome_replacement, which
InputText (one marked line) and the terminal look for. Devices without a touch screen
keep KOReader's keyboard, which can be worked with a direction pad. So does everyone
after a fault in this one, and with the setting khome_keyboard = false.
--]]

local Blitbuffer = require("ffi/blitbuffer")
local Device = require("device")
local Font = require("ui/font")
local Geom = require("ui/geometry")
local InputContainer = require("ui/widget/container/inputcontainer")
local Size = require("ui/size")
local TextWidget = require("ui/widget/textwidget")
local UIManager = require("ui/uimanager")
local VirtualKeyboard = require("ui/widget/virtualkeyboard")
local logger = require("logger")
local time = require("ui/time")
local util = require("util")
local Screen = Device.screen

local floor, ceil, max, min, abs = math.floor, math.ceil, math.max, math.min, math.abs

local SHIFT_LABEL = "\238\180\181"     -- U+ED35 and U+E76D: the glyphs KOReader's layouts use for these keys
local BACKSPACE_LABEL = "\238\157\173"
local ARROWS = { ["←"] = "left", ["→"] = "right", ["↑"] = "up", ["↓"] = "down" }

-- Seconds a pressed key stays inverted, and between two repeats of a held key.
local FLASH_SECONDS = 0.15
local REPEAT_SECONDS = 0.1
local REPEAT_MAX = 400

-- Where the other characters of a key are found in a layout's table, in the order shown.
local POPUP_ORDER = { "north", "northeast", "east", "southeast", "south", "southwest", "west", "northwest" }

-- The same as VirtualKeyboard's own (which is local to its file).
local keyboard_state = { force_current_layout = false }

-- ----------------------------------------------------------------------------
-- The keys of one layer: where they are and what they do. No drawing here.

local Layout = {}

-- 2: plain, 1: shift, 4: symbols, 3: both... as in KOReader's layout files.
function Layout.layerOf(shift, symbol, umlaut)
    return 2 - (shift and 1 or 0) + (symbol and 2 or 0) + (umlaut and 4 or 0)
end

function Layout.modesOf(layer)
    return layer % 2 == 1,
        layer == 3 or layer == 4 or layer == 7 or layer == 8 or layer == 11 or layer == 12,
        layer >= 5 and layer <= 8
end

--- The other characters of a key (what holding it offers), as { key =, label =, func = }.
function Layout.alternates(chars)
    local items = {}
    if type(chars) ~= "table" then return items end
    local base = chars[1]
    local seen = {}
    local function add(value, func)
        if value == nil then return end
        local key, label, bold = value, value, nil
        if type(value) == "table" then
            key = value.key or value[1]
            label = value.label or key
            bold = value.bold
        end
        if type(label) ~= "string" or label == "" then return end
        if not func and (type(key) ~= "string" or key == base or seen[key]) then return end
        if not func then seen[key] = true end
        items[#items + 1] = { key = key, label = label, bold = bold, func = func }
    end
    for _, direction in ipairs(POPUP_ORDER) do
        add(chars[direction], chars[direction .. "_func"])
    end
    for i = 2, 4 do
        add(chars[i], type(chars[i + 3]) == "function" and chars[i + 3] or nil)
    end
    return items
end

--[[
Build the keys of `layer` for a keyboard `width` by `height` pixels.
`data` is a KOReader layout (keys, shiftmode_keys, symbolmode_keys...).

Each key: x, y, w, h   the part of the keyboard that belongs to it (they tile the board)
          vx, vy, vw, vh  the box drawn for it
          kind         "char", "shift", "symbol", "umlaut", "layout", "backspace",
                       "left", "right", "up", "down" or "none"
          key          what it types (kind "char")
          label, alt_label, bold, icon, chars (the layout's table for this key, if any)
Returns { rows = { { key, ... }, ... }, row_h = , top = } .
--]]
function Layout.build(data, layer, width, height, top, gap)
    top = top or 0
    gap = gap or 0
    local KEYS = data.keys or {}
    local shift_keys = data.shiftmode_keys or {}
    local symbol_keys = data.symbolmode_keys or {}
    local layout_keys = data.utf8mode_keys or {}
    local umlaut_keys = data.umlautmode_keys or {}
    local nrows = #KEYS
    local rows = {}
    if nrows == 0 then return { rows = rows, row_h = height, top = top } end
    local unit = width / max(1, #KEYS[1])
    local row_h = (height - top) / nrows
    for i = 1, nrows do
        local row = {}
        local total = 0
        local factors = {}
        for j = 1, #KEYS[i] do
            local spec = KEYS[i][j]
            local chars = spec[layer]
            local factor = (type(chars) == "table" and chars.width) or spec.width or KEYS[i].width or 1.0
            factors[j] = factor
            total = total + factor
        end
        local x0 = (width - total * unit) / 2
        local y1 = top + floor((i - 1) * row_h + 0.5)
        local y2 = top + floor(i * row_h + 0.5)
        local cum = 0
        for j = 1, #KEYS[i] do
            local spec = KEYS[i][j]
            local chars = spec[layer]
            local key, label, alt_label
            if type(chars) == "table" then
                key = chars[1]
                label = chars.label
                alt_label = chars.alt_label
            else
                key = chars
                chars = nil
            end
            label = label or spec.label or key
            local x1 = floor(x0 + cum * unit + 0.5)
            cum = cum + factors[j]
            local x2 = floor(x0 + cum * unit + 0.5)
            local kind
            if label == nil then
                kind = "none"
            elseif symbol_keys[label] ~= nil then
                kind = "symbol"
            elseif shift_keys[label] ~= nil or (key ~= nil and shift_keys[key] ~= nil) then
                kind = "shift"
            elseif layout_keys[label] ~= nil then
                kind = "layout"
            elseif umlaut_keys[label] ~= nil then
                kind = "umlaut"
            elseif label == BACKSPACE_LABEL then
                kind = "backspace"
            elseif ARROWS[label] then
                kind = ARROWS[label]
            elseif key ~= nil then
                kind = "char"
            else
                kind = "none"
            end
            local k = {
                row = i, col = j,
                x = x1, y = y1, w = x2 - x1, h = y2 - y1,
                vx = x1 + gap, vy = y1 + gap, vw = x2 - x1 - 2 * gap, vh = y2 - y1 - 2 * gap,
                kind = kind, key = key, label = label or "", alt_label = alt_label,
                bold = spec.bold, icon = spec.icon, chars = chars,
                -- Only the real Shift is for one letter; "1/2" and the like turn a page.
                one_shot = kind == "shift" and (key or label) == SHIFT_LABEL or nil,
            }
            row[j] = k
        end
        -- The keys at the two ends own the space out to the edges of the screen.
        if row[1] then
            local first, last = row[1], row[#row]
            first.w = first.x + first.w
            first.x = 0
            last.w = width - last.x
        end
        rows[i] = row
    end
    return { rows = rows, row_h = row_h, top = top, width = width, height = height }
end

--- The key a point (relative to the keyboard's corner) belongs to. Never nil inside the board.
function Layout.keyAt(layer, x, y)
    local rows = layer.rows
    if #rows == 0 then return nil end
    local i = floor((y - layer.top) / layer.row_h) + 1
    local row = rows[max(1, min(#rows, i))]
    for j = 1, #row do
        local k = row[j]
        if x < k.x + k.w then return k end
    end
    return row[#row]
end

-- ----------------------------------------------------------------------------
-- Drawing a layer, once.

-- Pictures of layers, shared by every keyboard on screen (a dialog and the terminal
-- each have their own keyboard object). Newest last.
local pictures = {}
local PICTURES_MAX = 8

local function labelWidget(text, face, bold, max_w, color)
    local widget = TextWidget:new{ text = text, face = face, bold = bold or false, fgcolor = color }
    -- A long label gets smaller letters until it fits.
    while widget:getWidth() > max_w do
        local size = widget.face.orig_size - 1
        widget:free()
        if size < 8 then
            widget = TextWidget:new{ text = text, face = Font:getFace(face.orig_font, 8), bold = bold or false,
                                     fgcolor = color, max_width = max_w }
            break
        end
        widget = TextWidget:new{ text = text, face = Font:getFace(face.orig_font, size), bold = bold or false, fgcolor = color }
    end
    return widget
end

-- What is written on a key. KOReader's English layouts use signs that say little.
local function shownLabel(k, symbols_on)
    if k.kind == "symbol" and k.label == "⌥" then
        return symbols_on and "abc" or "?123"
    elseif k.kind == "char" and k.key == " " and k.label == "_" then
        return ""
    end
    return k.label
end

local function drawLayer(layer, style)
    local bb = Blitbuffer.new(layer.width, layer.height, Screen.bb:getType())
    bb:fill(Blitbuffer.COLOR_WHITE)
    if layer.top > 0 then
        bb:paintRect(0, 0, layer.width, layer.top, Blitbuffer.COLOR_BLACK)
    end
    local face = Font:getFace("infont", style.font_size)
    local small = Font:getFace("infont", max(8, style.font_size - 6))
    for _, row in ipairs(layer.rows) do
        for _, k in ipairs(row) do
            if style.border and k.kind ~= "none" then
                bb:paintBorder(k.vx, k.vy, k.vw, k.vh, style.border_w, Blitbuffer.COLOR_BLACK, style.radius)
            end
            local inner_w = k.vw - 2 * style.border_w - 2 * style.pad
            local widget
            if k.icon then
                local ImageWidget = require("ui/widget/imagewidget")
                widget = ImageWidget:new{
                    file = k.icon, scale_factor = 0,
                    height = min(k.vh - 2 * style.border_w, ceil(face.size * 1.5)), width = inner_w,
                }
            else
                local label = shownLabel(k, layer.symbols_on)
                if label ~= "" then
                    widget = labelWidget(label, face, style.bold or k.bold, inner_w)
                end
            end
            if widget then
                local size = widget:getSize()
                widget:paintTo(bb, k.vx + floor((k.vw - size.w) / 2), k.vy + floor((k.vh - size.h) / 2))
                widget:free()
            end
            if k.alt_label then
                local alt = TextWidget:new{
                    text = k.alt_label, face = small, bold = style.bold or false,
                    fgcolor = Blitbuffer.COLOR_DARK_GRAY, padding = 0,
                }
                local size = alt:getSize()
                if size.w < k.vw / 2 then
                    alt:paintTo(bb, k.vx + k.vw - style.border_w - style.pad - size.w, k.vy + style.border_w + style.pad)
                end
                alt:free()
            end
        end
    end
    return bb
end

local function forgetPictures()
    for i = #pictures, 1, -1 do
        pictures[i].bb:free()
        pictures[i] = nil
    end
end

-- ----------------------------------------------------------------------------
-- The other characters of a held key.

local Popup = InputContainer:extend{
    modal = true,
    disable_double_tap = true,
    allow_concurrent_taps = true,
    tap_interval_override = 0,
    keyboard = nil,
    parent_key = nil, -- the held key
    items = nil,
}

function Popup:init()
    local kb, key = self.keyboard, self.parent_key
    local n = #self.items
    local cell_w = max(key.vw, kb.min_cell)
    local cell_h = max(key.vh, kb.min_cell)
    local frame = Size.border.window
    local screen_w, screen_h = Screen:getWidth(), Screen:getHeight()
    local cols = max(1, min(n, floor((screen_w - 2 * frame) / cell_w)))
    -- Two rows are easier to reach than one long one.
    if n > 6 then cols = min(cols, ceil(n / 2)) end
    local nrows = ceil(n / cols)
    local w, h = cols * cell_w + 2 * frame, nrows * cell_h + 2 * frame
    local key_x, key_y = kb.dimen.x + key.vx, kb.dimen.y + key.vy
    local x = max(0, min(screen_w - w, key_x + floor((key.vw - w) / 2)))
    local y = key_y - h - kb.style.pad
    if y < 0 then y = min(screen_h - h, key_y + key.vh + kb.style.pad) end
    self.dimen = Geom:new{ x = x, y = max(0, y), w = w, h = h }
    self.cells = {}
    for i, item in ipairs(self.items) do
        local col, row = (i - 1) % cols, floor((i - 1) / cols)
        self.cells[i] = { x = frame + col * cell_w, y = frame + row * cell_h, w = cell_w, h = cell_h, item = item }
    end
    self.frame = frame
end

function Popup:paintTo(bb, x, y)
    local d = self.dimen
    bb:paintRect(d.x, d.y, d.w, d.h, Blitbuffer.COLOR_WHITE)
    bb:paintBorder(d.x, d.y, d.w, d.h, self.frame, Blitbuffer.COLOR_BLACK)
    local style = self.keyboard.style
    local face = Font:getFace("infont", style.font_size)
    for i, cell in ipairs(self.cells) do
        local cx, cy = d.x + cell.x, d.y + cell.y
        if (i - 1) % max(1, floor((d.w - 2 * self.frame) / cell.w)) > 0 then
            bb:paintRect(cx, cy + style.pad, Size.line.thin, cell.h - 2 * style.pad, Blitbuffer.COLOR_GRAY)
        end
        local widget = labelWidget(cell.item.label, face, style.bold or cell.item.bold, cell.w - 2 * style.pad)
        local size = widget:getSize()
        widget:paintTo(bb, cx + floor((cell.w - size.w) / 2), cy + floor((cell.h - size.h) / 2))
        widget:free()
    end
end

function Popup:cellAt(pos)
    local d = self.dimen
    local x, y = pos.x - d.x, pos.y - d.y
    for _, cell in ipairs(self.cells) do
        if x >= cell.x and x < cell.x + cell.w and y >= cell.y and y < cell.y + cell.h then
            return cell
        end
    end
end

function Popup:onShow()
    UIManager:setDirty(self, "ui", self.dimen)
    return true
end

function Popup:onCloseWidget()
    UIManager:setDirty(nil, "ui", self.dimen)
    if self.keyboard.popup == self then self.keyboard.popup = nil end
end

function Popup:onGesture(ges)
    if not ges.pos then return true end
    local kind = ges.ges
    if self.spent then
        -- A finger picked by landing here. We stay until it lifts, so that what the
        -- lift turns into (a tap, the end of a slide) goes nowhere else.
        if kind == "touch" then
            UIManager:close(self)
            return self.keyboard:onGesture(ges)
        elseif kind ~= "pan" and kind ~= "hold" and kind ~= "hold_pan" then
            UIManager:close(self)
        end
        return true
    end
    local cell = self:cellAt(ges.pos)
    if cell then
        if kind == "touch" then
            self.spent = true
            self.keyboard:_pick(cell.item)
        elseif kind == "hold_release" or kind == "tap" then
            -- The held finger slid here and let go; or a tap out of nowhere (a test, a tool).
            UIManager:close(self)
            self.keyboard:_pick(cell.item)
        end
        return true
    end
    if kind == "touch" or kind == "tap" then
        -- A touch anywhere else puts the popup away, and is typed if it was on a key.
        UIManager:close(self)
        return self.keyboard:onGesture(ges)
    end
    -- The rest of the hold that opened us (and anything else) stops here.
    return true
end

function Popup:onClose()
    UIManager:close(self)
    return true
end

-- ----------------------------------------------------------------------------
-- The keyboard.

local Keyboard = InputContainer:extend{
    name = "VirtualKeyboard",
    visible = false,
    lock_visibility = false,
    covers_footer = true,
    modal = true,
    disable_double_tap = true,
    allow_concurrent_taps = true,
    tap_interval_override = 0,
    inputbox = nil,
    keyboard_layer = 2,
    shiftmode = false,
    symbolmode = false,
    umlautmode = false,
    release_shift = false, -- Shift is on for one letter only

    lang_to_keyboard_layout = VirtualKeyboard.lang_to_keyboard_layout,
    lang_has_submenu = VirtualKeyboard.lang_has_submenu,
    default_label_size = VirtualKeyboard.default_label_size,

    Layout = Layout,
    Popup = Popup,
    SHIFT = SHIFT_LABEL,
    BACKSPACE = BACKSPACE_LABEL,
}

function Keyboard:init()
    if self.uwrap_func then
        self.uwrap_func()
        self.uwrap_func = nil
    end
    local lang = self:getKeyboardLayout()
    self.layout_name = self.lang_to_keyboard_layout[lang] or self.lang_to_keyboard_layout["en"]
    local data = require("ui/data/keyboardlayouts/" .. self.layout_name)
    self.data = data
    self.min_layer = data.min_layer or 1
    self.max_layer = data.max_layer or 4
    self.width = Screen:getWidth()
    local key_height = G_reader_settings:isTrue("keyboard_key_compact") and 48 or 64
    self.height = Screen:scaleBySize(key_height * #(data.keys or {}))
    self.dimen = Geom:new{ x = 0, y = Screen:getHeight() - self.height, w = self.width, h = self.height }
    self.style = {
        font_size = G_reader_settings:readSetting("keyboard_key_font_size", self.default_label_size),
        bold = G_reader_settings:isTrue("keyboard_key_bold"),
        border = G_reader_settings:nilOrTrue("keyboard_key_border"),
        border_w = Size.border.thin,
        radius = Size.radius.default,
        pad = Size.padding.small,
        gap = max(1, floor(Size.padding.small / 2 + 0.5)),
        top = Size.line.medium,
    }
    self.min_cell = Screen:scaleBySize(48)
    self.flash = G_reader_settings:nilOrTrue("flash_keyboard")
    self.bounce = time.ms(G_reader_settings:readSetting("ges_tap_interval_on_keyboard_ms", 0))
    local detector = Device.input and Device.input.gesture_detector
    self.slop = detector and detector.PAN_THRESHOLD or Screen:scaleByDPI(35)
    -- Kept through a change of layout: the finger that asked for it is still down.
    self.touches = self.touches or {}
    self.pressed = nil
    self.unflash_cb = self.unflash_cb or function() self:_unflash() end
    self.repeat_cb = self.repeat_cb or function() self:_repeatTick() end
    self:initLayer(self.keyboard_layer)
    self.key_events = {}
    if Device:hasKeys() then
        self.key_events.CloseWithKey = { { "Back" } }
    end
    if data.wrapInputBox then
        self.uwrap_func = data.wrapInputBox(self.inputbox) or self.uwrap_func
    end
end

-- ---------------------------------------------------------------- layouts

function Keyboard:getKeyboardLayout()
    if G_reader_settings:isFalse("keyboard_remember_layout") and not keyboard_state.force_current_layout then
        local lang = G_reader_settings:readSetting("keyboard_layout_default")
            or G_reader_settings:readSetting("keyboard_layout", "en")
        G_reader_settings:saveSetting("keyboard_layout", lang)
    end
    return G_reader_settings:readSetting("keyboard_layout") or G_reader_settings:readSetting("language")
end

function Keyboard:setKeyboardLayout(layout)
    keyboard_state.force_current_layout = true
    local old_h = self.dimen and self.dimen.h
    G_reader_settings:saveSetting("keyboard_layout", layout)
    self:_stopRepeat()
    self:init()
    keyboard_state.force_current_layout = false
    if old_h and self.dimen.h ~= old_h then
        UIManager:setDirty("all", "ui")
        local parent = self.inputbox and self.inputbox.parent
        if parent and parent.onKeyboardHeightChanged then
            parent:onKeyboardHeightChanged()
        end
    else
        self:_refresh()
    end
end

-- The next of the layouts the reader turned on; nil when there is only one.
function Keyboard:_nextLayout()
    local layouts = G_reader_settings:readSetting("keyboard_layouts", {})
    local current = G_reader_settings:readSetting("keyboard_layout")
    local default = G_reader_settings:readSetting("keyboard_layout_default")
    local index = util.arrayContains(layouts, current)
    local next_layout
    if index then
        next_layout = layouts[index % #layouts + 1]
    elseif default and current ~= default then
        next_layout = default
    else
        next_layout = layouts[1]
    end
    if next_layout and next_layout ~= (current or "en") then return next_layout end
end

function Keyboard:_chooseLayout()
    local KeyboardLayoutDialog = require("ui/widget/keyboardlayoutdialog")
    local holder = { keyboard = self }
    holder.keyboard_layout_dialog = KeyboardLayoutDialog:new{ parent = holder, keyboard_state = keyboard_state }
    UIManager:show(holder.keyboard_layout_dialog)
end

-- Some input methods (Chinese) hold letters back until they know the word.
function Keyboard:onSwitchingKeyboardLayout()
    if self.inputbox and self.inputbox.onSwitchingKeyboardLayout then
        self.inputbox:onSwitchingKeyboardLayout()
    end
end

-- ---------------------------------------------------------------- layers

function Keyboard:initLayer(layer)
    if layer then
        layer = min(self.max_layer, max(self.min_layer, layer))
        self.keyboard_layer = layer
        self.shiftmode, self.symbolmode, self.umlautmode = Layout.modesOf(layer)
    else
        self.keyboard_layer = Layout.layerOf(self.shiftmode, self.symbolmode, self.umlautmode)
    end
    self:_loadLayer()
end

function Keyboard:_loadLayer()
    local s = self.style
    local id = table.concat({
        self.layout_name, self.keyboard_layer, self.width, self.height,
        s.font_size, tostring(s.bold), tostring(s.border), Screen.bb:getType(),
    }, "/")
    for i, picture in ipairs(pictures) do
        if picture.id == id then
            table.remove(pictures, i)
            pictures[#pictures + 1] = picture
            self.layer, self.picture = picture.layer, picture.bb
            return
        end
    end
    local layer = Layout.build(self.data, self.keyboard_layer, self.width, self.height, s.top, s.gap)
    layer.symbols_on = self.symbolmode
    local picture = { id = id, layer = layer, bb = drawLayer(layer, s) }
    pictures[#pictures + 1] = picture
    while #pictures > PICTURES_MAX do
        table.remove(pictures, 1).bb:free()
    end
    self.layer, self.picture = layer, picture.bb
end

function Keyboard:setLayer(key)
    if key == "Shift" then
        self.shiftmode = not self.shiftmode
    elseif key == "Sym" or key == "ABC" then
        self.symbolmode = not self.symbolmode
    elseif key == "Äéß" then
        self.umlautmode = not self.umlautmode
    end
    self:initLayer()
    self.pressed = nil
    self:_refresh()
end

-- ---------------------------------------------------------------- drawing

-- A key that is on (Shift, symbols) or under a finger is shown black.
function Keyboard:_isLit(k)
    if k == self.pressed then return true end
    if k.kind == "shift" then return self.shiftmode and not (k.one_shot and self.release_shift) end
    if k.kind == "symbol" then return self.symbolmode end
    if k.kind == "umlaut" then return self.umlautmode end
    return false
end

function Keyboard:_decorate(bb, x, y, k)
    local b = self.style.border_w + 1
    if self:_isLit(k) then
        bb:invertRect(x + k.vx + b, y + k.vy + b, k.vw - 2 * b, k.vh - 2 * b)
    elseif k.kind == "shift" and k.one_shot and self.shiftmode then
        -- Shift for one letter: a thick frame.
        bb:paintBorder(x + k.vx, y + k.vy, k.vw, k.vh, 3 * self.style.border_w + 1, Blitbuffer.COLOR_BLACK, self.style.radius)
    end
end

function Keyboard:paintTo(bb, x, y)
    local top = y + Screen:getHeight() - self.height
    self.dimen.x, self.dimen.y = x, top
    bb:blitFrom(self.picture, x, top, 0, 0, self.width, self.height)
    for _, row in ipairs(self.layer.rows) do
        for _, k in ipairs(row) do
            self:_decorate(bb, x, top, k)
        end
    end
    self.painted = true
end

function Keyboard:_refresh(flash)
    UIManager:setDirty(self, function()
        return flash and "flashui" or "ui", self.dimen
    end)
end

function Keyboard:_isOnTop()
    for widget in UIManager:topdown_widgets_iter() do
        return widget == self
    end
    return false
end

-- Draw one key again, straight on the screen when nothing is in front of us.
function Keyboard:_repaintKey(k, mode)
    if not self.visible or not self.painted then return end
    local region = Geom:new{ x = self.dimen.x + k.vx, y = self.dimen.y + k.vy, w = k.vw, h = k.vh }
    if self:_isOnTop() then
        Screen.bb:blitFrom(self.picture, region.x, region.y, k.vx, k.vy, k.vw, k.vh)
        self:_decorate(Screen.bb, self.dimen.x, self.dimen.y, k)
        UIManager:setDirty(nil, mode, region)
    else
        UIManager:setDirty(self, mode, region)
    end
end

function Keyboard:_flash(k)
    if not self.flash then return end
    self:_unflash()
    self.pressed = k
    self:_repaintKey(k, "a2")
    UIManager:scheduleIn(FLASH_SECONDS, self.unflash_cb)
end

function Keyboard:_unflash()
    UIManager:unschedule(self.unflash_cb)
    local k = self.pressed
    if not k then return end
    self.pressed = nil
    self:_repaintKey(k, "ui")
end

-- ---------------------------------------------------------------- touches

--- The box drawn for the key in `row`, `col` of the layer shown, in screen pixels (for tests and tools).
function Keyboard:keyRect(row, col)
    local k = self.layer.rows[row] and self.layer.rows[row][col]
    if not k then return nil end
    return Geom:new{ x = self.dimen.x + k.vx, y = self.dimen.y + k.vy, w = k.vw, h = k.vh }, k
end

--- The first key of the layer shown with this label (for tests and tools).
function Keyboard:findKey(label)
    for _, row in ipairs(self.layer.rows) do
        for _, k in ipairs(row) do
            if k.label == label or k.key == label then
                return self:keyRect(k.row, k.col)
            end
        end
    end
end

function Keyboard:_keyAt(pos)
    return Layout.keyAt(self.layer, pos.x - self.dimen.x, pos.y - self.dimen.y)
end

-- The finger that came down near `pos` and has not been heard of since.
function Keyboard:_takeTouch(pos)
    for i = #self.touches, 1, -1 do
        local t = self.touches[i]
        if abs(t.x - pos.x) <= self.slop and abs(t.y - pos.y) <= self.slop then
            return table.remove(self.touches, i)
        end
    end
end

-- A finger came down at `pos` (on key `k`, if on one of ours).
function Keyboard:_noteTouch(pos, now, k)
    now = now or time.now()
    -- Forget fingers we never saw leave (a gesture that ended somewhere else).
    for i = #self.touches, 1, -1 do
        local t = self.touches[i]
        if now - t.time > time.s(5) or now < t.time then
            table.remove(self.touches, i)
        end
    end
    self.touches[#self.touches + 1] = { x = pos.x, y = pos.y, time = now, key = k }
end

-- Never let a fault of ours take typing away (a Wi-Fi password has to be typed to
-- get an update): the gesture is dropped, and text boxes opened from now on get
-- KOReader's keyboard, until khome starts again.
function Keyboard:onGesture(ges)
    local ok, result = pcall(self._onGesture, self, ges)
    if ok then return result end
    logger.err("khome keyboard: giving way to KOReader's keyboard after:", result)
    Keyboard.uninstall()
    return true
end

function Keyboard:_onGesture(ges)
    local pos = ges.pos
    local kind = ges.ges
    if kind ~= "touch" and kind ~= "hold" and kind ~= "hold_pan" and kind ~= "pan" then
        -- A finger left the screen, wherever it was by then.
        self:_stopRepeat()
    end
    local d = self.dimen
    if not pos or pos.x < d.x or pos.x >= d.x + d.w or pos.y < d.y or pos.y >= d.y + d.h then
        -- Not ours. A finger that lands just above the keys is remembered all the
        -- same, so that lifting it a hair lower does not type the key there.
        if pos and kind == "touch" then self:_noteTouch(pos, ges.time) end
        return false
    end
    if kind == "touch" then
        local now = ges.time or time.now()
        local k = self:_keyAt(pos)
        if k then
            if self.bounce > 0 and self.last_key_id == k.row * 100 + k.col and self.last_time
                and now - self.last_time >= 0 and now - self.last_time < self.bounce then
                return true -- the same key again, too soon to be a finger
            end
            self.last_key_id, self.last_time = k.row * 100 + k.col, now
            self:_noteTouch(pos, now, k)
            self:_press(k)
        end
    elseif kind == "tap" then
        -- The end of a touch that has typed already; or a tap out of nowhere
        -- (a test, a tool, a click from Debug mode), which types now.
        if not self:_takeTouch(pos) then
            local k = self:_keyAt(pos)
            if k then self:_press(k) end
        end
    elseif kind == "hold" then
        local touch = self:_takeTouch(pos)
        if touch then
            -- The key the finger came down on (the layer may have changed under it since).
            if touch.key then self:_hold(touch.key, true) end
        else
            local k = self:_keyAt(pos)
            if k then self:_hold(k, false) end
        end
    elseif kind == "swipe" or kind == "multiswipe" then
        self:_takeTouch(pos)
    elseif kind ~= "hold_pan" and kind ~= "pan" then
        self.touches = {}
    end
    return true
end

function Keyboard:_press(k)
    Device:performHapticFeedback("KEYBOARD_TAP")
    self:_stopRepeat()
    local layer = self.keyboard_layer
    local lit = self:_isLit(k)
    self.typed = nil
    local kind = k.kind
    if kind == "char" then
        self.typed = k
        self.inputbox:addChars(k.key)
        if self.shiftmode and not self.symbolmode and self.release_shift then
            self:setLayer("Shift")
        end
    elseif kind == "shift" then
        self.release_shift = k.one_shot and not self.shiftmode or false
        self:setLayer("Shift")
    elseif kind == "symbol" then
        self:setLayer("Sym")
    elseif kind == "umlaut" then
        self:setLayer("Äéß")
    elseif kind == "layout" then
        self:onSwitchingKeyboardLayout()
        local next_layout = self:_nextLayout()
        if next_layout then
            self:setKeyboardLayout(next_layout)
        else
            self:_chooseLayout()
        end
        return
    else
        self:_act(k)
    end
    -- A change of layer draws every key again: nothing to flash then.
    if self.keyboard_layer == layer and lit == self:_isLit(k) then
        self:_flash(k)
    end
end

-- Backspace and the arrows.
function Keyboard:_act(k)
    local box, kind = self.inputbox, k.kind
    if kind == "backspace" then box:delChar()
    elseif kind == "left" then box:leftChar()
    elseif kind == "right" then box:rightChar()
    elseif kind == "up" then box:upLine()
    elseif kind == "down" then box:downLine()
    else return false end
    return true
end

-- `typed`: the key was typed by the touch that is now a hold (so its character is there to replace).
function Keyboard:_hold(k, typed)
    Device:performHapticFeedback("LONG_PRESS")
    local kind = k.kind
    if kind == "shift" then
        if k.one_shot then
            -- Capitals until Shift is touched again.
            if not self.shiftmode then self.shiftmode = true end
            self.release_shift = false
            self:initLayer()
            self:_refresh()
        end
    elseif kind == "layout" then
        self:onSwitchingKeyboardLayout()
        self:_chooseLayout()
    elseif kind == "char" then
        local items = Layout.alternates(k.chars)
        if #items == 0 then return end
        if not typed then
            -- A hold out of nowhere (a test, a tool): the key is typed first, as a finger would have.
            self.inputbox:addChars(k.key)
        end
        self:_unflash()
        self.popup = Popup:new{ keyboard = self, parent_key = k, items = items }
        UIManager:show(self.popup)
    elseif kind ~= "symbol" and kind ~= "umlaut" and kind ~= "none" then
        self.repeat_key, self.repeat_count = k, 0
        UIManager:scheduleIn(0, self.repeat_cb)
    end
end

-- One of a held key's other characters was picked: it takes the place of the one typed.
function Keyboard:_pick(item)
    Device:performHapticFeedback("KEYBOARD_TAP")
    if item.func then
        item.func()
        return
    end
    self.inputbox:delChar()
    self.inputbox:addChars(item.key)
end

-- ---------------------------------------------------------------- repeating

-- Is a finger on the screen?
function Keyboard:_fingerDown()
    local detector = Device.input and Device.input.gesture_detector
    return detector ~= nil and (tonumber(detector.contact_count) or 0) > 0
end

function Keyboard:_repeatTick()
    local k = self.repeat_key
    if not k then return end
    if not self.visible or self.repeat_count >= REPEAT_MAX or not self:_fingerDown() then
        self:_stopRepeat()
        return
    end
    self.repeat_count = self.repeat_count + 1
    if not self:_act(k) then
        self:_stopRepeat()
        return
    end
    UIManager:scheduleIn(REPEAT_SECONDS, self.repeat_cb)
end

function Keyboard:_stopRepeat()
    if self.repeat_key then
        self.repeat_key = nil
        UIManager:unschedule(self.repeat_cb)
    end
end

-- ---------------------------------------------------------------- showing and hiding

function Keyboard:onShow()
    self.visible = true
    self.touches = {}
    self:_refresh()
    return true
end

function Keyboard:onCloseWidget()
    self:_stopRepeat()
    UIManager:unschedule(self.unflash_cb)
    self.pressed = nil
    self.touches = {}
    if self.popup then UIManager:close(self.popup) end
    self.visible = false
    self.painted = false
    -- What was under the keys is shown again: flash, so that no trace of them stays.
    UIManager:setDirty(nil, "flashui", self.dimen)
end

function Keyboard:onClose()
    UIManager:close(self)
    return true
end

-- A dialog that keeps room for the keyboard has to lay itself out again when a
-- button closes the keyboard (see VirtualKeyboard:onCloseWithKey).
function Keyboard:onCloseWithKey()
    self:onClose()
    local parent = self.inputbox and self.inputbox.parent
    if parent and parent.onKeyboardClosed then
        parent:onKeyboardClosed()
    end
    return true
end

function Keyboard:lockVisibility(toggle)
    self.lock_visibility = toggle
end

function Keyboard:setVisibility(toggle)
    if self.lock_visibility then return end
    if toggle then
        UIManager:show(self)
    else
        self:onClose()
    end
end

function Keyboard:isVisible()
    return self.visible
end

function Keyboard:showKeyboard()
    if not self:isVisible() then self:setVisibility(true) end
end

function Keyboard:hideKeyboard()
    if self:isVisible() then self:setVisibility(false) end
end

function Keyboard:free()
    self:_stopRepeat()
    if self.unflash_cb then UIManager:unschedule(self.unflash_cb) end
end

-- ---------------------------------------------------------------- what a text box may call

function Keyboard:addChar(key) self.inputbox:addChars(key) end
function Keyboard:delChar() self.inputbox:delChar() end
function Keyboard:delWord(left_to_cursor) self.inputbox:delWord(left_to_cursor) end
function Keyboard:delToStartOfLine() self.inputbox:delToStartOfLine() end
function Keyboard:leftChar() self.inputbox:leftChar() end
function Keyboard:rightChar() self.inputbox:rightChar() end
function Keyboard:goToStartOfLine() self.inputbox:goToStartOfLine() end
function Keyboard:goToEndOfLine() self.inputbox:goToEndOfLine() end
function Keyboard:upLine() self.inputbox:upLine() end
function Keyboard:downLine() self.inputbox:downLine() end
function Keyboard:scrollUp() self.inputbox:scrollUp() end
function Keyboard:scrollDown() self.inputbox:scrollDown() end

-- ---------------------------------------------------------------- putting it in place

--- Make every text box and the terminal use this keyboard (touch screens only).
function Keyboard.install()
    -- khome_keyboard = false (no screen sets it) brings KOReader's keyboard back.
    if not Device:isTouchDevice() or G_reader_settings:isFalse("khome_keyboard") then
        logger.dbg("khome keyboard: KOReader's keyboard stays")
        return false
    end
    VirtualKeyboard.khome_replacement = Keyboard
    return true
end

function Keyboard.uninstall()
    VirtualKeyboard.khome_replacement = nil
end

--- Draw every layer afresh the next time it is shown (tests; nothing on screen may be using one).
Keyboard.forgetPictures = forgetPictures

return Keyboard
