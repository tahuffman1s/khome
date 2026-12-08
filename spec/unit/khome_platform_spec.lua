describe("khome platform", function()
    local Platform

    setup(function()
        require("commonrequire")
        package.path = "plugins/khome.koplugin/?.lua;" .. package.path
        Platform = require("khome_platform")
    end)

    local function env(values)
        return function(name) return values[name] end
    end
    local function device(kind)
        return {
            isKindle = function() return kind == "kindle" end,
            isPocketBook = function() return kind == "pocketbook" end,
            isEros = function() return kind == "eros" end,
        }
    end

    describe("which device", function()
        it("is told by the reading engine", function()
            assert.are.equal("kindle", Platform.id(env({}), device("kindle")))
            assert.are.equal("pocketbook", Platform.id(env({}), device("pocketbook")))
            assert.are.equal("eros", Platform.id(env({}), device("eros")))
            assert.are.equal("other", Platform.id(env({}), device("kobo")))
        end)

        it("can be chosen for a test, and only from the known ones", function()
            assert.are.equal("pocketbook", Platform.id(env({ KHOME_PLATFORM = "pocketbook" }), device("kindle")))
            assert.are.equal("kindle", Platform.id(env({ KHOME_PLATFORM = "nonsense" }), device("kindle")))
        end)

        it("copes with a device that says nothing about itself", function()
            assert.are.equal("other", Platform.id(env({}), {}))
        end)

        it("is the emulator here: treated as a Kindle with nothing installed", function()
            assert.are.equal("other", Platform.id())
            assert.are.equal("Kindle", Platform.name())
        end)
    end)

    describe("wording", function()
        it("names the device in hand", function()
            assert.are.equal("Restart the PocketBook", Platform.text("Restart the Kindle", "pocketbook"))
            assert.are.equal("The PocketBook's own screen", Platform.text("The Kindle's own screen", "pocketbook"))
            assert.are.equal("About this PocketBook", Platform.text("About this Kindle", "pocketbook"))
            assert.are.equal("PocketBook", Platform.text("Kindle", "pocketbook"))
        end)

        it("leaves a Kindle's strings alone", function()
            assert.are.equal("Restart the Kindle", Platform.text("Restart the Kindle", "kindle"))
            assert.are.equal("Restart the Kindle", Platform.text("Restart the Kindle", "other"))
        end)

        it("doesn't touch names that merely start with the word", function()
            assert.are.equal("Jobman is by KindleTweaks.", Platform.text("Jobman is by KindleTweaks.", "pocketbook"))
            assert.are.equal("the KindleModding community", Platform.text("the KindleModding community", "pocketbook"))
        end)

        it("passes anything that isn't text straight through", function()
            assert.is_nil(Platform.text(nil, "pocketbook"))
            assert.are.equal(5, Platform.text(5, "pocketbook"))
        end)
    end)

    describe("what khome can do where", function()
        it("has a supervisor, Recovery and the Kindle's tools only on a Kindle", function()
            for _, feature in ipairs({ "recovery", "kpm", "jobman", "vendor_updates", "own_clock", "sleep_screen",
                "kindle_store", "network_list", "firewall" }) do
                assert.is_true(Platform.has(feature, "kindle"), feature)
                assert.is_false(Platform.has(feature, "pocketbook"), feature)
            end
        end)

        it("can start with the device on both", function()
            assert.is_true(Platform.has("boot", "kindle"))
            assert.is_true(Platform.has("boot", "pocketbook"))
        end)

        it("fetches its own update only where there is no supervisor to do it", function()
            assert.is_true(Platform.has("staged_updates", "pocketbook"))
            assert.is_false(Platform.has("staged_updates", "kindle"))
        end)

        it("never opens a firewall port off a Kindle", function()
            assert.is_false(Platform.has("firewall", "other"))
        end)

        it("on eros: keeps the clock itself, and nothing of the PocketBook firmware's", function()
            assert.is_true(Platform.has("own_clock", "eros"))
            for _, feature in ipairs({ "boot", "staged_updates", "recovery", "kpm", "sleep_screen",
                "kindle_store", "firewall" }) do
                assert.is_false(Platform.has(feature, "eros"), feature)
            end
        end)

        it("asks each time about what depends on how the device was put together", function()
            -- eros lists networks only with its Wi-Fi control script, which isn't here.
            assert.is_false(Platform.has("network_list", "eros"))
            local asked = 0
            Platform.FEATURES.test = { radio = function() asked = asked + 1 return true end }
            assert.is_true(Platform.has("radio", "test"))
            assert.is_true(Platform.has("radio", "test"))
            assert.are.equal(2, asked)
            Platform.FEATURES.test = nil
        end)

        it("says no to a feature nobody has heard of", function()
            assert.is_false(Platform.has("teleport", "kindle"))
        end)
    end)

    describe("where things are", function()
        it("is the Kindle's drive on a Kindle", function()
            local paths = Platform.paths("kindle")
            assert.are.equal("/mnt/us", paths.us)
            assert.are.equal("/var/tmp", paths.var_tmp)
        end)

        it("is the card on eros, as on a PocketBook", function()
            local paths = Platform.paths("eros")
            assert.are.equal("/mnt/ext1", paths.us)
            assert.are.equal("/tmp", paths.var_tmp)
            assert.are.equal("PocketBook", Platform.name("eros"))
            assert.are.equal("Restart the PocketBook", Platform.text("Restart the Kindle", "eros"))
        end)

        it("is the internal storage on a PocketBook, with /tmp for scratch files", function()
            local paths = Platform.paths("pocketbook")
            assert.are.equal("/mnt/ext1", paths.us)
            assert.are.equal("/tmp", paths.var_tmp)
        end)
    end)
end)
