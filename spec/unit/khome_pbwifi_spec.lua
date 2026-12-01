describe("khome Wi-Fi on a PocketBook", function()
    local PBWifi, ffi, tmp

    local function write(path, data)
        local f = assert(io.open(path, "w"))
        f:write(data)
        f:close()
    end
    local function read(path)
        local f = io.open(path, "r")
        if not f then return nil end
        local d = f:read("*a")
        f:close()
        return d
    end

    setup(function()
        require("commonrequire")
        package.path = "plugins/khome.koplugin/?.lua;" .. package.path
        ffi = require("ffi")
        pcall(ffi.cdef, "int setenv(const char *name, const char *value, int overwrite); int unsetenv(const char *name);")
        tmp = os.tmpname()
        os.remove(tmp)
        require("libs/libkoreader-lfs").mkdir(tmp)
        -- A stand-in for netagent: notes its arguments and exits with $NETAGENT_RC.
        write(tmp .. "/netagent", '#!/bin/sh\nfor a in "$@"; do printf "[%s]" "$a"; done > "$(dirname "$0")/args"\nexit ${NETAGENT_RC:-0}\n')
        os.execute("chmod +x '" .. tmp .. "/netagent'")
        ffi.C.setenv("KHOME_NETAGENT", tmp .. "/netagent", 1)
        ffi.C.setenv("KHOME_PLATFORM", "pocketbook", 1)
        package.loaded["khome_pbwifi"] = nil
        PBWifi = require("khome_pbwifi")
    end)

    teardown(function()
        ffi.C.unsetenv("KHOME_NETAGENT")
        ffi.C.unsetenv("KHOME_PLATFORM")
        package.loaded["khome_pbwifi"] = nil
        os.execute("rm -rf '" .. tmp .. "'")
    end)

    it("reads the saved networks the firmware lists", function()
        local saved = PBWifi.parseNetList([[
wifi.0.essid=Apt203Wifi
wifi.0.hidden=0
wifi.0.mode=1
wifi.0.security=3
wifi.1.essid=Huffmanhouse
wifi.1.security=0

#5f350d36
]])
        assert.are.same({ Apt203Wifi = { security = 3 }, Huffmanhouse = { security = 0 } }, saved)
        assert.are.same({}, PBWifi.parseNetList(nil))
    end)

    it("puts the network in use first, then the nearby ones by signal, then saved ones away", function()
        local list = PBWifi.merge({
            { ssid = "Cafe", security = 0, quality = 2 },
            { ssid = "Home", security = 3, quality = 3 },
            { ssid = "Neighbour", security = 3, quality = 5 },
            { ssid = "Home", security = 3, quality = 4 }, -- a second access point
            { ssid = "", security = 3, quality = 5 },     -- hidden
            { ssid = "bad\nname", security = 3, quality = 5 },
        }, { Home = { security = 3 }, Holiday = { security = 3 } }, "Home")
        local names = {}
        for i, net in ipairs(list) do names[i] = net.ssid end
        assert.are.same({ "Home", "Neighbour", "Cafe", "Holiday" }, names)
        assert.is_true(list[1].connected)
        assert.is_true(list[1].saved)
        assert.are.equal(4, list[1].quality)
        assert.is_false(list[3].secure)
        assert.is_true(list[4].away)
    end)

    it("refuses names and passwords the firmware can't be trusted with", function()
        assert.is_nil(PBWifi.checkInput("Home", "correct horse"))
        assert.is_nil(PBWifi.checkInput("Home", nil))
        assert.is_string(PBWifi.checkInput("Home", "short"))
        assert.is_string(PBWifi.checkInput("Home", string.rep("x", 64)))
        assert.is_string(PBWifi.checkInput("Home", 'pass"word1'))
        assert.is_string(PBWifi.checkInput("Home", "pass\nword1"))
        assert.is_string(PBWifi.checkInput('Ho"me', "password1"))
        assert.is_string(PBWifi.checkInput("", "password1"))
        assert.is_string(PBWifi.checkInput(string.rep("n", 33), "password1"))
    end)

    it("hands name and password to netagent quoted, with nothing for the shell", function()
        PBWifi.joinCommand("Home $(reboot)", "it's; rm -rf /")
        os.execute(PBWifi.joinCommand("Home $(reboot)", "it's; rm -rf /"))
        assert.are.same('[net][add][-s]["Home $(reboot)"][-k]["it\'s; rm -rf /"]', read(tmp .. "/args"))
        os.execute(PBWifi.joinCommand("Home", nil))
        assert.are.same("[net][sel][-s][Home]", read(tmp .. "/args"))
    end)

    it("explains the firmware's errors in a sentence", function()
        assert.are.same("The password is wrong.", PBWifi.errorText(37))
        assert.are.same("The network didn't answer.", PBWifi.errorText(27))
        assert.is_string(PBWifi.errorText(139))
    end)

    it("forgets a network", function()
        assert.is_true(PBWifi.forget("Home"))
        assert.are.same("[net][del][-s][Home]", read(tmp .. "/args"))
        ffi.C.setenv("NETAGENT_RC", "1", 1)
        local ok, why = PBWifi.forget("Home")
        ffi.C.unsetenv("NETAGENT_RC")
        assert.is_false(ok)
        assert.is_string(why)
    end)

    it("asks the firmware what is on and in use", function()
        local fw = { q = 0x202, s = 2, name = "Home" }
        PBWifi.firmware = {
            query = function() return fw.q end,
            state = function() return fw.s end,
            current = function() return fw.name end,
            scan = function() return { { ssid = "Home", security = 3, quality = 5 } } end,
            savedList = function() return "wifi.0.essid=Home\nwifi.0.security=3\n" end,
        }
        assert.is_true(PBWifi.available())
        assert.is_true(PBWifi.isOn())
        assert.are.same("Home", PBWifi.current())
        local nets = PBWifi.networks()
        assert.are.equal(1, #nets)
        assert.is_true(nets[1].connected and nets[1].saved)
        fw.s, fw.q = 0, 0
        assert.is_false(PBWifi.isOn())
        assert.is_nil(PBWifi.current())
        -- Off: no scan, the saved one is still listed.
        nets = PBWifi.networks()
        assert.is_true(nets[1].away)
        PBWifi.firmware = nil
    end)
end)
