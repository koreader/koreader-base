local ffi = require("ffi")
local PanelDetection = require("ffi/paneldetection")
local k2pdfopt = ffi.loadlib("k2pdfopt", "2")

describe("PanelDetection module", function()
    -- Synthetic pages: 8-bit gray bitmaps, 800 x 1200 and white unless said otherwise, drawn with
    -- the methods below (0 is black)
    local W, H = 800, 1200
    local Page = {}
    Page.__index = Page
    local function newPage(w, h, background, bpp)
        local bmp = ffi.new("WILLUSBITMAP")
        k2pdfopt.bmp_init(bmp)
        bmp.width, bmp.height, bmp.bpp = w or W, h or H, bpp or 8
        k2pdfopt.bmp_alloc(bmp)
        ffi.fill(bmp.data, bmp.width * bmp.height * bmp.bpp / 8, background or 255)
        return setmetatable({ bmp = bmp, w = bmp.width, data = bmp.data }, Page)
    end
    function Page:set(x, y, value)
        self.data[y * self.w + x] = value
    end
    function Page:fill(x, y, w, h, value)
        for yy = y, y + h - 1 do
            ffi.fill(self.data + yy * self.w + x, w, value or 0)
        end
    end
    function Page:frame(x, y, w, h)
        self:fill(x, y, w, 3)
        self:fill(x, y + h - 3, w, 3)
        self:fill(x, y, 3, h)
        self:fill(x + w - 3, y, 3, h)
    end
    -- a drawing: vertical lines in the middle of the area
    function Page:drawing(x, y, w, h, value)
        for i = 1, 6 do
            self:fill(x + math.floor(w * i / 8), y + math.floor(h / 5), 2, math.floor(h * 3 / 5), value)
        end
    end
    -- framed panels with a drawing, from {x, y, w, h} boxes
    function Page:panels(...)
        for _, box in ipairs({ ... }) do
            self:frame(unpack(box))
            self:drawing(unpack(box))
        end
    end
    -- a balloon: a white ellipse, its outline black from outline (a share of its radius, squared)
    function Page:balloon(cx, cy, rx, ry, outline)
        for y = cy - ry, cy + ry do
            for x = cx - rx, cx + rx do
                local d = ((x - cx) / rx) ^ 2 + ((y - cy) / ry) ^ 2
                if d <= 1 then
                    self:set(x, y, d >= outline and 0 or 255)
                end
            end
        end
    end
    -- two panels side by side under y = 580, from x = 40 to 760, separated by a gutter gap pixels
    -- wide that slants from x = cut by slope pixels per pixel; returns where the gutter is at y
    function Page:slantedPair(cut, slope, gap)
        local function at(y)
            return cut + math.floor((y - 580) * slope)
        end
        for y = 580, 1159 do
            for _, x in ipairs({ 40, at(y) - 3, at(y) + gap, 757 }) do
                self:fill(x, y, 3, 1)
            end
        end
        self:fill(40, 580, cut - 40, 3)
        self:fill(40, 1157, at(1159) - 40, 3)
        self:fill(cut + gap, 580, 760 - cut - gap, 3)
        self:fill(at(1159) + gap, 1157, 760 - at(1159) - gap, 3)
        return at
    end
    -- lines of letters: marks w x h (16 x 24 unless said otherwise), 6 px apart, from x0 to x1, the first
    -- line at y, the others step below one another
    function Page:letters(x0, x1, y, lines, step, w, h)
        w, h = w or 16, h or 24
        for line = 0, lines - 1 do
            for x = x0, x1 - w, w + 6 do
                self:fill(x, y + line * step, w, h)
            end
        end
    end
    -- a hatching: diagonal lines 2 px wide, period px apart (crossed by lines the other way if cross)
    function Page:hatching(x, y, w, h, period, cross)
        for yy = y, y + h - 1 do
            for xx = x, x + w - 1 do
                if (xx + yy) % period < 2 or cross and (xx - yy) % period < 2 then
                    self:set(xx, yy, 0)
                end
            end
        end
    end
    -- a black ellipse: a figure
    function Page:figure(cx, cy, rx, ry)
        self:balloon(cx, cy, rx, ry, 0)
    end
    -- the grain of a scan: specks of value, single pixels and pairs, on every other row from y0 to y1,
    -- from x0 to x1 one every period pixels on average (at places drawn from a fixed sequence)
    function Page:grain(x0, y0, x1, y1, value, period)
        local seed = 12345
        local function rand(n)
            seed = seed * 16807 % 2147483647
            return seed % n
        end
        for y = y0, y1, 2 do
            local x = x0 + rand(period)
            while x < x1 do
                self:set(x, y, value)
                if rand(3) == 0 then
                    self:set(x + 1, y, value)
                end
                x = x + 3 + rand(2 * period - 3)
            end
        end
    end
    -- a 2 x 2 grid of framed panels from (40, 40) to (759, 1159), a drawing in each, its gutters 2 px
    -- wide: the vertical one from column gx(y) on row y, the horizontal one from row gy(x) on column x left
    -- of the vertical gutter, from row gy2(x) right of it
    function Page:grid(gx, gy, gy2)
        for y = 40, 1159 do
            local v = gx(y)
            for x = 40, 759 do
                local h = x < v and gy(x) or gy2(x)
                local value = 255
                if not (x >= v and x <= v + 1 or y >= h and y <= h + 1) then
                    if x - 40 < 3 or 759 - x < 3 or y - 40 < 3 or 1159 - y < 3
                            or x < v and v - x <= 3 or x > v + 1 and x - v - 1 <= 3
                            or y < h and h - y <= 3 or y > h + 1 and y - h - 1 <= 3 then
                        value = 0
                    end
                end
                self:set(x, y, value)
            end
        end
        for _, at in ipairs({ { 60, 80 }, { 440, 80 }, { 60, 640 }, { 440, 640 } }) do
            self:drawing(at[1], at[2], 300, 480)
        end
    end
    -- the panels found (given the profile of the book, if any), sorted top to bottom, left to right
    function Page:detect(info, profile)
        local panels = PanelDetection.findPanels(self.bmp, info, profile)
        k2pdfopt.bmp_free(self.bmp)
        table.sort(panels, function(a, b)
            if math.abs(a.y - b.y) > 10 then return a.y < b.y end
            return a.x < b.x
        end)
        return panels
    end
    -- a panel found around the box {x, y, w, h}, within a few pixels
    local function assertAround(found, box, slack)
        slack = slack or 6
        assert.is_true(math.abs(found.x - box[1]) <= slack and math.abs(found.y - box[2]) <= slack
            and math.abs(found.x + found.w - box[1] - box[3]) <= slack
            and math.abs(found.y + found.h - box[2] - box[4]) <= slack,
            string.format("panel %d,%d %dx%d, expected around %d,%d %dx%d",
                found.x, found.y, found.w, found.h, box[1], box[2], box[3], box[4]))
    end
    -- the box {x, y, w, h} is whole in one of the panels found
    local function assertWhole(panels, box)
        for _, p in ipairs(panels) do
            if p.x <= box[1] and p.y <= box[2] and p.x + p.w >= box[1] + box[3] and p.y + p.h >= box[2] + box[4] then
                return
            end
        end
        assert.is_true(false, string.format("%d,%d %dx%d cut", box[1], box[2], box[3], box[4]))
    end
    -- no panel found holds a part only of the box {x, y, w, h}: each holds all of it or none of it
    local function assertNotThrough(panels, box)
        for _, p in ipairs(panels) do
            local w = math.min(p.x + p.w, box[1] + box[3]) - math.max(p.x, box[1])
            local h = math.min(p.y + p.h, box[2] + box[4]) - math.max(p.y, box[2])
            assert.is_true(w <= 0 or h <= 0 or p.x <= box[1] and p.y <= box[2] and p.x + p.w >= box[1] + box[3]
                and p.y + p.h >= box[2] + box[4], string.format("%d,%d %dx%d through %d,%d %dx%d",
                p.x, p.y, p.w, p.h, box[1], box[2], box[3], box[4]))
        end
    end
    -- no two of the panels found overlap by more than 5% of the smaller one
    local function assertApart(panels)
        for i = 1, #panels do
            for j = i + 1, #panels do
                local a, b = panels[i], panels[j]
                local w = math.min(a.x + a.w, b.x + b.w) - math.max(a.x, b.x)
                local h = math.min(a.y + a.h, b.y + b.h) - math.max(a.y, b.y)
                assert.is_true(w <= 0 or h <= 0 or w * h <= 0.05 * math.min(a.w * a.h, b.w * b.h),
                    string.format("%d,%d %dx%d and %d,%d %dx%d overlap", a.x, a.y, a.w, a.h, b.x, b.y, b.w, b.h))
            end
        end
    end

    describe("along straight gutters", function()
        it("should find the panels separated by gutters", function()
            local page = newPage()
            local boxes = {
                { 40, 40, 720, 300 },
                { 40, 370, 350, 380 }, { 410, 370, 350, 380 },
                { 40, 780, 350, 380 }, { 410, 780, 350, 380 },
            }
            page:panels(unpack(boxes))
            local panels = page:detect()
            assert.are.equal(5, #panels)
            for i, box in ipairs(boxes) do
                assertAround(panels[i], box)
            end
        end)
        it("should find a tier of small panels above a big one", function()
            local page = newPage()
            -- three small framed panels above one that covers three quarters of the page
            local boxes = { { 40, 40, 226, 240 }, { 287, 40, 226, 240 }, { 534, 40, 226, 240 },
                { 40, 320, 720, 840 } }
            page:panels(unpack(boxes))
            local panels = page:detect()
            assert.are.equal(4, #panels)
            for i, box in ipairs(boxes) do
                assertAround(panels[i], box)
            end
        end)
        it("should cut along a gutter that a balloon crosses, and keep the balloon in a panel", function()
            local page = newPage()
            page:panels({ 40, 40, 720, 540 }, { 40, 620, 720, 540 })
            -- a balloon over both panels, with its text in the gutter
            page:fill(300, 520, 200, 160, 255)
            page:frame(300, 520, 200, 160)
            page:fill(330, 590, 140, 4)
            page:fill(330, 610, 140, 4)
            local panels = page:detect()
            assert.are.equal(2, #panels)
            assertAround(panels[2], { 40, 620, 720, 540 })
            -- the balloon is whole in the panels
            assert.is_true(panels[1].y + panels[1].h >= 620 or panels[2].y <= 580)
            assert.is_true(panels[1].y <= 40 and panels[2].y + panels[2].h >= 1160)
        end)
        it("should not cut through an inset laid over a gutter, its frame across the gutter", function()
            local page = newPage()
            page:panels({ 40, 40, 720, 400 })
            -- two panels side by side, a gutter of 5 px between them, and a framed inset over the gutter
            -- with a white margin of 8 px around it: the gutter is crossed by the frame of the inset only,
            -- and lined by the frames of the panels along 70% of it
            page:panels({ 40, 480, 357, 680 }, { 402, 480, 358, 680 })
            page:fill(292, 692, 216, 200, 255)
            page:frame(300, 700, 200, 184)
            assertWhole(page:detect(), { 300, 700, 200, 184 })
        end)
        it("should not cut through an inset with a picture laid over the gutter between two tiers", function()
            local page = newPage()
            -- two tiers of two framed panels, a gutter of 40 px between the tiers, and over the middle of
            -- it a framed inset with a white margin of 8 px and a figure in it, more over the upper tier
            -- than over the lower one: its sides cross the gutter, going on 110 px above it, 36 px below
            page:panels({ 40, 40, 350, 540 }, { 410, 40, 350, 540 })
            page:panels({ 40, 620, 350, 540 }, { 410, 620, 350, 540 })
            page:fill(292, 462, 216, 202, 255)
            page:frame(300, 470, 200, 186)
            page:figure(400, 560, 70, 60)
            -- (all the gutters of the page meet under the inset: the page is shown whole)
            assertNotThrough(page:detect(), { 300, 470, 200, 186 })
        end)
        it("should not cut a narration off the framed picture under it", function()
            local page = newPage()
            -- between two framed panels, four lines of letters above a framed picture, a clean band 30 px
            -- high between them; a framed panel under the tier
            page:panels({ 40, 40, 190, 560 }, { 600, 40, 160, 560 })
            page:letters(250, 580, 40, 4, 42)
            page:panels({ 250, 220, 330, 380 })
            page:panels({ 40, 640, 720, 520 })
            local panels = page:detect()
            assert.are.equal(4, #panels)
            assertAround(panels[2], { 250, 40, 330, 560 })
        end)
        it("should not cut a panel on both sides of the text of a balloon as high as it", function()
            local page = newPage()
            page:panels({ 40, 40, 720, 500 })
            -- a framed panel, a white balloon 160 px wide over its top and bottom frames and between its
            -- drawings, 22 lines of letters down its middle, 110 px wide: white bands from the top of the
            -- panel to its bottom on both sides of the text
            page:frame(40, 580, 720, 580)
            page:drawing(40, 580, 260, 580)
            page:drawing(500, 580, 260, 580)
            page:fill(320, 575, 160, 590, 255)
            page:letters(345, 457, 600, 22, 25, 16, 14)
            local panels = page:detect()
            assert.are.equal(2, #panels)
            assertAround(panels[2], { 40, 580, 720, 580 })
        end)
        it("should not cut a borderless drawing along a thin white band that no frame lines", function()
            local page = newPage()
            page:panels({ 40, 40, 720, 400 })
            -- a framed panel at each end of a tier and between them a borderless drawing (a hatching), a
            -- clean white band 4 px wide through it from its top to its bottom
            page:panels({ 40, 480, 200, 680 }, { 560, 480, 200, 680 })
            page:hatching(250, 480, 301, 680, 8)
            page:fill(398, 480, 4, 680, 255)
            local panels = page:detect()
            assert.are.equal(4, #panels)
            assertAround(panels[3], { 250, 480, 301, 680 })
        end)
        it("should not cut the speech of a borderless panel off its figures", function()
            local page = newPage()
            -- between two framed panels, a borderless one: four lines of letters, a long thin tail under
            -- them, a clean band 27 px high, two figures; a framed panel under the tier
            page:panels({ 40, 40, 180, 600 }, { 580, 40, 180, 600 })
            page:letters(250, 546, 60, 4, 34, 16, 22)
            for x = 260, 520 do
                page:fill(x, 200 + math.floor((x - 260) * 0.12), 2, 2)
            end
            page:figure(335, 440, 45, 180)
            page:figure(445, 440, 45, 180)
            page:panels({ 40, 680, 720, 480 })
            local panels = page:detect()
            assert.are.equal(4, #panels)
            assertAround(panels[3], { 250, 60, 280, 561 })
        end)
        it("should find a full-bleed panel and the panels next to it", function()
            local page = newPage()
            -- gray, with a drawing, up to the edges of the page
            page:fill(0, 0, W, 700, 140)
            page:drawing(0, 0, W, 700)
            page:fill(0, 697, W, 3)
            page:panels({ 40, 740, 350, 420 }, { 410, 740, 350, 420 })
            local panels = page:detect()
            assert.are.equal(3, #panels)
            assertAround(panels[1], { 0, 0, W, 700 })
            assertAround(panels[2], { 40, 740, 350, 420 })
            assertAround(panels[3], { 410, 740, 350, 420 })
        end)
        it("should keep a thin strip panel", function()
            local page = newPage()
            page:panels({ 40, 40, 720, 110 }, { 40, 180, 720, 480 }, { 40, 690, 720, 470 })
            local panels = page:detect()
            assert.are.equal(3, #panels)
            assertAround(panels[1], { 40, 40, 720, 110 })
        end)
        it("should not cut a panel along the white gaps of its hatching", function()
            local page = newPage()
            -- a narrow panel from the top to the bottom of the page, hatched across all its height,
            -- the gaps of its hatching as wide as a thin panel
            page:fill(40, 0, 3, H)
            page:fill(197, 0, 3, H)
            for x = 80, 160, 40 do
                page:fill(x, 0, 2, H)
            end
            page:panels({ 240, 40, 520, 540 }, { 240, 620, 520, 540 })
            local panels = page:detect()
            assert.are.equal(3, #panels)
            assertAround(panels[1], { 40, 0, 160, H }, 8)
        end)
        it("should not cut a panel along a white band that ends in its frame", function()
            local page = newPage()
            -- a narrow panel bleeding at the left of the page, with speed lines across it; between its
            -- balloon and its drawing, a band without ink but for the frame at its end
            page:fill(0, 40, 240, 3)
            page:fill(237, 40, 3, 1120)
            page:fill(0, 1157, 240, 3)
            for y = 60, 1140, 12 do
                if y < 380 or y > 420 then
                    page:fill(0, y, 237, 2)
                end
            end
            page:fill(30, 80, 170, 280, 255) -- a balloon above the band
            page:frame(30, 80, 170, 280)
            page:drawing(0, 430, 230, 700)
            page:panels({ 280, 40, 480, 540 }, { 280, 620, 480, 540 })
            local panels = page:detect()
            assert.are.equal(3, #panels)
            assertAround(panels[1], { 0, 40, 240, 1120 }, 8)
        end)
        it("should find the panels of a double-page spread", function()
            local page = newPage(2 * W, H)
            for half = 0, 1 do
                local x = half * W
                page:panels({ x + 40, 40, 720, 540 }, { x + 40, 620, 350, 540 }, { x + 410, 620, 350, 540 })
            end
            local panels = page:detect()
            assert.are.equal(6, #panels)
            assertAround(panels[2], { 840, 40, 720, 540 })
            assertAround(panels[6], { 1210, 620, 350, 540 })
        end)
    end)

    describe("on black backgrounds", function()
        it("should find the panels on a black page", function()
            local page = newPage(W, H, 0)
            for _, box in ipairs({ { 40, 40, 720, 540 }, { 40, 620, 350, 540 }, { 410, 620, 350, 540 } }) do
                page:fill(box[1], box[2], box[3], box[4], 255)
                page:drawing(unpack(box))
            end
            local panels = page:detect()
            assert.are.equal(3, #panels)
            assertAround(panels[1], { 40, 40, 720, 540 })
            assertAround(panels[3], { 410, 620, 350, 540 })
        end)
        it("should cut a black page along a gutter that letters with white outlines cross", function()
            local page = newPage(W, H, 0)
            for _, box in ipairs({ { 40, 40, 720, 500 }, { 40, 580, 340, 580 }, { 420, 580, 340, 580 } }) do
                page:fill(box[1], box[2], box[3], box[4], 255)
                page:drawing(unpack(box))
            end
            -- four black letters with white outlines from the first panel into the others, over the
            -- gutter between the tiers: it shows on three probe lines of seven, all on one side
            for x = 360, 630, 90 do
                page:fill(x, 500, 80, 100, 255)
                page:fill(x + 3, 503, 74, 94)
            end
            local panels = page:detect()
            assert.are.equal(3, #panels)
            assert.is_true(panels[1].y + panels[1].h <= 605 and panels[2].y >= 495, "cut along the gutter")
        end)
        it("should find the panels of a light page with black gutters along its sides", function()
            local page = newPage()
            page:fill(0, 0, 60, H)
            page:fill(W - 60, 0, 60, H)
            page:fill(60, 580, W - 120, 40)
            page:drawing(60, 40, W - 120, 540)
            page:drawing(60, 620, W - 120, 540)
            local panels = page:detect()
            assert.are.equal(2, #panels)
            assertAround(panels[1], { 60, 0, W - 120, 580 }, 12)
            assertAround(panels[2], { 60, 620, W - 120, 580 }, 12)
        end)
        it("should keep whole a light panel that a dark figure parts from its top to its bottom", function()
            local page = newPage(W, H, 0)
            page:fill(40, 40, 720, 500, 255)
            page:drawing(40, 40, 720, 500)
            -- a light panel parted by a dark figure 50 to 80 px wide, its outline wavy, a white sword across
            -- it touching neither side: two light areas more than a gutter apart
            page:fill(40, 580, 720, 580, 255)
            page:drawing(40, 580, 300, 580)
            page:drawing(460, 580, 300, 580)
            for y = 580, 1159 do
                local left = 360 + math.floor(15 * math.sin(y / 23))
                local right = 440 + math.floor(15 * math.sin(y / 31 + 1))
                page:fill(left, y, right - left, 1, 0)
            end
            page:fill(376, 860, 48, 3, 255)
            local panels = page:detect()
            assert.are.equal(2, #panels)
            assertAround(panels[2], { 40, 580, 720, 580 })
        end)
        it("should find the panels of a strip cropped tight to its frames, its border black", function()
            local page = newPage(W, 300)
            -- three hatched panels, their frames 2 px thick along the border of the bitmap
            local boxes = { { 0, 0, 250, 300 }, { 270, 0, 260, 300 }, { 550, 0, 250, 300 } }
            for _, box in ipairs(boxes) do
                local x, w = box[1], box[3]
                page:fill(x, 0, w, 2)
                page:fill(x, 298, w, 2)
                page:fill(x, 0, 2, 300)
                page:fill(x + w - 2, 0, 2, 300)
                page:hatching(x + 2, 2, w - 4, 296, 6)
            end
            local panels = page:detect()
            assert.are.equal(3, #panels)
            for i, box in ipairs(boxes) do
                assertAround(panels[i], box)
            end
        end)
    end)

    describe("along slanted gutters", function()
        it("should split panels separated by a slanted gutter", function()
            local page = newPage()
            page:panels({ 40, 40, 720, 500 })
            -- under it, two panels separated by a gutter slanting from x = 360 to 430
            page:slantedPair(360, 0.12, 20)
            page:drawing(60, 600, 280, 540)
            page:drawing(470, 600, 270, 540)
            local panels = page:detect()
            assert.are.equal(3, #panels)
            assertAround(panels[2], { 40, 580, 389, 580 })
            assertAround(panels[3], { 380, 580, 380, 580 })
        end)
        it("should cut along a narrow slanted gutter that a tone fills over a third of its length", function()
            local page = newPage()
            page:panels({ 40, 40, 720, 500 })
            -- under it, two panels separated by a gutter 8 px wide slanting from x = 360 to 394, filled
            -- with a tone (gray dots) over 35% of its length: too narrow to be seen from its frames
            local at = page:slantedPair(360, 0.06, 8)
            for y = 600, 799 do
                for x = at(y), at(y) + 7 do
                    if (x + y) % 2 == 0 then
                        page:set(x, y, 150)
                    end
                end
            end
            page:drawing(60, 600, 280, 540)
            page:drawing(470, 600, 270, 540)
            local panels = page:detect()
            assert.are.equal(3, #panels)
            assert.is_true(panels[2].x + panels[2].w <= 400 and panels[3].x >= 355, "cut along the gutter")
        end)
        it("should split two strips of a fan, their gutter slanted by 0.45 pixels per pixel", function()
            local page = newPage()
            page:panels({ 40, 40, 720, 500 })
            -- under it, two panels separated by a gutter slanting from x = 300 to 561: steeper than the
            -- slanted gutters looked for first
            page:slantedPair(300, 0.45, 20)
            page:drawing(60, 700, 200, 440)
            page:drawing(520, 600, 220, 440)
            local panels = page:detect()
            assert.are.equal(3, #panels)
            assertAround(panels[2], { 40, 580, 523, 580 }, 10)
            assertAround(panels[3], { 320, 580, 440, 580 }, 10)
        end)
        it("should cut a tier along its slanted gutters, each panel in a box of its own", function()
            local page = newPage()
            page:panels({ 40, 40, 720, 500 })
            -- under it, three panels: the gutters slant from x = 280 to 340, and from 540 to 470
            local y0, y1 = 580, 1159
            local function at(top, bottom, y)
                return math.floor(top + (bottom - top) * (y - y0) / (y1 - y0) + 0.5)
            end
            local sides = { { 40, 40 }, { 270, 330 }, { 290, 350 }, { 530, 460 }, { 550, 480 }, { 757, 757 } }
            for y = y0, y1 do
                for _, side in ipairs(sides) do
                    page:fill(at(side[1], side[2], y), y, 3, 1)
                end
            end
            for i = 1, #sides, 2 do
                local left, right = sides[i], sides[i + 1]
                page:fill(left[1], y0, right[1] - left[1] + 3, 3)
                page:fill(left[2], y1 - 2, right[2] - left[2] + 3, 3)
            end
            page:drawing(60, 640, 200, 460)
            page:drawing(360, 640, 150, 460)
            page:drawing(570, 640, 170, 460)
            -- a balloon over the first gutter joins the first two panels
            page:fill(230, 660, 140, 70, 255)
            page:frame(230, 660, 140, 70)
            local panels = page:detect()
            assert.are.equal(4, #panels)
            assertAround(panels[2], { 40, 580, 293, 580 }, 10)
            assertAround(panels[3], { 290, 580, 244, 580 }, 10)
            assertAround(panels[4], { 480, 580, 280, 580 }, 10)
        end)
        it("should find a strip under a big panel, their slanted gutter crossed by figures", function()
            local page = newPage()
            -- a big panel and a strip under it, the gutter between them slanting from y = 820 to 860
            local function slant(x, top)
                return math.floor(top + 40 * (x - 40) / 720 + 0.5)
            end
            page:fill(40, 40, 720, 3)
            page:fill(40, 1157, 720, 3)
            for x = 40, 759 do
                page:fill(x, slant(x, 820), 1, 3)
                page:fill(x, slant(x, 850), 1, 3)
            end
            for _, x in ipairs({ 40, 757 }) do -- (the sides of each panel)
                page:fill(x, 40, 3, slant(x, 820) - 40)
                page:fill(x, slant(x, 850), 3, 1160 - slant(x, 850))
            end
            page:drawing(60, 100, 680, 680)
            page:drawing(60, 900, 680, 240)
            -- figures over the gutter, where it is looked for first (a fifth and half across)
            page:fill(170, 760, 50, 140)
            page:fill(380, 760, 50, 140)
            local panels = page:detect()
            assert.are.equal(2, #panels)
            assert.is_true(panels[1].y + panels[1].h < 900 and panels[2].y > 800, "the gutter between them")
        end)
        it("should not cut a panel between slanted gutters along a white band of its hatching", function()
            local page = newPage()
            page:panels({ 40, 40, 720, 400 })
            -- a panel whose top and bottom frames slant (from y = 520 to 470, and from 830 to 880),
            -- hatched by slanted lines from frame to frame, over another panel: a white band between
            -- two hatching lines starts and ends in the gutters, past the frames
            local function top(x)
                return math.floor(520 - 50 * (x - 40) / 720 + 0.5)
            end
            local function bottom(x)
                return math.floor(830 + 50 * (x - 40) / 720 + 0.5)
            end
            for x = 40, 759 do
                page:fill(x, top(x), 1, 3)
                page:fill(x, bottom(x), 1, 3)
                page:fill(x, bottom(x) + 40, 1, 3) -- (the top frame of the panel under it)
            end
            page:fill(40, top(40), 3, bottom(40) - top(40))
            page:fill(757, top(757), 3, bottom(757) - top(757))
            page:fill(40, bottom(40) + 40, 3, 1160 - bottom(40) - 40)
            page:fill(757, bottom(757) + 40, 3, 1160 - bottom(757) - 40)
            page:fill(40, 1157, 720, 3)
            page:drawing(40, 960, 720, 190)
            for x0 = 60, 700, 12 do
                for y = top(x0) + 3, 1199 do
                    local x = x0 + math.floor((y - 470) * 0.05)
                    if x < 755 and y < bottom(x) then
                        page:fill(x, y, 2, 1)
                    end
                end
            end
            local panels = page:detect()
            assert.are.equal(3, #panels)
            assertAround(panels[2], { 40, 470, 720, 413 }, 12)
        end)
        it("should cut along a slanted gutter between two panels bleeding at the bottom, their frames joined at the top", function()
            local page = newPage()
            page:panels({ 40, 40, 720, 400 })
            -- under it, a frame line across the tier slanting from y = 470 to 530, then two panels
            -- bleeding at the page bottom, separated by a gutter slanting from x = 370 to 430
            local function top(x)
                return math.floor(470 + 60 * (x - 40) / 720 + 0.5)
            end
            for x = 40, 759 do
                page:fill(x, top(x), 1, 3)
            end
            page:fill(40, top(40), 3, H - top(40))
            page:fill(757, top(757), 3, H - top(757))
            for y = 500, H - 1 do
                local cut = 370 + math.floor((y - 500) * 60 / (H - 501))
                page:fill(cut - 14, y, 3, 1)
                page:fill(cut + 12, y, 3, 1)
            end
            page:drawing(60, 560, 280, 640)
            page:drawing(470, 560, 270, 640)
            assert.are.equal(3, #page:detect())
        end)
        it("should not cut a wide panel between two tiers along their gutters, followed through its picture", function()
            local page = newPage()
            -- two tiers of two framed panels, a balloon over the gutter of the upper one, and between the
            -- tiers a wide panel whose picture, two hatched shapes from its top frame to its bottom one,
            -- leaves a white band in line with the gutters of the tiers; figures cross the gutters between
            -- the tiers and the wide panel over 39% of their length: no straight gutter cuts the page, and
            -- the line along the gutters of the tiers and the white band is lined on both sides all along
            page:panels({ 40, 40, 355, 330 }, { 405, 40, 355, 330 })
            page:panels({ 40, 830, 355, 330 }, { 405, 830, 355, 330 })
            page:balloon(400, 200, 90, 60, 0.9)
            page:letters(340, 460, 180, 2, 30, 12, 16)
            page:frame(40, 420, 720, 360)
            page:hatching(300, 423, 95, 354, 3)
            page:hatching(405, 423, 96, 354, 3)
            page:figure(200, 395, 140, 45)
            page:figure(600, 805, 140, 45)
            local panels = page:detect()
            assertWhole(panels, { 40, 420, 720, 360 })
            assert.are.equal(5, #panels)
            assertAround(panels[4], { 40, 830, 355, 330 })
        end)
    end)

    describe("along gutters seen from their frames", function()
        it("should cut along a gutter that big letters cross, seen from the frames along it", function()
            -- (a gutter 40 px high, and a narrow one: 16 px, 1.3% of the page)
            for _, gap in ipairs({ 40, 16 }) do
                local page = newPage()
                page:panels({ 40, 40, 720, 500 }, { 40, 540 + gap, 720, 620 - gap })
                -- the black letters of a sound effect with white outlines, from the first panel into
                -- the second: the gutter crossed over 37% of its length, the frames hidden over 45% of it
                for x = 230, 450, 110 do
                    page:fill(x - 8, 470, 106, 190, 255)
                    page:fill(x, 478, 90, 174)
                end
                local panels = page:detect()
                assert.are.equal(2, #panels)
                assert.is_true(panels[1].y + panels[1].h <= 560 + gap and panels[2].y >= 520, "cut along the gutter")
            end
        end)
        it("should cut along a gutter that the letters of a sound effect hide along most of it", function()
            local page = newPage()
            -- two panels, the gutter between them slanting from y = 560 to 600
            local function slant(x, top)
                return math.floor(top + 40 * (x - 40) / 720 + 0.5)
            end
            page:fill(40, 70, 720, 3)
            page:fill(40, 1157, 720, 3)
            for x = 40, 759 do
                page:fill(x, slant(x, 557), 1, 3)
                page:fill(x, slant(x, 600), 1, 3)
            end
            for _, x in ipairs({ 40, 757 }) do
                page:fill(x, 70, 3, slant(x, 557) - 70)
                page:fill(x, slant(x, 600), 3, 1160 - slant(x, 600))
            end
            page:drawing(60, 100, 680, 420)
            page:drawing(60, 700, 680, 420)
            -- three big letters with white outlines over 58% of the gutter: its frames show at its left
            -- end, between the letters and at its right end, and stop short of the letters
            for x = 200, 560, 180 do
                page:fill(x - 8, 512, 156, 156, 255)
                page:fill(x, 520, 140, 140)
            end
            -- a mark above the first panel, that hides its top frame from the top of the page: the
            -- panel is framed on its sides and along the gutter
            for x = 380, 700, 20 do
                page:fill(x, 20, 6, 30)
            end
            local panels = page:detect()
            assert.are.equal(2, #panels)
            assert.is_true(panels[1].y + panels[1].h <= 625 and panels[2].y >= 555, "cut along the gutter")
        end)
        it("should not cut a panel along its speed lines where a shape with a white outline crosses them", function()
            local page = newPage()
            -- a panel bleeding left and right: two speed lines, in three pieces; a hatched figure across
            -- them, then a black shape with a white outline across them (the lines stop short of it),
            -- and no line again for a while beyond the shape: the lines do not go on behind it
            page:fill(0, 40, W, 3)
            page:fill(0, 597, W, 3)
            page:fill(780, 40, 2, 560)
            for _, piece in ipairs({ { 0, 50 }, { 310, 198 }, { 770, 30 } }) do
                page:fill(piece[1], 300, piece[2], 2)
                page:fill(piece[1], 330, piece[2], 2)
            end
            for x = 60, 294, 6 do
                page:fill(x, 43, 4, 554)
            end
            page:fill(508, 43, 236, 554, 255)
            page:fill(516, 43, 220, 554)
            page:panels({ 40, 640, 720, 520 })
            local panels = page:detect()
            assert.are.equal(2, #panels)
            assertAround(panels[1], { 0, 40, 800, 560 })
        end)
        it("should cut along a gutter that a balloon hides from its middle to its end", function()
            local page = newPage()
            page:panels({ 40, 40, 720, 400 })
            -- two panels side by side (their drawings away from the gutter between them)
            for _, x in ipairs({ 40, 420 }) do
                page:frame(x, 480, 340, 680)
                for i = 1, 6 do
                    page:fill(x + (x == 40 and 40 or 100), 480 + i * 90, 200, 2)
                end
            end
            -- a balloon over the lower half of their gutter and over their bottom frames: no frame
            -- shows in the last quarter of the gutter, and the outline of the balloon crosses it aslant
            page:balloon(480, 1010, 170, 185, 0.96)
            local panels = page:detect()
            assert.are.equal(3, #panels)
            assertAround(panels[1], { 40, 40, 720, 400 })
            assert.is_true(panels[2].x + panels[2].w <= 420 and panels[3].x >= 380, "cut along the gutter")
        end)
        it("should cut along a gutter between two tiers that a grain fills over a third of its length", function()
            local page = newPage()
            -- two tiers of a flashback page (two panels over three), their gutter between two frame lines
            -- filled on its left 36% with a grain, black fading to white: no frame shows there, the
            -- frames go on along the grain as black lines
            page:panels({ 40, 40, 340, 500 }, { 420, 40, 340, 500 },
                { 40, 580, 300, 580 }, { 370, 580, 170, 580 }, { 570, 580, 190, 580 })
            local seed = 1
            for y = 540, 579 do
                for x = 40, 299 do
                    seed = seed * 16807 % 2147483647
                    if seed / 2147483647 < 0.9 - 0.8 * (x - 40) / 260 then
                        page:set(x, y, 0)
                    end
                end
            end
            local panels = page:detect()
            assert.are.equal(5, #panels)
            assert.is_true(panels[1].y + panels[1].h <= 580 and panels[3].y >= 540, "cut along the gutter")
        end)
        it("should cut along a narrow gutter that a balloon hides in its middle", function()
            -- (between black frames; not between gray lines, the speed lines of a drawing)
            for _, level in ipairs({ 0, 150 }) do
                local page = newPage()
                page:panels({ 40, 40, 720, 400 })
                -- two panels bleeding at the bottom of the page, a gutter of 5 px between them
                for _, x in ipairs({ 40, 402 }) do
                    page:fill(x, 480, 357, 3)
                    page:fill(x, 480, 3, 720, x == 40 and 0 or level)
                    page:fill(x + 354, 480, 3, 720, x == 40 and level or 0)
                    for i = 1, 4 do
                        page:fill(x + 60, 480 + i * 130, 200, 2)
                    end
                end
                -- a balloon over 59% of the gutter, from near its top: its outline reads as a frame
                -- across the gutter, whose mouth is open between the corners of the panels
                page:balloon(399, 740, 150, 200, 0.96)
                local panels = page:detect()
                assert.are.equal(level == 0 and 3 or 2, #panels)
                if level == 0 then
                    assert.is_true(panels[2].x + panels[2].w <= 405 and panels[3].x >= 393, "cut along the gutter")
                end
            end
        end)
        it("should not cut a borderless picture under a tier along the narrow gutter of the tier", function()
            local page = newPage()
            -- two tiers of two framed panels, a gutter of 5 px between them; between the tiers, 2 px from
            -- their frames, a borderless picture (a crosshatching): the band of the gutter goes on white
            -- into its top, where the frames stop and nothing hides them, then a figure crosses it
            page:panels({ 40, 40, 357, 340 }, { 402, 40, 358, 340 })
            page:panels({ 40, 880, 357, 280 }, { 402, 880, 358, 280 })
            page:hatching(60, 382, 681, 496, 6, true)
            page:fill(392, 382, 15, 496, 255)
            page:fill(370, 700, 60, 90)
            local panels = page:detect()
            assert.are.equal(5, #panels)
            assertWhole(panels, { 60, 382, 681, 496 })
        end)
        it("should not cut through an inset laid over a narrow gutter with a white margin around it", function()
            local page = newPage()
            page:panels({ 40, 40, 720, 400 })
            -- two panels side by side, a gutter of 5 px between them, and a framed inset over the middle of
            -- the gutter, a white margin of 8 px around it: the frames of the panels stop short of it
            page:panels({ 40, 480, 357, 680 }, { 402, 480, 358, 680 })
            page:fill(292, 662, 216, 316, 255)
            page:frame(300, 670, 200, 300)
            page:fill(330, 720, 40, 200)
            page:fill(430, 720, 40, 200)
            assertWhole(page:detect(), { 300, 670, 200, 300 })
        end)
        it("should cut along a band framed on both sides along half of it, not a quarter of it", function()
            for _, half in ipairs({ false, true }) do
                local page = newPage()
                -- a panel bleeding at the top and sides (a hatching), crossed from edge to edge by a white
                -- band 15 px high, itself crossed over 35% of its length by black strokes and lined above
                -- and below by pieces of lines: above along half of it, below along 40% of it, a quarter
                -- of it lined on both sides at once (or both along the same half)
                page:fill(0, 557, W, 3)
                page:hatching(0, 40, W, 190, 8)
                page:hatching(0, 326, W, 231, 8)
                for x = 0, 720, 60 do
                    page:fill(x, 200, 21, 150)
                    page:fill(x + 21, 267, 30, 3)
                    if half then
                        page:fill(x + 21, 285, 30, 3)
                    else
                        page:fill(x + 36, 285, 24, 3)
                    end
                end
                page:panels({ 40, 600, 720, 560 })
                local panels = page:detect()
                if half then
                    assert.are.equal(3, #panels)
                    assert.is_true(panels[1].y + panels[1].h <= 300 and panels[2].y >= 260, "cut along the band")
                else
                    assert.are.equal(2, #panels)
                    assertAround(panels[1], { 0, 40, 800, 520 })
                end
            end
        end)
        it("should not cut a panel along two lines of its drawing that stop half-way, a balloon beyond", function()
            local page = newPage()
            -- a panel bleeding at the top; two black lines 5 px apart from the top of the page along 55%
            -- of it (the gloom lines behind a face), then nothing, then a balloon over its bottom frame:
            -- a narrow gutter has its frames near both of its ends
            page:fill(40, 0, 3, 600)
            page:fill(757, 0, 3, 600)
            page:fill(40, 597, 720, 3)
            page:fill(394, 0, 3, 360)
            page:fill(402, 0, 3, 360)
            for i = 1, 4 do
                page:fill(80, i * 110, 250, 2)
                page:fill(470, i * 110, 250, 2)
            end
            page:balloon(399, 560, 60, 90, 0.9)
            page:panels({ 40, 720, 720, 440 })
            local panels = page:detect()
            assert.are.equal(2, #panels)
            assertAround(panels[1], { 40, 0, 720, 650 })
        end)
        it("should not cut through a figure standing beside stacked panels, along their gutter", function()
            local page = newPage()
            -- two stacked panels, and a hatched figure beside them whose sound effect lies over their
            -- right frames and the end of their gutter: the gutter is framed on both sides along the
            -- panels, and crossed by the figure from there to its end
            page:panels({ 40, 40, 440, 190 }, { 40, 270, 440, 190 })
            for y = 50, 450, 12 do
                page:fill(560, y, 200, 6)
            end
            page:fill(470, 110, 90, 270)
            page:panels({ 40, 500, 340, 660 }, { 420, 500, 340, 660 })
            local panels = page:detect()
            assert.are.equal(3, #panels)
            assertAround(panels[1], { 40, 40, 720, 420 })
        end)
        it("should cut along a gutter that two caption boxes cross, one above the other", function()
            local page = newPage()
            -- under a wide panel, two panels side by side, a gutter of 12 px between them, crossed over 38%
            -- of its length by two boxes of text, one above the other: the frames of the upper one, 125 px
            -- high, are as far apart as those of a box with a picture
            page:panels({ 40, 40, 720, 480 })
            page:panels({ 40, 560, 354, 600 }, { 406, 560, 354, 600 })
            page:fill(280, 640, 240, 125, 255)
            page:frame(280, 640, 240, 125)
            page:letters(300, 500, 654, 4, 26, 16, 18)
            page:fill(300, 800, 200, 100, 255)
            page:frame(300, 800, 200, 100)
            page:letters(316, 484, 812, 3, 26, 16, 18)
            local panels = page:detect()
            assert.are.equal(3, #panels)
            assert.is_true(panels[2].x + panels[2].w <= 410 and panels[3].x >= 390, "cut along the gutter")
        end)
        it("should not cut a panel bleeding off the top of the page along the narrow gutter of the tier under it", function()
            local page = newPage()
            -- a panel bleeding off the top and the sides of the page, its frame along its bottom shared by
            -- the two panels of a tier under it, a gutter of 4 px between them; in its picture (a
            -- hatching), a pole in line with the gutter: two black lines 4 px apart, crossed by rungs on
            -- 30% of its length, which frame the band of the gutter up to the top of the page
            page:hatching(0, 0, 385, 597, 6)
            page:hatching(415, 0, 385, 597, 6)
            page:fill(395, 0, 3, 597)
            page:fill(402, 0, 3, 597)
            for y = 10, 590, 10 do
                page:fill(398, y, 4, 3)
            end
            page:fill(0, 597, W, 3)
            page:panels({ 40, 597, 358, 563 }, { 402, 597, 358, 563 })
            -- (the page is shown whole)
            assertNotThrough(page:detect(), { 0, 0, W, 597 })
        end)
        it("should not cut a panel bleeding off the bottom of the page along the narrow gutter of the tier above it", function()
            local page = newPage()
            -- the page of the case above upside down: a tier of two panels, a gutter of 4 px between them, above a
            -- panel bleeding off the bottom and the sides of the page, which shares their bottom frame, a pole in
            -- line with the gutter in its picture
            page:hatching(0, 603, 385, 597, 6)
            page:hatching(415, 603, 385, 597, 6)
            page:fill(395, 603, 3, 597)
            page:fill(402, 603, 3, 597)
            for y = 607, 1187, 10 do
                page:fill(398, y, 4, 3)
            end
            page:fill(0, 600, W, 3)
            page:panels({ 40, 40, 358, 563 }, { 402, 40, 358, 563 })
            -- (the page is shown whole)
            assertNotThrough(page:detect(), { 0, 603, W, 597 })
        end)
        it("should cut along the gutter of a tier down to the bottom of the page that a box crosses", function()
            local page = newPage()
            -- under a wide panel, two framed panels down to the bottom edge of the page (a scan cropped at its
            -- frames), a gutter of 10 px between them, crossed over a tenth of its length by a balloon box with
            -- two lines of text, wider than half the tier: its top frame is a line across the band as long as
            -- that of a panel bleeding off the bottom of the page, but the band is crossed after it as a gutter
            -- is, not as a picture
            page:panels({ 40, 40, 720, 500 }, { 40, 580, 355, 620 }, { 405, 580, 355, 620 })
            page:fill(200, 850, 400, 62, 255)
            page:frame(200, 850, 400, 62)
            page:letters(220, 580, 862, 2, 22, 14, 16)
            local panels = page:detect()
            assert.are.equal(3, #panels)
            assert.is_true(panels[2].x + panels[2].w <= 410 and panels[3].x >= 390, "cut along the gutter")
        end)
    end)

    describe("along the frames of strips", function()
        it("should find a framed strip and the borderless picture under it, whose figure stands over its frame", function()
            local page = newPage()
            -- a strip bleeding at the top and at the left of the page, framed at the right and at the
            -- bottom; under it, with no gutter, a picture bleeding at the left, right and bottom, two
            -- fists of its figure over the frame of the strip (40% of it hidden)
            page:fill(0, 397, 720, 3)
            page:fill(717, 0, 3, 400)
            page:drawing(40, 40, 640, 320)
            for i = 0, 4 do
                for x = 0, W - 1 do
                    page:fill(x, 470 + i * 120 + math.floor(x * 0.19), 1, 2)
                end
            end
            page:fill(330, 520, 140, 420)
            page:fill(100, 1100, 600, 100)
            page:balloon(250, 410, 70, 90, 0.93)
            page:balloon(540, 400, 75, 80, 0.93)
            local panels = page:detect()
            assert.are.equal(2, #panels)
            assertAround(panels[1], { 0, 0, 720, 405 })
            assertAround(panels[2], { 0, 405, 800, 795 })
        end)
        it("should not cut a panel along a line of its drawing that ends on its frame on both sides", function()
            local page = newPage()
            -- a big panel with a horizon from its left frame to its right frame, a cloud over it: the
            -- frame goes on beyond the line at both ends (the frame of a strip turns there)
            page:frame(40, 40, 720, 700)
            page:fill(43, 300, 714, 2)
            page:balloon(400, 300, 100, 120, 0.93)
            page:drawing(40, 360, 720, 360)
            page:panels({ 40, 780, 720, 380 })
            local panels = page:detect()
            assert.are.equal(2, #panels)
            assertAround(panels[1], { 40, 40, 720, 700 })
        end)
        it("should show whole a page of a wide panel, stacked panels and a figure over them all", function()
            local page = newPage()
            -- a wide panel; under it two stacked panels and, beside them, a borderless figure bleeding
            -- at the right and at the bottom, its head over the bottom frame of the wide panel and the
            -- letters of a sound effect over the right frames of the stacked ones: the wide panel is no
            -- strip beside a picture, a gutter enters what would be the picture
            page:panels({ 40, 40, 720, 300 }, { 40, 380, 330, 370 }, { 40, 790, 330, 370 })
            for y = 460, 1190, 14 do
                page:fill(420, y, 380, 6)
            end
            page:fill(540, 440, 100, 760)
            page:fill(360, 520, 70, 480)
            page:balloon(560, 345, 90, 110, 0.93)
            assert.are.equal(0, #page:detect())
        end)
        it("should cut a page of a wide panel, stacked panels and a figure over them into all of them", function()
            local page = newPage()
            -- as above, but the gutter of the stacked panels opens beside the figure, between the corners
            -- of their frames (a sound effect lies against the right frame of the first one only): the
            -- wide panel, the figure, and the two stacked panels
            page:panels({ 40, 40, 720, 300 }, { 40, 380, 330, 370 }, { 40, 790, 330, 370 })
            for i = 0, 4 do
                for x = 400, W - 1 do
                    page:fill(x, 470 + i * 120 + math.floor((x - 400) * 0.19), 1, 2)
                end
            end
            page:fill(540, 440, 100, 760)
            page:fill(370, 520, 62, 150)
            page:balloon(560, 345, 90, 110, 0.93)
            local panels = page:detect()
            assert.are.equal(4, #panels)
            assertAround(panels[1], { 40, 40, 720, 305 })
            assertAround(panels[2], { 375, 345, 425, 855 })
            assertAround(panels[3], { 40, 380, 335, 370 })
            assertAround(panels[4], { 40, 790, 330, 370 })
        end)
    end)

    describe("in a region that no gutter cuts", function()
        it("should keep a panel whose frame a sound effect breaks in two pieces whole", function()
            local page = newPage()
            page:panels({ 40, 40, 720, 380 }, { 40, 920, 720, 240 })
            -- the frame of the second panel in two pieces, each with a letter of a sound effect,
            -- their boxes overlapping by half the smaller one
            page:fill(40, 460, 3, 420) -- the first piece: the left side,
            page:fill(40, 460, 260, 3) -- the top up to x = 300,
            page:fill(40, 877, 130, 3) -- the bottom up to x = 170,
            page:fill(200, 463, 60, 140) -- and a letter
            page:fill(757, 460, 3, 420) -- the second piece: the right side,
            page:fill(310, 460, 450, 3) -- the top from x = 310,
            page:fill(180, 877, 580, 3) -- the bottom from x = 180,
            page:fill(220, 720, 60, 157) -- and a letter
            page:drawing(330, 520, 400, 320)
            local panels = page:detect()
            assert.are.equal(3, #panels)
            assertAround(panels[2], { 40, 460, 720, 420 }, 12)
        end)
        it("should keep a bleeding panel whose drawing breaks its frame in two pieces whole", function()
            local page = newPage()
            -- a panel bleeding at the top left of the page, its right side broken in two pieces, each
            -- with a part of the drawing, which interlock without a gutter between them
            page:fill(397, 0, 3, 290)
            page:fill(397, 300, 3, 300)
            page:fill(0, 597, 400, 3)
            page:fill(50, 278, 349, 8)
            page:fill(50, 300, 349, 8)
            for x = 60, 360, 20 do
                page:fill(x, 286, 8, 12) -- (from the upper piece)
                page:fill(x + 10, 290, 8, 10) -- (from the lower piece)
            end
            page:drawing(40, 40, 340, 220)
            page:drawing(40, 330, 340, 240)
            page:panels({ 40, 640, 360, 520 }, { 440, 40, 320, 520 }, { 440, 620, 320, 540 })
            local panels = page:detect()
            assert.are.equal(4, #panels)
            assertAround(panels[1], { 0, 0, 400, 600 }, 12)
        end)
        it("should keep whole a panel drawn in two framed pieces with the rest of its drawing between them", function()
            local page = newPage()
            -- a panel whose side frames a sound effect interrupts over 30 px: two pieces framed on
            -- three sides, apart, with strokes of the drawing across the band between them
            for _, piece in ipairs({ { 40, 240 }, { 310, 290 } }) do
                local y, h = piece[1], piece[2]
                page:fill(40, y, 3, h)
                page:fill(757, y, 3, h)
                page:fill(43, y + 40, 714, h - 80)
            end
            page:fill(40, 40, 720, 3)
            page:fill(40, 597, 720, 3)
            for x = 60, 740, 5 do
                page:fill(x, 281, 2, 28)
            end
            page:panels({ 40, 640, 720, 520 })
            local panels = page:detect()
            assert.are.equal(2, #panels)
            assertAround(panels[1], { 40, 40, 720, 560 })
        end)
        it("should separate framed panels whose gutters are 2 px wide and a little slanted", function()
            local page = newPage()
            page:grid(function(y) return 398 + math.floor(4 * (y - 40) / 1120) end,
                function(x) return 598 + math.floor(4 * (x - 40) / 720) end,
                function(x) return 598 + math.floor(4 * (x - 40) / 720) end)
            local panels = page:detect()
            assert.are.equal(4, #panels)
            assertAround(panels[1], { 40, 40, 360, 560 }, 8)
            assertAround(panels[4], { 400, 600, 360, 560 }, 8)
        end)
        it("should not join the titles above two tiers along the 2 px gutters between their panels", function()
            local page = newPage()
            -- two tiers of two framed panels 2 px apart, a title over both panels above each tier: the
            -- frames on both sides of a gutter share cells of the coverage audit, whose ink is in the
            -- panels, not left out between the two titles
            page:letters(160, 640, 66, 1, 0)
            page:panels({ 40, 100, 364, 440 }, { 406, 100, 354, 440 })
            page:letters(160, 640, 568, 1, 0)
            page:panels({ 40, 610, 364, 550 }, { 406, 610, 354, 550 })
            local panels = page:detect()
            assert.are.equal(4, #panels)
            for _, p in ipairs(panels) do
                assert.is_true(p.y + p.h <= 600 or p.y >= 590, "a panel across the two tiers")
            end
            assertAround(panels[1], { 40, 100, 364, 440 })
            assertAround(panels[4], { 406, 610, 354, 550 })
        end)
        it("should keep apart two panels of a grid that touch at a corner only", function()
            local page = newPage()
            -- a 2 x 2 grid, its horizontal gutter 2 px lower on the right: the top right panel ends on the
            -- row above the first one of the bottom left panel
            page:grid(function() return 398 end, function() return 596 end, function() return 598 end)
            assert.are.equal(4, #page:detect())
        end)
        it("should not let the box of a panel reach over the one above it with the dark margin of a scan", function()
            local page = newPage(W, H, 200)
            -- on gray paper, two framed panels 2 px apart, one above the other, and a dark band along the
            -- right page edge, from the lower part of the upper panel down to the bottom of the page,
            -- touching the frame of the lower panel only: the margin of a scan, darker towards the edge
            page:panels({ 40, 40, 720, 560 }, { 40, 602, 740, 558 })
            page:fill(780, 480, 20, H - 480, 100)
            local panels = page:detect()
            assert.are.equal(2, #panels)
            assert.is_true(panels[2].y >= 590, "the lower panel over the upper one")
            assertApart(panels)
        end)
        it("should keep in its panel a balloon that a white halo parts from the drawing", function()
            local page = newPage()
            -- a framed panel, a black sky at its top; a balloon over its top frame (straight top and sides,
            -- its bottom an arc), a white halo 4 px wide around it in the panel; a framed panel under it
            page:frame(40, 330, 720, 560)
            page:fill(43, 333, 714, 117)
            page:drawing(40, 460, 720, 400)
            local function bottom(x)
                x = math.max(250, math.min(549, x))
                return 320 + math.floor(30 * math.sqrt(math.max(0, 1 - ((x - 399.5) / 150) ^ 2)))
            end
            for y = 196, 358 do
                for x = 246, 553 do
                    if x >= 250 and x <= 549 and y >= 200 and y <= bottom(x) then
                        local outline = x < 253 or x > 546 or y < 203 or y > bottom(x) - 3
                        page:set(x, y, outline and 0 or 255)
                    elseif y <= bottom(x) + 4 then
                        page:set(x, y, 255)
                    end
                end
            end
            for x = 290, 500, 20 do
                page:fill(x, 240, 12, 16)
            end
            page:panels({ 40, 930, 720, 230 })
            local panels = page:detect()
            assert.are.equal(2, #panels)
            assertAround(panels[1], { 40, 200, 720, 690 })
        end)
        it("should find painted panels without frames", function()
            local page = newPage()
            -- the first one with a pale sky (lighter than ink) at its top, over clouds
            page:fill(40, 40, 720, 540, 120)
            for x = 40, 759 do
                page:fill(x, 40, 1, 170 + 40 * (math.floor(x / 37) % 3), 240)
            end
            page:drawing(40, 40, 720, 540, 30)
            -- (and masts up to its top: no frame line along its sides)
            page:fill(100, 40, 3, 400, 30)
            page:fill(700, 40, 3, 400, 30)
            page:fill(40, 620, 720, 540, 120)
            page:drawing(40, 620, 720, 540, 30)
            local panels = page:detect()
            assert.are.equal(2, #panels)
            assertAround(panels[2], { 40, 620, 720, 540 })
        end)
        it("should give a chapter title under a panel to that panel", function()
            local page = newPage()
            page:panels({ 40, 40, 720, 500 }, { 40, 580, 720, 450 })
            -- the letters of a title, 50 px under the second panel
            for i = 0, 8 do
                page:fill(180 + i * 50, 1080, 36, 50)
                page:fill(190 + i * 50, 1090, 16, 30, 255)
            end
            local panels = page:detect()
            assert.are.equal(2, #panels)
            assertAround(panels[1], { 40, 40, 720, 500 })
            assert.is_true(panels[2].y + panels[2].h >= 1130, "the title is in the second panel")
        end)
    end)

    describe("with content outside the panels", function()
        it("should not widen a panel over the next one to hold a caption between two tiers", function()
            local page = newPage()
            -- two lines of a caption at the top of the tall gutter between two tiers, wider than the panel
            -- above it: that panel widened to hold it would cover a quarter of the panel beside it
            page:panels({ 40, 40, 350, 460 }, { 410, 40, 350, 460 })
            page:letters(40, 500, 520, 2, 30)
            page:panels({ 40, 700, 350, 460 }, { 410, 700, 350, 460 })
            local panels = page:detect()
            assert.are.equal(4, #panels)
            assertApart(panels)
            assertAround(panels[1], { 40, 40, 350, 460 })
        end)
        it("should not widen a panel over the next one to hold the dark margin of a scan", function()
            local page = newPage(W, H, 200)
            -- on gray paper, a dark band along the top edge of the page, above the first panel of a tier
            -- and a quarter of the second one
            page:fill(40, 3, 460, 15, 60)
            page:panels({ 40, 60, 350, 480 }, { 410, 60, 350, 480 }, { 40, 620, 720, 540 })
            local panels = page:detect()
            assert.are.equal(3, #panels)
            assertApart(panels)
            assertAround(panels[1], { 40, 60, 350, 480 })
        end)
        it("should not take the band between the frame of an album page and its edge for a panel", function()
            local page = newPage()
            -- a running header (a title between two rules), a printed frame around two framed panels, a
            -- rule above an empty band at the foot of the page, and along the left page edge beside that
            -- band, parted from it by white, the shadow of the binding down to the bottom of the page
            page:fill(30, 30, 740, 2)
            page:letters(250, 550, 42, 1, 0)
            page:fill(30, 75, 740, 2)
            page:fill(30, 150, 740, 1)
            page:fill(30, 1019, 740, 1)
            page:fill(30, 150, 1, 870)
            page:fill(769, 150, 1, 870)
            page:panels({ 50, 170, 700, 410 }, { 50, 600, 700, 400 })
            page:figure(400, 375, 120, 150)
            page:figure(400, 800, 120, 150)
            page:fill(30, 1100, 740, 2)
            page:fill(3, 1102, 3, H - 1102)
            local panels = page:detect()
            assert.are.equal(2, #panels)
            assertAround(panels[1], { 50, 170, 700, 410 })
            assertAround(panels[2], { 50, 600, 700, 400 })
        end)
        it("should give a title in big letters without a frame to the one panel it lies along", function()
            -- the big letters of a title without a frame (60 px wide, 70 or 80 px high, at two heights), in
            -- a strip as wide as the framed panel under it, a tier of two panels under that
            local function title(page)
                for i = 0, 6 do
                    page:fill(40 + i * 110, 40 + (i % 2) * 60, 60, i % 2 == 0 and 80 or 70)
                end
            end
            local page = newPage()
            title(page)
            page:panels({ 40, 200, 720, 460 }, { 40, 700, 350, 460 }, { 410, 700, 350, 460 })
            local panels = page:detect()
            assert.are.equal(3, #panels)
            assertAround(panels[1], { 40, 40, 720, 620 })
            -- above two panels side by side, the title stays a panel of its own
            page = newPage()
            title(page)
            page:panels({ 40, 200, 350, 460 }, { 410, 200, 350, 460 }, { 40, 700, 720, 460 })
            panels = page:detect()
            assert.are.equal(4, #panels)
            assertAround(panels[1], { 40, 40, 720, 130 })
        end)
    end)

    describe("on a page that is not made of panels", function()
        it("should find no panels on a text page with a small picture", function()
            local page = newPage()
            page:panels({ 300, 60, 200, 200 })
            for line = 0, 40 do
                for word = 0, 9 do
                    page:fill(60 + word * 68, 300 + line * 20, 50, 10)
                end
            end
            assert.are.equal(0, #page:detect())
        end)
        it("should find no panels on a text page with a picture and a black box of white text", function()
            local page = newPage()
            -- a framed picture, and a painted box with lines of white letters in it: one picture
            page:panels({ 40, 300, 330, 700 })
            page:fill(420, 40, 340, 1120)
            for y = 150, 1000, 40 do
                for x = 450, 720, 18 do
                    page:fill(x, y, 10, 14, 255)
                end
            end
            assert.are.equal(0, #page:detect())
        end)
        it("should find no panels on a page that is a single panel, with or without an inset", function()
            local page = newPage()
            page:panels({ 40, 40, 720, 1120 })
            assert.are.equal(0, #page:detect())
            page = newPage()
            page:panels({ 40, 40, 720, 1120 })
            page:fill(500, 80, 220, 220, 255)
            page:panels({ 500, 80, 220, 220 })
            assert.are.equal(0, #page:detect())
        end)
        it("should find no panels on an empty page, or without a bitmap", function()
            assert.are.equal(0, #newPage():detect())
            local bmp = ffi.new("WILLUSBITMAP")
            k2pdfopt.bmp_init(bmp)
            assert.are.equal(0, #PanelDetection.findPanels(bmp))
        end)
    end)

    describe("on other bitmaps", function()
        it("should find the panels of an RGB page", function()
            local page = newPage(W, H, 255, 24)
            -- red frames
            for _, box in ipairs({ { 40, 40, 720, 540 }, { 40, 620, 720, 540 } }) do
                for y = box[2], box[2] + box[4] - 1 do
                    local row = page.data + y * W * 3
                    for x = box[1], box[1] + box[3] - 1 do
                        if y < box[2] + 3 or y >= box[2] + box[4] - 3 or x < box[1] + 3 or x >= box[1] + box[3] - 3 then
                            row[x * 3], row[x * 3 + 1], row[x * 3 + 2] = 200, 20, 20
                        end
                    end
                end
            end
            local panels = page:detect()
            assert.are.equal(2, #panels)
            assertAround(panels[2], { 40, 620, 720, 540 })
        end)
        it("should find the panels on gray paper, and keep a light tone on white paper as ink", function()
            local page = newPage(W, H, 200)
            -- framed panels on gray paper (200), a light tone (190) in two of them
            page:panels({ 40, 40, 720, 500 }, { 40, 580, 350, 580 }, { 410, 580, 350, 580 })
            page:fill(60, 300, 680, 200, 190)
            page:fill(60, 900, 310, 200, 190)
            local panels = page:detect()
            assert.are.equal(3, #panels)
            assertAround(panels[3], { 410, 580, 350, 580 })
            -- on white paper, a panel painted with a tone at 220, without a frame
            page = newPage()
            page:panels({ 40, 40, 720, 500 }, { 40, 580, 350, 580 })
            page:fill(410, 580, 350, 580, 220)
            page:drawing(410, 580, 350, 580)
            panels = page:detect()
            assert.are.equal(3, #panels)
            assertAround(panels[3], { 410, 580, 350, 580 })
        end)
        it("should drop the grain of gray paper, and keep a screentone of isolated dots on white paper as ink", function()
            local page = newPage(W, H, 200)
            -- framed panels on gray paper (200), and all over the page the specks of its grain (175, just
            -- under the ink threshold): too many for a clean gutter
            local boxes = { { 40, 40, 720, 500 }, { 40, 580, 350, 580 }, { 410, 580, 350, 580 } }
            page:panels(unpack(boxes))
            page:grain(2, 2, W - 3, H - 3, 175, 40)
            local panels = page:detect()
            assert.are.equal(3, #panels)
            for i, box in ipairs(boxes) do
                assertAround(panels[i], box)
            end
            -- on white paper, the same specks close together: the screentone of a borderless panel, with
            -- a figure on it
            page = newPage()
            page:panels({ 40, 40, 720, 500 }, { 40, 580, 350, 580 })
            page:grain(410, 580, 759, 1159, 175, 4)
            page:figure(585, 870, 40, 100)
            panels = page:detect()
            assert.are.equal(3, #panels)
            assertAround(panels[3], { 410, 580, 350, 580 })
        end)
        it("should find panels painted a flat gray that covers most of the page", function()
            local page = newPage()
            -- four panels painted gray (200) without frames, white gutters between them
            local boxes = { { 40, 40, 340, 540 }, { 420, 40, 340, 540 },
                { 40, 620, 340, 540 }, { 420, 620, 340, 540 } }
            for _, box in ipairs(boxes) do
                page:fill(box[1], box[2], box[3], box[4], 200)
                page:drawing(unpack(box))
            end
            local panels = page:detect()
            assert.are.equal(4, #panels)
            for i, box in ipairs(boxes) do
                assertAround(panels[i], box)
            end
        end)
        it("should analyse a big page downscaled, and give the panels in its pixels", function()
            local page = newPage(2 * W, 2 * H)
            page:panels({ 80, 80, 1440, 1080 }, { 80, 1240, 1440, 1080 })
            local info = {}
            local panels = page:detect(info)
            assert.are.equal(2, info.scale)
            assert.are.equal("panels", info.page_class)
            assertAround(panels[1], { 80, 80, 1440, 1080 }, 8)
            assertAround(panels[2], { 80, 1240, 1440, 1080 }, 8)
        end)
    end)

    describe("on a double page, given the shape of the pages of its book", function()
        -- two pages of a book of upright pages scanned as one image, 1600 x 1130
        local W2, H2 = 1600, 1130
        local UPRIGHT = { page_aspect = 0.707 }
        -- one framed picture across both pages, a hatching and a drawing in it, and the white seam where
        -- the two pages meet, seam px wide, down the fold
        local function spread(seam)
            local page = newPage(W2, H2)
            page:frame(60, 60, 1480, 1010)
            page:hatching(63, 400, 1474, 300, 8)
            page:drawing(60, 60, 1480, 1010)
            page:fill(800 - seam / 2, 0, seam, H2, 255)
            return page
        end
        it("should show whole a picture across the fold, which the seam parts in two without the profile", function()
            local info = {}
            assert.are.equal(0, #spread(12):detect(info, UPRIGHT))
            -- (the seam, given the ink of its two sides from the top of the frame to its bottom)
            assertAround(info.fold, { 794, 60, 12, 1010 })
            info = {}
            local panels = spread(12):detect(info)
            assert.are.equal(2, #panels)
            assertAround(panels[1], { 60, 60, 734, 1010 })
            assertAround(panels[2], { 806, 60, 734, 1010 })
            assert.is_nil(info.fold)
        end)
        it("should show whole a picture across a fold whose seam is 3.5% of the page wide", function()
            assert.are.equal(0, #spread(56):detect(nil, UPRIGHT))
            assert.are.equal(2, #spread(56):detect())
        end)
        it("should cut two pages with their own margins at the fold, with or without the profile", function()
            -- two framed panels on each page, a white band of 120 px between the pages (7.5% of the width)
            local function pages()
                local page = newPage(W2, H2)
                for _, x in ipairs({ 0, 800 }) do
                    page:panels({ x + 60, 60, 680, 480 }, { x + 60, 590, 680, 480 })
                end
                return page
            end
            for _, profile in ipairs({ UPRIGHT, false }) do
                local panels = pages():detect(nil, profile or nil)
                assert.are.equal(4, #panels)
                assertAround(panels[1], { 60, 60, 680, 480 })
                assertAround(panels[4], { 860, 590, 680, 480 })
            end
        end)
        it("should keep whole the wide strips across the fold, one box each", function()
            -- three framed strips across both pages, the seam 12 px wide down the fold
            local function strips()
                local page = newPage(W2, H2)
                page:panels({ 60, 60, 1480, 300 }, { 60, 400, 1480, 300 }, { 60, 740, 1480, 330 })
                page:fill(794, 0, 12, H2, 255)
                return page
            end
            local panels = strips():detect(nil, UPRIGHT)
            assert.are.equal(3, #panels)
            assertAround(panels[2], { 60, 400, 1480, 300 })
            assert.are.equal(6, #strips():detect())
        end)
        it("should show whole a dark double page, its light picture across the fold", function()
            -- a light picture across both pages on a black page, the white seam down the fold
            local function dark()
                local page = newPage(W2, H2, 0)
                page:fill(60, 60, 1480, 1010, 255)
                page:hatching(60, 400, 1480, 300, 8)
                page:drawing(60, 60, 1480, 1010)
                page:fill(794, 0, 12, H2, 255)
                return page
            end
            assert.are.equal(0, #dark():detect(nil, UPRIGHT))
            assert.are.equal(2, #dark():detect())
        end)
        it("should not take a wide page of a book of wide pages for a double page", function()
            local panels = spread(12):detect(nil, { page_aspect = 1.4 })
            assert.are.equal(2, #panels)
            assertAround(panels[1], { 60, 60, 734, 1010 })
        end)
        -- two pages side by side, each with a column of two panels, the white band between the panels of the
        -- two pages band px wide: framed panels with a drawing, or if painted, gray boxes with a drawing
        local function twoPages(band, painted)
            local page = newPage(W2, H2)
            local b0 = 800 - math.floor(band / 2) -- (the first column of the band)
            local boxes = {}
            for _, y in ipairs({ 40, 585 }) do
                table.insert(boxes, { 40, y, b0 - 40, 505 })
                table.insert(boxes, { b0 + band, y, 1560 - b0 - band, 505 })
            end
            for _, box in ipairs(boxes) do
                if painted then
                    page:fill(box[1], box[2], box[3], box[4], 160)
                    page:drawing(unpack(box))
                else
                    page:panels(box)
                end
            end
            return page, boxes
        end
        it("should find the panels of two pages that face each other across a narrow band, one by one", function()
            -- (bands of 3.7% and of 5% of the width: the frames of the panels run along them)
            for _, band in ipairs({ 59, 80 }) do
                local page, boxes = twoPages(band)
                local panels = page:detect(nil, UPRIGHT)
                assert.are.equal(4, #panels)
                for i, box in ipairs(boxes) do
                    assertAround(panels[i], box)
                end
                assert.are.equal(4, #twoPages(band):detect())
            end
        end)
        it("should still show whole a picture across the fold with dark lines along its cut", function()
            -- the picture across the fold, the thin dark line along the inner edge of the scan of each page on
            -- both sides of the seam over two runs of 12% of the height, and a black shape at the cut
            local page = spread(12)
            for _, y in ipairs({ 150, 800 }) do
                page:fill(790, y, 2, 136, 60)
                page:fill(808, y, 2, 136, 60)
            end
            page:figure(800, 600, 50, 40)
            page:fill(794, 0, 12, H2, 255)
            assert.are.equal(0, #page:detect(nil, UPRIGHT))
        end)
        it("should still join the panels of two pages painted up to their edges, without frames", function()
            -- (a known limit: without a frame darker than their inside, their sides along the band are not told
            -- from a picture that the seam cuts, and the band is taken for a seam)
            local panels = twoPages(59, true):detect(nil, UPRIGHT)
            assert.are.equal(2, #panels)
            assertAround(panels[1], { 40, 40, 1520, 505 })
            assert.are.equal(4, #twoPages(59, true):detect())
        end)
    end)
end)
