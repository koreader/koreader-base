-- Builds a DjVu file with a single empty page, and optionally an uncompressed hidden text chunk.
local function buildDjvu(text_chunk)
    local function be(n, size)
        local bytes = {}
        for i = size, 1, -1 do
            bytes[i] = string.char(n % 256)
            n = math.floor(n / 256)
        end
        return table.concat(bytes)
    end
    local function chunk(id, data)
        return id .. be(#data, 4) .. data .. (#data % 2 == 1 and "\0" or "")
    end
    -- 100x200 page, version 24, 300 dpi (little-endian), gamma 2.2
    local info = be(100, 2) .. be(200, 2) .. "\24\0" .. "\44\1" .. "\22\1"
    local body = "DJVU" .. chunk("INFO", info)
    if text_chunk then
        body = body .. chunk("TXTa", text_chunk(be))
    end
    return "AT&T" .. chunk("FORM", body)
end

describe("DjVu module", function()
    local djvu
    local filename

    setup(function()
        require("ffi/blitbuffer")
        djvu = require("libs/libkoreader-djvu")
    end)

    before_each(function()
        filename = os.tmpname()
    end)
    after_each(function()
        os.remove(filename)
    end)

    local function getPageText(content)
        local file = assert(io.open(filename, "wb"))
        file:write(content)
        file:close()
        local doc = djvu.openDocument(filename, false, 1024 * 1024)
        local ok, text = pcall(doc.getPageText, doc, 1)
        doc:close()
        assert(ok, text)
        return text
    end

    it("should return an empty table for a page without a text layer", function()
        assert.are.same({}, getPageText(buildDjvu()))
    end)

    it("should return the words of a page with a text layer", function()
        local text = getPageText(buildDjvu(function(be)
            local function zone(kind, x, y, w, h, len, nb_children)
                -- signed values are stored with an offset
                return string.char(kind) .. be(x + 0x8000, 2) .. be(y + 0x8000, 2)
                    .. be(w + 0x8000, 2) .. be(h + 0x8000, 2) .. be(0x8000, 2) .. be(len, 3) .. be(nb_children, 3)
            end
            return be(5, 3) .. "hello" .. "\1" -- text and version
                .. zone(1, 0, 0, 100, 200, 5, 1) -- page
                .. zone(6, 10, 20, 30, 40, 5, 0) -- word
        end))
        assert.are.equal(1, #text)
        assert.are.equal("hello", text[1].word)
        assert.are.equal(10, text[1].x0)
        assert.are.equal(40, text[1].x1)
    end)
end)
