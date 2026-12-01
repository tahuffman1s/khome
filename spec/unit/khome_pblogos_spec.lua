describe("khome PocketBook pictures", function()
    local Logos, ffi, lfs, tmp

    local function write(path, data)
        local f = assert(io.open(path, "wb"))
        f:write(data)
        f:close()
    end
    local function read(path)
        local f = io.open(path, "rb")
        if not f then return nil end
        local d = f:read("*a")
        f:close()
        return d
    end
    local function u32(s, at) return s:byte(at) + s:byte(at + 1) * 256 + s:byte(at + 2) * 65536 + s:byte(at + 3) * 16777216 end
    local function u16(s, at) return s:byte(at) + s:byte(at + 1) * 256 end

    setup(function()
        require("commonrequire")
        package.path = "plugins/khome.koplugin/?.lua;" .. package.path
        ffi = require("ffi")
        pcall(ffi.cdef, "int setenv(const char *name, const char *value, int overwrite); int unsetenv(const char *name);")
        lfs = require("libs/libkoreader-lfs")
        tmp = os.tmpname()
        os.remove(tmp)
        lfs.mkdir(tmp)
        for _, d in ipairs({ "/logo", "/logo/offlogo", "/logo/bootlogo", "/pics" }) do lfs.mkdir(tmp .. d) end
        write(tmp .. "/global.cfg", "bootlogo=pb_startuplogo\nkeylock=0\nofflogo=pb_shutdownlogo\ntheme=Line\n#909f9faa\n")
        write(tmp .. "/logo/offlogo/pb_shutdownlogo.bmp", "ORIGINAL-OFF")
        write(tmp .. "/logo/bootlogo/pb_startuplogo.bmp", "ORIGINAL-BOOT")
        -- A real picture: a 40x20 PNG, black on the left, white on the right.
        local Blitbuffer = require("ffi/blitbuffer")
        local bb = Blitbuffer.new(40, 20, Blitbuffer.TYPE_BB8)
        bb:fill(Blitbuffer.COLOR_WHITE)
        bb:paintRect(0, 0, 20, 20, Blitbuffer.COLOR_BLACK)
        bb:writePNG(tmp .. "/pics/a.png")
        bb:free()
        -- A small theme in the PocketBook's format: settings, a lock icon, the two backgrounds.
        local zlib = require("ffi/zlib")
        local function le32(n) return string.char(n % 256, math.floor(n / 256) % 256, math.floor(n / 65536) % 256, math.floor(n / 16777216) % 256) end
        local resources = {
            { "taskmgr_lock:4", "ICON" },
            { "taskmgr_lock_background:4", "OLD-PORTRAIT" },
            { "taskmgr_lock_background_landscape:4", "OLD-LANDSCAPE" },
        }
        local cfg = zlib.zlib_compress("theme.settings=1\n")
        local index_len = 0
        for _, r in ipairs(resources) do
            local n = 12 + #r[1] + 1
            index_len = index_len + n + (4 - n % 4) % 4
        end
        local index_end = 32 + index_len
        local offset = index_end + #cfg
        local index, blobs = {}, {}
        for _, r in ipairs(resources) do
            local packed = zlib.zlib_compress(r[2])
            local entry = le32(#r[2]) .. le32(offset) .. le32(#packed) .. r[1] .. "\0"
            index[#index + 1] = entry .. string.rep("\0", (4 - #entry % 4) % 4)
            blobs[#blobs + 1] = packed
            offset = offset + #packed
        end
        lfs.mkdir(tmp .. "/systhemes")
        lfs.mkdir(tmp .. "/themes")
        write(tmp .. "/systhemes/Line.pbt", "PocketBookTheme\1" .. le32(index_end) .. le32(17) .. le32(index_end) .. le32(#cfg)
            .. table.concat(index) .. cfg .. table.concat(blobs))
        ffi.C.setenv("KHOME_PB_SYSTEM_THEMES_DIR", tmp .. "/systhemes", 1)
        ffi.C.setenv("KHOME_PB_THEMES_DIR", tmp .. "/themes", 1)
        ffi.C.setenv("KHOME_PB_LOGO_DIR", tmp .. "/logo", 1)
        ffi.C.setenv("KHOME_PB_GLOBAL_CFG", tmp .. "/global.cfg", 1)
        ffi.C.setenv("KHOME_SLEEP_DIR", tmp .. "/pics", 1)
        ffi.C.setenv("KHOME_PLATFORM", "pocketbook", 1)
        package.loaded["khome_pblogos"] = nil
        Logos = require("khome_pblogos")
    end)

    teardown(function()
        for _, n in ipairs({ "KHOME_PB_LOGO_DIR", "KHOME_PB_GLOBAL_CFG", "KHOME_SLEEP_DIR", "KHOME_PLATFORM",
                             "KHOME_PB_SYSTEM_THEMES_DIR", "KHOME_PB_THEMES_DIR" }) do ffi.C.unsetenv(n) end
        G_reader_settings:delSetting(Logos.BASE_SETTING)
        G_reader_settings:delSetting(Logos.CUSTOM_SLEEP_SETTING)
        G_reader_settings:delSetting(Logos.ROTATE_SETTING)
        G_reader_settings:delSetting(Logos.LAST_SETTING)
        package.loaded["khome_pblogos"] = nil
        os.execute("rm -rf '" .. tmp .. "'")
    end)

    it("writes an 8-bit grayscale BMP the way the PocketBook's own are made", function()
        local path = tmp .. "/t.bmp"
        assert.is_true(Logos.writeBmp(path, 5, 2, function(x, y) return y == 0 and x * 10 or 255 end))
        local s = read(path)
        local row = 8 -- 5 pixels padded to 4 bytes
        assert.are.equal("BM", s:sub(1, 2))
        assert.are.equal(#s, u32(s, 3))
        assert.are.equal(14 + 40 + 1024, u32(s, 11))
        assert.are.same({ 5, 2, 8 }, { u32(s, 19), u32(s, 23), u16(s, 29) })
        assert.are.equal(14 + 40 + 1024 + 2 * row, #s)
        -- Rows bottom up: the first stored row is the bottom one (all white).
        assert.are.equal(255, s:byte(14 + 40 + 1024 + 1))
        assert.are.equal(20, s:byte(14 + 40 + 1024 + row + 3))
    end)

    it("finds the pictures the PocketBook's settings name, without touching them", function()
        assert.are.equal("pb_shutdownlogo", Logos.configuredName("off"))
        assert.are.equal("pb_startuplogo", Logos.configuredName("boot"))
        assert.is_true(Logos.available("off"))
        assert.is_false(Logos.isCustom("off"))
    end)

    it("puts a picture in place, keeps the original, and puts it back", function()
        assert.is_true(Logos.use("off", tmp .. "/pics/a.png"))
        assert.is_true(Logos.isCustom("off"))
        local bmp = read(tmp .. "/logo/offlogo/pb_shutdownlogo.bmp")
        assert.are.equal("BM", bmp:sub(1, 2))
        assert.are.equal(8, u16(bmp, 29))
        assert.are.equal("ORIGINAL-OFF", read(tmp .. "/logo/offlogo/pb_shutdownlogo.bmp" .. Logos.ORIGINAL))
        -- A second picture doesn't lose the original.
        assert.is_true(Logos.use("off", tmp .. "/pics/a.png"))
        assert.are.equal("ORIGINAL-OFF", read(tmp .. "/logo/offlogo/pb_shutdownlogo.bmp" .. Logos.ORIGINAL))
        assert.is_true(Logos.restore("off"))
        assert.are.equal("ORIGINAL-OFF", read(tmp .. "/logo/offlogo/pb_shutdownlogo.bmp"))
        assert.is_false(Logos.isCustom("off"))
        -- The settings file was never written.
        assert.are.equal("bootlogo=pb_startuplogo\nkeylock=0\nofflogo=pb_shutdownlogo\ntheme=Line\n#909f9faa\n", read(tmp .. "/global.cfg"))
    end)

    it("says so for a picture it can't read, and changes nothing", function()
        write(tmp .. "/pics/broken.png", "not a picture")
        local ok, why = Logos.use("boot", tmp .. "/pics/broken.png")
        assert.is_false(ok)
        assert.is_string(why)
        assert.are.equal("ORIGINAL-BOOT", read(tmp .. "/logo/bootlogo/pb_startuplogo.bmp"))
        os.remove(tmp .. "/pics/broken.png")
        Logos.restore("boot")
    end)

    it("reads a theme's index", function()
        local entries = Logos.parseTheme(read(tmp .. "/systhemes/Line.pbt"))
        assert.are.equal(12, entries["taskmgr_lock_background:4"].size)
        assert.is_not_nil(entries["taskmgr_lock:4"])
        assert.is_nil(Logos.parseTheme("not a theme"))
    end)

    it("makes khome's theme with the sleep pictures swapped and nothing else changed", function()
        local zlib = require("ffi/zlib")
        assert.is_true(Logos.available("sleep"))
        assert.is_true(Logos.use("sleep", tmp .. "/pics/a.png"))
        assert.is_true(Logos.isCustom("sleep"))
        assert.is_false(Logos.themeChosen())
        local data = read(tmp .. "/themes/khome.pbt")
        local entries = Logos.parseTheme(data)
        local function unpack(name)
            local e = entries[name]
            return zlib.zlib_uncompress(data:sub(e.offset + 1, e.offset + e.packed), e.size)
        end
        assert.are.equal("ICON", unpack("taskmgr_lock:4"))
        local portrait = unpack("taskmgr_lock_background:4")
        local landscape = unpack("taskmgr_lock_background_landscape:4")
        local W, H = portrait:byte(1) + portrait:byte(2) * 256, portrait:byte(3) + portrait:byte(4) * 256
        assert.is_true(H > W)
        assert.are.equal(8, portrait:byte(5))
        local stride = portrait:byte(7) + portrait:byte(8) * 256
        assert.are.equal(8 + stride * H, #portrait)
        assert.are.equal(W, landscape:byte(3) + landscape:byte(4) * 256) -- turned
        -- Put back: khome's theme is the PocketBook's own again.
        assert.is_true(Logos.restore("sleep"))
        assert.are.equal(read(tmp .. "/systhemes/Line.pbt"), read(tmp .. "/themes/khome.pbt"))
        assert.is_false(Logos.isCustom("sleep"))
    end)

    it("keeps making khome's theme from the PocketBook's own once khome's is chosen", function()
        write(tmp .. "/global.cfg", "theme=khome\n")
        assert.are.equal(tmp .. "/systhemes/Line.pbt", (Logos.baseTheme()))
        assert.is_true(Logos.themeChosen())
        write(tmp .. "/global.cfg", "bootlogo=pb_startuplogo\nkeylock=0\nofflogo=pb_shutdownlogo\ntheme=Line\n#909f9faa\n")
    end)

    it("takes the pictures in turn when asked for a new one each time", function()
        os.execute("cp '" .. tmp .. "/pics/a.png' '" .. tmp .. "/pics/b.png'")
        Logos.setRotating(true)
        assert.is_true(Logos.next())
        assert.are.equal("a.png", G_reader_settings:readSetting(Logos.LAST_SETTING))
        assert.is_true(Logos.next())
        assert.are.equal("b.png", G_reader_settings:readSetting(Logos.LAST_SETTING))
        assert.is_true(Logos.next())
        assert.are.equal("a.png", G_reader_settings:readSetting(Logos.LAST_SETTING))
        assert.is_true(Logos.restore("sleep"))
        assert.is_false(Logos.rotating())
    end)

    it("leaves a picture the settings don't name on the storage alone", function()
        write(tmp .. "/global.cfg", "offlogo=PocketBook\n")
        assert.is_false(Logos.available("off"))
        local ok = Logos.use("off", tmp .. "/pics/a.png")
        assert.is_false(ok)
    end)
end)
