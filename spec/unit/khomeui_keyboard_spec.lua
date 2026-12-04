describe("khome on-screen keyboard", function()
    local Device, Event, Geom, Keyboard, Layout, Screen, UIManager, VirtualKeyboard, time
    local kb, box

    setup(function()
        require("commonrequire")
        package.path = "plugins/khomeui.koplugin/?.lua;" .. package.path
        Device = require("device")
        Event = require("ui/event")
        Geom = require("ui/geometry")
        UIManager = require("ui/uimanager")
        VirtualKeyboard = require("ui/widget/virtualkeyboard")
        time = require("ui/time")
        Screen = Device.screen
        Keyboard = require("khomeui_keyboard")
        Layout = Keyboard.Layout
    end)

    -- A text box that keeps what it is given.
    local function fakeBox()
        local b = { text = "", calls = {} }
        function b:addChars(chars) self.text = self.text .. chars end
        function b:delChar()
            self.text = self.text:sub(1, -2)
            table.insert(self.calls, "del")
        end
        function b:leftChar() table.insert(self.calls, "left") end
        function b:rightChar() table.insert(self.calls, "right") end
        function b:upLine() table.insert(self.calls, "up") end
        function b:downLine() table.insert(self.calls, "down") end
        return b
    end

    local function open(opts)
        box = fakeBox()
        opts = opts or {}
        opts.inputbox = box
        kb = Keyboard:new(opts)
        UIManager:show(kb)
        UIManager:forceRePaint()
        return kb
    end

    local function closeAll()
        for i = #UIManager._window_stack, 1, -1 do
            UIManager:close(UIManager._window_stack[i].widget)
        end
        kb = nil
    end

    local clock = 0
    local function ges(kind, x, y)
        clock = clock + time.ms(40)
        UIManager:sendEvent(Event:new("Gesture", {
            ges = kind, pos = Geom:new{ x = x, y = y, w = 0, h = 0 }, time = clock,
        }))
    end

    local function centre(label)
        local r = assert(kb:findKey(label), "no key " .. label)
        return r.x + math.floor(r.w / 2), r.y + math.floor(r.h / 2)
    end

    -- A finger down on a key and up again, as the gesture detector reports it.
    local function finger(label)
        local x, y = centre(label)
        ges("touch", x, y)
        ges("tap", x, y)
    end

    before_each(function()
        G_reader_settings:saveSetting("keyboard_layout", "en")
        G_reader_settings:delSetting("keyboard_layouts")
        G_reader_settings:delSetting("ges_tap_interval_on_keyboard_ms")
    end)

    after_each(function()
        closeAll()
    end)

    describe("the keys of a layer", function()
        local en
        setup(function()
            en = require("ui/data/keyboardlayouts/en_keyboard")
        end)

        it("cover the whole board: every point belongs to a key", function()
            local layer = Layout.build(en, 2, 1236, 660, 3, 2)
            for y = 0, 659, 7 do
                for x = 0, 1235, 5 do
                    local k = Layout.keyAt(layer, x, y)
                    assert.is_truthy(k)
                    assert.is_true(x >= k.x and x < k.x + k.w, "x " .. x .. " y " .. y)
                end
            end
            for _, row in ipairs(layer.rows) do
                assert.are.equal(0, row[1].x)
                assert.are.equal(1236, row[#row].x + row[#row].w)
                for j = 2, #row do
                    assert.are.equal(row[j - 1].x + row[j - 1].w, row[j].x)
                end
            end
        end)

        it("gives a point outside the rows to the nearest row", function()
            local layer = Layout.build(en, 2, 1236, 660, 3, 2)
            assert.are.equal(1, Layout.keyAt(layer, 10, 0).row)
            assert.are.equal(5, Layout.keyAt(layer, 10, 5000).row)
        end)

        it("know what each key is for", function()
            local layer = Layout.build(en, 2, 1236, 660)
            local kinds = {}
            for _, row in ipairs(layer.rows) do
                for _, k in ipairs(row) do kinds[k.kind] = (kinds[k.kind] or 0) + 1 end
            end
            assert.are.equal(1, kinds.shift)
            assert.are.equal(1, kinds.symbol)
            assert.are.equal(1, kinds.layout)
            assert.are.equal(1, kinds.backspace)
            assert.are.equal(1, kinds.left)
            assert.are.equal(1, kinds.right)
            assert.is_nil(kinds.none)
            assert.are.equal("q", layer.rows[2][1].key)
            assert.are.equal("Q", Layout.build(en, 1, 1236, 660).rows[2][1].key)
            assert.is_true(layer.rows[4][1].one_shot)
        end)

        it("number the layers as KOReader's layouts do", function()
            assert.are.equal(2, Layout.layerOf(false, false, false))
            assert.are.equal(1, Layout.layerOf(true, false, false))
            assert.are.equal(4, Layout.layerOf(false, true, false))
            assert.are.equal(3, Layout.layerOf(true, true, false))
            assert.are.equal(6, Layout.layerOf(false, false, true))
            for layer = 1, 8 do
                assert.are.equal(layer, Layout.layerOf(Layout.modesOf(layer)))
            end
        end)

        it("list a key's other characters once each, without the key's own", function()
            local items = Layout.alternates({ "e", north = "E", northeast = "é", east = "e", west = { key = "ê", label = "ê" }, "é", "€" })
            local keys = {}
            for _, item in ipairs(items) do table.insert(keys, item.key) end
            assert.are.same({ "E", "é", "ê", "€" }, keys)
            assert.are.same({}, Layout.alternates(nil))
            assert.are.same({}, Layout.alternates("e"))
        end)

        it("can be built for every layout KOReader has, in every layer", function()
            for lang, file in pairs(VirtualKeyboard.lang_to_keyboard_layout) do
                local data = require("ui/data/keyboardlayouts/" .. file)
                for layer = data.min_layer or 1, data.max_layer or 4 do
                    local built = Layout.build(data, layer, 1236, 660, 3, 2)
                    assert.is_true(#built.rows > 0, lang)
                    for _, row in ipairs(built.rows) do
                        for _, k in ipairs(row) do
                            assert.is_true(k.w > 0 and k.h > 0, lang)
                            assert.are.equal("string", type(k.label), lang)
                        end
                    end
                end
            end
        end)
    end)

    describe("typing", function()
        it("types when the finger lands, and once only", function()
            open()
            local x, y = centre("h")
            ges("touch", x, y)
            assert.are.equal("h", box.text)
            ges("tap", x, y)
            assert.are.equal("h", box.text)
            finger("i")
            assert.are.equal("hi", box.text)
        end)

        it("types a tap that comes without a touch (tests, tools, Debug mode)", function()
            open()
            ges("tap", centre("o"))
            ges("tap", centre("k"))
            assert.are.equal("ok", box.text)
        end)

        it("types both keys when a second finger lands before the first has left", function()
            open()
            local ax, ay = centre("a")
            local bx, by = centre("b")
            ges("touch", ax, ay)
            ges("touch", bx, by)
            ges("tap", ax, ay)
            ges("tap", bx, by)
            assert.are.equal("ab", box.text)
        end)

        it("types a touch that turns into a slide, a swipe or a two finger gesture", function()
            open()
            local x, y = centre("s")
            ges("touch", x, y)
            ges("pan", x + 60, y)
            ges("pan_release", x + 60, y)
            ges("touch", x, y)
            ges("swipe", x, y)
            ges("touch", x, y)
            ges("two_finger_tap", x, y)
            assert.are.equal("sss", box.text)
            -- Nothing is left over to swallow the next tap.
            ges("tap", x, y)
            assert.are.equal("ssss", box.text)
        end)

        it("types on the edges of the board and between the keys", function()
            open()
            local d = kb.dimen
            ges("touch", d.x, d.y)                         -- top left corner: "1"
            ges("touch", d.x + d.w - 1, d.y + 1)           -- top right corner: "0"
            local q, w = kb:keyRect(2, 1), kb:keyRect(2, 2)
            ges("touch", math.floor((q.x + q.w + w.x) / 2), q.y - 1) -- the gap around q and w
            assert.are.equal(3, #box.text)
            assert.are.equal("10", box.text:sub(1, 2))
        end)

        it("leaves a touch outside the board alone", function()
            open()
            local d = kb.dimen
            assert.is_falsy(kb:onGesture{ ges = "touch", pos = Geom:new{ x = 20, y = d.y - 200, w = 0, h = 0 }, time = clock })
            assert.are.equal("", box.text)
        end)

        it("does not type when a finger that landed above the keys lifts on them", function()
            open()
            local d = kb.dimen
            ges("touch", 300, d.y - 3)
            ges("tap", 300, d.y + 3)
            assert.are.equal("", box.text)
        end)

        it("ignores the same key again within the reader's own bounce time", function()
            G_reader_settings:saveSetting("ges_tap_interval_on_keyboard_ms", 100)
            open()
            local x, y = centre("l")
            ges("touch", x, y)
            ges("touch", x, y)      -- 40 ms later
            assert.are.equal("l", box.text)
            ges("touch", centre("o"))
            ges("touch", x, y)
            assert.are.equal("lol", box.text)
        end)

        it("moves the cursor and deletes", function()
            open()
            finger("a")
            finger(kb.BACKSPACE)
            finger("←")
            finger("→")
            assert.are.equal("", box.text)
            assert.are.same({ "del", "left", "right" }, box.calls)
        end)

        it("shows the pressed key black, then as it was", function()
            open()
            local x, y = centre("m")
            ges("touch", x, y)
            assert.are.equal("m", kb.pressed.key)
            UIManager:forceRePaint()
            assert.is_true(Screen.bb:getPixel(x, y - math.floor(kb:findKey("m").h / 2) + 8):getR() < 64)
            kb:_unflash()
            UIManager:forceRePaint()
            assert.is_nil(kb.pressed)
            assert.is_true(Screen.bb:getPixel(x, y - math.floor(kb:findKey("m").h / 2) + 8):getR() > 192)
        end)
    end)

    describe("layers", function()
        it("Shift is for one letter", function()
            open()
            finger(kb.SHIFT)
            assert.is_true(kb.shiftmode)
            finger("H")
            assert.is_false(kb.shiftmode)
            finger("i")
            assert.are.equal("Hi", box.text)
        end)

        it("Shift again takes it back", function()
            open()
            finger(kb.SHIFT)
            finger(kb.SHIFT)
            assert.is_false(kb.shiftmode)
            finger("a")
            assert.are.equal("a", box.text)
        end)

        it("holding Shift locks capitals until it is touched again", function()
            open()
            local x, y = centre(kb.SHIFT)
            ges("touch", x, y)
            ges("hold", x, y)
            ges("hold_release", x, y)
            assert.is_true(kb.shiftmode)
            finger("O")
            finger("K")
            assert.is_true(kb.shiftmode)
            finger(kb.SHIFT)
            assert.is_false(kb.shiftmode)
            finger("o")
            assert.are.equal("OKo", box.text)
        end)

        it("has symbols and digits, and comes back to letters", function()
            open()
            finger("⌥")
            assert.is_true(kb.symbolmode)
            finger("?")
            finger("5")
            assert.is_true(kb.symbolmode)
            finger("⌥")
            assert.is_false(kb.symbolmode)
            finger("a")
            assert.are.equal("?5a", box.text)
        end)

        it("starts on digits in a box for numbers", function()
            open{ keyboard_layer = 4 }
            assert.is_true(kb.symbolmode)
            finger("7")
            assert.are.equal("7", box.text)
        end)

        it("draws a layer once and keeps the picture", function()
            open()
            local plain = kb.picture
            finger(kb.SHIFT)
            assert.are_not.equal(plain, kb.picture)
            finger(kb.SHIFT)
            assert.are.equal(plain, kb.picture)
            -- Another keyboard (another text box) uses the same picture.
            local other = Keyboard:new{ inputbox = fakeBox() }
            assert.are.equal(plain, other.picture)
        end)
    end)

    describe("holding a key", function()
        it("offers its other characters; one picked takes the place of the one typed", function()
            open()
            local x, y = centre("e")
            ges("touch", x, y)
            ges("hold", x, y)
            assert.are.equal("e", box.text)
            local popup = assert(kb.popup)
            assert.are.equal(popup, UIManager:getTopmostVisibleWidget())
            ges("hold_release", x, y)
            assert.are.equal(popup, kb.popup)
            local cell
            for _, c in ipairs(popup.cells) do
                if c.item.key == "é" then cell = c end
            end
            assert.is_truthy(cell)
            local cx, cy = popup.dimen.x + cell.x + 5, popup.dimen.y + cell.y + 5
            ges("touch", cx, cy)
            assert.are.equal("é", box.text)
            -- The popup takes that finger's lift too: it reaches neither a key nor the dialog behind.
            assert.are.equal(popup, UIManager:getTopmostVisibleWidget())
            ges("tap", cx, cy)
            assert.are.equal("é", box.text)
            assert.is_nil(kb.popup)
            assert.are.equal(kb, UIManager:getTopmostVisibleWidget())
        end)

        it("types the next key when the finger that picked was never seen to lift", function()
            open()
            local x, y = centre("e")
            ges("touch", x, y)
            ges("hold", x, y)
            ges("hold_release", x, y)
            local cell = kb.popup.cells[1]
            ges("touch", kb.popup.dimen.x + cell.x + 5, kb.popup.dimen.y + cell.y + 5)
            finger("l")
            assert.is_nil(kb.popup)
            assert.are.equal(cell.item.key .. "l", box.text)
        end)

        it("picks the character the held finger slides to and leaves", function()
            open()
            local x, y = centre("e")
            ges("touch", x, y)
            ges("hold", x, y)
            local popup = assert(kb.popup)
            local cell = popup.cells[2]
            ges("hold_pan", popup.dimen.x + cell.x + 5, popup.dimen.y + cell.y + 5)
            ges("hold_release", popup.dimen.x + cell.x + 5, popup.dimen.y + cell.y + 5)
            assert.are.equal(cell.item.key, box.text)
            assert.is_nil(kb.popup)
        end)

        it("offers the capital's characters when Shift was on for that letter", function()
            open()
            finger(kb.SHIFT)
            local x, y = centre("E")
            ges("touch", x, y)
            assert.is_false(kb.shiftmode)
            ges("hold", x, y)
            local found
            for _, c in ipairs(kb.popup.cells) do
                if c.item.key == "É" then found = true end
            end
            assert.is_true(found)
        end)

        it("goes on typing when another key is touched instead", function()
            open()
            local x, y = centre("e")
            ges("touch", x, y)
            ges("hold", x, y)
            ges("hold_release", x, y)
            finger("l")
            assert.is_nil(kb.popup)
            assert.are.equal("el", box.text)
        end)

        it("shows nothing for a key that has no other characters", function()
            open()
            local x, y = centre("→")
            ges("touch", x, y)
            ges("hold", x, y)
            assert.is_nil(kb.popup)
        end)

        it("repeats Backspace while the finger stays down, and stops when it lifts", function()
            open()
            box.text = "abcdef"
            local down = true
            kb._fingerDown = function() return down end
            local x, y = centre(kb.BACKSPACE)
            ges("touch", x, y)
            ges("hold", x, y)
            assert.are.equal("abcde", box.text)
            kb:_repeatTick()
            kb:_repeatTick()
            assert.are.equal("abc", box.text)
            down = false
            kb:_repeatTick()
            kb:_repeatTick()
            assert.are.equal("abc", box.text)
            assert.is_nil(kb.repeat_key)
        end)

        it("stops repeating at the end of the hold, whatever the screen says", function()
            open()
            box.text = "abcdef"
            kb._fingerDown = function() return true end
            local x, y = centre(kb.BACKSPACE)
            ges("touch", x, y)
            ges("hold", x, y)
            kb:_repeatTick()
            ges("hold_release", x, y - 400) -- the finger left somewhere else
            kb:_repeatTick()
            assert.are.equal("abcd", box.text)
        end)

        it("does not repeat for a hold without a finger", function()
            open()
            box.text = "abc"
            local x, y = centre(kb.BACKSPACE)
            ges("hold", x, y)
            kb:_repeatTick()
            assert.are.equal("abc", box.text)
        end)
    end)

    describe("layouts", function()
        it("goes to the next layout the reader turned on", function()
            G_reader_settings:saveSetting("keyboard_layouts", { "en", "fr" })
            open()
            finger("🌐")
            assert.are.equal("fr", G_reader_settings:readSetting("keyboard_layout"))
            assert.are.equal("fr_keyboard", kb.layout_name)
            finger("a")
            assert.are.equal("a", box.text)
            finger("🌐")
            assert.are.equal("en", G_reader_settings:readSetting("keyboard_layout"))
        end)

        it("asks which layout when only one is on", function()
            open()
            finger("🌐")
            assert.are.equal("en", G_reader_settings:readSetting("keyboard_layout"))
            assert.are_not.equal(kb, UIManager:getTopmostVisibleWidget())
        end)
    end)

    describe("in KOReader", function()
        it("is the keyboard of every text box on a touch screen", function()
            assert.is_true(Keyboard.install())
            local InputText = require("ui/widget/inputtext")
            local input = InputText:new{ text = "", parent = {} }
            assert.is_truthy(input.keyboard.Layout)
            input.keyboard:addChar("x")
            assert.are.equal("x", input:getText())
            Keyboard.uninstall()
            input = InputText:new{ text = "", parent = {} }
            assert.is_nil(input.keyboard.Layout)
        end)

        it("gives way to KOReader's keyboard after a fault, without failing the touch", function()
            assert.is_true(Keyboard.install())
            open()
            box.addChars = function() error("boom") end
            assert.has_no.errors(function() ges("touch", centre("a")) end)
            assert.is_nil(VirtualKeyboard.khome_replacement)
        end)

        it("stays away when the setting says so", function()
            G_reader_settings:saveSetting("khome_keyboard", false)
            finally(function() G_reader_settings:delSetting("khome_keyboard") end)
            assert.is_false(Keyboard.install())
            assert.is_nil(VirtualKeyboard.khome_replacement)
        end)

        it("draws on a grey screen of 8 bits, as an e-reader's is", function()
            local Blitbuffer = require("ffi/blitbuffer")
            local real = Screen.bb
            local grey = Blitbuffer.new(real:getWidth(), real:getHeight(), Blitbuffer.TYPE_BB8)
            grey:fill(Blitbuffer.COLOR_WHITE)
            Keyboard.forgetPictures()
            Screen.bb = grey
            finally(function()
                closeAll()
                Screen.bb = real
                Keyboard.forgetPictures()
                grey:free()
            end)
            open()
            assert.are.equal(Blitbuffer.TYPE_BB8, kb.picture:getType())
            local r = kb:findKey("m")
            local function darkest(x, y, w, h)
                local v = 255
                for py = y, y + h - 1 do
                    for px = x, x + w - 1 do v = math.min(v, grey:getPixel(px, py):getColor8().a) end
                end
                return v
            end
            -- The letter is drawn, in black on white.
            assert.is_true(darkest(r.x + 6, r.y + 6, r.w - 12, r.h - 12) < 64)
            assert.is_true(grey:getPixel(r.x + 6, r.y + 6):getColor8().a > 192)
            ges("touch", centre("m"))
            assert.is_true(grey:getPixel(r.x + 6, r.y + 6):getColor8().a < 64)
            kb:_unflash()
            assert.is_true(grey:getPixel(r.x + 6, r.y + 6):getColor8().a > 192)
            finger(kb.SHIFT)
            assert.is_true(darkest(r.x + 6, r.y + 6, r.w - 12, r.h - 12) < 64)
        end)

        it("leaves KOReader's keyboard where there is no touch screen", function()
            local was = Device.isTouchDevice
            Device.isTouchDevice = function() return false end
            finally(function() Device.isTouchDevice = was end)
            assert.is_false(Keyboard.install())
            assert.is_nil(VirtualKeyboard.khome_replacement)
        end)

        it("is as tall as KOReader's, so dialogs keep their place", function()
            open()
            local theirs = VirtualKeyboard:new{ inputbox = fakeBox() }
            assert.are.equal(theirs.dimen.h, kb.dimen.h)
            assert.are.equal(Screen:getHeight() - kb.dimen.h, kb.dimen.y)
            theirs:free()
        end)

        it("is shown and hidden as a text box asks", function()
            box = fakeBox()
            kb = Keyboard:new{ inputbox = box }
            assert.is_false(kb:isVisible())
            kb:showKeyboard()
            assert.is_true(kb:isVisible())
            kb:lockVisibility(true)
            kb:hideKeyboard()
            assert.is_true(kb:isVisible())
            kb:lockVisibility(false)
            kb:hideKeyboard()
            assert.is_false(kb:isVisible())
        end)
    end)
end)
