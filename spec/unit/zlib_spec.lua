require("ffi_wrapper")

describe("zlib module", function()
    local zlib

    -- Vectors generated with Python's gzip/zlib (mtime=0 where applicable).
    local BODY = '{"hello":"KOReader gzip world","n":42}'
    local GZ_PLAIN = "\x1f\x8b\x08\x00\x00\x00\x00\x00\x00\xff\xab\x56\xca\x48\xcd\xc9\xc9\x57\xb2\x52\xf2\xf6\x0f\x4a\x4d\x4c\x49\x2d\x52\x48\xaf\xca\x2c\x50\x28\xcf\x2f\xca\x49\x51\xd2\x51\xca\x53\xb2\x32\x31\xaa\x05\x00\x77\xe6\xe8\x55\x26\x00\x00\x00"
    local GZ_EMPTY = "\x1f\x8b\x08\x00\x00\x00\x00\x00\x00\xff\x03\x00\x00\x00\x00\x00\x00\x00\x00\x00"
    -- same payload with an FNAME header field ("payload.json")
    local GZ_NAMED = "\x1f\x8b\x08\x08\x00\x00\x00\x00\x00\xff\x70\x61\x79\x6c\x6f\x61\x64\x2e\x6a\x73\x6f\x6e\x00\xab\x56\xca\x48\xcd\xc9\xc9\x57\xb2\x52\xf2\xf6\x0f\x4a\x4d\x4c\x49\x2d\x52\x48\xaf\xca\x2c\x50\x28\xcf\x2f\xca\x49\x51\xd2\x51\xca\x53\xb2\x32\x31\xaa\x05\x00\x77\xe6\xe8\x55\x26\x00\x00\x00"
    -- two concatenated members, split mid-payload
    local GZ_MULTI = "\x1f\x8b\x08\x00\x00\x00\x00\x00\x02\xff\xab\x56\xca\x48\xcd\xc9\xc9\x57\xb2\x52\x02\x00\x5b\xdb\x15\x10\x0a\x00\x00\x00\x1f\x8b\x08\x00\x00\x00\x00\x00\x02\xff\xf3\xf6\x0f\x4a\x4d\x4c\x49\x2d\x52\x48\xaf\xca\x2c\x50\x28\xcf\x2f\xca\x49\x51\xd2\x51\xca\x53\xb2\x32\x31\xaa\x05\x00\x15\x78\x82\x00\x1c\x00\x00\x00"
    local GZ_CORRUPT = "\x1f\x8b\x08\x00\x00\x00\x00\x00\x00\xff\xab\x56\x35\x48\xcd\xc9\xc9\x57\xb2\x52\xf2\xf6\x0f\x4a\x4d\x4c\x49\x2d\x52\x48\xaf\xca\x2c\x50\x28\xcf\x2f\xca\x49\x51\xd2\x51\xca\x53\xb2\x32\x31\xaa\x05\x00\x77\xe6\xe8\x55\x26\x00\x00\x00"
    local Z_PLAIN = "\x78\x9c\xab\x56\xca\x48\xcd\xc9\xc9\x57\xb2\x52\xf2\xf6\x0f\x4a\x4d\x4c\x49\x2d\x52\x48\xaf\xca\x2c\x50\x28\xcf\x2f\xca\x49\x51\xd2\x51\xca\x53\xb2\x32\x31\xaa\x05\x00\xf9\x3d\x0c\x5c"

    setup(function()
        zlib = require("ffi/zlib")
    end)

    it("should decompress gzip data in one shot", function()
        assert.is_equal(BODY, zlib.zlib_gzip_uncompress(GZ_PLAIN))
        assert.is_equal("", zlib.zlib_gzip_uncompress(GZ_EMPTY))
        assert.is_equal(BODY, zlib.zlib_gzip_uncompress(GZ_NAMED))
        assert.is_equal(BODY, zlib.zlib_gzip_uncompress(GZ_MULTI))
    end)

    it("should reject corrupt, truncated and oversized gzip data", function()
        local out, err = zlib.zlib_gzip_uncompress(GZ_CORRUPT)
        assert.is_nil(out)
        assert.is_not_nil(err)
        out, err = zlib.zlib_gzip_uncompress(GZ_PLAIN:sub(1, -5))
        assert.is_nil(out)
        assert.is_not_nil(err)
        out, err = zlib.zlib_gzip_uncompress(GZ_PLAIN .. "junk")
        assert.is_nil(out)
        assert.is_not_nil(err)
        out, err = zlib.zlib_gzip_uncompress(GZ_PLAIN, #BODY - 1)
        assert.is_nil(out)
        assert.is_not_nil(err)
        assert.is_equal(BODY, zlib.zlib_gzip_uncompress(GZ_PLAIN, #BODY))
    end)

    it("should inflate a stream fed in tiny chunks", function()
        local stream = assert(zlib.zlib_inflate_stream(zlib.WINDOW_BITS.GZIP))
        local parts = {}
        for i = 1, #GZ_MULTI do
            parts[#parts + 1] = assert(stream:push(GZ_MULTI:sub(i, i)))
        end
        parts[#parts + 1] = assert(stream:finish())
        assert.is_equal(BODY, table.concat(parts))
    end)

    it("should inflate output larger than one output buffer", function()
        -- exact multiples of the 16 KiB output chunk, and well past it
        for _, size in ipairs({ 16 * 1024, 32 * 1024, 100 * 1024 }) do
            local plain = string.rep("0123456789abcdef", math.ceil(size / 16)):sub(1, size)
            assert.is_equal(size, #plain)
            local compressed = zlib.zlib_compress(plain)
            local stream = assert(zlib.zlib_inflate_stream(zlib.WINDOW_BITS.ZLIB))
            local parts = {}
            for i = 1, #compressed, 1024 do
                parts[#parts + 1] = assert(stream:push(compressed:sub(i, i + 1023)))
            end
            parts[#parts + 1] = assert(stream:finish())
            assert.is_equal(plain, table.concat(parts))
        end
    end)

    it("should enforce max_size across output buffers", function()
        local size = 32 * 1024
        local plain = string.rep("0123456789abcdef", size / 16)
        local compressed = zlib.zlib_compress(plain)
        local stream = assert(zlib.zlib_inflate_stream(zlib.WINDOW_BITS.ZLIB, size - 1))
        local out, err = stream:push(compressed)
        assert.is_nil(out)
        assert.is_not_nil(err)
        local capped = assert(zlib.zlib_inflate_stream(zlib.WINDOW_BITS.ZLIB, size))
        assert.is_equal(plain, assert(capped:push(compressed)) .. assert(capped:finish()))
    end)

    it("should fail finish on a truncated stream", function()
        local stream = assert(zlib.zlib_inflate_stream(zlib.WINDOW_BITS.GZIP))
        assert(stream:push(GZ_PLAIN:sub(1, 20)))
        local out, err = stream:finish()
        assert.is_nil(out)
        assert.is_not_nil(err)
    end)

    it("should auto-detect zlib and gzip headers in AUTO mode", function()
        local stream = assert(zlib.zlib_inflate_stream())
        assert.is_equal(BODY, assert(stream:push(Z_PLAIN)) .. assert(stream:finish()))
        local out = zlib.zlib_gzip_uncompress(Z_PLAIN)
        assert.is_nil(out)
    end)

    it("should inflate through a sink, chunk by chunk", function()
        local sunk = {}
        local sink = assert(zlib.zlib_inflate_sink(function(chunk)
            if chunk then sunk[#sunk + 1] = chunk end
            return 1
        end))
        for i = 1, #GZ_PLAIN, 3 do
            assert.is_equal(1, sink(GZ_PLAIN:sub(i, i + 2)))
        end
        assert.is_equal(1, sink(nil))
        assert.is_equal(BODY, table.concat(sunk))
    end)

    it("should propagate errors through the sink", function()
        local sink = assert(zlib.zlib_inflate_sink(function() return 1 end))
        local ret, err = sink(GZ_CORRUPT)
        assert.is_nil(ret)
        assert.is_not_nil(err)
        local trunc = assert(zlib.zlib_inflate_sink(function() return 1 end))
        assert.is_equal(1, trunc(GZ_PLAIN:sub(1, 20)))
        ret, err = trunc(nil)
        assert.is_nil(ret)
        assert.is_not_nil(err)
    end)

    it("should keep the legacy one-shot zlib API working", function()
        assert.is_equal(BODY, zlib.zlib_uncompress(zlib.zlib_compress(BODY), #BODY))
    end)

    it("should forward an ltn12 source error to the wrapped sink", function()
        local seen = {}
        local sink = assert(zlib.zlib_inflate_sink(function(chunk, err)
            seen[#seen + 1] = { chunk, err }
            return 1
        end))
        assert.is_equal(1, sink(GZ_PLAIN:sub(1, 20)))
        local ret, err = sink(nil, "source boom")
        assert.is_nil(ret)
        assert.is_equal("source boom", err)
        assert.is_nil(seen[#seen][1])
        assert.is_equal("source boom", seen[#seen][2])
        -- also in pass-through mode, and the stream is finished afterwards
        local plain_sink = assert(zlib.zlib_inflate_sink(function() return 1 end))
        assert.is_equal(1, plain_sink("hello"))
        ret, err = plain_sink(nil, "source boom")
        assert.is_nil(ret)
        assert.is_equal("source boom", err)
        ret, err = plain_sink("more")
        assert.is_nil(ret)
        assert.is_not_nil(err)
    end)

    it("should pass plain (non-gzip) bodies through the sink unchanged", function()
        local sunk = {}
        local sink = assert(zlib.zlib_inflate_sink(function(chunk)
            if chunk then sunk[#sunk + 1] = chunk end
            return 1
        end))
        -- one byte at a time, including a leading 0x1f that is not gzip magic
        local plain = "\x1f" .. BODY
        for i = 1, #plain do
            assert.is_equal(1, sink(plain:sub(i, i)))
        end
        assert.is_equal(1, sink(nil))
        assert.is_equal(plain, table.concat(sunk))
    end)

    it("should detect gzip when the magic is split across chunks", function()
        local sunk = {}
        local sink = assert(zlib.zlib_inflate_sink(function(chunk)
            if chunk then sunk[#sunk + 1] = chunk end
            return 1
        end))
        assert.is_equal(1, sink("\x1f"))
        assert.is_equal(1, sink("\x8b" .. GZ_PLAIN:sub(3)))
        assert.is_equal(1, sink(nil))
        assert.is_equal(BODY, table.concat(sunk))
    end)

    it("should pass through bodies shorter than two bytes", function()
        local function collect(chunks)
            local sunk = {}
            local sink = assert(zlib.zlib_inflate_sink(function(chunk)
                if chunk then sunk[#sunk + 1] = chunk end
                return 1
            end))
            for _, chunk in ipairs(chunks) do
                assert.is_equal(1, sink(chunk))
            end
            assert.is_equal(1, sink(nil))
            return table.concat(sunk)
        end
        assert.is_equal("x", collect({ "x" }))
        assert.is_equal("\x1f", collect({ "\x1f" }))
        assert.is_equal("", collect({}))
        assert.is_equal("", collect({ "" }))
    end)

    it("should still cap pass-through output at max_size", function()
        local sink = assert(zlib.zlib_inflate_sink(function() return 1 end, nil, 3))
        assert.is_equal(1, sink("ab"))
        local ret, err = sink("cd")
        assert.is_nil(ret)
        assert.is_not_nil(err)
    end)

    it("should reject non-gzip input when GZIP is passed explicitly", function()
        local sink = assert(zlib.zlib_inflate_sink(function() return 1 end, zlib.WINDOW_BITS.GZIP))
        local ret, err = sink("plain text, not gzip")
        assert.is_nil(ret)
        assert.is_not_nil(err)
        -- a lone byte is not passed through at finish either
        local short = assert(zlib.zlib_inflate_sink(function() return 1 end, zlib.WINDOW_BITS.GZIP))
        assert.is_equal(1, short("x"))
        ret, err = short(nil)
        assert.is_nil(ret)
        assert.is_not_nil(err)
        -- explicit GZIP still inflates real gzip data
        local sunk = {}
        local strict = assert(zlib.zlib_inflate_sink(function(chunk)
            if chunk then sunk[#sunk + 1] = chunk end
            return 1
        end, zlib.WINDOW_BITS.GZIP))
        assert.is_equal(1, strict(GZ_PLAIN))
        assert.is_equal(1, strict(nil))
        assert.is_equal(BODY, table.concat(sunk))
    end)

    it("should not crash when a stream is dropped without close", function()
        local function dropped()
            local stream = assert(zlib.zlib_inflate_stream())
            assert(stream:push(GZ_PLAIN:sub(1, 20)))
            return nil -- stream and its z_stream become garbage here
        end
        dropped()
        local function closed_then_dropped()
            local stream = assert(zlib.zlib_inflate_stream())
            stream:close()
            stream:close() -- idempotent; finalizer must not release again
            return nil
        end
        closed_then_dropped()
        collectgarbage("collect")
        collectgarbage("collect")
    end)
end)
