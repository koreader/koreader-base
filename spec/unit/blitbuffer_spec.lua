require("ffi_wrapper")

local Blitbuffer = require("ffi/blitbuffer")
local ffi = require("ffi")

describe("Blitbuffer unit tests", function()
    local W, H = 37, 29

    -- A buffer of the type with every byte set from a fixed pattern (seed: another pattern)
    local function patterned(bbtype, rotation, inverse, seed)
        local bb = Blitbuffer.new(W, H, bbtype)
        local p = ffi.cast("uint8_t *", bb.data)
        for i = 0, tonumber(bb.stride) * bb.h - 1 do
            p[i] = (i * 37 + (seed or 11)) % 256
        end
        bb:setRotation(rotation)
        bb:setInverse(inverse)
        return bb
    end

    local function bytes(bb)
        return ffi.string(bb.data, tonumber(bb.stride) * bb.h)
    end

    describe("Saturation transform", function()
        it("should preserve neutral saturation exactly", function()
            local bb = Blitbuffer.new(1, 1, Blitbuffer.TYPE_BBRGB24)
            bb:setPixel(0, 0, Blitbuffer.ColorRGB24(0x80, 0x40, 0x20))
            local original = bb:getPixel(0, 0)
            bb:adjustSaturation(1.0)
            assert.are.same(original, bb:getPixel(0, 0))
        end)

        it("should desaturate and saturate color pixels", function()
            local bb = Blitbuffer.new(1, 1, Blitbuffer.TYPE_BBRGB32)
            local original = Blitbuffer.ColorRGB32(0xE0, 0x40, 0x20, 0x7F)
            bb:setPixel(0, 0, original)
            local original_spread = math.max(original.r, original.g, original.b) - math.min(original.r, original.g, original.b)

            bb:adjustSaturation(0.2)
            local desaturated = bb:getPixel(0, 0)
            local desaturated_spread = math.max(desaturated.r, desaturated.g, desaturated.b) - math.min(desaturated.r, desaturated.g, desaturated.b)
            assert.is_true(desaturated_spread < original_spread)
            assert.are.equal(original.alpha, desaturated.alpha)

            bb:setPixel(0, 0, original)
            bb:adjustSaturation(2.0)
            local saturated = bb:getPixel(0, 0)
            local saturated_spread = math.max(saturated.r, saturated.g, saturated.b) - math.min(saturated.r, saturated.g, saturated.b)
            assert.is_true(saturated_spread > original_spread)
            assert.are.equal(original.alpha, saturated.alpha)
        end)

        it("should ignore grayscale buffers", function()
            local bb = Blitbuffer.new(1, 1, Blitbuffer.TYPE_BB8)
            bb:fill(Blitbuffer.Color8(0xAA))
            bb:adjustSaturation(0.2)
            assert.are.equal(0xAA, bb:getPixel(0, 0).a)
        end)

        it("should work correctly on rotated buffers", function()
            local width, height = 4, 8
            local original_color = Blitbuffer.ColorRGB32(0xE0, 0x40, 0x20, 0xFF)
            local original_spread = math.max(original_color.r, original_color.g, original_color.b)
                                  - math.min(original_color.r, original_color.g, original_color.b)

            for rotation = 0, 3 do
                local bb = Blitbuffer.new(width, height, Blitbuffer.TYPE_BBRGB32)
                bb:setRotation(rotation)

                local w = rotation % 2 == 1 and height or width
                local h = rotation % 2 == 1 and width or height

                for y = 0, h - 1 do
                    for x = 0, w - 1 do
                        bb:setPixel(x, y, original_color)
                    end
                end

                bb:adjustSaturation(0.2)

                for y = 0, h - 1 do
                    for x = 0, w - 1 do
                        local px = bb:getPixel(x, y)
                        local spread = math.max(px.r, px.g, px.b)
                                     - math.min(px.r, px.g, px.b)
                        assert.is_true(spread < original_spread,
                            string.format("rotation=%d pixel(%d,%d) spread %d not < %d",
                                          rotation, x, y, spread, original_spread))
                    end
                end

                for y = 0, h - 1 do
                    for x = 0, w - 1 do
                        bb:setPixel(x, y, original_color)
                    end
                end

                bb:adjustSaturation(2.0)

                for y = 0, h - 1 do
                    for x = 0, w - 1 do
                        local px = bb:getPixel(x, y)
                        local spread = math.max(px.r, px.g, px.b)
                                     - math.min(px.r, px.g, px.b)
                        assert.is_true(spread > original_spread,
                            string.format("rotation=%d pixel(%d,%d) spread %d not > %d",
                                          rotation, x, y, spread, original_spread))
                    end
                end
            end
        end)
    end)

    describe("Color conversion", function()
        -- 0xFF = 0b11111111
        -- 0xAA = 0b10101010
        -- 0x55 = 0b01010101
        local cRGB32 = Blitbuffer.ColorRGB32(0xFF, 0xAA, 0x55, 0x00)
        local cRGB24 = Blitbuffer.ColorRGB24(0xFF, 0xAA, 0x55) -- luacheck: ignore 211
        local cRGB24_32 = cRGB32:getColorRGB24() -- luacheck: ignore 211

        local whiteRGB32 = Blitbuffer.ColorRGB32(0xFF, 0xFF, 0xFF, 0x00)
        local whiteRGB32a = Blitbuffer.ColorRGB32(0xFF, 0xFF, 0xFF, 0xFF)
        local whiteRGB24 = Blitbuffer.ColorRGB24(0xFF, 0xFF, 0xFF)
        local whiteRGB16 = Blitbuffer.ColorRGB16(0xFFFF)
        local whiteBB8A = Blitbuffer.Color8A(0xFF, 0x00)
        local whiteBB8Aa = Blitbuffer.Color8A(0xFF, 0xFF)
        local whiteBB8 = Blitbuffer.Color8(0xFF)
        local whiteBB4L= Blitbuffer.Color4L(0x0F)
        local whiteBB4U= Blitbuffer.Color4U(0xF0)
        local blackRGB32 = Blitbuffer.ColorRGB32(0x00, 0x00, 0x00, 0x00)
        local blackRGB32a = Blitbuffer.ColorRGB32(0x00, 0x00, 0x00, 0xFF)
        local blackRGB24 = Blitbuffer.ColorRGB24(0x00, 0x00, 0x00)
        local blackRGB16 = Blitbuffer.ColorRGB16(0x0000)
        local blackBB8A = Blitbuffer.Color8A(0x00, 0x00)
        local blackBB8Aa = Blitbuffer.Color8A(0x00, 0xFF)
        local blackBB8 = Blitbuffer.Color8(0x00)
        local blackBB4L= Blitbuffer.Color4L(0x00)
        local blackBB4U= Blitbuffer.Color4U(0x00)

        it("should convert RGB32 to RGB16", function()
            local c16_32 = cRGB32:getColorRGB16()
            assert.are.equals(0xFD4A, c16_32.v)
            assert.are.equal(c16_32:getR(), 0xFF) -- 0b11111 111
            assert.are.equal(c16_32:getG(), 0xAA) -- 0b101010 10
            assert.are.equal(c16_32:getB(), 0x52) -- 0b01010 010
        end)

        it("should convert RGB32 to gray8", function()
            local c8_32 = cRGB32:getColor8()
            assert.are.equals(0xB9, c8_32.a)
        end)

        it("should convert RGB32 to gray4 (lower nibble)", function()
            local c4l_32 = cRGB32:getColor4L()
            assert.are.equals(0x0B, c4l_32.a)
        end)

        it("should convert RGB32 to gray4 (upper nibble)", function()
            local c4u_32 = cRGB32:getColor4U()
            assert.are.equals(0xB0, c4u_32.a)
        end)

        describe("should have pure white stay pure white when converting", function()
            it("from RGB32 with alpha 0x00", function()
                assert.True(whiteRGB32:getColorRGB32() == whiteRGB32)
                assert.True(whiteRGB32:getColorRGB24() == whiteRGB24)
                assert.True(whiteRGB32:getColorRGB16() == whiteRGB16)
                assert.True(whiteRGB32:getColor8()  == whiteBB8)
                assert.True(whiteRGB32:getColor8A() == whiteBB8A)
                assert.True(whiteRGB32:getColor4L() == whiteBB4L)
                assert.True(whiteRGB32:getColor4U() == whiteBB4U)
            end)
            it("from RGB32 with alpha 0xFF", function()
                assert.True(whiteRGB32a:getColorRGB32() == whiteRGB32a)
                assert.True(whiteRGB32a:getColorRGB24() == whiteRGB24)
                assert.True(whiteRGB32a:getColorRGB16() == whiteRGB16)
                assert.True(whiteRGB32a:getColor8()  == whiteBB8)
                assert.True(whiteRGB32a:getColor8A() == whiteBB8Aa)
                assert.True(whiteRGB32a:getColor4L() == whiteBB4L)
                assert.True(whiteRGB32a:getColor4U() == whiteBB4U)
            end)
            it("from RGB24", function()
                assert.True(whiteRGB24:getColorRGB32() == whiteRGB32a)
                assert.True(whiteRGB24:getColorRGB24() == whiteRGB24)
                assert.True(whiteRGB24:getColorRGB16() == whiteRGB16)
                assert.True(whiteRGB24:getColor8()  == whiteBB8)
                assert.True(whiteRGB24:getColor8A() == whiteBB8Aa)
                assert.True(whiteRGB24:getColor4L() == whiteBB4L)
                assert.True(whiteRGB24:getColor4U() == whiteBB4U)
            end)
            it("from RGB16", function()
                assert.True(whiteRGB16:getColorRGB32() == whiteRGB32a)
                assert.True(whiteRGB16:getColorRGB24() == whiteRGB24)
                assert.True(whiteRGB16:getColorRGB16() == whiteRGB16)
                assert.True(whiteRGB16:getColor8()  == whiteBB8)
                assert.True(whiteRGB16:getColor8A() == whiteBB8Aa)
                assert.True(whiteRGB16:getColor4L() == whiteBB4L)
                assert.True(whiteRGB16:getColor4U() == whiteBB4U)
            end)
            it("from BB8A with alpha 0x00", function()
                assert.True(whiteBB8A:getColorRGB32() == whiteRGB32)
                assert.True(whiteBB8A:getColorRGB24() == whiteRGB24)
                assert.True(whiteBB8A:getColorRGB16() == whiteRGB16)
                assert.True(whiteBB8A:getColor8()  == whiteBB8)
                assert.True(whiteBB8A:getColor8A() == whiteBB8A)
                assert.True(whiteBB8A:getColor4L() == whiteBB4L)
                assert.True(whiteBB8A:getColor4U() == whiteBB4U)
            end)
            it("from BB8A with alpha 0xFF", function()
                assert.True(whiteBB8Aa:getColorRGB32() == whiteRGB32a)
                assert.True(whiteBB8Aa:getColorRGB24() == whiteRGB24)
                assert.True(whiteBB8Aa:getColorRGB16() == whiteRGB16)
                assert.True(whiteBB8Aa:getColor8()  == whiteBB8)
                assert.True(whiteBB8Aa:getColor8A() == whiteBB8Aa)
                assert.True(whiteBB8Aa:getColor4L() == whiteBB4L)
                assert.True(whiteBB8Aa:getColor4U() == whiteBB4U)
            end)
            it("from BB8", function()
                assert.True(whiteBB8:getColorRGB32() == whiteRGB32a)
                assert.True(whiteBB8:getColorRGB24() == whiteRGB24)
                assert.True(whiteBB8:getColorRGB16() == whiteRGB16)
                assert.True(whiteBB8:getColor8()  == whiteBB8)
                assert.True(whiteBB8:getColor8A() == whiteBB8Aa)
                assert.True(whiteBB8:getColor4L() == whiteBB4L)
                assert.True(whiteBB8:getColor4U() == whiteBB4U)
            end)
            it("from BB4L", function()
                assert.True(whiteBB4L:getColorRGB32() == whiteRGB32a)
                assert.True(whiteBB4L:getColorRGB24() == whiteRGB24)
                assert.True(whiteBB4L:getColorRGB16() == whiteRGB16)
                assert.True(whiteBB4L:getColor8()  == whiteBB8)
                assert.True(whiteBB4L:getColor8A() == whiteBB8Aa)
                assert.True(whiteBB4L:getColor4L() == whiteBB4L)
                assert.True(whiteBB4L:getColor4U() == whiteBB4U)
            end)
            it("from BB4U", function()
                assert.True(whiteBB4U:getColorRGB32() == whiteRGB32a)
                assert.True(whiteBB4U:getColorRGB24() == whiteRGB24)
                assert.True(whiteBB4U:getColorRGB16() == whiteRGB16)
                assert.True(whiteBB4U:getColor8()  == whiteBB8)
                assert.True(whiteBB4U:getColor8A() == whiteBB8Aa)
                assert.True(whiteBB4U:getColor4U() == whiteBB4U)
                assert.True(whiteBB4U:getColor4U() == whiteBB4U)
            end)
        end)

        describe("should have pure black stay pure black when converting", function()
            it("from RGB32 with alpha 0x00", function()
                assert.True(blackRGB32:getColorRGB32() == blackRGB32)
                assert.True(blackRGB32:getColorRGB24() == blackRGB24)
                assert.True(blackRGB32:getColorRGB16() == blackRGB16)
                assert.True(blackRGB32:getColor8()  == blackBB8)
                assert.True(blackRGB32:getColor8A() == blackBB8A)
                assert.True(blackRGB32:getColor4L() == blackBB4L)
                assert.True(blackRGB32:getColor4U() == blackBB4U)
            end)
            it("from RGB32 with alpha 0xFF", function()
                assert.True(blackRGB32a:getColorRGB32() == blackRGB32a)
                assert.True(blackRGB32a:getColorRGB24() == blackRGB24)
                assert.True(blackRGB32a:getColorRGB16() == blackRGB16)
                assert.True(blackRGB32a:getColor8()  == blackBB8)
                assert.True(blackRGB32a:getColor8A() == blackBB8Aa)
                assert.True(blackRGB32a:getColor4L() == blackBB4L)
                assert.True(blackRGB32a:getColor4U() == blackBB4U)
            end)
            it("from RGB24", function()
                assert.True(blackRGB24:getColorRGB32() == blackRGB32a)
                assert.True(blackRGB24:getColorRGB24() == blackRGB24)
                assert.True(blackRGB24:getColorRGB16() == blackRGB16)
                assert.True(blackRGB24:getColor8()  == blackBB8)
                assert.True(blackRGB24:getColor8A() == blackBB8Aa)
                assert.True(blackRGB24:getColor4L() == blackBB4L)
                assert.True(blackRGB24:getColor4U() == blackBB4U)
            end)
            it("from RGB16", function()
                assert.True(blackRGB16:getColorRGB32() == blackRGB32a)
                assert.True(blackRGB16:getColorRGB24() == blackRGB24)
                assert.True(blackRGB16:getColorRGB16() == blackRGB16)
                assert.True(blackRGB16:getColor8()  == blackBB8)
                assert.True(blackRGB16:getColor8A() == blackBB8Aa)
                assert.True(blackRGB16:getColor4L() == blackBB4L)
                assert.True(blackRGB16:getColor4U() == blackBB4U)
            end)
            it("from BB8A", function()
                assert.True(blackBB8A:getColorRGB32() == blackRGB32)
                assert.True(blackBB8A:getColorRGB24() == blackRGB24)
                assert.True(blackBB8A:getColorRGB16() == blackRGB16)
                assert.True(blackBB8A:getColor8()  == blackBB8)
                assert.True(blackBB8A:getColor8A() == blackBB8A)
                assert.True(blackBB8A:getColor4L() == blackBB4L)
                assert.True(blackBB8A:getColor4U() == blackBB4U)
            end)
            it("from BB8", function()
                assert.True(blackBB8:getColorRGB32() == blackRGB32a)
                assert.True(blackBB8:getColorRGB24() == blackRGB24)
                assert.True(blackBB8:getColorRGB16() == blackRGB16)
                assert.True(blackBB8:getColor8()  == blackBB8)
                assert.True(blackBB8:getColor8A() == blackBB8Aa)
                assert.True(blackBB8:getColor4L() == blackBB4L)
                assert.True(blackBB8:getColor4U() == blackBB4U)
            end)
            it("from BB4L", function()
                assert.True(blackBB4L:getColorRGB32() == blackRGB32a)
                assert.True(blackBB4L:getColorRGB24() == blackRGB24)
                assert.True(blackBB4L:getColorRGB16() == blackRGB16)
                assert.True(blackBB4L:getColor8()  == blackBB8)
                assert.True(blackBB4L:getColor8A() == blackBB8Aa)
                assert.True(blackBB4L:getColor4L() == blackBB4L)
                assert.True(blackBB4L:getColor4U() == blackBB4U)
            end)
            it("from BB4U", function()
                assert.True(blackBB4U:getColorRGB32() == blackRGB32a)
                assert.True(blackBB4U:getColorRGB24() == blackRGB24)
                assert.True(blackBB4U:getColorRGB16() == blackRGB16)
                assert.True(blackBB4U:getColor8()  == blackBB8)
                assert.True(blackBB4U:getColor8A() == blackBB8Aa)
                assert.True(blackBB4U:getColor4U() == blackBB4U)
                assert.True(blackBB4U:getColor4U() == blackBB4U)
            end)
        end)

        describe("should have non-pure white stay non-pure white when converting", function()
            it("from RGB32", function()
                assert.True(Blitbuffer.ColorRGB32(0xFF, 0xFF, 0xFE, 0x00):getColorRGB32() ~= whiteRGB32)
                assert.True(Blitbuffer.ColorRGB32(0xFF, 0xFE, 0xFF, 0x00):getColorRGB32() ~= whiteRGB32)
                assert.True(Blitbuffer.ColorRGB32(0xFE, 0xFF, 0xFF, 0x00):getColorRGB32() ~= whiteRGB32)
                assert.True(Blitbuffer.ColorRGB32(0xFF, 0xFF, 0xFE, 0x00):getColorRGB24() ~= whiteRGB24)
                assert.True(Blitbuffer.ColorRGB32(0xFF, 0xFE, 0xFF, 0x00):getColorRGB24() ~= whiteRGB24)
                assert.True(Blitbuffer.ColorRGB32(0xFE, 0xFF, 0xFF, 0x00):getColorRGB24() ~= whiteRGB24)
                -- These ones do fail and may (or not) need fixing (the simple conversion
                -- method take the most significant bits, so it misses the one we change)
                -- assert.True(Blitbuffer.ColorRGB32(0xFF, 0xFF, 0xFE, 0x00):getColorRGB16() ~= whiteRGB16)
                -- assert.True(Blitbuffer.ColorRGB32(0xFF, 0xFE, 0xFF, 0x00):getColorRGB16() ~= whiteRGB16)
                -- assert.True(Blitbuffer.ColorRGB32(0xFE, 0xFF, 0xFF, 0x00):getColorRGB16() ~= whiteRGB16)
                assert.True(Blitbuffer.ColorRGB32(0xFF, 0xFF, 0xFE, 0x00):getColor8() ~= whiteBB8)
                assert.True(Blitbuffer.ColorRGB32(0xFF, 0xFE, 0xFF, 0x00):getColor8() ~= whiteBB8)
                assert.True(Blitbuffer.ColorRGB32(0xFE, 0xFF, 0xFF, 0x00):getColor8() ~= whiteBB8)
                assert.True(Blitbuffer.ColorRGB32(0xFF, 0xFF, 0xFE, 0xFF):getColor8A() ~= whiteBB8A)
                assert.True(Blitbuffer.ColorRGB32(0xFF, 0xFE, 0xFF, 0xFF):getColor8A() ~= whiteBB8A)
                assert.True(Blitbuffer.ColorRGB32(0xFE, 0xFF, 0xFF, 0xFF):getColor8A() ~= whiteBB8A)
            end)

            -- RGB24 should use the same rules than RGB32, no need to check

            it("from RGB16", function()
                -- hex((31<<11)+(63<<5)+31) = '0xffff' = pure white
                -- hex((30<<11)+(63<<5)+31) = '0xf7ff'
                -- hex((31<<11)+(62<<5)+31) = '0xffdf'
                -- hex((31<<11)+(63<<5)+30) = '0xfffe'
                assert.True(Blitbuffer.ColorRGB16(0xF7FF):getColorRGB16() ~= whiteRGB16)
                assert.True(Blitbuffer.ColorRGB16(0xFFDF):getColorRGB16() ~= whiteRGB16)
                assert.True(Blitbuffer.ColorRGB16(0xFFFE):getColorRGB16() ~= whiteRGB16)
                assert.True(Blitbuffer.ColorRGB16(0xF7FF):getColorRGB24() ~= whiteRGB24)
                assert.True(Blitbuffer.ColorRGB16(0xFFDF):getColorRGB24() ~= whiteRGB24)
                assert.True(Blitbuffer.ColorRGB16(0xFFFE):getColorRGB24() ~= whiteRGB24)
                assert.True(Blitbuffer.ColorRGB16(0xF7FF):getColorRGB16() ~= whiteRGB16)
                assert.True(Blitbuffer.ColorRGB16(0xFFDF):getColorRGB16() ~= whiteRGB16)
                assert.True(Blitbuffer.ColorRGB16(0xFFFE):getColorRGB16() ~= whiteRGB16)
                assert.True(Blitbuffer.ColorRGB16(0xF7FF):getColor8() ~= whiteBB8)
                assert.True(Blitbuffer.ColorRGB16(0xFFDF):getColor8() ~= whiteBB8)
                assert.True(Blitbuffer.ColorRGB16(0xFFFE):getColor8() ~= whiteBB8)
                assert.True(Blitbuffer.ColorRGB16(0xF7FF):getColor8A() ~= whiteBB8A)
                assert.True(Blitbuffer.ColorRGB16(0xFFDF):getColor8A() ~= whiteBB8A)
                assert.True(Blitbuffer.ColorRGB16(0xFFFE):getColor8A() ~= whiteBB8A)
            end)

            it("from BB8", function()
                assert.True(Blitbuffer.Color8(0xFE):getColorRGB32() ~= whiteRGB32a)
                assert.True(Blitbuffer.Color8(0xFE):getColorRGB24() ~= whiteRGB24)
                -- This one does fail and may (or not) need fixing (the simple conversion method
                -- does some rshift then lshift, the bit we changed is lost in the process)
                -- assert.True(Blitbuffer.Color8(0xFE):getColorRGB16() ~= whiteRGB16)
                assert.True(Blitbuffer.Color8(0xFE):getColor8()  ~= whiteBB8)
                assert.True(Blitbuffer.Color8(0xFE):getColor8A() ~= whiteBB8A)
            end)
        end)
    end)

    describe("basic BB API", function()
        it("should create new buffer with correct width and length", function()
            local bb = Blitbuffer.new(100, 200)
            assert.are_not.equals(bb, nil)
            assert.are.equals(bb:getWidth(), 100)
            assert.are.equals(bb:getHeight(), 200)
        end)

        it("should set pixel correctly", function()
            local bb = Blitbuffer.new(800, 600, Blitbuffer.TYPE_BB4)
            local test_x = 15
            local test_y = 20
            local new_c = Blitbuffer.Color4(2)
            assert.are_not.equals(bb:getPixel(test_x, test_y)['a'], new_c['a'])
            bb:setPixel(test_x, test_y, new_c)
            assert.are.equals(bb:getPixel(test_x, test_y)['a'], new_c['a'])
        end)

        it("should paint a large anti-aliased rounded corner", function()
            local bb = Blitbuffer.new(256, 256, Blitbuffer.TYPE_BB8)
            bb:fill(Blitbuffer.Color8(0xFF))

            bb:paintRoundedCorner(31, 31, 137, 137, 4, 68, Blitbuffer.Color8(0), true)

            assert.are.equal(0, bb:getPixel(31, 99).a)
        end)

        it("should keep the alpha of the color when painting a rect on BB8A", function()
            local bb = Blitbuffer.new(20, 10, Blitbuffer.TYPE_BB8A)
            bb:fill(Blitbuffer.COLOR_WHITE)

            -- Scanline per scanline
            bb:paintRectRGB32(3, 2, 5, 4, Blitbuffer.ColorRGB32(0, 0, 0, 0x80))
            assert.True(bb:getPixel(4, 3) == Blitbuffer.Color8A(0, 0x80))
            assert.True(bb:getPixel(2, 2) == Blitbuffer.Color8A(0xFF, 0xFF))

            -- Full width
            bb:paintRectRGB32(0, 0, 20, 10, Blitbuffer.ColorRGB32(0, 0, 0, 0))
            assert.True(bb:getPixel(4, 3) == Blitbuffer.Color8A(0, 0))
        end)

        it("should do color comparison correctly", function()
            assert.True(Blitbuffer.Color4(122) == Blitbuffer.Color4(122))
            assert.True(Blitbuffer.Color4L(122) == Blitbuffer.Color4L(122))
            assert.True(Blitbuffer.Color4U(123) == Blitbuffer.Color4U(123))
            assert.True(Blitbuffer.Color8(127) == Blitbuffer.Color8(127))
            assert.True(Blitbuffer.ColorRGB24(128, 125, 123) ==
                        Blitbuffer.ColorRGB24(128, 125, 123))
            assert.True(Blitbuffer.ColorRGB32(128, 120, 123, 1) ==
                        Blitbuffer.ColorRGB32(128, 120, 123, 1))
        end)

        it("should do color comparison with conversion correctly", function()
            assert.True(Blitbuffer.Color8(127) ==
                        Blitbuffer.ColorRGB24(127, 127, 127))
            assert.True(Blitbuffer.Color8A(127, 100) ==
                        Blitbuffer.ColorRGB32(127, 127, 127, 100))
        end)

        it("should do color blending correctly", function()
            -- opaque
            local c = Blitbuffer.Color8(100)
            c:blend(Blitbuffer.Color8(200))
            assert.True(c == Blitbuffer.Color8(200))
            c = Blitbuffer.Color4U(0)
            c:blend(Blitbuffer.Color4U(4))
            assert.True(c == Blitbuffer.Color4U(4))
            c = Blitbuffer.Color4L(10)
            c:blend(Blitbuffer.Color4L(0))
            assert.True(c == Blitbuffer.Color4L(0))
            -- alpha
            c = Blitbuffer.Color8(100)
            c:blend(Blitbuffer.Color8A(200, 127))
            assert.True(c == Blitbuffer.Color8(150))
            c = Blitbuffer.ColorRGB32(50, 100, 200, 255)
            c:blend(Blitbuffer.ColorRGB32(200, 127, 50, 127))
            assert.True(c == Blitbuffer.ColorRGB32(125, 113, 125, 255))
            -- premultiplied alpha
            c = Blitbuffer.Color8(100)
            c:pmulblend(Blitbuffer.Color8A(100, 127))
            assert.True(c == Blitbuffer.Color8(150))
            c = Blitbuffer.ColorRGB32(50, 100, 200, 255)
            c:pmulblend(Blitbuffer.ColorRGB32(100, 63, 25, 127))
            assert.True(c == Blitbuffer.ColorRGB32(125, 113, 125, 255))
        end)

        it("should scale blitbuffer correctly", function()
            local bb = Blitbuffer.new(100, 100, Blitbuffer.TYPE_BBRGB24)
            local test_c1 = Blitbuffer.ColorRGB24(255, 128, 0)
            local test_c2 = Blitbuffer.ColorRGB24(128, 128, 0)
            local test_c3 = Blitbuffer.ColorRGB24(0, 128, 0)
            bb:setPixel(0, 0, test_c1)
            bb:setPixel(1, 0, test_c2)
            bb:setPixel(2, 0, test_c3)

            local scaled_bb = bb:scale(200, 200)
            assert.are.equals(scaled_bb:getWidth(), 200)
            assert.are.equals(scaled_bb:getHeight(), 200)
            assert.True(test_c1 == scaled_bb:getPixel(0, 0))
            assert.True(test_c1 == scaled_bb:getPixel(0, 1))
            assert.True(test_c1 == scaled_bb:getPixel(1, 0))
            assert.True(test_c1 == scaled_bb:getPixel(1, 1))

            assert.True(test_c2 == scaled_bb:getPixel(2, 0))
            assert.True(test_c2 == scaled_bb:getPixel(3, 0))
            assert.True(test_c2 == scaled_bb:getPixel(2, 1))
            assert.True(test_c2 == scaled_bb:getPixel(3, 1))

            scaled_bb = bb:scale(50, 50)
            assert.are.equals(scaled_bb:getWidth(), 50)
            assert.are.equals(scaled_bb:getHeight(), 50)

            assert.True(test_c1 == scaled_bb:getPixel(0, 0))
            assert.True(test_c3 == scaled_bb:getPixel(1, 0))
        end)

        it("should blit correctly", function()
            local bb1 = Blitbuffer.new(100, 100, Blitbuffer.TYPE_BBRGB24)
            local test_c1 = Blitbuffer.ColorRGB24(255, 128, 0)
            local test_c2 = Blitbuffer.ColorRGB24(128, 128, 0)
            local test_c3 = Blitbuffer.ColorRGB24(0, 128, 0)
            bb1:setPixel(0, 0, test_c1)
            bb1:setPixel(1, 0, test_c2)
            bb1:setPixel(2, 0, test_c3)
            assert.True(test_c1 == bb1:getPixel(0, 0))
            assert.True(test_c2 == bb1:getPixel(1, 0))
            assert.True(test_c3 == bb1:getPixel(2, 0))

            local test_c4 = Blitbuffer.ColorRGB24(0, 0, 0)
            local bb2 = Blitbuffer.new(100, 100, Blitbuffer.TYPE_BBRGB24)
            assert.True(test_c4 == bb2:getPixel(0, 0))
            assert.True(test_c4 == bb2:getPixel(1, 0))
            assert.True(test_c4 == bb2:getPixel(2, 0))

            bb2:addblitFrom(bb1, 0, 0, 0, 0, 100, 100, 1)
            assert.True(test_c1 == bb2:getPixel(0, 0))
            assert.True(test_c2 == bb2:getPixel(1, 0))
            assert.True(test_c3 == bb2:getPixel(2, 0))
        end)

    end)

    describe("BB rotation functionality", function()
        it("should get physical rect in all rotation modes", function()
            local bb = Blitbuffer.new(600, 800)
            bb:setRotation(0)
            assert.are_same({50, 100, 150, 200}, {bb:getPhysicalRect(50, 100, 150, 200)})
            bb:setRotation(1)
            assert.are_same({50, 100, 150, 200}, {bb:getPhysicalRect(100, 400, 200, 150)})
            bb:setRotation(2)
            assert.are_same({50, 100, 150, 200}, {bb:getPhysicalRect(400, 500, 150, 200)})
            bb:setRotation(3)
            assert.are_same({50, 100, 150, 200}, {bb:getPhysicalRect(500, 50, 200, 150)})
        end)

        it("should set pixel in all rotation modes", function()
            local width, height = 10, 20
            for rotation = 0, 3 do
                local bb = Blitbuffer.new(width, height)
                bb:setRotation(rotation)
                local w = rotation%2 == 1 and height or width
                local h = rotation%2 == 1 and width or height
                for i = 0, (h - 1) do
                    for j = 0, (w - 1) do
                        local color = Blitbuffer.Color4(2)
                        assert.are_not_same(color.a, bb:getPixel(j, i):getColor4L().a)
                        bb:setPixel(j, i, color)
                        assert.are_same(color.a, bb:getPixel(j, i):getColor4L().a)
                    end
                end
            end
        end)
    end)
    describe("blitFrom with exactly one inverted buffer", function()
        it("should invert BB8 pixels", function()
            local src = Blitbuffer.new(4, 4, Blitbuffer.TYPE_BB8)
            src:setPixel(1, 2, Blitbuffer.Color8(0x30))
            local dst = Blitbuffer.new(4, 4, Blitbuffer.TYPE_BB8)
            dst:setInverse(1)
            dst:blitFrom(src)
            dst:setInverse(0)
            assert.are.equal(0xCF, dst:getPixel(1, 2).a)
            assert.are.equal(0xFF, dst:getPixel(0, 0).a)
        end)

        it("should invert BBRGB32 pixels and keep alpha", function()
            local src = Blitbuffer.new(4, 4, Blitbuffer.TYPE_BBRGB32)
            src:setPixel(1, 2, Blitbuffer.ColorRGB32(0x10, 0x20, 0x30, 0x80))
            local dst = Blitbuffer.new(4, 4, Blitbuffer.TYPE_BBRGB32)
            dst:setInverse(1)
            dst:blitFrom(src)
            dst:setInverse(0)
            local c = dst:getPixel(1, 2)
            assert.are.same({0xEF, 0xDF, 0xCF, 0x80}, {c.r, c.g, c.b, c.alpha})
        end)

        it("should handle an inverted source and a rotated destination", function()
            local src = Blitbuffer.new(4, 4, Blitbuffer.TYPE_BB8)
            src:setPixel(1, 2, Blitbuffer.Color8(0x30))
            src:setInverse(1)
            for rotation = 0, 3 do
                local dst = Blitbuffer.new(4, 4, Blitbuffer.TYPE_BB8)
                dst:setRotation(rotation)
                dst:blitFrom(src)
                assert.are.equal(0xCF, dst:getPixel(1, 2).a)
                assert.are.equal(0xFF, dst:getPixel(0, 0).a)
            end
        end)

        it("should invert every pixel of a padded destination", function()
            local src = Blitbuffer.new(4, 2, Blitbuffer.TYPE_BB8)
            local dst = Blitbuffer.new(4, 2, Blitbuffer.TYPE_BB8, nil, 6, 4)
            dst:setInverse(1)
            dst:blitFrom(src)
            dst:setInverse(0)
            for y = 0, 1 do
                for x = 0, 3 do
                    assert.are.equal(0xFF, dst:getPixel(x, y).a)
                end
            end
        end)

        it("should stay within a full-width viewport", function()
            local src = Blitbuffer.new(4, 2, Blitbuffer.TYPE_BB8)
            local dst = Blitbuffer.new(6, 4, Blitbuffer.TYPE_BB8)
            local viewport = dst:viewport(0, 1, 4, 2)
            viewport:setInverse(1)
            viewport:blitFrom(src)
            assert.are.equal(0xFF, dst:getPixel(3, 2).a)
            assert.are.equal(0x00, dst:getPixel(4, 1).a)
            assert.are.equal(0x00, dst:getPixel(0, 3).a)
        end)
        it("should invert BBRGB24 pixels in both directions (full and partial width)", function()
            local orig_cbb = Blitbuffer:getUseCBB()
            for _, use_cbb in ipairs({ orig_cbb, false }) do
                Blitbuffer:setUseCBB(use_cbb)
                for _, invert_src in ipairs({ false, true }) do
                    -- Full-width blit
                    local src = Blitbuffer.new(4, 4, Blitbuffer.TYPE_BBRGB24)
                    src:setPixel(1, 2, Blitbuffer.ColorRGB24(0x10, 0x20, 0x30))
                    src:setPixel(3, 2, Blitbuffer.ColorRGB24(0x40, 0x50, 0x60))
                    local dst = Blitbuffer.new(4, 4, Blitbuffer.TYPE_BBRGB24)
                    if invert_src then
                        src:setInverse(1)
                    else
                        dst:setInverse(1)
                    end
                    dst:blitFrom(src)
                    dst:setInverse(0)
                    local c1 = dst:getPixel(1, 2)
                    local c2 = dst:getPixel(3, 2)
                    local c0 = dst:getPixel(0, 0)
                    assert.are.same({0xEF, 0xDF, 0xCF}, {c1.r, c1.g, c1.b})
                    assert.are.same({0xBF, 0xAF, 0x9F}, {c2.r, c2.g, c2.b})
                    assert.are.same({0xFF, 0xFF, 0xFF}, {c0.r, c0.g, c0.b})

                    -- Partial-width blit (checks all 3 bytes of the right-edge pixel)
                    local p_src = Blitbuffer.new(4, 4, Blitbuffer.TYPE_BBRGB24)
                    p_src:setPixel(1, 0, Blitbuffer.ColorRGB24(0x11, 0x22, 0x33))
                    local p_dst = Blitbuffer.new(4, 4, Blitbuffer.TYPE_BBRGB24)
                    if invert_src then
                        p_src:setInverse(1)
                    else
                        p_dst:setInverse(1)
                    end
                    p_dst:blitFrom(p_src, 1, 1, 0, 0, 2, 2)
                    p_dst:setInverse(0)
                    local edge = p_dst:getPixel(2, 1)
                    local inside = p_dst:getPixel(1, 1)
                    local outside = p_dst:getPixel(3, 1)
                    assert.are.same({0xEE, 0xDD, 0xCC}, {edge.r, edge.g, edge.b})
                    assert.are.same({0xFF, 0xFF, 0xFF}, {inside.r, inside.g, inside.b})
                    assert.are.same({0x00, 0x00, 0x00}, {outside.r, outside.g, outside.b})
                end
            end
            Blitbuffer:setUseCBB(orig_cbb)
        end)

        it("should invert every BBRGB24 pixel of a padded destination", function()
            local orig_cbb = Blitbuffer:getUseCBB()
            for _, use_cbb in ipairs({ orig_cbb, false }) do
                Blitbuffer:setUseCBB(use_cbb)
                for _, invert_src in ipairs({ false, true }) do
                    for _, padded_src in ipairs({ false, true }) do
                        local src = padded_src and Blitbuffer.new(4, 2, Blitbuffer.TYPE_BBRGB24, nil, 15, 5)
                            or Blitbuffer.new(4, 2, Blitbuffer.TYPE_BBRGB24)
                        local dst = Blitbuffer.new(4, 2, Blitbuffer.TYPE_BBRGB24, nil, 15, 5)
                        if invert_src then
                            src:setInverse(1)
                        else
                            dst:setInverse(1)
                        end
                        dst:blitFrom(src)
                        dst:setInverse(0)
                        for y = 0, 1 do
                            for x = 0, 3 do
                                local c = dst:getPixel(x, y)
                                assert.are.same({0xFF, 0xFF, 0xFF}, {c.r, c.g, c.b})
                            end
                        end
                    end
                end
            end
            Blitbuffer:setUseCBB(orig_cbb)
        end)

        it("should stay within a full-width BBRGB24 viewport (including 1px wide)", function()
            local orig_cbb = Blitbuffer:getUseCBB()
            for _, use_cbb in ipairs({ orig_cbb, false }) do
                Blitbuffer:setUseCBB(use_cbb)
                for _, invert_src in ipairs({ false, true }) do
                    local src = Blitbuffer.new(4, 2, Blitbuffer.TYPE_BBRGB24)
                    local dst = Blitbuffer.new(6, 4, Blitbuffer.TYPE_BBRGB24)
                    local viewport = dst:viewport(0, 1, 4, 2)
                    if invert_src then
                        src:setInverse(1)
                    else
                        viewport:setInverse(1)
                    end
                    viewport:blitFrom(src)
                    local inside = dst:getPixel(3, 2)
                    local right_outside = dst:getPixel(4, 1)
                    local bottom_outside = dst:getPixel(0, 3)
                    assert.are.same({0xFF, 0xFF, 0xFF}, {inside.r, inside.g, inside.b})
                    assert.are.same({0x00, 0x00, 0x00}, {right_outside.r, right_outside.g, right_outside.b})
                    assert.are.same({0x00, 0x00, 0x00}, {bottom_outside.r, bottom_outside.g, bottom_outside.b})

                    -- 1x2 viewport at the bottom-right corner (5, 2) of a 6x4 parent
                    local src_1px = Blitbuffer.new(1, 2, Blitbuffer.TYPE_BBRGB24)
                    local dst_1px = Blitbuffer.new(6, 4, Blitbuffer.TYPE_BBRGB24)
                    local vp_1px = dst_1px:viewport(5, 2, 1, 2)
                    if invert_src then
                        src_1px:setInverse(1)
                    else
                        vp_1px:setInverse(1)
                    end
                    vp_1px:blitFrom(src_1px)
                    local in_top = dst_1px:getPixel(5, 2)
                    local in_bot = dst_1px:getPixel(5, 3)
                    local neighbor_left = dst_1px:getPixel(4, 2)
                    local neighbor_next_row = dst_1px:getPixel(0, 3)
                    assert.are.same({0xFF, 0xFF, 0xFF}, {in_top.r, in_top.g, in_top.b})
                    assert.are.same({0xFF, 0xFF, 0xFF}, {in_bot.r, in_bot.g, in_bot.b})
                    assert.are.same({0x00, 0x00, 0x00}, {neighbor_left.r, neighbor_left.g, neighbor_left.b})
                    assert.are.same({0x00, 0x00, 0x00}, {neighbor_next_row.r, neighbor_next_row.g, neighbor_next_row.b})
                end

                -- Also verify gray paintRectRGB32 on a narrower viewport does not overrun stride
                local dst = Blitbuffer.new(6, 4, Blitbuffer.TYPE_BBRGB24)
                local viewport = dst:viewport(0, 1, 4, 2)
                viewport:paintRectRGB32(0, 0, 4, 2, Blitbuffer.ColorRGB32(0x77, 0x77, 0x77, 0xFF))
                local inside_gray = dst:getPixel(3, 2)
                local outside_gray = dst:getPixel(4, 1)
                assert.are.same({0x77, 0x77, 0x77}, {inside_gray.r, inside_gray.g, inside_gray.b})
                assert.are.same({0x00, 0x00, 0x00}, {outside_gray.r, outside_gray.g, outside_gray.b})
            end
            Blitbuffer:setUseCBB(orig_cbb)
        end)
    end)
    describe("invertblitFrom with mismatched types", function()
        local function rgb(bb, x, y)
            local c = bb:getPixel(x, y):getColorRGB32()
            return {c.r, c.g, c.b}
        end

        -- Neither buffer is flagged as inverted, like with HW nightmode: that's what selects the C blitter.
        it("should invert only the requested area in all rotation modes", function()
            local src = Blitbuffer.new(4, 4, Blitbuffer.TYPE_BBRGB24)
            src:setPixel(1, 2, Blitbuffer.ColorRGB24(0x10, 0x20, 0x30))
            for rotation = 0, 3 do
                local dst = Blitbuffer.new(5, 5, Blitbuffer.TYPE_BBRGB32)
                dst:setRotation(rotation)
                dst:invertblitFrom(src, 2, 1, 1, 2, 2, 2)
                assert.are.same({0xEF, 0xDF, 0xCF}, rgb(dst, 2, 1))
                assert.are.same({0xFF, 0xFF, 0xFF}, rgb(dst, 3, 2))
                assert.are.same({0x00, 0x00, 0x00}, rgb(dst, 1, 1))
                assert.are.same({0x00, 0x00, 0x00}, rgb(dst, 4, 2))
            end
        end)

        it("should support BB4 sources", function()
            local src = Blitbuffer.new(2, 1, Blitbuffer.TYPE_BB4)
            src:setPixel(0, 0, Blitbuffer.COLOR_WHITE)
            local dst = Blitbuffer.new(2, 1, Blitbuffer.TYPE_BBRGB32)
            dst:invertblitFrom(src)
            assert.are.same({0x00, 0x00, 0x00}, rgb(dst, 0, 0))
            assert.are.same({0xFF, 0xFF, 0xFF}, rgb(dst, 1, 0))
        end)

        it("should keep the alpha of a 1px wide BB8A viewport", function()
            local src = Blitbuffer.new(1, 1, Blitbuffer.TYPE_BB8)
            local dst = Blitbuffer.new(3, 1, Blitbuffer.TYPE_BB8A)
            dst:setPixel(1, 0, Blitbuffer.Color8A(0x00, 0x80))
            dst:viewport(1, 0, 1, 1):invertblitFrom(src)
            local c = dst:getPixel(1, 0)
            assert.are.same({0xFF, 0x80}, {c.a, c.alpha})
        end)
    end)

    describe("invertblitFrom with exactly one inverted buffer", function()
        it("should copy as the Lua blitter does", function()
            local orig_cbb = Blitbuffer:getUseCBB()
            for _, bbtype in ipairs({ Blitbuffer.TYPE_BB8, Blitbuffer.TYPE_BBRGB32 }) do
                for _, flagged in ipairs({ "destination", "source" }) do
                    for rotation = 0, 3 do
                        local src = patterned(bbtype, 0, flagged == "source" and 1 or 0, 101)
                        local results = {}
                        for _, use_cbb in ipairs({ orig_cbb, false }) do
                            Blitbuffer:setUseCBB(use_cbb)
                            local dst = patterned(bbtype, rotation, flagged == "destination" and 1 or 0)
                            dst:invertblitFrom(src, 3, 2, 1, 2, 20, 11)
                            table.insert(results, bytes(dst))
                            dst:free()
                        end
                        -- Restored before asserting, so a failure doesn't leave the C blitter off for later tests
                        Blitbuffer:setUseCBB(orig_cbb)
                        src:free()
                        assert.is_true(results[1] == results[2],
                            string.format("type %d, flagged %s, rotation %d", bbtype, flagged, rotation))
                    end
                end
            end
        end)
    end)

    describe("invertRect", function()
        local types = {
            Blitbuffer.TYPE_BB8,
            Blitbuffer.TYPE_BB8A,
            Blitbuffer.TYPE_BBRGB16,
            Blitbuffer.TYPE_BBRGB24,
            Blitbuffer.TYPE_BBRGB32,
        }

        it("should stay within a full-width viewport as the Lua blitter does", function()
            local orig_cbb = Blitbuffer:getUseCBB()
            for _, bbtype in ipairs(types) do
                local results = {}
                for _, use_cbb in ipairs({ orig_cbb, false }) do
                    Blitbuffer:setUseCBB(use_cbb)
                    local bb = patterned(bbtype, 0, 0)
                    bb:viewport(0, 2, 20, 11):invertRect(0, 0, 20, 11)
                    table.insert(results, bytes(bb))
                    bb:free()
                end
                assert.is_true(results[1] == results[2], string.format("type %d", bbtype))
            end
            Blitbuffer:setUseCBB(orig_cbb)
        end)

        it("should invert a flagged buffer as the Lua blitter does", function()
            local rects = { whole = { 0, 0, W, H }, part = { 3, 2, 20, 11 } }
            local orig_cbb = Blitbuffer:getUseCBB()
            for _, bbtype in ipairs(types) do
                for rotation = 0, 3 do
                    for name, rect in pairs(rects) do
                        local results = {}
                        for _, use_cbb in ipairs({ orig_cbb, false }) do
                            Blitbuffer:setUseCBB(use_cbb)
                            local bb = patterned(bbtype, rotation, 1)
                            bb:invertRect(rect[1], rect[2], rect[3], rect[4])
                            table.insert(results, bytes(bb))
                            bb:free()
                        end
                        assert.is_true(results[1] == results[2],
                            string.format("type %d, rotation %d, %s", bbtype, rotation, name))
                    end
                end
            end
            Blitbuffer:setUseCBB(orig_cbb)
        end)
    end)
    describe("rounded shapes", function()
        -- The pixel-at-a-time paintCircle and paintRoundedCorner these replaced, as the reference
        local function refPaintCircle(bb, center_x, center_y, r, c, w)
            c = c or Blitbuffer.Color8(0)
            if r == 0 then return end
            if w == nil then w = r end
            if w > r then w = r end
            local x, y, delta = 0, r, 5/4 - r
            local r2 = r - w
            local x2, y2, delta2 = 0, r2, 5/4 - r2
            for tmp_y = r, r2+1, -1 do
                bb:setPixelClamped(center_x+0, center_y+tmp_y, c)
                bb:setPixelClamped(center_x-0, center_y-tmp_y, c)
                bb:setPixelClamped(center_x+tmp_y, center_y+0, c)
                bb:setPixelClamped(center_x-tmp_y, center_y-0, c)
            end
            while x < y do
                x = x + 1
                if delta > 0 then
                    y = y - 1
                    delta = delta + 2*x - 2*y + 2
                else
                    delta = delta + 2*x + 1
                end
                if x2 > y2 then
                    y2 = y2 + 1
                    x2 = x2 + 1
                else
                    x2 = x2 + 1
                    if delta2 > 0 then
                        y2 = y2 - 1
                        delta2 = delta2 + 2*x2 - 2*y2 + 2
                    else
                        delta2 = delta2 + 2*x2 + 1
                    end
                end
                for tmp_y = y, y2+1, -1 do
                    bb:setPixelClamped(center_x+x, center_y+tmp_y, c)
                    bb:setPixelClamped(center_x+tmp_y, center_y+x, c)
                    bb:setPixelClamped(center_x+tmp_y, center_y-x, c)
                    bb:setPixelClamped(center_x+x, center_y-tmp_y, c)
                    bb:setPixelClamped(center_x-x, center_y-tmp_y, c)
                    bb:setPixelClamped(center_x-tmp_y, center_y-x, c)
                    bb:setPixelClamped(center_x-tmp_y, center_y+x, c)
                    bb:setPixelClamped(center_x-x, center_y+tmp_y, c)
                end
            end
            if r == w then
                bb:setPixelClamped(center_x, center_y, c)
            end
        end

        -- Only its Lua branch: the C one (Color8 with canUseCbb) is left as it was
        local function refPaintRoundedCorner(bb, off_x, off_y, w, h, bw, r, c)
            if 2*r > h or 2*r > w or r == 0 then return end
            r = math.min(r, h, w)
            if bw > r then bw = r end
            local x, y, delta = 0, r, 5/4 - r
            local r2 = r - bw
            local x2, y2, delta2 = 0, r2, 5/4 - r2
            while x < y do
                x = x + 1
                if delta > 0 then
                    y = y - 1
                    delta = delta + 2*x - 2*y + 2
                else
                    delta = delta + 2*x + 1
                end
                if x2 > y2 then
                    y2 = y2 + 1
                    x2 = x2 + 1
                else
                    x2 = x2 + 1
                    if delta2 > 0 then
                        y2 = y2 - 1
                        delta2 = delta2 + 2*x2 - 2*y2 + 2
                    else
                        delta2 = delta2 + 2*x2 + 1
                    end
                end
                for tmp_y = y, y2+1, -1 do
                    bb:setPixelClamped((w-r)+off_x+x-1, (h-r)+off_y+tmp_y-1, c)
                    bb:setPixelClamped((w-r)+off_x+tmp_y-1, (h-r)+off_y+x-1, c)
                    bb:setPixelClamped((w-r)+off_x+tmp_y-1, (r)+off_y-x, c)
                    bb:setPixelClamped((w-r)+off_x+x-1, (r)+off_y-tmp_y, c)
                    bb:setPixelClamped((r)+off_x-x, (r)+off_y-tmp_y, c)
                    bb:setPixelClamped((r)+off_x-tmp_y, (r)+off_y-x, c)
                    bb:setPixelClamped((r)+off_x-tmp_y, (h-r)+off_y+x-1, c)
                    bb:setPixelClamped((r)+off_x-x, (h-r)+off_y+tmp_y-1, c)
                end
            end
        end

        local types = {
            Blitbuffer.TYPE_BB4, Blitbuffer.TYPE_BB8, Blitbuffer.TYPE_BB8A,
            Blitbuffer.TYPE_BBRGB16, Blitbuffer.TYPE_BBRGB24, Blitbuffer.TYPE_BBRGB32,
        }
        local colors = {
            Blitbuffer.Color8(0x55),
            Blitbuffer.ColorRGB32(0xE0, 0x40, 0x20, 0xFF),
            Blitbuffer.ColorRGB24(0x20, 0xA0, 0x60),
            -- semi-transparent: their alpha is set as is, not blended
            Blitbuffer.Color8A(0x33, 0x80),
            Blitbuffer.ColorRGB32(0xE0, 0x40, 0x20, 0x7F),
        }

        -- Each combination of type, rotation, inverse, C blitter and color: draw with the new and
        -- the reference function onto identical buffers and compare every byte
        local function compare(draw_new, draw_ref)
            local orig_cbb = Blitbuffer:getUseCBB()
            local cases = 0
            for _, use_cbb in ipairs({ orig_cbb, false }) do
                Blitbuffer:setUseCBB(use_cbb)
                for _, bbtype in ipairs(types) do
                    for rotation = 0, 3 do
                        for inverse = 0, 1 do
                            for _, c in ipairs(colors) do
                                local a = patterned(bbtype, rotation, inverse)
                                local b = patterned(bbtype, rotation, inverse)
                                draw_new(a, c)
                                draw_ref(b, c)
                                assert.is_true(bytes(a) == bytes(b), string.format(
                                    "type %d, rotation %d, inverse %d, cbb %s, color %s",
                                    bbtype, rotation, inverse, tostring(use_cbb), tostring(c)))
                                a:free()
                                b:free()
                                cases = cases + 1
                            end
                        end
                    end
                end
            end
            Blitbuffer:setUseCBB(orig_cbb)
            return cases
        end

        it("should paint circles with the same pixels as setting them one at a time", function()
            -- centered, then off each edge and corner, clipped
            local centers = { {18, 14}, {2, 14}, {35, 14}, {18, 1}, {18, 27}, {-3, -2}, {40, 31} }
            for _, rw in ipairs({ {1}, {2}, {5}, {9}, {13}, {13, 1}, {13, 3}, {9, 9}, {9, 20}, {6, 0} }) do
                local r, w = rw[1], rw[2]
                for _, cxy in ipairs(centers) do
                    compare(
                        function(bb, c) bb:paintCircle(cxy[1], cxy[2], r, c, w) end,
                        function(bb, c) refPaintCircle(bb, cxy[1], cxy[2], r, c, w) end)
                end
            end
        end)

        it("should paint rounded corners with the same pixels as setting them one at a time", function()
            local rects = {
                {2, 3, 30, 22}, {0, 0, W, H}, {-6, -4, 20, 16}, {25, 18, 20, 16}, {4, 4, 11, 9},
            }
            for _, bwr in ipairs({ {1, 1}, {1, 4}, {3, 4}, {4, 4}, {2, 7}, {9, 7}, {7, 7} }) do
                local bw, r = bwr[1], bwr[2]
                for _, rect in ipairs(rects) do
                    local x, y, w, h = rect[1], rect[2], rect[3], rect[4]
                    compare(
                        function(bb, c) bb:paintRoundedCorner(x, y, w, h, bw, r, c) end,
                        function(bb, c)
                            -- Color8 with the C blitter usable keeps its C path
                            if ffi.istype("Color8", c) and bb:canUseCbb() then
                                bb:paintRoundedCorner(x, y, w, h, bw, r, c)
                            else
                                refPaintRoundedCorner(bb, x, y, w, h, bw, r, c)
                            end
                        end)
                end
            end
        end)

        it("should paint shapes without going through setPixelClamped", function()
            local bb = Blitbuffer.new(W, H, Blitbuffer.TYPE_BBRGB24)
            bb:setInverse(1)
            local calls = 0
            local setPixelClamped = bb.setPixelClamped
            -- Call hooks don't fire from compiled traces
            jit.off()
            debug.sethook(function()
                local info = debug.getinfo(2, "f")
                if info and info.func == setPixelClamped then calls = calls + 1 end
            end, "c")
            bb:setPixelClamped(0, 0, Blitbuffer.Color8(0x55)) -- the hook counts this one
            bb:paintCircle(18, 14, 13, Blitbuffer.ColorRGB32(0xE0, 0x40, 0x20, 0xFF))
            bb:paintRoundedCorner(2, 3, 30, 22, 4, 7, Blitbuffer.Color8(0x55))
            debug.sethook()
            jit.on()
            bb:free()
            assert.are.equal(1, calls)
        end)
    end)

    describe("C blitter on BBRGB24", function()
        -- A buffer patterned unlike the destinations, whose alpha bytes are clear, opaque and
        -- semi-transparent in turn (pmul: its colors scaled by alpha, as in a premultiplied image)
        local function source(bbtype, rotation, pmul)
            local bb = patterned(bbtype, rotation, 0, 101)
            if bbtype == Blitbuffer.TYPE_BB8A or bbtype == Blitbuffer.TYPE_BBRGB32 then
                local bpp = bbtype == Blitbuffer.TYPE_BB8A and 2 or 4
                local alphas = { 0x00, 0xFF, 0x7F, 0x33 }
                for y = 0, bb.h - 1 do
                    for x = 0, bb.w - 1 do
                        local px = ffi.cast("uint8_t *", bb.data) + y * tonumber(bb.stride) + x * bpp
                        local a = alphas[(x + y) % 4 + 1]
                        px[bpp - 1] = a
                        if pmul then
                            for i = 0, bpp - 2 do
                                px[i] = math.floor(px[i] * a / 255)
                            end
                        end
                    end
                end
            end
            return bb
        end

        -- Draws on two identical BBRGB24 buffers, with the C blitter and without, and compares every byte
        local function sameAsLua(rotation, draw, label)
            local orig_cbb = Blitbuffer:getUseCBB()
            local a = patterned(Blitbuffer.TYPE_BBRGB24, rotation, 0)
            local b = patterned(Blitbuffer.TYPE_BBRGB24, rotation, 0)
            draw(a)
            Blitbuffer:setUseCBB(false)
            draw(b)
            Blitbuffer:setUseCBB(orig_cbb)
            assert.is_true(bytes(a) == bytes(b), label)
            a:free()
            b:free()
        end

        it("should alpha blit into BBRGB24 as the Lua blitter does", function()
            local types = {
                Blitbuffer.TYPE_BB8,
                Blitbuffer.TYPE_BB8A,
                Blitbuffer.TYPE_BBRGB16,
                Blitbuffer.TYPE_BBRGB24,
                Blitbuffer.TYPE_BBRGB32,
            }
            local rects = { whole = {}, part = { 3, 2, 1, 2, 20, 11 } }
            for _, method in ipairs({ "alphablitFrom", "pmulalphablitFrom" }) do
                for _, bbtype in ipairs(types) do
                    for src_rotation = 0, 3 do
                        local src = source(bbtype, src_rotation, method == "pmulalphablitFrom")
                        for rotation = 0, 3 do
                            for name, rect in pairs(rects) do
                                sameAsLua(rotation, function(bb) bb[method](bb, src, unpack(rect)) end,
                                    string.format("%s, source type %d, rotation %d, source rotation %d, %s",
                                        method, bbtype, rotation, src_rotation, name))
                            end
                        end
                        src:free()
                    end
                end
            end
        end)

        it("should copy into BBRGB24 as the Lua blitter does", function()
            local types = {
                Blitbuffer.TYPE_BB8,
                Blitbuffer.TYPE_BBRGB24,
                Blitbuffer.TYPE_BBRGB32,
            }
            local rects = { whole = {}, part = { 3, 2, 1, 2, 20, 11 } }
            for _, bbtype in ipairs(types) do
                for src_rotation = 0, 3 do
                    local src = source(bbtype, src_rotation)
                    for rotation = 0, 3 do
                        for name, rect in pairs(rects) do
                            sameAsLua(rotation, function(bb) bb:blitFrom(src, unpack(rect)) end,
                                string.format("source type %d, rotation %d, source rotation %d, %s",
                                    bbtype, rotation, src_rotation, name))
                        end
                    end
                    src:free()
                end
            end
        end)

        it("should copy between full-width BBRGB24 viewports as the Lua blitter does", function()
            -- Same width and stride on both sides, but the rows aren't contiguous
            local src = source(Blitbuffer.TYPE_BBRGB24, 0)
            local orig_cbb = Blitbuffer:getUseCBB()
            local results = {}
            for _, use_cbb in ipairs({ orig_cbb, false }) do
                Blitbuffer:setUseCBB(use_cbb)
                local dst = patterned(Blitbuffer.TYPE_BBRGB24, 0, 0)
                dst:viewport(0, 2, 20, 11):blitFrom(src:viewport(0, 1, 20, 11))
                table.insert(results, bytes(dst))
                dst:free()
            end
            Blitbuffer:setUseCBB(orig_cbb)
            src:free()
            assert.is_true(results[1] == results[2])
        end)

        it("should copy and invert into BBRGB24 as the Lua blitter does", function()
            local types = {
                Blitbuffer.TYPE_BB8,
                Blitbuffer.TYPE_BBRGB24,
                Blitbuffer.TYPE_BBRGB32,
            }
            local rects = { whole = {}, part = { 3, 2, 1, 2, 20, 11 } }
            for _, bbtype in ipairs(types) do
                for src_rotation = 0, 3 do
                    local src = source(bbtype, src_rotation)
                    for rotation = 0, 3 do
                        for name, rect in pairs(rects) do
                            sameAsLua(rotation, function(bb) bb:invertblitFrom(src, unpack(rect)) end,
                                string.format("source type %d, rotation %d, source rotation %d, %s",
                                    bbtype, rotation, src_rotation, name))
                        end
                    end
                    src:free()
                end
            end
        end)

        it("should copy into BBRGB24 with exactly one flagged buffer as the Lua blitter does", function()
            local types = {
                Blitbuffer.TYPE_BB8,
                Blitbuffer.TYPE_BBRGB24,
                Blitbuffer.TYPE_BBRGB32,
            }
            local rects = { whole = {}, part = { 3, 2, 1, 2, 20, 11 } }
            for _, bbtype in ipairs(types) do
                for _, flagged in ipairs({ "destination", "source" }) do
                    for src_rotation = 0, 3 do
                        local src = source(bbtype, src_rotation)
                        src:setInverse(flagged == "source" and 1 or 0)
                        for rotation = 0, 3 do
                            for name, rect in pairs(rects) do
                                sameAsLua(rotation, function(bb)
                                    bb:setInverse(flagged == "destination" and 1 or 0)
                                    bb:blitFrom(src, unpack(rect))
                                end, string.format("source type %d, flagged %s, rotation %d, source rotation %d, %s",
                                    bbtype, flagged, rotation, src_rotation, name))
                            end
                        end
                        src:free()
                    end
                end
            end
        end)

        it("should copy and invert into BBRGB24 with exactly one flagged buffer as the Lua blitter does", function()
            local types = {
                Blitbuffer.TYPE_BB8,
                Blitbuffer.TYPE_BBRGB24,
                Blitbuffer.TYPE_BBRGB32,
            }
            local rects = { whole = {}, part = { 3, 2, 1, 2, 20, 11 } }
            for _, bbtype in ipairs(types) do
                for _, flagged in ipairs({ "destination", "source" }) do
                    for src_rotation = 0, 3 do
                        local src = source(bbtype, src_rotation)
                        src:setInverse(flagged == "source" and 1 or 0)
                        for rotation = 0, 3 do
                            for name, rect in pairs(rects) do
                                sameAsLua(rotation, function(bb)
                                    bb:setInverse(flagged == "destination" and 1 or 0)
                                    bb:invertblitFrom(src, unpack(rect))
                                end, string.format("source type %d, flagged %s, rotation %d, source rotation %d, %s",
                                    bbtype, flagged, rotation, src_rotation, name))
                            end
                        end
                        src:free()
                    end
                end
            end
        end)

        it("should paint on a flagged BBRGB24 as the Lua blitter does", function()
            local draws = {
                paintRect = function(bb, rect) bb:paintRect(rect[1], rect[2], rect[3], rect[4], Blitbuffer.Color8(0x40)) end,
                paintRectRGB32 = function(bb, rect)
                    bb:paintRectRGB32(rect[1], rect[2], rect[3], rect[4], Blitbuffer.ColorRGB32(0xE0, 0x40, 0x20, 0xFF))
                end,
            }
            local rects = { whole = { 0, 0, W, H }, part = { 3, 2, 20, 11 } }
            for method, draw in pairs(draws) do
                for rotation = 0, 3 do
                    for name, rect in pairs(rects) do
                        sameAsLua(rotation, function(bb)
                            bb:setInverse(1)
                            draw(bb, rect)
                        end, string.format("%s, rotation %d, %s", method, rotation, name))
                    end
                end
            end
        end)

        it("should blend gray over BBRGB24 as the Lua blitter does", function()
            local rects = { whole = { 0, 0, W, H }, part = { 3, 2, 20, 11 } }
            for _, method in ipairs({ "lightenRect", "darkenRect" }) do
                for inverse = 0, 1 do
                    for rotation = 0, 3 do
                        for name, rect in pairs(rects) do
                            sameAsLua(rotation, function(bb)
                                bb:setInverse(inverse)
                                bb[method](bb, unpack(rect))
                            end, string.format("%s, inverse %d, rotation %d, %s", method, inverse, rotation, name))
                        end
                    end
                end
            end
        end)

        it("should blend RGB32 over BBRGB24 as the Lua blitter does", function()
            local color = Blitbuffer.ColorRGB32(0xE0, 0x40, 0x20, 0x7F)
            local rects = { whole = { 0, 0, W, H }, part = { 3, 2, 20, 11 } }
            for inverse = 0, 1 do
                for rotation = 0, 3 do
                    for name, rect in pairs(rects) do
                        sameAsLua(rotation, function(bb)
                            bb:setInverse(inverse)
                            bb:blendRectRGB32(rect[1], rect[2], rect[3], rect[4], color)
                        end, string.format("inverse %d, rotation %d, %s", inverse, rotation, name))
                    end
                end
            end
        end)

        it("should blend RGB32 over a flagged BB8 as the Lua blitter does", function()
            -- Lua grays the color then inverts it, so C given the inverted color would round differently
            local color = Blitbuffer.ColorRGB32(0xE0, 0x40, 0x20, 0x7F)
            local orig_cbb = Blitbuffer:getUseCBB()
            local results = {}
            for _, use_cbb in ipairs({ orig_cbb, false }) do
                Blitbuffer:setUseCBB(use_cbb)
                local bb = patterned(Blitbuffer.TYPE_BB8, 0, 1)
                bb:blendRectRGB32(3, 2, 20, 11, color)
                table.insert(results, bytes(bb))
                bb:free()
            end
            Blitbuffer:setUseCBB(orig_cbb)
            assert.is_true(results[1] == results[2])
        end)

        it("should multiply BBRGB24 as the Lua blitter does", function()
            local color = Blitbuffer.ColorRGB24(0xE0, 0x40, 0x20)
            local rects = { whole = { 0, 0, W, H }, part = { 3, 2, 20, 11 } }
            for inverse = 0, 1 do
                for rotation = 0, 3 do
                    for name, rect in pairs(rects) do
                        sameAsLua(rotation, function(bb)
                            bb:setInverse(inverse)
                            bb:multiplyRectRGB(rect[1], rect[2], rect[3], rect[4], color)
                        end, string.format("inverse %d, rotation %d, %s", inverse, rotation, name))
                    end
                end
            end
        end)

        it("should colorize into BBRGB24 as the Lua blitter does", function()
            local types = {
                Blitbuffer.TYPE_BB8,
                Blitbuffer.TYPE_BB8A,
            }
            local colors = {
                colorblitFrom = Blitbuffer.Color8(0x40),
                colorblitFromRGB32 = Blitbuffer.ColorRGB32(0xE0, 0x40, 0x20, 0xFF),
            }
            -- Destination and mask flags (not both: the C blitter ignores that pair)
            local flags = { { 0, 0 }, { 1, 0 }, { 0, 1 } }
            local rects = { whole = {}, part = { 3, 2, 1, 2, 20, 11 } }
            for method, color in pairs(colors) do
                for _, bbtype in ipairs(types) do
                    for src_rotation = 0, 3 do
                        local src = source(bbtype, src_rotation)
                        for _, flag in ipairs(flags) do
                            src:setInverse(flag[2])
                            for rotation = 0, 3 do
                                for name, rect in pairs(rects) do
                                    sameAsLua(rotation, function(bb)
                                        bb:setInverse(flag[1])
                                        bb[method](bb, src, rect[1], rect[2], rect[3], rect[4], rect[5], rect[6], color)
                                    end, string.format("%s, source type %d, flags %d/%d, rotation %d, source rotation %d, %s",
                                        method, bbtype, flag[1], flag[2], rotation, src_rotation, name))
                                end
                            end
                        end
                        src:free()
                    end
                end
            end
        end)
    end)

    describe("BB4 fast paths", function()
        local orig_cbb

        setup(function()
            orig_cbb = Blitbuffer:getUseCBB()
            -- The C blitter doesn't support BB4
            Blitbuffer:setUseCBB(false)
        end)

        teardown(function()
            Blitbuffer:setUseCBB(orig_cbb)
        end)

        -- Not the default setter, so this always takes the pixel by pixel path
        local function slowSetter(bb, x, y, color)
            bb:setPixel(x, y, color)
        end

        local function sameAsSlow(rotation, inverse, draw, label)
            local a = patterned(Blitbuffer.TYPE_BB4, rotation, inverse)
            local b = patterned(Blitbuffer.TYPE_BB4, rotation, inverse)
            draw(a)
            draw(b, slowSetter)
            assert.is_true(bytes(a) == bytes(b), label)
            a:free()
            b:free()
        end

        it("should fill rects as setting pixels one at a time does", function()
            local colors = { Blitbuffer.Color8(0xA7), Blitbuffer.ColorRGB32(0x12, 0x9C, 0xE5, 0xFF) }
            for rotation = 0, 3 do
                for inverse = 0, 1 do
                    for _, color in ipairs(colors) do
                        for x = -1, 4 do
                            for w = 0, 5 do
                                sameAsSlow(rotation, inverse, function(bb, setter)
                                    bb:paintRect(x, 2, w, 3, color, setter)
                                end, string.format("rotation %d, inverse %d, x %d, w %d", rotation, inverse, x, w))
                            end
                        end
                        sameAsSlow(rotation, inverse, function(bb, setter)
                            bb:paintRect(0, 0, W + H, W + H, color, setter)
                        end, string.format("rotation %d, inverse %d, whole buffer", rotation, inverse))
                    end
                end
            end
        end)

        it("should blit from BB8 as setting pixels one at a time does", function()
            for rotation = 0, 3 do
                for inverse = 0, 1 do
                    for src_inverse = 0, 1 do
                        local src = patterned(Blitbuffer.TYPE_BB8, 0, src_inverse)
                        for dest_x = 0, 1 do
                            for offs_x = 0, 1 do
                                for w = 1, 6 do
                                    sameAsSlow(rotation, inverse, function(bb, setter)
                                        bb:blitFrom(src, dest_x, 2, offs_x, 1, w, 3, setter)
                                    end, string.format("rotation %d, inverse %d from %d, dest_x %d, offs_x %d, w %d",
                                        rotation, inverse, src_inverse, dest_x, offs_x, w))
                                end
                            end
                        end
                        sameAsSlow(rotation, inverse, function(bb, setter)
                            bb:blitFrom(src, 0, 0, 0, 0, W, H, setter)
                        end, string.format("rotation %d, inverse %d from %d, whole buffer", rotation, inverse, src_inverse))
                        src:free()
                    end
                end
            end
        end)
    end)
end)

