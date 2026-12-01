--[[
A PocketBook's own pictures: what it shows while asleep, while switched off, and while
it starts. khome doesn't draw these (the PocketBook does); it puts the owner's picture
where the PocketBook looks.

  - switched off / starting: the PocketBook's settings name one picture of each kind
    (global.cfg: `offlogo=`, `bootlogo=`), found in system/logo/offlogo/<name>.bmp and
    system/logo/bootlogo/<name>.bmp on the internal storage: 8-bit (or 4-bit) grayscale
    BMPs the size of the screen. khome writes its picture over the file the settings
    already name, after keeping the original beside it (<name>.khome-original), which
    "the PocketBook's own" puts back. When the settings name a picture of the
    firmware's own (not on the storage), khome can't change that one.
  - asleep: a picture inside the theme, so khome makes a theme of its own (below).

khome never edits global.cfg (it carries a checksum). Seen on a PB970, firmware U6.8.

    local Logos = require("khome_pblogos")
    Logos.KINDS                           -- { "sleep", "off", "boot" }
    Logos.themeChosen()                   -- is khome's theme chosen (needed for "sleep")?
    Logos.available(kind)                 -- can khome change this one here?
    Logos.isCustom(kind)                  -- is the owner's picture there now?
    Logos.use(kind, picture_path)         -- true, or false and a sentence
    Logos.restore(kind)                   -- the PocketBook's own again
    Logos.rotating() / Logos.setRotating(on)  -- a different picture each sleep
    Logos.next()                          -- put the next of the owner's pictures in place
    Logos.writeBmp(path, width, height, pixels)  -- pixels(x, y) -> 0..255 (for tests)

Paths can be overridden for tests: KHOME_PB_LOGO_DIR, KHOME_PB_GLOBAL_CFG.
--]]

local C = require("khome_common")
local Platform = require("khome_platform")
local lfs = require("libs/libkoreader-lfs")
local logger = require("logger")
local _ = require("gettext")

local Logos = {}

Logos.KINDS = { "sleep", "off", "boot" }
Logos.FOLDER = { off = "offlogo", boot = "bootlogo" }
Logos.ROTATE_SETTING = "khome_pb_sleep_rotate"
Logos.LAST_SETTING = "khome_pb_sleep_last"
Logos.ORIGINAL = ".khome-original"

local function logoDir()
    return os.getenv("KHOME_PB_LOGO_DIR") or (C.paths.us .. "/system/logo")
end

local function cfgPath()
    return os.getenv("KHOME_PB_GLOBAL_CFG") or (C.paths.us .. "/system/config/global.cfg")
end

--- The picture's name in the PocketBook's settings, or nil.
function Logos.configuredName(kind)
    local data = C.readAll(cfgPath())
    if not data then return nil end
    local key = Logos.FOLDER[kind]
    local name = data:match("\n" .. key .. "=([^\n]*)") or data:match("^" .. key .. "=([^\n]*)")
    if name and name:match("^[%w_%-%.]+$") then return name end
    return nil
end

--- The file the PocketBook shows for this kind, when it is on the storage.
function Logos.target(kind)
    local name = Logos.configuredName(kind)
    if not name then return nil end
    local path = logoDir() .. "/" .. Logos.FOLDER[kind] .. "/" .. name .. ".bmp"
    if lfs.attributes(path, "mode") ~= "file" then return nil end
    return path
end

function Logos.available(kind)
    if not Platform.isPocketBook() then return false end
    if kind == "sleep" then
        local base = Logos.baseTheme()
        local data = base and C.readAll(base)
        local entries = data and Logos.parseTheme(data)
        return entries ~= nil and entries[Logos.SLEEP_RESOURCES.portrait] ~= nil
    end
    return Logos.target(kind) ~= nil
end

function Logos.isCustom(kind)
    if kind == "sleep" then return G_reader_settings:readSetting(Logos.CUSTOM_SLEEP_SETTING) == true end
    local target = Logos.target(kind)
    return target ~= nil and lfs.attributes(target .. Logos.ORIGINAL, "mode") == "file"
end

-- --------------------------------------------------------------------------
-- Writing a BMP

local function le32(n)
    return string.char(n % 256, math.floor(n / 256) % 256, math.floor(n / 65536) % 256, math.floor(n / 16777216) % 256)
end
local function le16(n) return string.char(n % 256, math.floor(n / 256) % 256) end

--[[
Writes an 8-bit grayscale BMP. `pixels(x, y)` gives 0 (black) .. 255 (white) for the
pixel at x, y from the top left; `row(y)`, when given instead, gives a whole row as a
string of width bytes (faster). Rows are stored bottom up, each padded to 4 bytes.
--]]
function Logos.writeBmp(path, width, height, pixels, row)
    local pad = (4 - width % 4) % 4
    local row_size = width + pad
    local offset = 14 + 40 + 256 * 4
    local size = offset + row_size * height
    local f = io.open(path, "wb")
    if not f then return false end
    f:write("BM", le32(size), le32(0), le32(offset))
    f:write(le32(40), le32(width), le32(height), le16(1), le16(8), le32(0), le32(row_size * height),
        le32(5906), le32(5906), le32(256), le32(256))
    local palette = {}
    for i = 0, 255 do palette[#palette + 1] = string.char(i, i, i, 0) end
    f:write(table.concat(palette))
    local padding = string.rep("\0", pad)
    for y = height - 1, 0, -1 do
        local line
        if row then
            line = row(y)
        else
            local bytes = {}
            for x = 0, width - 1 do bytes[#bytes + 1] = string.char(pixels(x, y)) end
            line = table.concat(bytes)
        end
        f:write(line, padding)
    end
    f:close()
    return true
end

-- The screen in portrait (the PocketBook's pictures are portrait).
local function screenSize()
    local Screen = require("device").screen
    local w, h = Screen:getWidth(), Screen:getHeight()
    return math.min(w, h), math.max(w, h)
end

--[[
Renders a picture file to a screen-sized grayscale BMP at `out`. The picture fits the
screen with white around it, or fills it (cut at the edges) when the owner chose "Fill
the screen with the picture" for sleep screens.
--]]
-- The picture drawn on a W x H grayscale canvas. Returns rows(y) -> string of W bytes,
-- and a function that frees it; nil when the picture can't be read.
function Logos.canvas(picture, W, H)
    local RenderImage = require("ui/renderimage")
    local Blitbuffer = require("ffi/blitbuffer")
    local ffi = require("ffi")
    local bb = RenderImage:renderImageFile(picture, false)
    if not bb then return nil end
    local bw, bh = bb:getWidth(), bb:getHeight()
    local fill = G_reader_settings:isTrue("screensaver_stretch_images")
    local scale = fill and math.max(W / bw, H / bh) or math.min(W / bw, H / bh)
    local sw, sh = math.max(1, math.floor(bw * scale)), math.max(1, math.floor(bh * scale))
    local scaled = RenderImage:scaleBlitBuffer(bb, sw, sh)
    local canvas = Blitbuffer.new(W, H, Blitbuffer.TYPE_BB8)
    canvas:fill(Blitbuffer.COLOR_WHITE)
    local ox, oy = math.floor((W - sw) / 2), math.floor((H - sh) / 2)
    local sx, sy = math.max(0, -ox), math.max(0, -oy)
    canvas:blitFrom(scaled, math.max(0, ox), math.max(0, oy), sx, sy, math.min(sw, W), math.min(sh, H))
    scaled:free()
    local data = ffi.cast("uint8_t *", canvas.data)
    local stride = tonumber(canvas.stride)
    return function(y) return ffi.string(data + y * stride, W) end, function() canvas:free() end
end

function Logos.render(picture, out)
    local W, H = screenSize()
    local rows, free = Logos.canvas(picture, W, H)
    if not rows then return false, "picture" end
    local ok = Logos.writeBmp(out, W, H, nil, rows)
    free()
    if ok then return true end
    return false, "write"
end

-- --------------------------------------------------------------------------
-- The sleep picture: a theme

--[[
While asleep a PocketBook shows a picture from its theme, not a file of its own: the
resources "taskmgr_lock_background" (portrait) and "..._landscape" in the theme
(/ebrmain/themes/<theme>.pbt, global.cfg `theme=`). A theme file (seen on a PB970,
firmware U6.8, theme "Line"):

    "PocketBookTheme\1"  u32 index_end  u32 cfg_size  u32 cfg_offset  u32 cfg_packed
    index (from byte 32 to index_end): u32 size, u32 offset, u32 packed, name "\0",
                                       padded to 4 bytes
    data: each resource zlib-compressed; a picture is u16 width, u16 height,
          u16 depth (8; 0x8008 = 8 with a 1-bit mask after the pixels), u16 bytes per
          row (width rounded up to 4), then the rows, top first

khome makes its own theme, system/themes/khome.pbt on the storage: a copy of the theme
in use with those two pictures replaced (added at the end, their index entries pointed
at them). The owner picks "khome" once in the PocketBook's own settings (Personalize,
Theme); khome never edits global.cfg. Tried on the owner's PB970: the firmware shows
the picture, and picks up a rewritten theme after NotifyConfigChanged().
--]]

Logos.THEME_NAME = "khome"
Logos.BASE_SETTING = "khome_pb_theme_base"
Logos.SLEEP_RESOURCES = { portrait = "taskmgr_lock_background:4", landscape = "taskmgr_lock_background_landscape:4" }

local function u32(s, at)
    local a, b, c, d = s:byte(at, at + 3)
    return a + b * 256 + c * 65536 + d * 16777216
end

local function themesDir()
    return os.getenv("KHOME_PB_THEMES_DIR") or (C.paths.us .. "/system/themes")
end
local function systemThemesDir()
    return os.getenv("KHOME_PB_SYSTEM_THEMES_DIR") or "/ebrmain/themes"
end

function Logos.themeInUse()
    local data = C.readAll(cfgPath())
    local name = data and (data:match("\ntheme=([^\n]*)") or data:match("^theme=([^\n]*)"))
    if name and name:match("^[%w_%-%. ]+$") then return name end
    return nil
end

--- The theme khome's is made from: the one in use, or (when khome's is in use) the one
-- it was made from last time.
function Logos.baseTheme()
    local name = Logos.themeInUse()
    if not name or name == Logos.THEME_NAME then
        name = G_reader_settings:readSetting(Logos.BASE_SETTING) or "Line"
    end
    for _i, dir in ipairs({ themesDir(), systemThemesDir() }) do
        local path = dir .. "/" .. name .. ".pbt"
        if lfs.attributes(path, "mode") == "file" then return path, name end
    end
    return nil
end

--- The index of a theme file: { [name] = { size, offset, packed, at } } (at: where the
-- entry's three numbers are), or nil when it isn't one.
function Logos.parseTheme(data)
    if type(data) ~= "string" or data:sub(1, 16) ~= "PocketBookTheme\1" or #data < 32 then return nil end
    local index_end = u32(data, 17)
    if index_end > #data then return nil end
    local entries, pos = {}, 33
    while pos + 12 <= index_end do
        local zero = data:find("\0", pos + 12, true)
        if not zero or zero > index_end then break end
        local name = data:sub(pos + 12, zero - 1)
        if name == "" then break end
        entries[name] = { size = u32(data, pos), offset = u32(data, pos + 4), packed = u32(data, pos + 8), at = pos }
        pos = zero + 1
        pos = pos + (4 - (pos - 1) % 4) % 4
    end
    return entries
end

--- A picture in the theme's own format, from rows(y) (W bytes each).
function Logos.themeBitmap(W, H, rows)
    local stride = W + (4 - W % 4) % 4
    local pad = string.rep("\255", stride - W)
    local parts = { le16(W), le16(H), le16(8), le16(stride) }
    for y = 0, H - 1 do parts[#parts + 1] = rows(y) .. pad end
    return table.concat(parts)
end

--- A copy of theme `data` with resources replaced: { [name] = bitmap bytes }.
function Logos.buildTheme(data, replace)
    local zlib = require("ffi/zlib")
    local entries = Logos.parseTheme(data)
    if not entries then return nil, "theme" end
    local patches, tail = {}, {}
    local size = #data
    for name, bitmap in pairs(replace) do
        local e = entries[name]
        if not e then return nil, "theme" end
        local packed = zlib.zlib_compress(bitmap)
        table.insert(patches, { at = e.at, bytes = le32(#bitmap) .. le32(size) .. le32(#packed) })
        table.insert(tail, packed)
        size = size + #packed
    end
    table.sort(patches, function(a, b) return a.at < b.at end)
    local out, from = {}, 1
    for _i, p in ipairs(patches) do
        out[#out + 1] = data:sub(from, p.at - 1)
        out[#out + 1] = p.bytes
        from = p.at + 12
    end
    out[#out + 1] = data:sub(from)
    for _i, t in ipairs(tail) do out[#out + 1] = t end
    return table.concat(out)
end

local function useSleep(picture)
    local base, base_name = Logos.baseTheme()
    local data = base and C.readAll(base)
    if not data then return false, _("The PocketBook's theme couldn't be read, so nothing was changed.") end
    local W, H = screenSize()
    local replace = {}
    for _i, shape in ipairs({ { "portrait", W, H }, { "landscape", H, W } }) do
        local rows, free = Logos.canvas(picture, shape[2], shape[3])
        if not rows then return false, _("That picture couldn't be read.") end
        replace[Logos.SLEEP_RESOURCES[shape[1]]] = Logos.themeBitmap(shape[2], shape[3], rows)
        free()
    end
    local theme, why = Logos.buildTheme(data, replace)
    if not theme then return false, _("The PocketBook's theme isn't one khome knows, so nothing was changed.") end
    lfs.mkdir(themesDir())
    local target = themesDir() .. "/" .. Logos.THEME_NAME .. ".pbt"
    if not C.writeFile(target .. ".new", theme) or not os.rename(target .. ".new", target) then
        os.remove(target .. ".new")
        return false, _("The picture couldn't be saved.")
    end
    G_reader_settings:saveSetting(Logos.BASE_SETTING, base_name)
    logger.info("khome: PocketBook sleep picture changed (theme made from", base_name .. ")")
    return true
end

local function restoreSleep()
    local target = themesDir() .. "/" .. Logos.THEME_NAME .. ".pbt"
    if lfs.attributes(target, "mode") ~= "file" then return true end
    -- The same as the theme it was made from: the PocketBook's own sleep picture again,
    -- whether or not khome's theme is still chosen.
    local base = Logos.baseTheme()
    local data = base and C.readAll(base)
    if not data or not C.writeFile(target .. ".new", data) or not os.rename(target .. ".new", target) then
        os.remove(target .. ".new")
        return false, _("The PocketBook's own sleep picture couldn't be put back.")
    end
    G_reader_settings:saveSetting(Logos.CUSTOM_SLEEP_SETTING, false)
    return true
end

Logos.CUSTOM_SLEEP_SETTING = "khome_pb_sleep_custom"

--[[
The PocketBook keeps the theme it loaded until told its settings changed (what its own
settings screen does after a theme is chosen): NotifyConfigChanged() makes it read
khome's theme again, so a new sleep picture shows at the next sleep without a restart.
--]]
function Logos.notifyFirmware()
    if not Platform.isPocketBook() or os.getenv("KHOME_PB_THEMES_DIR") then return end
    pcall(function()
        local ffi = require("ffi")
        local iv = require("ffi/inkview")
        pcall(ffi.cdef, "void NotifyConfigChanged(void);")
        iv.NotifyConfigChanged()
    end)
end

--- Is khome's theme the one chosen in the PocketBook's settings?
function Logos.themeChosen()
    return Logos.themeInUse() == Logos.THEME_NAME
end

-- --------------------------------------------------------------------------
-- Putting pictures in place

local function copy(from, to)
    local data = C.readAll(from)
    if not data then return false end
    return C.writeFile(to, data)
end

function Logos.use(kind, picture)
    if kind == "sleep" then
        if not Platform.isPocketBook() then return false, _("This only works on a PocketBook.") end
        local ok, why = useSleep(picture)
        if ok then
            G_reader_settings:saveSetting(Logos.CUSTOM_SLEEP_SETTING, true)
            Logos.notifyFirmware()
        end
        return ok, why
    end
    local target = Logos.target(kind)
    if not target or not Platform.isPocketBook() then
        return false, _("The PocketBook's settings don't name a picture khome can change.")
    end
    local original = target .. Logos.ORIGINAL
    if lfs.attributes(original, "mode") ~= "file" and not copy(target, original) then
        return false, _("The PocketBook's own picture couldn't be kept, so nothing was changed.")
    end
    local tmp = target .. ".khome-new"
    local ok = Logos.render(picture, tmp)
    if not ok then
        os.remove(tmp)
        return false, _("That picture couldn't be read.")
    end
    if not os.rename(tmp, target) then
        os.remove(tmp)
        return false, _("The picture couldn't be saved.")
    end
    logger.info("khome: PocketBook", kind, "picture changed")
    return true
end

function Logos.restore(kind)
    if kind == "sleep" then
        local ok, why = restoreSleep()
        if ok then
            Logos.setRotating(false)
            Logos.notifyFirmware()
        end
        return ok, why
    end
    local target = Logos.target(kind)
    if not target then return true end
    local original = target .. Logos.ORIGINAL
    if lfs.attributes(original, "mode") ~= "file" then return true end
    if not copy(original, target) then
        return false, _("The PocketBook's own picture couldn't be put back.")
    end
    os.remove(original)
    return true
end

-- --------------------------------------------------------------------------
-- A different picture each time

function Logos.rotating()
    return G_reader_settings:readSetting(Logos.ROTATE_SETTING) == true
end

function Logos.setRotating(on)
    G_reader_settings:saveSetting(Logos.ROTATE_SETTING, on and true or false)
end

--- Puts the next of the owner's sleep pictures in place (oldest first, round and round).
function Logos.next()
    local list = require("khome_sleeppics").list()
    if #list == 0 then return false end
    table.sort(list, function(a, b) return a.name < b.name end)
    local last = G_reader_settings:readSetting(Logos.LAST_SETTING)
    local pick = list[1]
    for i, item in ipairs(list) do
        if item.name == last then pick = list[i % #list + 1] break end
    end
    G_reader_settings:saveSetting(Logos.LAST_SETTING, pick.name)
    return Logos.use("sleep", pick.path)
end

--- At waking up: the picture for the next sleep, when the owner asked for a new one each time.
function Logos.afterWake()
    if Logos.rotating() and Logos.available("sleep") then
        local ok, why = Logos.next()
        if ok == false and why then logger.warn("khome: next sleep picture:", why) end
    end
end

return Logos
