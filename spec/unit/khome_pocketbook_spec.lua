describe("khome on a PocketBook", function()
    local PB, lfs
    local tmp, slot, engine

    local FORWARDER = "#!/bin/sh\n# khome-boot-forwarder 1\nexec /bin/sh /mnt/ext1/applications/khome.app --boot \"$@\"\n"

    local function write(path, data)
        local f = assert(io.open(path, "wb"))
        f:write(data)
        f:close()
    end
    local function read(path)
        local f = io.open(path, "rb")
        if not f then return nil end
        local data = f:read("*a")
        f:close()
        return data
    end

    setup(function()
        require("commonrequire")
        package.path = "plugins/khome.koplugin/?.lua;" .. package.path
        lfs = require("libs/libkoreader-lfs")
        PB = require("khome_pocketbook")
    end)

    before_each(function()
        tmp = os.tmpname()
        os.remove(tmp)
        lfs.mkdir(tmp)
        engine = tmp .. "/applications/koreader"
        os.execute("mkdir -p '" .. engine .. "/khome'")
        write(engine .. "/khome/boot-forwarder.sh", FORWARDER)
        slot = tmp .. "/system/bin/bookshelf.app"
        PB.slot, PB.engine_dir, PB.kill_switch = slot, engine, tmp .. "/KHOME_OFF"
        PB._marked, PB._watching = nil, nil
    end)

    after_each(function()
        os.execute("rm -rf '" .. tmp .. "'")
    end)

    describe("starting with the PocketBook", function()
        it("is off until someone turns it on", function()
            assert.are.equal("empty", PB.slotState())
            assert.are.equal("off", PB.startsAtBoot())
        end)

        it("turns on by putting the forwarder where the firmware looks", function()
            assert.is_true(PB.setStartsAtBoot(true))
            assert.are.equal(FORWARDER, read(slot))
            assert.are.equal("ours", PB.slotState())
            assert.are.equal("on", PB.startsAtBoot())
            assert.is_nil(lfs.attributes(slot .. ".khome-new"))
        end)

        it("turns off by taking it away again", function()
            PB.setStartsAtBoot(true)
            assert.is_true(PB.setStartsAtBoot(false))
            assert.is_nil(lfs.attributes(slot))
            assert.are.equal("off", PB.startsAtBoot())
        end)

        it("is fine with being turned off twice", function()
            assert.is_true(PB.setStartsAtBoot(false))
            assert.is_true(PB.setStartsAtBoot(false))
        end)

        it("starts fresh: no switch-off file and no old count of failed starts", function()
            write(tmp .. "/KHOME_OFF", "")
            write(engine .. "/khome.fails", "3\n")
            assert.is_true(PB.setStartsAtBoot(true))
            assert.is_nil(lfs.attributes(tmp .. "/KHOME_OFF"))
            assert.is_nil(lfs.attributes(engine .. "/khome.fails"))
        end)

        it("counts as off while the switch-off file is there", function()
            PB.setStartsAtBoot(true)
            write(tmp .. "/KHOME_OFF", "")
            assert.are.equal("off", PB.startsAtBoot())
        end)

        it("never replaces or removes someone else's home screen", function()
            os.execute("mkdir -p '" .. tmp .. "/system/bin'")
            write(slot, "#!/bin/sh\n# another home screen\n")
            assert.are.equal("other", PB.slotState())
            assert.are.equal("other", PB.startsAtBoot())
            local ok, why = PB.setStartsAtBoot(true)
            assert.is_false(ok)
            assert.is_string(why)
            ok = PB.setStartsAtBoot(false)
            assert.is_false(ok)
            assert.are.equal("#!/bin/sh\n# another home screen\n", read(slot))
        end)

        it("isn't offered by a copy of khome that has no forwarder", function()
            os.remove(engine .. "/khome/boot-forwarder.sh")
            assert.are.equal("not_installed", PB.startsAtBoot())
            local ok, why = PB.setStartsAtBoot(true)
            assert.is_false(ok)
            assert.is_string(why)
            assert.is_nil(lfs.attributes(slot))
        end)

        it("refuses an empty forwarder rather than install nothing", function()
            write(engine .. "/khome/boot-forwarder.sh", "")
            local ok = PB.setStartsAtBoot(true)
            assert.is_false(ok)
            assert.is_nil(lfs.attributes(slot))
        end)
    end)

    describe("a start that somebody could use", function()
        it("sets the count of failed starts back to zero, once", function()
            write(engine .. "/khome.fails", "2\n")
            assert.is_true(PB.markUsable())
            assert.are.equal("0\n", read(engine .. "/khome.fails"))
            write(engine .. "/khome.fails", "1\n")
            assert.is_false(PB.markUsable())
            assert.are.equal("1\n", read(engine .. "/khome.fails"))
        end)

        it("has nothing to do when there is no count", function()
            assert.is_false(PB.markUsable())
            assert.is_nil(lfs.attributes(engine .. "/khome.fails"))
        end)

        it("is a tap or a button, not the system telling khome something", function()
            write(engine .. "/khome.fails", "1\n")
            local hook
            local input = { registerEventAdjustHook = function(_, fn) hook = fn end }
            assert.is_true(PB.watchForUse(input))
            assert.is_false(PB.watchForUse(input)) -- once is enough
            hook(input, { type = 4, code = 151, value = 0 }) -- the screen came to the front
            hook(input, { type = 0, code = 0, value = 0 })
            assert.are.equal("1\n", read(engine .. "/khome.fails"))
            hook(input, { type = 3, code = 53, value = 200 }) -- a finger
            assert.are.equal("0\n", read(engine .. "/khome.fails"))
        end)

        it("counts a button press too", function()
            write(engine .. "/khome.fails", "2\n")
            local hook
            PB.watchForUse({ registerEventAdjustHook = function(_, fn) hook = fn end })
            hook(nil, { type = 1, code = 25, value = 1 })
            assert.are.equal("0\n", read(engine .. "/khome.fails"))
        end)
    end)

    it("is only the home screen when the launcher says so", function()
        assert.is_false(PB.isHomeScreen())
    end)
end)
