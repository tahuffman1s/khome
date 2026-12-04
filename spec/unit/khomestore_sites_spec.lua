describe("khomestore websites the reader added", function()
    local Sites

    setup(function()
        require("commonrequire")
        package.path = "plugins/khomestore.koplugin/?.lua;" .. package.path
        Sites = require("khomestore_sites")
    end)

    before_each(function()
        G_reader_settings:delSetting("khome_store_sites")
    end)

    teardown(function()
        G_reader_settings:delSetting("khome_store_sites")
    end)

    describe("an address", function()
        it("gets https when no scheme was typed", function()
            assert.are.equal("https://example.org", Sites.normalize("example.org"))
            assert.are.equal("https://example.org/books?page=2", Sites.normalize("  Example.org/books?page=2 "))
        end)

        it("keeps http and https, and a port", function()
            assert.are.equal("http://example.org/", Sites.normalize("http://example.org/"))
            assert.are.equal("https://shop.example.org:8443/x", Sites.normalize("HTTPS://shop.example.org:8443/x"))
            assert.are.equal("http://localhost:8137/index.html", Sites.normalize("http://localhost:8137/index.html"))
        end)

        it("is refused when it isn't a website's", function()
            for _, bad in ipairs({ "", "   ", "books", "two words.com", "ftp://example.org", "file:///etc/passwd",
                    "javascript:alert(1)", "https://", "https://me:secret@example.org", "example..org",
                    ".org", "example.", "a\nb.org", "exa<mple.org" }) do
                assert.is_nil(Sites.normalize(bad), "“" .. bad .. "” should be refused")
            end
            assert.is_nil(Sites.normalize(nil))
            assert.is_nil(Sites.normalize(42))
        end)

        it("names the website", function()
            assert.are.equal("example.org", Sites.host("https://www.example.org/books"))
            assert.are.equal("shop.example.org", Sites.host("https://shop.example.org:8443/x"))
            assert.is_nil(Sites.host("nonsense"))
        end)
    end)

    describe("a book catalog", function()
        it("is told from a page for people by its address", function()
            assert.is_true(Sites.isCatalog("https://m.gutenberg.org/ebooks.opds/"))
            assert.is_true(Sites.isCatalog("https://standardebooks.org/feeds/opds"))
            assert.is_true(Sites.isCatalog("https://www.textos.info/catalogo.atom"))
            assert.is_true(Sites.isCatalog("https://example.org/OPDS/new?page=2"))
            assert.is_false(Sites.isCatalog("https://example.org/"))
            assert.is_false(Sites.isCatalog("https://opds.example.org/books"))
            assert.is_false(Sites.isCatalog("https://example.org/books?format=opds"))
            assert.is_false(Sites.isCatalog(nil))
        end)
    end)

    describe("the list", function()
        it("starts empty", function()
            assert.are.same({}, Sites.list())
        end)

        it("keeps what was added, in order, named after the address", function()
            assert.are.same({ title = "example.org", url = "https://www.example.org/books" },
                Sites.add("www.example.org/books"))
            assert.are.same({ title = "A shop", url = "https://shop.example.com" }, Sites.add("shop.example.com", " A shop "))
            assert.are.same({
                { title = "example.org", url = "https://www.example.org/books" },
                { title = "A shop", url = "https://shop.example.com" },
            }, Sites.list())
        end)

        it("doesn't take the same website twice", function()
            assert.truthy(Sites.add("example.org/books"))
            for _, again in ipairs({ "example.org/books", "http://www.Example.org/books/", "https://example.org/books" }) do
                local site, why = Sites.add(again)
                assert.is_nil(site)
                assert.are.equal("there", why)
            end
            assert.truthy(Sites.add("example.org/other"))
            assert.are.equal(2, #Sites.list())
        end)

        it("says so when what was typed isn't an address", function()
            local site, why = Sites.add("not an address")
            assert.is_nil(site)
            assert.are.equal("address", why)
            assert.are.same({}, Sites.list())
        end)

        it("renames one", function()
            Sites.add("example.org")
            assert.is_true(Sites.rename("https://example.org", "Books by the sea"))
            assert.are.equal("Books by the sea", Sites.list()[1].title)
            assert.is_false(Sites.rename("https://example.org", "   "))
            assert.is_false(Sites.rename("https://elsewhere.example", "Name"))
            assert.are.equal("Books by the sea", Sites.list()[1].title)
        end)

        it("cuts a very long name short", function()
            Sites.add("example.org", string.rep("é", 100))
            local title = Sites.list()[1].title
            assert.is_true(#title <= Sites.MAX_TITLE)
            assert.are.equal(title, require("util").fixUtf8(title, "?"))
        end)

        it("removes one", function()
            Sites.add("example.org")
            Sites.add("example.com")
            assert.is_true(Sites.remove("https://example.org"))
            assert.is_false(Sites.remove("https://example.org"))
            assert.are.same({ { title = "example.com", url = "https://example.com" } }, Sites.list())
        end)

        it("leaves out saved entries that make no sense", function()
            G_reader_settings:saveSetting("khome_store_sites", {
                "text", { url = "ftp://example.org" }, { title = 7, url = "https://example.org" }, {},
            })
            assert.are.same({ { title = "example.org", url = "https://example.org" } }, Sites.list())
        end)
    end)
end)
