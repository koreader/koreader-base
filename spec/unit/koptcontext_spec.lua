local ffi = require("ffi")
local KOPTContext = require("ffi/koptcontext")
local mupdf = require("ffi/mupdf")
local k2pdfopt = ffi.loadlib("k2pdfopt", "2")

local sample_pdf = "spec/base/unit/data/Alice.pdf"
local paper_pdf = "spec/base/unit/data/Paper.pdf"

describe("KOPTContext module", function()
    local sample_pdf_doc
    local paper_pdf_doc

    setup(function()
        sample_pdf_doc = mupdf.openDocument(sample_pdf)
        paper_pdf_doc = mupdf.openDocument(paper_pdf)
    end)

    teardown(function()
        sample_pdf_doc:close()
        paper_pdf_doc:close()
    end)

    it("should be created", function()
        local kc = KOPTContext.new()
        assert.is_not_nil(kc)
    end)
    describe("set/get API", function()
        it("should set/get wrap", function()
            local kc = KOPTContext.new()
            for wrap = 0, 1 do
                kc:setWrap(wrap)
                assert.equals(kc:getWrap(), wrap)
            end
        end)
        it("should set/get trim", function()
            local kc = KOPTContext.new()
            for trim = 0, 1 do
                kc:setTrim(trim)
                assert.equals(kc:getTrim(), trim)
            end
        end)
        it("should set/get zoom", function()
            local kc = KOPTContext.new()
            for zoom = 0.2, 2.0, 0.2 do
                kc:setZoom(zoom)
                assert.equals(kc:getZoom(), zoom)
            end
        end)
        it("should set/get BBox", function()
            local kc = KOPTContext.new()
            local bbox = {10, 20, 500, 400}
            kc:setBBox(unpack(bbox))
            assert.are.same({kc:getBBox()}, bbox)
        end)
        it("should set/get language", function()
            local kc = KOPTContext.new()
            local lang = "eng"
            kc:setLanguage(lang)
            assert.are.same(kc:getLanguage(), lang)
        end)
    end)
    it("should copy bmp from other context", function()
        local kc1 = KOPTContext.new()
        assert.are.same({kc1.dst.width, kc1.dst.height}, {0, 0})
        local kc2 = KOPTContext.new()
        local page = sample_pdf_doc:openPage(1)
        page:toBmp(kc2.dst, 300)
        page:close()
        kc1:copyDestBMP(kc2)
        assert.are_not.same({kc1.dst.width, kc1.dst.height}, {0, 0})
        assert.are.same({kc1.dst.width, kc1.dst.height}, {kc2.dst.width, kc2.dst.height})
    end)
    it("should be used as reflowing context", function()
        local kc = KOPTContext.new()
        local page = sample_pdf_doc:openPage(2)
        page:toBmp(kc.src, 150)
        page:close()
        k2pdfopt.k2pdfopt_reflow_bmp(kc)
        assert(kc.dst.size_allocated ~= 0)
        assert.are_not.same({kc.dst.width, kc.dst.height}, {0, 0})
    end)
    it("should get larger reflowed page with larger original page", function()
        local kc1 = KOPTContext.new()
        local kc2 = KOPTContext.new()
        local page = sample_pdf_doc:openPage(2)
        page:toBmp(kc1.src, 167)
        page:toBmp(kc2.src, 300)
        page:close()
        k2pdfopt.k2pdfopt_reflow_bmp(kc1)
        k2pdfopt.k2pdfopt_reflow_bmp(kc2)
        assert(kc1.dst.height < kc2.dst.height)
    end)
    it("should get reflowed word boxes", function()
        local kc = KOPTContext.new()
        local page = sample_pdf_doc:openPage(3)
        page:toBmp(kc.src, 150)
        page:close()
        k2pdfopt.k2pdfopt_reflow_bmp(kc)
        local boxes = kc:getReflowedWordBoxes("dst", 0, 0, kc.dst.width, kc.dst.height)
        for i = 1, #boxes do
            for j = 1, #boxes[i] do
                local box = boxes[i][j]
                assert.are_not_nil(box.x0, box.y0, box.x1, box.y1)
            end
        end
    end)
    it("should get native word boxes", function()
        local kc = KOPTContext.new()
        local page = sample_pdf_doc:openPage(4)
        page:toBmp(kc.src, 150)
        page:close()
        k2pdfopt.k2pdfopt_reflow_bmp(kc)
        local boxes = kc:getNativeWordBoxes("dst", 0, 0, kc.dst.width, kc.dst.height)
        for i = 1, #boxes do
            for j = 1, #boxes[i] do
                local box = boxes[i][j]
                assert.are_not_nil(box.x0, box.y0, box.x1, box.y1)
            end
        end
    end)
    describe("should", function()
        local kc, page
        setup(function()
            kc = KOPTContext.new()
            page = sample_pdf_doc:openPage(5)
            page:toBmp(kc.src, 300)
            page:close()
            k2pdfopt.k2pdfopt_reflow_bmp(kc)
        end)
        it("transform native postion to reflowed position", function()
            for j = 0, 800, 100 do
                for i = 0, 600, 100 do
                    local x, y = kc:nativeToReflowPosTransform(i, j)
                    assert.are_not_nil(x, y)
                end
            end
        end)
        it("transform reflow postion to native position", function()
            for j = 0, 800, 100 do
                for i = 0, 600, 100 do
                    local x, y = kc:reflowToNativePosTransform(i, j, 0.5, 0.5)
                    assert.are_not_nil(x, y)
                end
            end
        end)
        it("get OCR word from tesseract OCR engine", function()
            local word = kc:getTOCRWord("dst", 280, 60, 100, 40, "data/tessdata", "eng", 3, 0, 0, 300)
            assert.are_same(word, "Alice")
            kc:freeOCR()
        end)
    end)
    describe("should", function()
        local kc, page
        setup(function()
            kc = KOPTContext.new()
            page = paper_pdf_doc:openPage(1)
            page:toBmp(kc.src, 150)
            page:close()
        end)
        it("get page textblock at any relative location", function()
            kc.page_width, kc.page_height = kc.src.width, kc.src.height
            kc:findPageBlocks()
            local block = kc:getPageBlock(0.6, 0.5)
            assert.truthy(block.x1 > 0 and block.x0 > 0)
            assert.truthy(block.x1 - block.x0 < 0.5) -- we know this is a two-column page
            assert.truthy(block.x0 <= 0.6 and block.x1 >= 0.6)
            assert.truthy(block.y0 <= 0.5 and block.y1 >= 0.5)
            block = nil -- luacheck: ignore 311
            for y = 0, 1, 0.2 do
                for x = 0, 1, 0.2 do
                    block = kc:getPageBlock(x, y)
                    if block then
                        assert.truthy(block.x1 > 0 and block.x0 > 0)
                        assert.truthy(block.x1 - block.x0 < 0.5)
                        assert.truthy(block.x0 <= x and block.x1 >= x)
                        assert.truthy(block.y0 <= y and block.y1 >= y)
                    end
                end
            end
        end)
        it("should export src bitmap to PNG file", function()
            kc:exportSrcPNGFile(nil, nil, "/tmp/src.png")
        end)
        it("should export src bitmap to PNG string", function()
            local png = kc:exportSrcPNGString("none")
            assert.truthy(png)
        end)
    end)
    describe("should", function()
        local kc, page_6_bmp
        setup(function()
            page_6_bmp = ffi.new('WILLUSBITMAP')
            local page = sample_pdf_doc:openPage(6)
            page:toBmp(page_6_bmp, 150)
            ffi.gc(page_6_bmp, k2pdfopt.bmp_free)
            page:close()
        end)
        before_each(function()
            kc = KOPTContext.new()
            k2pdfopt.bmp_copy(kc.src, page_6_bmp)
        end)
        it("free dst bitmap after reflowing", function()
            k2pdfopt.k2pdfopt_reflow_bmp(kc)
            assert(kc.dst.size_allocated ~= 0)
            kc:free()
            assert(kc.dst.size_allocated == 0)
        end)
        it("convert koptcontext to/from table", function()
            kc:setLanguage("eng")
            k2pdfopt.k2pdfopt_reflow_bmp(kc)
            local kc_table = KOPTContext.totable(kc)
            local new_kc = KOPTContext.fromtable(kc_table)
            local new_kc_table = KOPTContext.totable(new_kc)
            assert.are.same(kc_table.bbox, new_kc_table.bbox)
            assert.are.same(kc_table.language, new_kc_table.language)
            assert.are.same(kc_table.dst_data, new_kc_table.dst_data)
            assert.are.same(kc_table.src_data, new_kc_table.src_data)
            assert.are.same(kc_table.rboxa, new_kc_table.rboxa)
            assert.are.same(kc_table.rnai, new_kc_table.rnai)
            assert.are.same(kc_table.nboxa, new_kc_table.nboxa)
            assert.are.same(kc_table.nnai, new_kc_table.nnai)
            assert.are.same(kc_table.rectmaps, new_kc_table.rectmaps)
            kc:free()
            new_kc:free()
        end)
    end)
    describe("panel detection", function()
        -- (the methods: the detection has its own tests, see paneldetection_spec.lua)
        -- a white page, with two framed panels one above the other and a drawing in each, or empty
        local function newPage(empty)
            local kc = KOPTContext.new()
            k2pdfopt.bmp_init(kc.src)
            kc.src.width, kc.src.height, kc.src.bpp = 800, 1200, 8
            k2pdfopt.bmp_alloc(kc.src)
            ffi.fill(kc.src.data, 800 * 1200, 255)
            local function fill(x, y, w, h)
                for yy = y, y + h - 1 do
                    ffi.fill(kc.src.data + yy * 800 + x, w, 0)
                end
            end
            for _, y in ipairs(empty and {} or { 40, 620 }) do
                fill(40, y, 720, 3)
                fill(40, y + 537, 720, 3)
                fill(40, y, 3, 540)
                fill(757, y, 3, 540)
                for i = 1, 6 do
                    fill(40 + 90 * i, y + 108, 2, 324)
                end
            end
            return kc
        end
        local function isAround(panel, x, y, w, h)
            return math.abs(panel.x - x) <= 6 and math.abs(panel.y - y) <= 6
                and math.abs(panel.x + panel.w - x - w) <= 6 and math.abs(panel.y + panel.h - y - h) <= 6
        end
        -- a double page of a book of upright pages, 1600 x 1130: a framed picture across both pages, lines
        -- across it, and down the fold the white seam where the two pages meet, 12 px wide
        local function newSpread()
            local kc = KOPTContext.new()
            k2pdfopt.bmp_init(kc.src)
            kc.src.width, kc.src.height, kc.src.bpp = 1600, 1130, 8
            k2pdfopt.bmp_alloc(kc.src)
            ffi.fill(kc.src.data, 1600 * 1130, 255)
            local function fill(x, y, w, h, value)
                for yy = y, y + h - 1 do
                    ffi.fill(kc.src.data + yy * 1600 + x, w, value)
                end
            end
            fill(60, 60, 1480, 3, 0)
            fill(60, 1067, 1480, 3, 0)
            fill(60, 60, 3, 1010, 0)
            fill(1537, 60, 3, 1010, 0)
            for y = 300, 800, 100 do
                fill(200, y, 1200, 2, 0)
            end
            fill(794, 0, 12, 1130, 255)
            return kc
        end

        it("should give the panels of a page", function()
            local kc = newPage()
            local panels = kc:getAllPanelsFromPage()
            kc:free()
            assert.are.equal(2, #panels)
            table.sort(panels, function(a, b) return a.y < b.y end)
            assert.is_true(isAround(panels[1], 40, 40, 720, 540) and isAround(panels[2], 40, 620, 720, 540))
        end)
        it("should give no panels for an empty page, or without a page", function()
            local kc = newPage(true)
            assert.is_nil(kc:getAllPanelsFromPage())
            kc:free()
            kc = KOPTContext.new()
            assert.is_nil(kc:getAllPanelsFromPage())
            kc:free()
        end)
        it("should give the panel at a position", function()
            local kc = newPage()
            assert.is_true(isAround(kc:getPanelFromPage({ x = 400, y = 900 }), 40, 620, 720, 540))
            -- in the gutter
            assert.is_nil(kc:getPanelFromPage({ x = 400, y = 600 }))
            kc:free()
        end)
        it("should give the profile of the book to the detection", function()
            -- (the double page is shown whole with the profile, cut in two halves at its seam without it)
            local profile = { page_aspect = 0.707 }
            local kc = newSpread()
            assert.is_nil(kc:getAllPanelsFromPage(nil, profile))
            assert.is_nil(kc:getPanelFromPage({ x = 400, y = 500 }, profile))
            assert.are.equal(2, #kc:getAllPanelsFromPage())
            assert.is_true(isAround(kc:getPanelFromPage({ x = 400, y = 500 }), 60, 60, 734, 1010))
            kc:free()
        end)
    end)
end)
