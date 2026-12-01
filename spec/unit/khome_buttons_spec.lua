describe("khome button remapping", function()
    local Buttons, Event, Key, sent, ran, orig_run

    local function ev(kind, name) return Event:new(kind, Key:new(name, {})) end
    local function press(name)
        assert.is_true(Buttons.handle(ev("KeyPress", name)))
        assert.is_true(Buttons.handle(ev("KeyRelease", name)))
    end

    setup(function()
        require("commonrequire")
        package.path = "plugins/khome.koplugin/?.lua;" .. package.path
        Event = require("ui/event")
        Key = require("device/key")
        package.loaded["khome_buttons"] = nil
        Buttons = require("khome_buttons")
        orig_run = Buttons.run
    end)

    before_each(function()
        G_reader_settings:delSetting(Buttons.SETTING)
        G_reader_settings:delSetting(Buttons.EXTRA_SETTING)
        sent, ran = {}, {}
        Buttons._reset(function(e) table.insert(sent, e.handler .. ":" .. e.args[1].key) end)
        Buttons.run = function(action, key, count) table.insert(ran, action .. "/" .. key .. "/" .. count) end
    end)

    teardown(function()
        Buttons.run = orig_run
        G_reader_settings:delSetting(Buttons.SETTING)
        G_reader_settings:delSetting(Buttons.EXTRA_SETTING)
        package.loaded["khome_buttons"] = nil
    end)

    it("leaves a button alone until the owner changes it", function()
        assert.is_false(Buttons.handle(ev("KeyPress", "LPgFwd")))
        assert.is_false(Buttons.handle(ev("KeyRelease", "LPgFwd")))
        assert.is_false(Buttons.handle(Event:new("Gesture", {})))
        assert.are.same({}, ran)
    end)

    it("keeps choices per place and press, and forgets the ones set back", function()
        Buttons.set("Home", "book", "double", "sleep")
        assert.are.equal("sleep", Buttons.get("Home", "book", "double"))
        assert.are.equal("default", Buttons.get("Home", "home", "double"))
        assert.is_true(Buttons.changed("Home", "book"))
        assert.is_false(Buttons.changed("Home", "home"))
        Buttons.set("Home", "book", "double", "default")
        assert.is_nil(G_reader_settings:readSetting(Buttons.SETTING).Home)
    end)

    it("acts on a press at once when nothing waits for a second press", function()
        Buttons.set("LPgFwd", "home", "press", "light")
        press("LPgFwd")
        assert.are.same({ "light/LPgFwd/1" }, ran)
    end)

    it("counts three presses as a triple press", function()
        Buttons.set("Menu", "home", "triple", "sleep")
        assert.are.equal(3, Buttons.waitFor("Menu", "home"))
        press("Menu")
        press("Menu")
        assert.are.same({}, ran) -- still waiting
        press("Menu")
        assert.are.same({ "sleep/Menu/3" }, ran)
    end)

    it("tells a hold from a press, once per hold", function()
        Buttons.set("LPgBack", "home", "hold", "home")
        assert.is_true(Buttons.handle(ev("KeyPress", "LPgBack")))
        assert.is_true(Buttons.handle(ev("KeyRepeat", "LPgBack")))
        assert.is_true(Buttons.handle(ev("KeyRepeat", "LPgBack")))
        assert.is_true(Buttons.handle(ev("KeyRelease", "LPgBack")))
        assert.are.same({ "home/LPgBack/1" }, ran)
    end)

    it("does what a button normally does by passing it on", function()
        Buttons.run = orig_run
        Buttons.run("default", "LPgFwd", 2)
        assert.are.same({ "onKeyPress:LPgFwd", "onKeyRelease:LPgFwd", "onKeyPress:LPgFwd", "onKeyRelease:LPgFwd" }, sent)
        sent = {}
        Buttons.run("prev_page", "Home", 1)
        assert.are.same({ "onKeyPress:LPgBack", "onKeyRelease:LPgBack" }, sent)
    end)

    it("hands the next button to whoever asked, and remembers added buttons", function()
        local got
        Buttons.learn(function(name) got = name end)
        assert.is_true(Buttons.handle(ev("KeyPress", "F5")))
        assert.are.equal("F5", got)
        Buttons.addButton("F5")
        Buttons.addButton("F5")
        local keys = {}
        for _, b in ipairs(Buttons.buttons({ hasKeys = function() return false end })) do table.insert(keys, b.key) end
        assert.are.same({ "F5" }, keys)
        Buttons.set("F5", "home", "press", "sleep")
        Buttons.removeButton("F5")
        assert.are.same({}, Buttons.buttons({ hasKeys = function() return false end }))
        assert.are.equal("default", Buttons.get("F5", "home", "press"))
    end)

    it("offers the PocketBook power button's double press only when it reaches khome", function()
        local tmp = os.tmpname()
        local f = io.open(tmp, "w")
        f:write("key.power=@KA_appm\nkey.power2=@KA_lock\n")
        f:close()
        assert.are.equal("@KA_lock", Buttons.pocketbookPowerDouble(tmp))
        f = io.open(tmp, "w")
        f:write("key.power2=@KA_appm\n")
        f:close()
        assert.are.equal("@KA_appm", Buttons.pocketbookPowerDouble(tmp))
        os.remove(tmp)
        assert.is_nil(Buttons.pocketbookPowerDouble(tmp))
    end)
end)
