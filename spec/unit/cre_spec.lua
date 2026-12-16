require("ffi_wrapper")
require("ffi/posix_h")

local ffi = require("ffi")
local cre = require("libs/libkoreader-cre")
local lfs = require("libs/libkoreader-lfs")
local util = require("ffi/util")

describe("cre module", function()
    local tmp_dir
    local tmp_cache_dir
    local tmp_html
    local opened_docs

    local function trackDoc(doc)
        table.insert(opened_docs, doc)
        return doc
    end

    local function openTestDoc()
        local doc = trackDoc(cre.newDocView(600, 800, 1))
        doc:setIntProperty("crengine.cache.filesize.min", 65536)
        doc:setFontFace("Droid Sans Mono")
        doc:setStyleSheet(nil, "body { font-family: 'Droid Sans Mono'; font-size: 20px; }")
        assert.is_true(doc:loadDocument(tmp_html, false))
        doc:renderDocument()
        return doc
    end

    setup(function()
        local tmp_template = "/tmp/cre_spec_XXXXXX"
        local tmp_buf = ffi.new("char[?]", #tmp_template + 1, tmp_template)
        assert.is_true(ffi.C.mkdtemp(tmp_buf) ~= nil)
        tmp_dir = ffi.string(tmp_buf)
        tmp_cache_dir = tmp_dir .. "/cr3cache"
        tmp_html = tmp_dir .. "/book.html"

        assert.is_true(lfs.mkdir(tmp_cache_dir))

        local para = "<p>Lorem ipsum dolor sit amet, consectetur adipiscing elit. Sed do eiusmod tempor incididunt.</p>\n"
        local body = string.rep(para, 900)
        local html = "<html><head><title>Cache Test</title></head><body>\n" .. body .. "</body></html>\n"
        local f = assert(io.open(tmp_html, "w"))
        f:write(html)
        f:close()
        assert.is_true(lfs.attributes(tmp_html, "size") > 65536)

        cre.initCache(tmp_cache_dir, 64 * 1024 * 1024, true, 40)
        cre.registerFont("./fonts/droid/DroidSansMono.ttf")
    end)

    teardown(function()
        cre.initCache("", 0, true, 40)
        util.purgeDir(tmp_dir)
    end)

    before_each(function()
        opened_docs = {}
    end)

    after_each(function()
        for i = #opened_docs, 1, -1 do
            opened_docs[i]:close()
        end
    end)

    it("should return false when calling updateCache on an unloaded view", function()
        local doc = trackDoc(cre.newDocView(600, 800, 1))
        assert.is_false(doc:updateCache())
    end)

    it("should flush cr3cache while document stays open and reuse it on reopen", function()
        local doc1 = openTestDoc()

        assert.is_true(doc1:hasCacheFile())
        assert.is_true(doc1:isCacheFileStale())

        assert.is_true(doc1:updateCache())
        assert.is_false(doc1:isCacheFileStale())

        -- Idempotent when cache is already clean.
        assert.is_true(doc1:updateCache())
        assert.is_false(doc1:isCacheFileStale())

        -- Simulate dirty/unclosed exit before doc1 is closed by opening in a second view.
        local doc2 = openTestDoc()

        assert.is_true(doc2:hasCacheFile())
        assert.is_false(doc2:isCacheFileStale())
    end)
end)
