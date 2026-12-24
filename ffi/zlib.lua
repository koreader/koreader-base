--[[--
LuaJIT FFI wrapper for zlib.

@module ffi.zlib
]]

local ffi = require("ffi")
local strbuf = require("string.buffer")
require("ffi/zlib_h")

local libz = ffi.loadlib("z", 1)

local zlib = {}

-- Data compression/decompression of strings via zlib
-- from http://luajit.org/ext_ffi_tutorial.html
function zlib.zlib_compress(data)
    local n = libz.compressBound(#data)
    local buf = ffi.new("uint8_t[?]", n)
    local buflen = ffi.new("unsigned long[1]", n)
    local res = libz.compress2(buf, buflen, data, #data, 9)
    assert(res == 0)
    return ffi.string(buf, buflen[0])
end

function zlib.zlib_uncompress(zdata, datalen)
    local buf = ffi.new("uint8_t[?]", datalen)
    local buflen = ffi.new("unsigned long[1]", datalen)
    local res = libz.uncompress(buf, buflen, zdata, #zdata)
    assert(res == 0)
    return ffi.string(buf, buflen[0])
end

-- Streaming decompression -------------------------------------------------
--
-- `uncompress` above only handles whole zlib-format buffers of a known
-- output size. The helpers below are built on the streaming inflate API
-- instead, so callers can feed compressed data as it arrives (e.g. from
-- an HTTP response body) and get decompressed chunks back right away,
-- without buffering the whole payload or guessing its size up front.

local Z_NO_FLUSH = 0
local Z_OK = 0
local Z_STREAM_END = 1
local Z_BUF_ERROR = -5

local OUT_CHUNK = 16 * 1024

--- Window bits selectors for the streaming inflate helpers, mirroring
--- the `windowBits` argument of zlib's `inflateInit2`.
--- `AUTO` accepts both the zlib and the gzip header; `GZIP` accepts
--- only gzip (RFC 1952), whose trailer CRC-32 and ISIZE are then
--- verified by zlib itself.
zlib.WINDOW_BITS = {
    ZLIB = 15, -- MAX_WBITS
    GZIP = 31, -- MAX_WBITS + 16
    AUTO = 47, -- MAX_WBITS + 32
    RAW = -15, -- -MAX_WBITS
}

local InflateStream = {}
InflateStream.__index = InflateStream

local function streamErr(strm, res)
    if strm.msg ~= nil then
        return ffi.string(strm.msg)
    end
    return "zlib inflate failed (" .. tostring(res) .. ")"
end

--- Create a streaming inflate object.
--- Call `push` with each compressed chunk as it becomes available,
--- then `finish` at end of input. Always finish or close the stream
--- to release the zlib state.
---@param window_bits integer|nil one of `zlib.WINDOW_BITS` (default AUTO)
---@param max_size integer|nil maximum total decompressed size; push/finish fail past it
---@return table|nil stream
---@return string|nil err
function zlib.zlib_inflate_stream(window_bits, max_size)
    local strm = ffi.new("z_stream[1]")
    local res = libz.inflateInit2_(strm, window_bits or zlib.WINDOW_BITS.AUTO,
        libz.zlibVersion(), ffi.sizeof("z_stream"))
    if res ~= Z_OK then
        return nil, "zlib inflateInit2 failed (" .. tostring(res) .. ")"
    end
    -- Release the zlib state if the stream is collected without close().
    strm = ffi.gc(strm, libz.inflateEnd)
    return setmetatable({
        strm = strm,
        outbuf = ffi.new("uint8_t[?]", OUT_CHUNK),
        max_size = max_size,
        total_out = 0,
        pending = "",
        ended = false,
        closed = false,
        dead = false,
    }, InflateStream)
end

--- Release the zlib state. Idempotent.
function InflateStream:close()
    if not self.closed then
        self.closed = true
        ffi.gc(self.strm, nil) -- detach the finalizer before releasing the state
        libz.inflateEnd(self.strm)
    end
end

-- Feed `src` (a pointer/length pair) through inflate until it is fully
-- consumed or the stream ends, appending produced bytes to `out`.
-- Returns true, or nil, err.
local function inflate_in(self, src_ptr, src_len, out)
    local strm = self.strm[0]
    -- The generated header drops zlib's `z_const`, so next_in is a
    -- plain Bytef*; inflate never writes to the input.
    strm.next_in = ffi.cast("Bytef *", src_ptr)
    strm.avail_in = src_len
    while true do
        strm.next_out = self.outbuf
        strm.avail_out = OUT_CHUNK
        local before_in = tonumber(strm.avail_in)
        local res = libz.inflate(strm, Z_NO_FLUSH)
        local produced = OUT_CHUNK - tonumber(strm.avail_out)
        if produced > 0 then
            self.total_out = self.total_out + produced
            if self.max_size and self.total_out > self.max_size then
                return nil, "decompressed size exceeds limit (" .. tostring(self.max_size) .. ")"
            end
            out:putcdata(self.outbuf, produced)
        end
        if res == Z_STREAM_END then
            self.ended = true
            if strm.avail_in == 0 then break end
            -- Trailing input: start the next member (e.g. concatenated
            -- gzip members). Garbage after a zlib/raw stream errors out
            -- on the next inflate call instead.
            res = libz.inflateReset(strm)
            if res ~= Z_OK then
                return nil, streamErr(strm, res)
            end
            self.ended = false
        elseif res == Z_BUF_ERROR then
            break -- no progress possible without more input
        elseif res ~= Z_OK then
            return nil, streamErr(strm, res)
        elseif produced == 0 and tonumber(strm.avail_in) == before_in then
            break -- stalled: needs more input
        elseif strm.avail_in == 0 and strm.avail_out ~= 0 then
            break -- input consumed, output drained
        end
    end
    -- Whatever inflate could not consume yet (e.g. a split gzip header)
    -- is retained and prepended to the next chunk: `next_in` points
    -- into the caller's string, which may not outlive this call.
    if strm.avail_in > 0 then
        self.pending = ffi.string(strm.next_in, tonumber(strm.avail_in))
    else
        self.pending = ""
    end
    return true
end

--- Decompress one chunk of compressed input.
--- Returns the decompressed bytes (possibly empty, when the chunk only
--- filled internal buffers), or nil, err on corrupt input.
---@param chunk string compressed bytes
---@return string|nil decompressed bytes
---@return string|nil err
function InflateStream:push(chunk)
    if self.closed or self.dead then
        return nil, "zlib inflate stream is closed"
    end
    if self.ended then
        if #chunk == 0 then return "" end
        -- A new member may follow in a later chunk (concatenated gzip
        -- members): restart the stream instead of rejecting the data.
        -- Garbage after a zlib/raw stream errors out in inflate instead.
        local res = libz.inflateReset(self.strm)
        if res ~= Z_OK then
            self.dead = true
            self:close()
            return nil, streamErr(self.strm[0], res)
        end
        self.ended = false
    end
    local out = strbuf.new()
    local data = self.pending .. chunk
    if #data > 0 then
        local ok, err = inflate_in(self, ffi.cast("const Bytef*", data), #data, out)
        if not ok then
            self.dead = true
            self:close()
            return nil, err
        end
    end
    return tostring(out)
end

--- Finish the stream: drain any pending output and verify that the
--- compressed stream actually ended (a truncated stream is an error).
--- Closes the stream.
---@return string|nil remaining decompressed bytes
---@return string|nil err
function InflateStream:finish()
    if self.closed or self.dead then
        return nil, "zlib inflate stream is closed"
    end
    local out = strbuf.new()
    if not self.ended then
        -- No new input: inflate can only confirm STREAM_END if the
        -- final bytes were already consumed by push.
        local ok, err = inflate_in(self, ffi.cast("const Bytef*", self.pending), #self.pending, out)
        if not ok then
            self.dead = true
            self:close()
            return nil, err
        end
    end
    self:close()
    if not self.ended then
        return nil, "truncated compressed stream"
    end
    return tostring(out)
end

--- One-shot gzip decompression.
---@param data string gzipped bytes (multi-member gzip is supported)
---@param max_datalen integer|nil maximum decompressed size
---@return string|nil decompressed data
---@return string|nil err
function zlib.zlib_gzip_uncompress(data, max_datalen)
    local stream, err = zlib.zlib_inflate_stream(zlib.WINDOW_BITS.GZIP, max_datalen)
    if not stream then return nil, err end
    local body, perr = stream:push(data)
    if not body then return nil, perr end
    local tail, ferr = stream:finish()
    if not tail then return nil, ferr end
    if tail == "" then return body end
    return body .. tail
end

--- Wrap a sink (e.g. an ltn12 sink, as used by socket.http) so that
--- compressed chunks fed to it are inflated on the fly and the
--- decompressed bytes are forwarded to the wrapped sink. Feeding nil
--- finishes the stream: it fails if the input was truncated or corrupt.
--- Suitable as the `sink` of an HTTP request expecting a gzip (or zlib)
--- response body, so no whole-body buffering is needed.
---
--- When `window_bits` is omitted (defaulting to GZIP), a body that
--- does not start with the gzip magic (`0x1f 0x8b`) is passed through
--- unchanged instead of failing: servers may ignore
--- `Accept-Encoding: gzip` and reply in plain text. Up to the first
--- two bytes are buffered to make that call (a chunk may hold only
--- the first magic byte); the inflate stream is created lazily once
--- gzip data is confirmed, so no state is held in pass-through mode.
--- `max_size` also caps pass-through output. An explicit
--- `window_bits` -- including GZIP -- keeps the strict behaviour and
--- rejects non-gzip input.
---@param sink function downstream sink, called with decompressed chunks and finally nil
---@param window_bits integer|nil one of `zlib.WINDOW_BITS` (default GZIP)
---@param max_size integer|nil maximum total decompressed size
---@return function sink|nil
---@return string|nil err
function zlib.zlib_inflate_sink(sink, window_bits, max_size)
    local effective = window_bits or zlib.WINDOW_BITS.GZIP
    -- Only the omitted-window_bits default gets pass-through sniffing;
    -- an explicit GZIP (like any other explicit value) stays strict.
    local sniff = window_bits == nil
    local stream
    if not sniff then
        local err
        stream, err = zlib.zlib_inflate_stream(effective, max_size)
        if not stream then return nil, err end
    end
    local pending = "" -- bytes held back while sniffing for the gzip magic
    local passthrough = false
    local finished = false
    local total_out = 0 -- pass-through output, for max_size

    local function forward(data)
        if data == "" then return 1 end
        if passthrough then
            total_out = total_out + #data
            if max_size and total_out > max_size then
                return nil, "decompressed size exceeds limit (" .. tostring(max_size) .. ")"
            end
        end
        local ret, serr = sink(data)
        if not ret then return nil, serr end
        return 1
    end

    local function inflate_and_forward(data)
        local out, perr = stream:push(data)
        if not out then return nil, perr end
        local ret, ferr = forward(out)
        if not ret then
            stream:close()
            return nil, ferr
        end
        return 1
    end

    return function(chunk)
        if finished then
            return nil, "zlib inflate sink is already finished"
        end
        if chunk then
            if passthrough then
                return forward(chunk)
            end
            if stream then
                return inflate_and_forward(chunk)
            end
            -- Sniffing: decide only once two bytes are available.
            pending = pending .. chunk
            if #pending < 2 then return 1 end
            if pending:sub(1, 2) == "\x1f\x8b" then
                local err
                stream, err = zlib.zlib_inflate_stream(effective, max_size)
                if not stream then return nil, err end
                local data = pending
                pending = ""
                return inflate_and_forward(data)
            end
            passthrough = true
            local data = pending
            pending = ""
            return forward(data)
        end
        finished = true
        if passthrough then
            local ret, serr = sink(nil)
            if not ret then return nil, serr end
            return 1
        end
        if stream then
            local tail, ferr = stream:finish()
            if not tail then return nil, ferr end
            local ret, serr = forward(tail)
            if not ret then return nil, serr end
            ret, serr = sink(nil)
            if not ret then return nil, serr end
            return 1
        end
        -- Fewer than two bytes in total: cannot be gzip, pass through.
        passthrough = true
        local ret, serr = forward(pending)
        pending = ""
        if not ret then return nil, serr end
        ret, serr = sink(nil)
        if not ret then return nil, serr end
        return 1
    end
end

return zlib
