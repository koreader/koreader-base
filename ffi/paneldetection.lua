--[[--
Panel detection: the panels of a page of comics, for the KOPTContext methods
getAllPanelsFromPage() and getPanelFromPage().

The panels of a page are what its gutters leave: the detector looks for the gutters, cuts the page
along them, then checks that the parts look like panels. The stages, in order:

1. The ink map, newInkMap(). The page is reduced to a map of its ink: the pixels that differ from
   the page background, its paper (white, or yellowed or gray in an old scan), or black on a dark
   page (the color of the page border); on paper that is not white, but for the specks of its grain.
   Every test that follows counts ink in rectangles, which a summed-area table gives at once. On a
   double page, two pages scanned as one image (the caller tells it by the usual shape of the pages
   of the book, see findPanels()), the white seam at the fold takes the ink of its two sides where
   the picture runs across it, see bridgeFold(): only a clean gutter is cut along it, where the white
   runs through it (between the panels of the two pages, or along their margins). Where the frames
   of panels run along it, it is the inner margins of two pages: it is left as it is, see
   isBetweenPages().
2. The cuts, cutRegion(). The content of the page is cut along its gutters, then each part again,
   until nothing cuts. Gutters come in kinds, tried from the plainest, each only where the kinds
   before it find nothing: the further down this list, the less a gutter looks like one, and the
   more is asked of it, not to cut a panel along the white of its drawing.
   - A straight gutter, findGutters(): a band of rows or columns without ink across the region.
     Bands between strips thinner than a panel (the gaps of a hatching, between the lines of a
     text) do not cut, nor those between a text and a picture: a narration and the picture under
     it, the text of a balloon as high as its panel and the drawing beside it. The thinnest bands
     must be lined by a frame on a side, and the rows of a region without frames along its sides do
     not cut (a borderless panel, its speech over its figures).
   - A bridged one: a balloon or a sound effect crosses it, over a part of its length. It is a
     gutter if the borders of the panels line it on both sides.
   - A slanted one, findSlantedGutters(): the panels of a tier cut aslant. Each side then goes on
     as a map of its own, the ink of the other side erased, see sideMap(): on it, straight gutters
     show again.
   - One seen from its frames, findFramedGutters() and findHiddenGutters(): big drawings cross it
     over more of its length (a figure, a balloon, the letters of a sound effect), or a tone fills
     an end of it, but along it the frames of the two panels still show as two straight lines.
   - A steeper slanted one, where nothing else cuts: between the strips of a fan.
   - The frame of a strip, findStripFrames(): a framed strip beside a borderless picture whose
     figure stands over that frame. There is no gutter: the frame is the cut.
   A band that drawings cross (a bridged gutter, straight or slanted, or one seen from its frames)
   is no gutter where a framed box lies across it: the wide panel of the tier next to the one of
   the gutter, an inset laid over the gutter, see isCrossedByBox().
3. The framed components, splitRegion(). A region that no gutter cuts may still hold several
   panels, joined by a drawing or laid out so that no straight line divides them: it is split into
   its connected components that are framed, if they hold most of its ink and gutters separate
   them: runs of background, however thin, with a part on each side and a straight edge (not the
   halo around a balloon, the outline of a figure). A part whose box reaches over another one with
   nothing of it there but the margin of a scan, joined to its frame, gives that strip up.
4. The panels, findCandidates(). Of the parts, those that are framed on three sides, see
   countFramedSides(), or as big as pictures, are panels. The others are sound effects, captions,
   page numbers. A side on the page edge is framed where the printed area of the page reaches the
   edge (a bleed), not where only the noise along the edges of a scan does, see trimMargins(). A
   strip that is a panel only by its size, along a side of one panel, is part of it: the title over
   a splash panel, a narration, see joinStrips().
5. The coverage audit, auditCoverage(). The content left out of the panels (in the printed area)
   widens the panel next to it, or is a panel the cuts missed if it is framed: the reader shows the
   panels one after the other, and nothing of the page may be lost.
6. The page classes, classifyPage(). A page that is not made of panels has none, and is shown
   whole: text, title and illustration pages, where framed panels cover less than half the
   content, and pages with a single panel (a splash page: the insets laid on it are part of it).
7. Black bleeds and dark pages, findPanels(). If the page is not made of panels but is black along
   its sides, the panels may be the light regions of a black background: it is analysed again that
   way. A page taken for dark (by its border) that is not made of panels is analysed again as a
   light one: a strip cropped tight to its frames has them along its border.

The panels never contain one another, and overlap only as much as slanted gutters make their boxes
do: the reader shows each once, whole.

Gutters and frames are looked for along the columns and along the rows by the same code: it sees a
region through a view, see newView(), in which a is a position along the direction looked at and c
a position across it, and reads its ink with the functions given the view that follow newView().

@module ffi.paneldetection
]]

local bit = require("bit")
local ffi = require("ffi")
local C = ffi.C

require("ffi/koptcontext_h")
require("ffi/posix_h")
local k2pdfopt = ffi.loadlib("k2pdfopt", "2")

ffi.cdef[[
void *memchr(const void *, int, size_t);
]]

--[[
The thresholds. The sizes are shares of the page, so that the bitmap may be of any size. They were
set on the pages of a manga volume and of a webcomic, rendered at about 1 Mpx (800 x 1200), and
checked on drawn test pages: where no reason is given, a value is the one that kept the most of
those pages right; none is a law of comics. A threshold that a single test uses is written there.
--]]

-- The ink map
local MAP_PIXELS = 1500000     -- a bitmap over about this many pixels is analysed scaled down (KOReader renders 1 Mpx)
local LIGHT_INK = 225          -- on a light page, pixels darker than this are ink (light tones too),
local PAPER_INK = 0.9          -- and than 90% of the gray level of its paper (yellowed, gray: old scans),
local PAPER_SHARE = 0.4        -- the most frequent level among the lightest 40% of its pixels,
local WHITE_PAPER = 250        -- unless 5% of them are white (250 or more): then it is white (the flat
local WHITE_SHARE = 0.05       -- gray of painted panels may be more frequent than the white of the gutters)
local DARK_INK = 50            -- on a dark page, pixels lighter than this are
local BLACK_INK = 110          -- ink darker than this is black, not a tone: a screentone scaled down is lighter
local DARK_PAGE = 100          -- a page whose border is darker than this is dark
local DARK_SIDE = 0.4          -- a light page dark along 40% of a side may have black gutters,
local DARK_COVERAGE = 0.7      -- if the panels found on a black background cover 70% of it
local PAGE_EDGE = 0.01         -- what is within 1% of the page of its edge is on it (a bleed); the page border
local MARGIN = 0.03            -- the noise along the edges of a scan lies within 3% of the page of them
local FOLD_ASPECT = 1.7        -- a double page is 1.7 times as wide for its height as its book's pages (measured: 2),
local FOLD_REACH = 0.04        -- the seam of its fold within 4% of its width of the middle,
local FOLD_WIDTH = 0.06        -- 6% of its width at most (those measured: 0.1 to 3.8%)
local FOLD_FRAME = 64          -- a frame line along the seam is darker than what is behind it by 64 gray levels:
local FOLD_FRAMED = 0.8        -- along 80% of the rows it would be repaired on, the seam is the margins of two pages

-- The panels
local PANEL_AREA = 0.01        -- a panel covers at least 1% of the page,
local PANEL_SIDE = 0.06        -- and 6% of its width and of its height (thin strips and narrow panels are panels)
local PICTURE_AREA = 0.05      -- a picture (not a strip, a caption...) covers 5% of the page,
local PICTURE_SIDE = 0.1       -- and 10% of its width and of its height
local PANEL_OVERLAP = 0.3      -- panels overlap by 30% of the smaller one at most (along a slanted gutter)
local FRAMED_SIDE = 0.75       -- a framed side has ink along 75% of it (a balloon or a sound effect may hide the rest)
local FRAMED_HEIGHT = 0.08     -- a framed panel is 8% of the page high (a title in big block letters is lower)
local STRIP = 0.15             -- a strip without a frame under 15% of the page thick is a title or a narration

-- The gutters
local GUTTER_WIDTH = 0.004     -- a gutter is at least 0.4% of the page wide: 3 to 5 pixels, the narrowest measured 5
local GUTTER_MAX_WIDTH = 0.05  -- a slanted one, or one seen from its frames, 5% at most
local BRIDGED = 0.3            -- a gutter may be crossed over 30% of its length (a balloon passes, a drawing does not)
local BORDERED = 0.7           -- if panel borders line it over 70% of its length on both sides (not a band in a panel),
local BORDER_REACH = 4         -- within 4 pixels of it
local BAND_END = 0.02          -- the ends of a band, where a frame may close it, are 2% of its length,
local FRAME_ACROSS = 0.9       -- and a frame across has ink along 90% of what it crosses
local BOX_SHORT = 0.03         -- the frame of a box across a band goes on beyond it 3% of the page at least,
local BOX_GAP = 0.01           -- with no gap for 1% of the page on both sides of the band,
local STANDS_OUT = 0.85        -- and 85% of its ink at most on the lines beside it (a line, not a tone or paint);
local BOX_CROSSED = 0.25       -- a band within a bleeding panel is crossed on 25% of its lines (a gutter is not)
local SLANT = 0.35             -- slanted gutters deviate from straight by 0.35 pixels per pixel at most,
local STEEP_SLANT = 0.5        -- or by 0.5 where nothing else cuts (the strips of a fan: 0.47 measured)
local MAX_DEPTH = 16           -- a page is cut 16 times in a row at most

-- The gutters seen from their frames
local FRAMES_REGION = 0.2      -- they are looked for in a region over 20% of the page that nothing else cuts,
local FRAMES_GAP = 0.0125      -- 1.25% of the page wide at least (the least that cuts no panel along its speed lines),
local FRAMES_CROSSED = 0.45    -- crossed over 45% of their length at most (those measured are crossed over less),
local FRAMES_SIDE = 0.3        -- framed on each side along 30% of it,
local FRAMES_BOTH = 0.3        -- and on both sides at once along 30% of it (those measured: 36% or more),
local FRAME_SLANT = 0.03       -- each frame a line at up to 0.03 pixels per pixel from the gutter;
local FRAMES_HIDDEN = 0.4      -- an end without frames is crossed over 40% at most (a balloon is white inside),
local LETTERS_LEAST = 0.15     -- and big letters hide 15% of the gutter at least,
local LETTERS_MOST = 0.5       -- half of it at most
local BLACK_FRAMES = 0.8       -- frames that must be black are, along 80% of their length

-- The frames of strips
local STRIP_REGION = 0.5       -- a framed strip and the borderless picture beside it cover half the page,
local STRIP_SEEN = 0.25        -- the frame of the strip showing along 25% of its length (those measured: 30 to 80%),
local LINE_WIDTH = 0.006       -- a line 0.6% of the page thick at most (5 pixels)

-- The framed components
local SPLIT_INK = 0.9          -- a region is split into the framed parts that hold 90% of its ink

-- The coverage audit
local AUDIT_CELL = 0.01        -- the content left out is looked for in cells of 1% of the page,
local AUDIT_GROUP = 0.04       -- grouped when less than 4% of the page apart (the words and lines of a title),
local AUDIT_INK = 0.03         -- with ink over 3% of the area of a group (not bits of frames);
local AUDIT_NEAR = 0.015       -- a group this close to a panel (1.5% of the page)...
local AUDIT_WIDEN = 0.5        -- ...widens it, by at most half its area,
local AUDIT_FAR = 0.06         -- and a group that is not framed this close (6%), by at most its area,
local AUDIT_OVER = 0.05        -- adding 5% of another panel at most (that part of the page would show twice)

-- The page classes
local FRAMED_AREA = 0.5        -- on a page of panels, framed panels cover half the content

--[[ The maps: the ink of a page, and of the part of it on a side of a line ]]

-- A new array of n values of a C type ("uint8_t", "int32_t"), not cleared, added to a list of
-- arrays to free with freeArrays() (or else by the garbage collector). The maps of a page take
-- megabytes: ffi.new() would clear them, in memory freshly mapped for every page, which takes as
-- long as filling them.
local function newArray(arrays, ctype, n)
    local p = C.malloc(math.max(1, n) * ffi.sizeof(ctype))
    assert(p ~= nil, "cannot allocate memory for the panel detection")
    p = ffi.gc(ffi.cast(ctype .. " *", p), C.free)
    table.insert(arrays, p)
    return p
end

local function freeArrays(arrays)
    for i = #arrays, 1, -1 do
        C.free(ffi.gc(arrays[i], nil))
        arrays[i] = nil
    end
end

-- Is a page dark: the median gray level of its border, PAGE_EDGE of the page wide, under DARK_PAGE?
-- And how much of its left or of its right side is dark (black bleeds; dark bands at the top or
-- bottom are more often headers or footers), as a share of its height? And the gray level of its
-- paper, measured on one row in four: white if WHITE_SHARE of the pixels are, or else the most
-- frequent level among the lightest PAPER_SHARE of them, the levels counted three by three (the
-- grain of a scan). grayRow(y): the gray levels of row y of the page, w wide and h high.
local function findBackground(grayRow, w, h)
    local m = math.max(1, math.floor(math.min(w, h) * PAGE_EDGE))
    local histogram = ffi.new("uint32_t[256]")
    local levels = ffi.new("uint32_t[256]") -- (of the whole page, on one row in four)
    local sampled = math.floor((h + 3) / 4) * w
    local white = 0 -- (the pixels counted in levels that are white)
    local count = 0
    local left, right = 0, 0
    for y = 0, h - 1 do
        local row = grayRow(y)
        -- (the white pixels only add up: once they make the paper white, the other rows need no count)
        if y % 4 == 0 and white < WHITE_SHARE * sampled then
            for i = 0, w - 1 do
                levels[row[i]] = levels[row[i]] + 1
            end
            white = 0
            for level = WHITE_PAPER, 255 do
                white = white + levels[level]
            end
        end
        -- all of the first and last rows, the first and last pixels of the others (m is half the
        -- width at most: they do not overlap)
        local row_left, row_right = 0, 0
        for x = 0, m - 1 do
            local v = row[x]
            histogram[v] = histogram[v] + 1
            row_left = row_left + v
        end
        if y < m or y >= h - m then
            for x = m, w - m - 1 do
                local v = row[x]
                histogram[v] = histogram[v] + 1
            end
            count = count + w
        else
            count = count + 2 * m
        end
        for x = w - m, w - 1 do
            local v = row[x]
            histogram[v] = histogram[v] + 1
            row_right = row_right + v
        end
        if row_left < DARK_INK * m then left = left + 1 end
        if row_right < DARK_INK * m then right = right + 1 end
    end
    local background, seen = 255, 0
    for level = 0, 255 do
        seen = seen + histogram[level]
        if seen * 2 >= count then
            background = level
            break
        end
    end
    local paper = 255
    if white < WHITE_SHARE * sampled then -- (then all the rows in four were counted)
        local lightest -- (the level of the lightest pixels, down to which the paper is looked for)
        seen = 0
        for level = 255, 0, -1 do
            seen = seen + levels[level]
            if seen >= PAPER_SHARE * sampled then
                lightest = level
                break
            end
        end
        local most = -1
        for level = 255, lightest, -1 do
            local n = levels[level] + (level > 0 and levels[level - 1] or 0)
                + (level < 255 and levels[level + 1] or 0)
            if n > most then
                paper, most = level, n
            end
        end
    end
    return background < DARK_PAGE, math.max(left / h, right / h), paper
end

-- Drops the specks from an ink map of w x h pixels (ink[y * w + x], 1 for ink): the ink pixels with
-- one ink pixel at most among their eight neighbours, but on the border of the map. Each pixel is
-- judged on the map as it was (the rows before and at the one cleared are kept as they were). Without
-- a branch, which the specks would make unpredictable: an ink pixel stays if the 3 x 3 square around
-- it holds three ink pixels at least, counted from the ink of its three columns in the three rows.
local function dropSpecks(ink, w, h)
    local band, rshift = bit.band, bit.rshift
    local above, at = ffi.new("uint8_t[?]", w), ffi.new("uint8_t[?]", w)
    local column = ffi.new("uint8_t[?]", w) -- (the ink of the three rows in each column)
    ffi.copy(at, ink, w)
    for y = 1, h - 2 do
        local row = ink + y * w
        above, at = at, above
        ffi.copy(at, row, w)
        local below = row + w
        for x = 0, w - 1 do
            column[x] = above[x] + at[x] + below[x]
        end
        -- (the square holds 0 to 9 ink pixels: (n + 5) / 8, rounded down, is 1 from 3 on, 0 below)
        for x = 1, w - 2 do
            row[x] = band(at[x], rshift(column[x - 1] + column[x] + column[x + 1] + 5, 3))
        end
    end
end

-- Is a bitmap of width x height pixels a double page, two pages of its book scanned as one image: in a
-- book of upright pages (profile.page_aspect, their usual width / height, under 1), wider than high and
-- FOLD_ASPECT times as wide for its height as they are at least? See PanelDetection.findPanels().
local function isDoublePage(width, height, profile)
    local page_aspect = profile and profile.page_aspect
    return page_aspect ~= nil and page_aspect < 1 and width > height and width / height >= FOLD_ASPECT * page_aspect
end

-- The first ink of a row of a light ink map beside the band at the fold of a double page, within
-- BORDER_REACH of it: how far it is from column edge, going step (-1 or 1) away from the band, or nothing
-- if there is none; and whether it is a frame line, by the gray levels of the row (levels, w wide; the ink
-- map cannot tell a frame from a tone behind it): its first thick pixels (a line width) darker by
-- FOLD_FRAME at least than the lightest of those from thick + 1 to 2 * thick + 2 behind its first one. A
-- frame line has the white or the light inside of its panel just behind it; the edge of a black shape,
-- of a tone, of a drawing has nothing lighter so close.
local function inkBesideFold(row, levels, w, edge, step, thick)
    for d = 1, BORDER_REACH do
        if row[edge + step * d] ~= 0 then
            local first = edge + step * d
            local line, behind = levels[first], 0
            for t = 1, 2 * thick + 2 do
                local x = first + step * t
                if x >= 0 and x < w then
                    if t < thick then
                        if levels[x] < line then line = levels[x] end
                    elseif t > thick then
                        if levels[x] > behind then behind = levels[x] end
                    end
                end
            end
            return d, behind - line >= FOLD_FRAME
        end
    end
end

--[[
Is the band at the fold of a double page, the columns x0 to x1 of a light ink map (ink, w x h; grayRow(y),
the gray levels of row y), the inner margins of two pages rather than a seam through a picture? Two pages
stored as one image, each with its own panels, meet at the fold in a white band, which may be narrower than
FOLD_WIDTH: the frames of their panels, which end at the fold, run along it. A picture that the seam cuts
has no frame along the cut. So the band is the margins of two pages if frame lines (see inkBesideFold()) run
along it, on either side, on FOLD_FRAMED of the rows that would be given the ink of its two sides (those
with ink within BORDER_REACH of it on both sides). Measured: all of them on two test pages with narrow
margins; 35% at most on the 130 double pages of nine volumes of a manga, and none on most of them. Rows
count where they make a run of frame lines at the same distance from the band (a pixel more or less from
a row to the next) as long as the side of a picture (PICTURE_SIDE of the height): black shapes at the cut
and the thin dark line along the inner edge of a scanned page make runs of 6 to 13% of the height, uneven
ones; the frames of panels are even lines over the height of their panels (45% of the page on the test
pages). The rows of the corners of a frame, a line width at both ends of the run, count with it: there
the frame line runs across, with nothing lighter behind it. On a light map only: on a dark one, the seam
is told from the black of the page, not from a picture.
Not told: panels painted or toned up to their edges, without a frame darker than their inside, are taken
for a picture (their facing sides are joined, as without this test); and a scan with a dark line along the
inner edge of both pages over most rows is taken for two pages (shown in two halves, as without the
profile).
--]]
local function isBetweenPages(ink, w, h, x0, x1, grayRow)
    local thick = math.max(3, math.floor(math.min(w, h) * LINE_WIDTH + 0.5)) -- (of a frame line)
    local least = math.floor(h * PICTURE_SIDE)
    -- on each row: on each side, how far from the band a frame line is (0 if none; the left side first, then
    -- the right one), and whether there is ink beside the band on both sides
    local line_at = ffi.new("uint8_t[?]", 2 * h)
    local both = ffi.new("uint8_t[?]", h)
    local rows = 0 -- (those with ink beside the band on both sides: the rows that would be bridged)
    for y = 0, h - 1 do
        local row, levels = ink + y * w, grayRow(y)
        local left, left_frame = inkBesideFold(row, levels, w, x0, -1, thick)
        local right, right_frame = inkBesideFold(row, levels, w, x1, 1, thick)
        if left_frame then line_at[y] = left end
        if right_frame then line_at[h + y] = right end
        if left and right then
            both[y] = 1
            rows = rows + 1
        end
    end
    -- the rows of the runs of frame lines on each side, as long as the side of a picture, with the corners
    local framed = ffi.new("uint8_t[?]", h)
    for side = 0, 1 do
        local at = line_at + side * h
        local start -- (of the run, if any)
        for y = 0, h do
            local d = y < h and at[y] or 0
            if not (d > 0 and start and math.abs(d - at[y - 1]) <= 1) then
                if start and y - start >= least then
                    for i = math.max(0, start - thick), math.min(h - 1, y - 1 + thick) do
                        framed[i] = 1
                    end
                end
                start = d > 0 and y or nil
            end
        end
    end
    local along = 0 -- (the rows that would be bridged, with a frame line along the band)
    for y = 0, h - 1 do
        if both[y] == 1 and framed[y] == 1 then
            along = along + 1
        end
    end
    return rows > 0 and along >= FOLD_FRAMED * rows
end

--[[
On the ink map of a double page (ink, w x h, and its summed-area table: the ink of column x is sum[h *
stride + x + 1] - sum[h * stride + x]; grayRow(y), the gray levels of row y), gives the seam at the fold
the ink of its two sides. Where the two scanned pages meet, a white seam runs down the fold: through a
picture that runs across the fold too, as a gutter would. The seam is the run of columns without ink
(but for noise: a pixel per 400 of its length) nearest to the middle, within FOLD_REACH of the width of
it, FOLD_WIDTH of the width wide at most; on a dark map, where the seam is white, the run of columns all
ink. On a light map, a band along which the frames of panels run is no seam but the inner margins of two
pages, see isBetweenPages(): it is left as it is. On each row where what is not like the seam (ink on a
light map, no ink on a dark one) lies within BORDER_REACH of it on both sides, the seam is made like it,
up to the nearest of it on each side: the picture goes on across the fold. The other rows stay as they were: the white
between the panels of the two pages, or between their margins, still runs through the seam. Returns the
box of the seam, {x0, y0, x1, y1}: its columns, and the first and last rows where it was changed, if it
was (the sums are then to be made again); or nothing.
--]]
local function bridgeFold(ink, sum, w, h, stride, dark, grayRow)
    local noise = math.floor(h / 400)
    -- is column x of the seam?
    local function isSeam(x)
        local n = sum[h * stride + x + 1] - sum[h * stride + x]
        if dark then
            return n >= h - noise
        end
        return n <= noise
    end
    -- (the run nearest to the middle, from the left of it first)
    local mid, reach = math.floor(w / 2), math.floor(w * FOLD_REACH)
    local x0, x1
    for d = 0, reach do
        for side = -1, 1, 2 do
            local x = mid + side * d
            if not x0 and isSeam(x) then
                x0, x1 = x, x
                while x0 > 0 and isSeam(x0 - 1) do x0 = x0 - 1 end
                while x1 < w - 1 and isSeam(x1 + 1) do x1 = x1 + 1 end
            end
        end
        if x0 then break end
    end
    if not x0 or x1 - x0 + 1 > w * FOLD_WIDTH or x0 < BORDER_REACH or x1 > w - 1 - BORDER_REACH then
        return
    end
    if not dark and isBetweenPages(ink, w, h, x0, x1, grayRow) then
        return
    end
    local seam = dark and 1 or 0 -- (the ink of the seam)
    local y0, y1
    for y = 0, h - 1 do
        local row = ink + y * w
        local left, right -- (how far the nearest pixel unlike the seam is, on each side)
        for k = 1, BORDER_REACH do
            if not left and row[x0 - k] ~= seam then left = k end
            if not right and row[x1 + k] ~= seam then right = k end
        end
        if left and right then
            for x = x0 - left + 1, x1 + right - 1 do
                row[x] = 1 - seam
            end
            y0, y1 = y0 or y, y
        end
    end
    if y0 then
        return { x0 = x0, y0 = y0, x1 = x1, y1 = y1 }
    end
end

-- The ink map of a bitmap, or nothing if it is too small or not gray or RGB (dark: true for a dark
-- page, false for a light one, nil to tell from the page border). On a light page, ink is what is
-- darker than LIGHT_INK and than PAPER_INK of the level of its paper, see findBackground(), but for
-- the specks of the grain of a paper that is not white, see dropSpecks(). On a double page (profile:
-- what is known of the book, see isDoublePage()), the seam at the fold has the ink of its two sides
-- where the picture runs across it, see bridgeFold(). Its arrays are freed with
-- freeArrays(map.arrays). analysePage() gives it printed, the box of the printed area of the page,
-- see trimMargins().
local function newInkMap(bmp, dark, profile)
    local width, height = bmp.width, bmp.height
    if bmp.data == nil or width < 16 or height < 16 or (bmp.bpp ~= 8 and bmp.bpp ~= 24) then
        return
    end
    local f = math.max(1, math.ceil(math.sqrt(width * height / MAP_PIXELS)))
    local w, h = math.floor(width / f), math.floor(height / f)
    local data = ffi.cast("uint8_t *", bmp.data)
    local bytewidth = k2pdfopt.bmp_bytewidth(bmp)
    local bottom_up = bmp.type ~= 0 -- WILLUSBITMAP_TYPE_WIN32
    local rgb = bmp.bpp == 24
    -- the gray levels of a row of the map, averaged over f x f pixels
    -- (for RGB, (r + 2 g + b) / 4: the same in BGR order)
    local gray = ffi.new("uint8_t[?]", w)
    local acc = ffi.new("uint32_t[?]", w)
    local div = rgb and f * f * 4 or f * f
    local function grayRow(y)
        if f == 1 and not rgb then
            return data + (bottom_up and height - 1 - y or y) * bytewidth
        end
        ffi.fill(acc, w * 4)
        for sy = y * f, y * f + f - 1 do
            local row = data + (bottom_up and height - 1 - sy or sy) * bytewidth
            for x = 0, w - 1 do
                local a = 0
                if rgb then
                    local p = row + x * f * 3
                    for k = 0, 3 * f - 1, 3 do
                        a = a + p[k] + 2 * p[k + 1] + p[k + 2]
                    end
                else
                    local p = row + x * f
                    for k = 0, f - 1 do
                        a = a + p[k]
                    end
                end
                acc[x] = acc[x] + a
            end
        end
        for x = 0, w - 1 do
            gray[x] = math.floor(acc[x] / div)
        end
        return gray
    end
    local dark_edges, paper = 0, nil
    if dark == nil then
        dark, dark_edges, paper = findBackground(grayRow, w, h)
    elseif not dark then
        paper = select(3, findBackground(grayRow, w, h))
    end
    -- (on yellowed or gray paper, ink is what is clearly darker than the paper)
    local light_ink = LIGHT_INK
    if paper and paper >= DARK_PAGE then
        light_ink = math.min(LIGHT_INK, math.floor(paper * PAPER_INK))
    end
    local is_ink = ffi.new("uint8_t[256]")
    for level = 0, 255 do
        if dark and level > DARK_INK or not dark and level < light_ink then
            is_ink[level] = 1
        end
    end
    -- the ink, and its summed-area table: sum[y * (w + 1) + x] is the ink above and left of (x, y)
    local arrays = {}
    local ink = newArray(arrays, "uint8_t", w * h)
    local stride = w + 1
    local sum = newArray(arrays, "int32_t", stride * (h + 1))
    ffi.fill(sum, stride * 4)
    -- (on paper that is not white, an old scan, the grain of the paper leaves specks just under the ink
    -- threshold, in the gutters and margins too, more than the one ink pixel per 400 of its length that
    -- a clean gutter may have: they are dropped before the sums. On white paper, nothing is: the dots
    -- of a screentone are ink.)
    local grainy = not dark and paper < WHITE_PAPER
    if grainy then
        for y = 0, h - 1 do
            local row, ink_row = grayRow(y), ink + y * w
            for x = 0, w - 1 do
                ink_row[x] = is_ink[row[x]]
            end
        end
        dropSpecks(ink, w, h)
    end
    for y = 0, h - 1 do
        local ink_row = ink + y * w
        local sum_row, sum_above = sum + (y + 1) * stride + 1, sum + y * stride + 1
        sum_row[-1] = 0
        local row_sum = 0
        if grainy then
            for x = 0, w - 1 do
                row_sum = row_sum + ink_row[x]
                sum_row[x] = sum_above[x] + row_sum
            end
        else
            local row = grayRow(y)
            for x = 0, w - 1 do
                local i = is_ink[row[x]]
                ink_row[x] = i
                row_sum = row_sum + i
                sum_row[x] = sum_above[x] + row_sum
            end
        end
    end
    -- (on a double page, the seam at the fold is no paper where the picture runs across it: its sums
    -- are made again)
    local fold = isDoublePage(width, height, profile) and bridgeFold(ink, sum, w, h, stride, dark, grayRow) or nil
    if fold then
        for y = 0, h - 1 do
            local ink_row = ink + y * w
            local sum_row, sum_above = sum + (y + 1) * stride + 1, sum + y * stride + 1
            local row_sum = 0
            for x = 0, w - 1 do
                row_sum = row_sum + ink_row[x]
                sum_row[x] = sum_above[x] + row_sum
            end
        end
    end
    local map = {
        width = width, height = height, -- of the bitmap
        f = f, w = w, h = h, -- the scale factor, and the size of the map
        ink = ink, ink_stride = w, -- the ink of (x, y) is ink[y * ink_stride + x]
        sum = sum, sum_stride = stride, -- the ink above and left of (x, y) is sum[y * sum_stride + x]
        arrays = arrays, -- (those of its side maps too)
        dark = dark,
        dark_edges = dark_edges, -- the largest share of a side of the page that is dark
        fold = fold, -- on a double page, the box of the seam at the fold, see bridgeFold()
    }
    -- the ink in a rectangle (bounds included)
    function map.inkIn(x0, y0, x1, y1)
        return sum[(y1 + 1) * stride + x1 + 1] - sum[y0 * stride + x1 + 1]
             - sum[(y1 + 1) * stride + x0] + sum[y0 * stride + x0]
    end
    -- is the pixel (x, y) black, not the gray of a tone (for the few tests that tell them apart: the
    -- gray levels are those of the bitmap, or a copy if it is scaled or in color)
    local levels, levels_stride
    function map.isBlack(x, y)
        if not levels then
            if f == 1 and not rgb then
                levels = data + (bottom_up and (height - 1) * bytewidth or 0)
                levels_stride = bottom_up and -bytewidth or bytewidth
            else
                levels, levels_stride = newArray(arrays, "uint8_t", w * h), w
                for row = 0, h - 1 do
                    ffi.copy(levels + row * w, grayRow(row), w)
                end
            end
        end
        local level = levels[y * levels_stride + x]
        if dark then
            return level > 255 - BLACK_INK
        end
        return level < BLACK_INK
    end
    return map
end

-- The pixels of row y of a region on one side of the line through (px, py) and (qx, qy) (side 1 or
-- -1), from lo to hi (none if lo > hi): those where (dy * (x - px) - dx * (y - py)) * side < 0
local function sideRow(r, px, py, qx, qy, side, y)
    local dx, dy = qx - px, qy - py
    local lo, hi = r.x0, r.x1
    if dy == 0 then
        if dx * (y - py) * side <= 0 then
            lo = r.x1 + 1
        end
    else
        local x = px + dx * (y - py) / dy -- (on the line)
        if dy * side > 0 then
            hi = math.min(r.x1, math.ceil(x) - 1)
        else
            lo = math.max(r.x0, math.floor(x) + 1)
        end
    end
    return lo, hi
end

-- The box of the ink of a region on one side of a line (see sideRow()), or nil if it has none
local function sideBox(map, r, px, py, qx, qy, side)
    local inkIn = map.inkIn
    local box
    for y = r.y0, r.y1 do
        local lo, hi = sideRow(r, px, py, qx, qy, side, y)
        if lo <= hi and inkIn(lo, y, hi, y) > 0 then
            if not box then
                box = { x0 = hi + 1, y0 = y, x1 = lo - 1, y1 = y }
            end
            box.y1 = y
            -- (the first and last ink of the row, where they may widen the box)
            if inkIn(lo, y, math.min(hi, box.x0 - 1), y) > 0 then
                local a, b = lo, math.min(hi, box.x0 - 1)
                while a < b do
                    local m = math.floor((a + b) / 2)
                    if inkIn(lo, y, m, y) > 0 then b = m else a = m + 1 end
                end
                box.x0 = a
            end
            if inkIn(math.max(lo, box.x1 + 1), y, hi, y) > 0 then
                local a, b = math.max(lo, box.x1 + 1), hi
                while a < b do
                    local m = math.floor((a + b + 1) / 2)
                    if inkIn(m, y, hi, y) > 0 then a = m else b = m - 1 end
                end
                box.x1 = a
            end
        end
    end
    return box
end

-- The part of a map in a region on one side of a line (see sideRow()): a map whose ink is nothing
-- outside of that part, or nil if it has no ink. Each side of a cut along a line goes on as such a
-- map: on it, what crossed the line is gone, and the straight gutters of that side show. framed:
-- the line is one the part is framed along, even where a drawing hides its frame (a gutter seen
-- from its frames, the frame of a strip), see isAlongCut().
local function sideMap(map, r, px, py, qx, qy, side, framed)
    local x0, y0, x1, y1 = r.x0, r.y0, r.x1, r.y1
    local w, h = x1 - x0 + 1, y1 - y0 + 1
    local ink = newArray(map.arrays, "uint8_t", w * h)
    ffi.fill(ink, w * h)
    local stride = w + 1
    local sum = newArray(map.arrays, "int32_t", stride * (h + 1))
    ffi.fill(sum, stride * 4)
    local src, src_stride = map.ink, map.ink_stride
    local any = false
    for y = y0, y1 do
        local row = ink + (y - y0) * w - x0
        local lo, hi = sideRow(r, px, py, qx, qy, side, y)
        if lo <= hi then
            ffi.copy(row + lo, src + y * src_stride + lo, hi - lo + 1)
        end
        local sum_row, sum_above = sum + (y - y0 + 1) * stride + 1 - x0, sum + (y - y0) * stride + 1 - x0
        sum_row[x0 - 1] = 0
        local row_sum = 0
        for x = x0, x1 do
            row_sum = row_sum + row[x]
            sum_row[x] = sum_above[x] + row_sum
        end
        any = any or row_sum > 0
    end
    if not any then
        return
    end
    local part = setmetatable({
        ink = ink - y0 * w - x0, ink_stride = w,
        -- (as in the map, within the box of the part, beyond which inkIn() and rect() read nothing)
        sum = sum - y0 * stride - x0, sum_stride = stride, box = { x0 = x0, y0 = y0, x1 = x1, y1 = y1 },
        -- (the cuts along gutters seen from their frames: the parts are framed along them)
        cut = framed and { px = px, py = py, qx = qx, qy = qy, up = map.cut } or map.cut,
    }, { __index = map })
    -- is (x, y) in the part: on that side of the line, and in the parts the map is a part of?
    local inside = map.inside
    function part.inside(x, y)
        return ((qy - py) * (x - px) - (qx - px) * (y - py)) * side < 0 and (not inside or inside(x, y))
    end
    function part.inkIn(ax0, ay0, ax1, ay1)
        ax0, ay0 = math.max(ax0, x0) - x0, math.max(ay0, y0) - y0
        ax1, ay1 = math.min(ax1, x1) - x0, math.min(ay1, y1) - y0
        if ax0 > ax1 or ay0 > ay1 then
            return 0
        end
        return sum[(ay1 + 1) * stride + ax1 + 1] - sum[ay0 * stride + ax1 + 1]
             - sum[(ay1 + 1) * stride + ax0] + sum[ay0 * stride + ax0]
    end
    return part
end

--[[ The regions, and what the searches measure in them ]]

-- A region (bounds included) shrunk to its ink, or nil if it has none
local function trimRegion(map, x0, y0, x1, y1)
    local inkIn = map.inkIn
    if x0 > x1 or y0 > y1 or inkIn(x0, y0, x1, y1) == 0 then
        return
    end
    while inkIn(x0, y0, x0, y1) == 0 do x0 = x0 + 1 end
    while inkIn(x1, y0, x1, y1) == 0 do x1 = x1 - 1 end
    while inkIn(x0, y0, x1, y0) == 0 do y0 = y0 + 1 end
    while inkIn(x0, y1, x1, y1) == 0 do y1 = y1 - 1 end
    return { x0 = x0, y0 = y0, x1 = x1, y1 = y1 }
end

local function regionArea(r)
    return (r.x1 - r.x0 + 1) * (r.y1 - r.y0 + 1)
end

local function overlapArea(a, b)
    local w = math.min(a.x1, b.x1) - math.max(a.x0, b.x0) + 1
    local h = math.min(a.y1, b.y1) - math.max(a.y0, b.y0) + 1
    return (w > 0 and h > 0) and w * h or 0
end

-- The area of the part of the box x0, y0, x1, y1 in a region: overlapArea() of the two, without
-- making a table of the box
local function boxOverlapArea(x0, y0, x1, y1, r)
    local w = math.min(x1, r.x1) - math.max(x0, r.x0) + 1
    local h = math.min(y1, r.y1) - math.max(y0, r.y0) + 1
    return (w > 0 and h > 0) and w * h or 0
end

-- Widens a region to hold another one
local function widenRegion(r, other)
    r.x0, r.y0 = math.min(r.x0, other.x0), math.min(r.y0, other.y0)
    r.x1, r.y1 = math.max(r.x1, other.x1), math.max(r.y1, other.y1)
end

-- The part of a region from from to to across (its columns if vertical, else its rows), shrunk to
-- its ink, or nil if it has none
local function sliceRegion(map, r, vertical, from, to)
    if vertical then
        return trimRegion(map, from, r.y0, to, r.y1)
    end
    return trimRegion(map, r.x0, from, r.x1, to)
end

-- Is a region big enough to be a panel?
local function isPanelSized(map, r)
    return regionArea(r) >= map.w * map.h * PANEL_AREA
        and r.x1 - r.x0 + 1 >= map.w * PANEL_SIDE and r.y1 - r.y0 + 1 >= map.h * PANEL_SIDE
end

-- Is a region the size of a picture (not a strip, a caption...)?
local function isPicture(map, r)
    return regionArea(r) >= map.w * map.h * PICTURE_AREA
        and r.x1 - r.x0 + 1 >= map.w * PICTURE_SIDE and r.y1 - r.y0 + 1 >= map.h * PICTURE_SIDE
end

-- The least width of a gutter, in pixels of the map: GUTTER_WIDTH of the size of the page across it
local function gutterWidth(page_across)
    return math.max(2, math.floor(page_across * GUTTER_WIDTH + 0.5))
end

-- The bounds of a region along a direction (vertical or not) and across it: a0, a1, c0, c1, see
-- newView()
local function alongAcross(r, vertical)
    if vertical then
        return r.y0, r.y1, r.x0, r.x1
    end
    return r.x0, r.x1, r.y0, r.y1
end

--[[
A region seen along a direction: that of the gutters, frames or lines looked for in it, vertical or
horizontal, so that the same code finds both. A position along the direction is called a, a position
across it c: for a vertical direction a is a row (a y) and c a column (an x), for a horizontal one
the other way round. "Line a" is the row or column of the pixels at a. The view has:
- a0, a1, c0, c1: the bounds of the region, and len, its length (a1 - a0 + 1);
- page_along, page_across: the size of the page in both directions;
- gutter: the least width of a gutter running along the direction; ends: how many lines make an end
  of a band along it, where a frame may close it (BAND_END of its length);
- pixels, da, dc: the ink at (a, c) is pixels[a * da + c * dc];
- sum, sa, sc: the summed-area table of the map, sum[a * sa + c * sc] being the ink before line a and
  before c across; and on the map of a side of a cut, box_a0, box_a1, box_c0, box_c1: its box;
- isBlackAt: map.isBlack().
Its ink is read by the functions that follow, given the view: rect(), inkWithin(), lineInk() and
isBlack(). (Not closures made for each view: LuaJIT does not compile the making of a closure, and
compiles the loops of the searches once for all views, in both directions.)
--]]
local function newView(map, r, vertical)
    local a0, a1, c0, c1 = alongAcross(r, vertical)
    local box_a0, box_a1, box_c0, box_c1
    if map.box then
        box_a0, box_a1, box_c0, box_c1 = alongAcross(map.box, vertical)
    end
    local page_across = vertical and map.w or map.h
    local stride = map.sum_stride
    return {
        map = map, vertical = vertical,
        a0 = a0, a1 = a1, c0 = c0, c1 = c1, len = a1 - a0 + 1,
        page_along = vertical and map.h or map.w, page_across = page_across,
        gutter = gutterWidth(page_across), ends = math.max(2, math.floor((a1 - a0 + 1) * BAND_END)),
        pixels = map.ink, da = vertical and map.ink_stride or 1, dc = vertical and 1 or map.ink_stride,
        sum = map.sum, sa = vertical and stride or 1, sc = vertical and 1 or stride,
        box_a0 = box_a0, box_a1 = box_a1, box_c0 = box_c0, box_c1 = box_c1,
        isBlackAt = map.isBlack,
    }
end

-- The ink of the lines a to b of a view, from c to d across: map.inkIn(), turned (on the map of a
-- side of a cut, nothing beyond its box)
local function rect(v, a, b, c, d)
    if v.box_a0 then
        a, b, c, d = math.max(a, v.box_a0), math.min(b, v.box_a1), math.max(c, v.box_c0), math.min(d, v.box_c1)
        if a > b or c > d then
            return 0
        end
    end
    local sum, sa, sc = v.sum, v.sa, v.sc
    return sum[(b + 1) * sa + (d + 1) * sc] - sum[a * sa + (d + 1) * sc] - sum[(b + 1) * sa + c * sc]
        + sum[a * sa + c * sc]
end

-- The same within the region, 0 outside of it
local function inkWithin(v, a, b, c, d)
    a, b, c, d = math.max(a, v.a0), math.min(b, v.a1), math.max(c, v.c0), math.min(d, v.c1)
    if a > b or c > d then
        return 0
    end
    return rect(v, a, b, c, d)
end

-- The ink of line a of the region of a view, from c to d across, within the region
local function lineInk(v, a, c, d)
    c, d = math.max(c, v.c0), math.min(d, v.c1)
    if c > d then
        return 0
    end
    return rect(v, a, a, c, d)
end

-- Is the ink at (a, c) of a view black: map.isBlack() there
local function isBlack(v, a, c)
    if v.vertical then
        return v.isBlackAt(c, a)
    end
    return v.isBlackAt(a, c)
end

-- Where the straight line through (c, a), at slope (across per along), is on line l: a whole pixel
local function lineAt(c, a, slope, l)
    return math.floor(c + slope * (l - a) + 0.5)
end

-- How many of the lines a to b of a view have ink from c to d across (see rect())?
local function countInked(v, a, b, c, d)
    local n = 0
    for l = a, b do
        if rect(v, l, l, c, d) > 0 then
            n = n + 1
        end
    end
    return n
end

-- The straight line of a view from c_start, on its first line, to c_end, on its last one, as the
-- fields px, py, qx, qy of g: the line through (px, py) and (qx, qy)
local function setLine(g, v, c_start, c_end)
    if v.vertical then
        g.px, g.py, g.qx, g.qy = c_start, v.a0, c_end, v.a1
    else
        g.px, g.py, g.qx, g.qy = v.a0, c_start, v.a1, c_end
    end
    return g
end

-- The white gaps across line a of a view, between ink: from min_gap to max_gap wide, and white on
-- the thick lines before and after line a too (three lines thick: not between the dots of a
-- screentone). Returns them as {c, width, from, to}: the middle of each gap, its width, its first
-- and last pixels.
local function findGaps(v, a, thick, min_gap, max_gap)
    local gaps = {}
    local start, after_ink
    for c = v.c0, v.c1 do
        if rect(v, a - thick, a + thick, c, c) == 0 then
            start = start or c
        else
            if start and after_ink and c - start >= min_gap and c - start <= max_gap then
                table.insert(gaps, { c = (start + c - 1) / 2, width = c - start, from = start, to = c - 1 })
            end
            start, after_ink = nil, true
        end
    end
    return gaps
end

-- The lines through a gap of each of two probe lines of a view (gaps[i]: the gaps of line
-- probes[i]), those of the probe lines farthest apart first (the best slopes), down to those
-- nearest probes apart, at a slope (across per along) over min_slope and up to max_slope: try(c, a,
-- slope, width) is called for each, the line through (c, a), as wide as the narrower of its two
-- gaps.
local function eachLineThroughGaps(probes, gaps, nearest, min_slope, max_slope, try)
    for d = #probes - 1, nearest, -1 do
        for i = 1, #probes - d do
            local j = i + d
            -- (the gaps of a line are in order across: of those of line j, the ones more than a pixel
            -- beyond the steepest slope from a gap of line i, and from the gaps after it, are skipped)
            local gaps_j, reach = gaps[j], max_slope * (probes[j] - probes[i]) + 1
            local first = 1
            for _, gi in ipairs(gaps[i]) do
                while first <= #gaps_j and gaps_j[first].c < gi.c - reach do
                    first = first + 1
                end
                for k = first, #gaps_j do
                    local gj = gaps_j[k]
                    if gj.c > gi.c + reach then
                        break
                    end
                    local slope = (gj.c - gi.c) / (probes[j] - probes[i])
                    if math.abs(slope) > min_slope and math.abs(slope) <= max_slope then
                        try(gi.c, probes[i], slope, math.min(gi.width, gj.width))
                    end
                end
            end
        end
    end
end

--[[
Does a frame run across a band of a view (from c_start, on its first line, to c_end, on its last one,
half pixels wide on each side of its middle): on a line, ink all across the band and, on both sides
of it, along FRAME_ACROSS of the width of the smallest panel, with less than half as much ink just
beyond a frame line before it or after it (the edge of what crosses the band), or on both sides of
it if line_only (a thin line)? A panel laid over a gutter, an inset, crosses it with its frame. What
else crosses a gutter, a balloon, a figure, the letters of a sound effect, has no line as straight
and as long; but painted panels have the edges of their paint across their slanted gutters.
--]]
local function isCrossedByFrame(v, c_start, c_end, half, line_only)
    local a0, a1 = v.a0, v.a1
    local slope = (c_end - c_start) / (a1 - a0)
    local side = math.floor(v.page_across * PANEL_SIDE)
    local thick = math.max(3, math.floor(math.min(v.map.w, v.map.h) * LINE_WIDTH + 0.5)) -- (of a frame line)
    for a = a0, a1 do
        local c = lineAt(c_start, a0, slope, a)
        if inkWithin(v, a, a, c - half, c + half) == 2 * half + 1 then
            local w0, w1 = math.max(v.c0, c - half - side), math.min(v.c1, c + half + side)
            local n = inkWithin(v, a, a, w0, w1)
            if n >= FRAME_ACROSS * (w1 - w0 + 1) then
                local before = a - thick - 1 >= a0 and inkWithin(v, a - thick - 1, a - thick - 1, w0, w1) < 0.5 * n
                local after = a + thick + 1 <= a1 and inkWithin(v, a + thick + 1, a + thick + 1, w0, w1) < 0.5 * n
                if before and after or not line_only and (before or after) then
                    return true
                end
            end
        end
    end
    return false
end

-- How far on each side of the middle of a band the frame that closes it at an end is looked for
local function frameReach(v)
    return math.max(3 * v.gutter, math.floor((v.c1 - v.c0 + 1) * 0.05))
end

-- Does a band run white between two lines (ink within BORDER_REACH of it on both sides, on most
-- lines) in its end lines from a (step 1 or -1): the mouth of a gutter between two panels?
local function isMouth(v, c_start, slope, half, a, step)
    local c0, c1, ends = v.c0, v.c1, v.ends
    local lined = 0
    for k = 0, ends - 1 do
        local l = a + k * step
        local c = lineAt(c_start, v.a0, slope, l)
        local x0, x1 = math.max(c - half, c0), math.min(c + half, c1)
        -- (white in its middle: the corners of the panels may round the mouth off)
        if x0 > x1 or c < c0 or c > c1 or rect(v, l, l, c, c) > 0 then
            return false
        end
        local b0, b1, f0, f1 = math.max(c0, x0 - BORDER_REACH), x0 - 1, x1 + 1, math.min(c1, x1 + BORDER_REACH)
        if b0 <= b1 and f0 <= f1 and rect(v, l, l, b0, b1) > 0 and rect(v, l, l, f0, f1) > 0 then
            lined = lined + 1
        end
    end
    return lined >= 0.6 * ends
end

-- How a band is closed at an end, from its line a (step 1: its first line, -1: its last one), see
-- isClosedBand(): "edge", "frame", or not closed
local function bandEnd(v, c_start, slope, half, a, step)
    local inside, a0, c0, c1, ends = v.map.inside, v.a0, v.c0, v.c1, v.ends
    if a == 0 or a == v.page_along - 1 then
        return "edge"
    elseif isMouth(v, c_start, slope, half, a, step) then
        return false
    end
    -- (from where the band enters the part of the map, if the map is the part on a side of a
    -- slanted cut, which may leave part of the box of the region out)
    while inside and a ~= (step > 0 and v.a1 or a0) do
        local c = lineAt(c_start, a0, slope, a)
        if v.vertical and inside(c, a) or not v.vertical and inside(a, c) then
            break
        end
        a = a + step
    end
    local reach = frameReach(v)
    for l = a, a + 6 * ends * step, step do
        local c = lineAt(c_start, a0, slope, l)
        local x0, x1 = math.max(c - half, c0), math.min(c + half, c1)
        if x0 <= x1 and rect(v, l, l, x0, x1) > 0 then
            -- (a frame: ink across FRAME_ACROSS of the lines around the band, within its end lines)
            local l0, l1 = math.min(l, l + (ends - 1) * step), math.max(l, l + (ends - 1) * step)
            local covered, n = 0, 0
            for x = math.max(c0, c - reach), math.min(c1, c + reach) do
                n = n + 1
                if rect(v, l0, l1, x, x) > 0 then
                    covered = covered + 1
                end
            end
            return covered >= FRAME_ACROSS * n and "frame"
        end
    end
    return false
end

--[[
Is a band along a line across a region within a panel? A band through a panel ends in its frame, a
gutter between the frames of two panels: it is closed at both ends, by a frame running across it
where it first meets ink (below a slanted cut, the frame may come a little after the end of the
region) or by the page edge, with a frame at one end at least (at both ends if frames_only: two
panels bleeding at the page edge may have a gutter ending there and in the joined frames of their
other ends). An end, not on the page edge, where the band runs white between two lines up to the end
of the region is not closed: there it is the mouth of a gutter, between the corners of two panels
(the outline of a balloon over the gutter, met further in, is no frame); nor is an end known to be
open (open[1], open[2]: a tone fills the band there). The band is that of the view v from c_start,
on its first line, to c_end, on its last line, half pixels wide on each side.
--]]
local function isClosedBand(v, c_start, c_end, half, frames_only, open)
    local slope = (c_end - c_start) / (v.a1 - v.a0)
    local first = not (open and open[1]) and bandEnd(v, c_start, slope, half, v.a0, 1)
    local last = not (open and open[2]) and bandEnd(v, c_start, slope, half, v.a1, -1)
    if frames_only then
        return first == "frame" and last == "frame"
    end
    return first and last and (first == "frame" or last == "frame")
end

-- Is there a straight line along a view within depth of its side c = from, seen inwards (step 1 or
-- -1): ink along FRAMED_SIDE of a line, or of three lines together, each with a good part of it (a
-- line a bit slanted or blurred, possibly with drawings over it)?
local function hasFrameLine(v, from, step, depth)
    local a0, a1, len = v.a0, v.a1, v.len
    for i = 0, depth - 1 do
        local q0 = from + i * step
        local q1 = q0 + 2 * step
        local line = math.max(rect(v, a0, a1, q0, q0), rect(v, a0, a1, q0 + step, q0 + step), rect(v, a0, a1, q1, q1))
        if line >= len * FRAMED_SIDE then
            return true
        end
        q0, q1 = math.min(q0, q1), math.max(q0, q1)
        if line >= len * FRAMED_SIDE / 2 and rect(v, a0, a1, q0, q1) >= len * FRAMED_SIDE
                and countInked(v, a0, a1, q0, q1) >= len * FRAMED_SIDE then
            return true
        end
    end
    return false
end

-- Is there ink on line a of a view within depth of its side c = from, inwards (step 1 or -1)?
local function hasInkWithin(v, a, from, step, depth)
    local q0, q1 = from, from + depth * step
    if q0 > q1 then
        q0, q1 = q1, q0
    end
    return rect(v, a, a, q0, q1) > 0
end

-- Is the first ink seen from the side c = from of a view, inwards (step 1 or -1), a line slanted by
-- STEEP_SLANT at most along FRAMED_SIDE of the side: the slanted side of a panel?
local function hasSlantedFrame(v, from, step)
    local a0, n = v.a0, v.len
    local deepest = math.floor((v.c1 - v.c0 + 1) / 2)
    -- the depth of the first ink along the side
    local depths = {}
    for i = 0, n - 1 do
        local a = a0 + i
        if hasInkWithin(v, a, from, step, deepest) then
            local lo, hi = 0, deepest
            while lo < hi do
                local mid = math.floor((lo + hi) / 2)
                if hasInkWithin(v, a, from, step, mid) then
                    hi = mid
                else
                    lo = mid + 1
                end
            end
            depths[i] = lo
        else
            depths[i] = math.huge
        end
    end
    -- a line through the depths at two of a few places, followed by the depths (in a few pieces
    -- at most: not the edges of the lines of a text)
    local places = { 0.1, 0.3, 0.5, 0.7, 0.9 }
    for s = 1, #places do
        for t = s + 1, #places do
            local i, j = math.floor(places[s] * (n - 1)), math.floor(places[t] * (n - 1))
            local slope = (depths[j] - depths[i]) / (j - i)
            if depths[i] < math.huge and depths[j] < math.huge and math.abs(slope) <= STEEP_SLANT then
                local on_line, missed, pieces, was_on = 0, 0, 0, false
                for k = 0, n - 1 do
                    local on = math.abs(depths[k] - depths[i] - slope * (k - i)) <= 2
                    if on then
                        on_line = on_line + 1
                        if not was_on then
                            pieces = pieces + 1
                        end
                    else
                        missed = missed + 1
                        if missed > n * (1 - FRAMED_SIDE) then
                            break
                        end
                    end
                    was_on = on
                end
                if on_line >= n * FRAMED_SIDE and pieces <= 4 then
                    return true
                end
            end
        end
    end
    return false
end

-- Is the side x = from (if vertical) or y = from of a region along a gutter seen from its frames
-- that the map was cut along, see sideMap()? The frame is there, under what hides it
local function isAlongCut(map, r, vertical, from)
    local cut = map.cut
    while cut do
        local dx, dy = cut.qx - cut.px, cut.qy - cut.py
        if vertical == (math.abs(dy) > math.abs(dx)) then
            local l0, l1
            if vertical then
                l0, l1 = cut.px + dx * (r.y0 - cut.py) / dy, cut.px + dx * (r.y1 - cut.py) / dy
            else
                l0, l1 = cut.py + dy * (r.x0 - cut.px) / dx, cut.py + dy * (r.x1 - cut.px) / dx
            end
            local near = (vertical and map.w or map.h) * PAGE_EDGE + 2
            if from >= math.min(l0, l1) - near and from <= math.max(l0, l1) + near then
                return true
            end
        end
        cut = cut.up
    end
    return false
end

--[[
How many sides of a region are framed: close to them, a line along FRAMED_SIDE of their length (a
frame, or the edge of a painted panel)? Either a straight line, horizontal or vertical, see
hasFrameLine(), or a slanted line that is the first ink seen from the side, see hasSlantedFrame().
Sides on the page edge count as framed where the printed area of the page reaches it (bleeding
panels; not the noise along the edges of a scan, see trimMargins()), and those along a gutter seen
from its frames. A framed panel has three framed sides at least (a balloon or a sound effect may hide
one), a slanted panel two: the count stops at needed, or as soon as it cannot get there.
--]]
local function countFramedSides(map, r, needed)
    if r.x1 - r.x0 + 1 < 8 or r.y1 - r.y0 + 1 < 8 then
        return 0
    end
    local edge_x, edge_y = math.max(1, map.w * PAGE_EDGE), math.max(1, map.h * PAGE_EDGE)
    local printed = map.printed
    -- (the sides on the page edge or along a cut; then the straight lines, the slanted ones last: they
    -- take longer to tell, and the count stops as soon as it is needed or out of reach)
    local sides, others = 0, {}
    for _, side in ipairs({ { false, r.y0, 1, r.y0 < edge_y and printed.y0 < edge_y },
            { false, r.y1, -1, r.y1 >= map.h - edge_y and printed.y1 >= map.h - edge_y },
            { true, r.x0, 1, r.x0 < edge_x and printed.x0 < edge_x },
            { true, r.x1, -1, r.x1 >= map.w - edge_x and printed.x1 >= map.w - edge_x } }) do
        if side[4] or isAlongCut(map, r, side[1], side[2]) then
            sides = sides + 1
        else
            table.insert(others, side)
        end
    end
    local views = {}
    for pass = 1, 2 do
        for i = #others, 1, -1 do
            if sides >= needed or sides + #others < needed then
                return sides
            end
            local vertical, from, step = unpack(others[i])
            local v = views[vertical] or newView(map, r, vertical)
            views[vertical] = v
            if pass == 1 and hasFrameLine(v, from, step, math.max(2, math.floor((v.c1 - v.c0 + 1) * 0.08)))
                    or pass == 2 and hasSlantedFrame(v, from, step) then
                sides = sides + 1
                table.remove(others, i)
            elseif pass == 2 then
                table.remove(others, i)
            end
        end
    end
    return sides
end

-- Is a region framed on three sides at least (and not as thin as a line of big letters)?
local function isFramed(map, r)
    return r.y1 - r.y0 + 1 >= map.h * FRAMED_HEIGHT and countFramedSides(map, r, 3) >= 3
end

-- Does a frame, or the edge of a painted panel, run along the side c = from of a view (seen inwards:
-- step 1 or -1): within BORDER_REACH of it, a line three pixels thick, unbroken along the side of
-- the smallest panel at least? The first letters of the lines of a text, the outline of a figure are
-- shorter.
local function hasFramePiece(v, from, step)
    local a0, a1 = v.a0, v.a1
    local least = math.floor(v.page_along * PANEL_SIDE)
    for i = 0, BORDER_REACH - 1 do
        local q0, q1 = from + i * step, from + (i + 2) * step
        q0, q1 = math.max(v.c0, math.min(q0, q1)), math.min(v.c1, math.max(q0, q1))
        if q0 <= q1 and rect(v, a0, a1, q0, q1) >= least then
            local run = 0
            for a = a0, a1 do
                run = rect(v, a, a, q0, q1) > 0 and run + 1 or 0
                if run >= least then
                    return true
                end
            end
        end
    end
    return false
end

-- Is a region between frames along a direction (vertical or not): of the two sides that its gutters
-- in that direction end on, one at least has a frame along it, see hasFramePiece(), or is on the page
-- edge (panels bleeding), or along a cut seen from frames? A column of framed panels is; a borderless
-- panel, its speech over its figures, is not.
local function isBetweenFrames(map, r, vertical)
    local edge = math.max(1, (vertical and map.h or map.w) * PAGE_EDGE)
    local c0, c1 = r.x0, r.x1
    if vertical then
        c0, c1 = r.y0, r.y1
    end
    if c0 < edge or c1 >= (vertical and map.h or map.w) - edge
            or isAlongCut(map, r, not vertical, c0) or isAlongCut(map, r, not vertical, c1) then
        return true
    end
    local v = newView(map, r, not vertical)
    return hasFramePiece(v, c0, 1) or hasFramePiece(v, c1, -1)
end

--[[
The 8-connected components of the ink of a region that are big enough to be panels, see isPanelSized(),
as {x0, y0, x1, y1, id} regions, with drawn true if a component of the region, of any size, is a
drawing: a mark as wide and as high as a panel, or a line three times as long (letters and words are
smaller); componentAt(x, y), the component that the ink at (x, y) belongs to, if there is ink there:
its id and its bounds x0, y0, x1, y1 (that of any component); and the arrays that componentAt() reads,
to free with freeArrays() when done with it.
--]]
local function findComponents(map, r)
    local stride, ink = map.ink_stride, map.ink
    local min_w, min_h, min_area = map.w * PANEL_SIDE, map.h * PANEL_SIDE, map.w * map.h * PANEL_AREA
    local rx0, rx1 = r.x0, r.x1
    -- the runs of ink of the rows, with their union-find parent (at most a run per ink pixel, and
    -- per two pixels of a row: only the memory used is ever touched)
    local count = math.min(map.inkIn(rx0, r.y0, rx1, r.y1), math.ceil((rx1 - rx0 + 1) / 2) * (r.y1 - r.y0 + 1))
    local arrays = {}
    local parent = newArray(arrays, "int32_t", count + 1)
    local run_x0 = newArray(arrays, "int32_t", count + 1)
    local run_x1 = newArray(arrays, "int32_t", count + 1)
    local run_y = newArray(arrays, "int32_t", count + 1)
    local row_first = newArray(arrays, "int32_t", r.y1 - r.y0 + 2) -- (the first run of each row)
    local n = 0
    local prev_first, prev_last = 1, 0 -- the runs of the previous row
    for y = r.y0, r.y1 do
        local first = n + 1
        row_first[y - r.y0] = first
        local j = prev_first
        local row = ink + y * stride
        local x = rx0
        while x <= rx1 do
            if row[x] == 0 then
                -- (white stretches are long: the next ink is found by the C library)
                local p = C.memchr(row + x, 1, rx1 - x + 1)
                if p == nil then
                    break
                end
                x = ffi.cast("uint8_t *", p) - row
            else
                local x0 = x
                repeat x = x + 1 until x > rx1 or row[x] == 0
                n = n + 1
                parent[n], run_x0[n], run_x1[n], run_y[n] = n, x0, x - 1, y
                -- union with the runs of the previous row touching this one, diagonally included
                while j <= prev_last and run_x1[j] < x0 - 1 do
                    j = j + 1
                end
                local root = n
                local k = j
                while k <= prev_last and run_x0[k] <= x do
                    local a = k
                    while parent[a] ~= a do
                        parent[a] = parent[parent[a]]
                        a = parent[a]
                    end
                    if a < root then
                        parent[root] = a
                        root = a
                    elseif a > root then
                        parent[a] = root
                    end
                    k = k + 1
                end
            end
        end
        prev_first, prev_last = first, n
    end
    row_first[r.y1 - r.y0 + 1] = n + 1
    -- bounding boxes, kept by the roots (the first run of each component: its top row)
    local x0s = newArray(arrays, "int32_t", n + 1)
    local x1s, y1s = newArray(arrays, "int32_t", n + 1), newArray(arrays, "int32_t", n + 1)
    for k = 1, n do
        local root = k
        while parent[root] ~= root do
            root = parent[root]
        end
        parent[k] = root
        if root == k then
            x0s[k], x1s[k], y1s[k] = run_x0[k], run_x1[k], run_y[k]
        else
            if run_x0[k] < x0s[root] then x0s[root] = run_x0[k] end
            if run_x1[k] > x1s[root] then x1s[root] = run_x1[k] end
            if run_y[k] > y1s[root] then y1s[root] = run_y[k] end
        end
    end
    local components, drawn = {}, false
    for k = 1, n do
        if parent[k] == k then
            local cw, ch = x1s[k] - x0s[k] + 1, y1s[k] - run_y[k] + 1
            drawn = drawn or cw >= min_w and ch >= min_h or cw >= 3 * min_w or ch >= 3 * min_h
            if cw >= min_w and ch >= min_h and cw * ch >= min_area then
                table.insert(components, { x0 = x0s[k], y0 = run_y[k], x1 = x1s[k], y1 = y1s[k], id = k })
            end
        end
    end
    components.drawn = drawn
    -- (the runs of a row are in order: the one holding x is found by halving)
    local function componentAt(x, y)
        if y < r.y0 or y > r.y1 then
            return
        end
        local lo, hi = row_first[y - r.y0], row_first[y - r.y0 + 1] - 1
        while lo <= hi do
            local mid = math.floor((lo + hi) / 2)
            if x < run_x0[mid] then
                hi = mid - 1
            elseif x > run_x1[mid] then
                lo = mid + 1
            else
                local id = parent[mid]
                return id, x0s[id], run_y[id], x1s[id], y1s[id]
            end
        end
    end
    return components, componentAt, arrays
end

-- Is there a run of ink long_w pixels long at least on a row of a region, or long_h pixels long on a
-- column? (Looked for from the sides of the region inwards, where a frame is: k = 0, 1, 2... is the
-- first line, the last one, the second one...; only in lines with as much ink.)
local function hasLongRun(map, r, long_w, long_h)
    local ink, stride, inkIn = map.ink, map.ink_stride, map.inkIn
    local x0, y0, x1, y1 = r.x0, r.y0, r.x1, r.y1
    if x1 - x0 + 1 >= long_w then
        for k = 0, y1 - y0 do
            local y = k % 2 == 0 and y0 + k / 2 or y1 - (k - 1) / 2
            if inkIn(x0, y, x1, y) >= long_w then
                local row, run = ink + y * stride, 0
                for x = x0, x1 do
                    run = row[x] ~= 0 and run + 1 or 0
                    if run >= long_w then
                        return true
                    end
                end
            end
        end
    end
    if y1 - y0 + 1 >= long_h then
        for k = 0, x1 - x0 do
            local x = k % 2 == 0 and x0 + k / 2 or x1 - (k - 1) / 2
            if inkIn(x, y0, x, y1) >= long_h then
                local run = 0
                for y = y0, y1 do
                    run = ink[y * stride + x] ~= 0 and run + 1 or 0
                    if run >= long_h then
                        return true
                    end
                end
            end
        end
    end
    return false
end

-- Is a region made of small marks only, letters, words, dots: no drawing among its components, see
-- findComponents()? (A run of ink three times as long as a panel side belongs to a component at least
-- as wide or as high: a drawing. Looked for first, it spares telling the components of a panel apart.)
local function isMadeOfSmallMarks(map, r)
    local min_w, min_h = map.w * PANEL_SIDE, map.h * PANEL_SIDE -- (as in findComponents())
    if hasLongRun(map, r, 3 * min_w, 3 * min_h) then
        return false
    end
    local components, _, arrays = findComponents(map, r)
    freeArrays(arrays)
    return not components.drawn
end

-- Is line a of a view, across a band whose middle is at c on it (half pixels on each side), a frame line
-- of a box, see isCrossedByBox(): ink along FRAME_ACROSS of the line from long pixels before the band
-- to short ones after it, or from short ones before it to long ones after it (within the region), with
-- STANDS_OUT of as much ink at most on the line thick + 1 before it, and on the one thick + 1 after it?
local function isBoxFrame(v, a, c, half, long, short, thick)
    for pass = 1, 2 do
        local w0 = c - half - (pass == 1 and long or short)
        local w1 = c + half + (pass == 1 and short or long)
        if w0 >= v.c0 and w1 <= v.c1 then
            local n = inkWithin(v, a, a, w0, w1)
            if n >= FRAME_ACROSS * (w1 - w0 + 1)
                    and inkWithin(v, a - thick - 1, a - thick - 1, w0, w1) <= STANDS_OUT * n
                    and inkWithin(v, a + thick + 1, a + thick + 1, w0, w1) <= STANDS_OUT * n then
                return true
            end
        end
    end
    return false
end

-- Where the ink of line a of a view goes on to from c across (step 1 or -1), over gaps of two pixels at
-- most, within the region
local function lineEnd(v, a, c, step)
    local last, white = c, 0
    local q = c + step
    while q >= v.c0 and q <= v.c1 and white <= 2 do
        if rect(v, a, a, q, q) > 0 then
            last, white = q, 0
        else
            white = white + 1
        end
        q = q + step
    end
    return last
end

-- Do two frame lines go from the same place across to the same place, within gap pixels: l = {e0, e1}
-- and the line from e0 to e1?
local function isSameExtent(l, e0, e1, gap)
    return math.abs(l.e0 - e0) <= gap and math.abs(l.e1 - e1) <= gap
end

-- Is there a picture on the lines i0 to i1 of a view, from w0 to w1 across: ink, and not small marks
-- only, see isMadeOfSmallMarks()?
local function hasPictureBetween(v, i0, i1, w0, w1)
    if i0 > i1 or inkWithin(v, i0, i1, w0, w1) == 0 then
        return false
    end
    local r = v.vertical and { x0 = w0, y0 = i0, x1 = w1, y1 = i1 } or { x0 = i0, y0 = w0, x1 = i1, y1 = w1 }
    return not isMadeOfSmallMarks(v.map, r)
end

--[[
Does a framed box lie across a band of a view (from c_start, on its first line, to c_end, on its last
one, half pixels wide on each side of its middle)? A drawing may cross a gutter, a panel may not: the
wide panel of the tier next to the one that the gutter belongs to, an inset laid over the gutter. Each
condition below keeps something that crosses gutters from passing for a box. A box shows as two frame
lines across the band with a picture between them:
- each a frame line across: on a line, ink without a gap through the band and BOX_GAP of the page
  beyond it on both sides (the frames of the two panels that a gutter separates, in line on both sides
  of it, leave the gutter white between them), and a frame line of a box, see isBoxFrame(): going on
  beyond the band PANEL_SIDE of the page on one side and BOX_SHORT on the other (the frames of a panel
  that ends at the gutter stop there), and standing out of what is beside it (not the edge of a tone or
  of a painted panel); none within BOX_SHORT of the page of an end of the band (the frame around a
  whole page, the dark edge of a scan);
- PICTURE_SIDE of the page apart at least (the edges of a caption box are closer), and one just after
  the other (not the edges of two captions stacked across the band), or the two sides of one box: from
  the same place across to the same place, with no other such line between them (lines of a drawing
  may lie between the sides of a box, but a row of outlined letters has such lines every few pixels);
- with a picture between them by the band (and BOX_SHORT of the page on each side of it): not small
  marks only, see isMadeOfSmallMarks() (a balloon, a caption, an outlined letter hold text or nothing).
Or, if the band starts or ends on the page edge (beside a panel that bleeds off the page there), one
frame line across over half the region, PICTURE_SIDE of the page from that edge at least, with a picture
between the line and the edge, and the band crossed between them on BOX_CROSSED of its lines (the line
counted as one), as within a picture (30% of them or more on the pages measured), unlike a gutter (4%
at most; a quarter on one page, where a balloon crosses it: its panels then stay together): the dark
edge of a scan, the frame printed around a page are long lines across every gutter near the edge too.
(The lines crossed between a line and the end of the band are known once the band is gone through: the
lines that may close a box with the end of the band are told then.)
--]]
local function isCrossedByBox(v, c_start, c_end, half)
    local a0, a1, c0, c1 = v.a0, v.a1, v.c0, v.c1
    local slope = (c_end - c_start) / (a1 - a0)
    local long, short = math.floor(v.page_across * PANEL_SIDE), math.floor(v.page_across * BOX_SHORT)
    local gap = math.max(BORDER_REACH + 1, math.floor(v.page_across * BOX_GAP))
    local thick = math.max(3, math.floor(math.min(v.map.w, v.map.h) * LINE_WIDTH + 0.5)) -- (of a frame line)
    local least = math.floor(v.page_along * PICTURE_SIDE) -- (between the frame lines of a box)
    local near_end = math.max(thick + 1, math.floor(v.page_along * BOX_SHORT)) -- (no frame line this close)
    local lines = {} -- (the frame lines found: their line a, and their first and last pixels across)
    local crossed = 0 -- (the lines of the band with ink, from its first one)
    -- (if the band ends on the page edge, the frame lines that may close a box with it: the last line of each,
    -- the lines crossed up to it, where its picture is looked for across)
    local to_end = {}
    local a = a0
    while a <= a1 do
        local c = lineAt(c_start, a0, slope, a)
        if inkWithin(v, a, a, c - half, c + half) > 0 then
            crossed = crossed + 1
        end
        if c - half - gap >= c0 and c + half + gap <= c1 and a - near_end >= a0 and a + near_end <= a1
                and inkWithin(v, a, a, c - half - gap, c + half + gap) == 2 * (half + gap) + 1
                and isBoxFrame(v, a, c, half, long, short, thick) then
            local e0, e1 = lineEnd(v, a, c, -1), lineEnd(v, a, c, 1)
            local w0, w1 = math.max(c0, c - half - short), math.min(c1, c + half + short) -- (by the band)
            -- (the line just before it, or the nearest one before it that goes from the same place to the
            -- same place, if no line between them does)
            for i = #lines, 1, -1 do
                local l = lines[i]
                if i < #lines and isSameExtent(lines[i + 1], e0, e1, gap) then
                    break
                end
                if a - l.a >= least and (i == #lines or isSameExtent(l, e0, e1, gap))
                        and hasPictureBetween(v, l.a + thick + 1, a - thick - 1, w0, w1) then
                    return true
                end
            end
            -- (or the page edge at the start of the band, for a panel that bleeds off it there)
            if a0 == 0 and a - a0 >= least and e1 - e0 + 1 >= 0.5 * (c1 - c0 + 1)
                    and crossed >= BOX_CROSSED * (a - a0 + 1) and hasPictureBetween(v, a0, a - thick - 1, w0, w1) then
                return true
            end
            if a1 == v.page_along - 1 and a1 - a - thick >= least and e1 - e0 + 1 >= 0.5 * (c1 - c0 + 1) then
                table.insert(to_end, { a = a + thick, crossed = crossed, w0 = w0, w1 = w1 })
            end
            table.insert(lines, { a = a, e0 = e0, e1 = e1 })
            a = a + thick -- (the same line is not seen again)
        end
        a = a + 1
    end
    -- (or the page edge at the end of the band: from the last line of a frame line on, the frame line counted as
    -- one line crossed, as at the start)
    for _, l in ipairs(to_end) do
        if crossed - l.crossed + 1 >= BOX_CROSSED * (a1 - l.a + 1)
                and hasPictureBetween(v, l.a + 1, a1, l.w0, l.w1) then
            return true
        end
    end
    return false
end

--[[ The straight gutters ]]

--[[
The gutters across a region: bands of rows (columns if vertical) at least a gutter thick, with no
ink (or almost: noise), from one side of the region to the other; the thinnest ones lined by a frame
on a side (not a band of white through a borderless drawing), and rows only in a region between
frames, see isBetweenFrames() (not between the speech of a borderless panel and its figures). A
band crossed by drawings over at most BRIDGED of its length (a balloon, a sound effect), and quiet
at one of its ends at least (unlike a band within a panel, which ends on its frame), is a bridged
gutter if it is lined by panel borders on both sides, with room for a panel on both sides, and if
no frame runs across it (an inset laid over the gutter), see isCrossedByFrame(), nor a framed box,
see isCrossedByBox(); not along the seam at the fold of a double page, where the picture runs across
it, see bridgeFold(). Returns an array of {g0, g1, clean}, the first and last rows (or columns) of
the bands, in order.
--]]
local function findGutters(map, r, vertical)
    local v = newView(map, r, vertical)
    local a0, a1, c0, c1, len, ends = v.a0, v.a1, v.c0, v.c1, v.len, v.ends
    local min_size = v.gutter
    local min_panel = v.page_across * PANEL_SIDE
    local noise = math.floor(len / 400)
    local bridged = len * BRIDGED
    local bordered = len * BORDERED
    -- (the borders of the panels on a side are not quite in line)
    local border = math.max(3, math.floor(min_size * 1.5))
    -- the length along which the band from q0 to q1 has ink (a panel border, possibly a bit slanted,
    -- or the drawings crossing a gutter)
    local function inkedLength(q0, q1)
        return countInked(v, a0, a1, math.max(q0, c0), math.min(q1, c1))
    end
    -- does a band from q0 to q1 end in a frame, a line running across it at one of its ends (a band
    -- within a panel, between lines of its drawing, ends in the frame of the panel)?
    local function crossedBy(q0, q1, from, to)
        for a = from, to do
            if rect(v, a, a, q0, q1) == q1 - q0 + 1 then
                return true
            end
        end
        return false
    end
    local function endsInFrame(q0, q1)
        local k = q1 - q0 + 1 -- (the line goes on beyond the band, as far again)
        q0, q1 = math.max(c0, q0 - k), math.min(c1, q1 + k)
        return crossedBy(q0, q1, a0, a0 + ends - 1) or crossedBy(q0, q1, a1 - ends + 1, a1)
    end
    -- 2: clean line, 1: bridged line, 0: neither
    local function lineState(c)
        local n = rect(v, a0, a1, c, c)
        if n <= noise then
            return 2
        end
        if n > bridged or rect(v, a0, a0 + ends - 1, c, c) > 0 and rect(v, a1 - ends + 1, a1, c, c) > 0 then
            return 0
        end
        return 1
    end
    -- is a clean band from q0 to q1 lined on one side at least as a framed side of a panel is, see
    -- countFramedSides(): a straight line along it within 3% of the page, or a slanted one, the first
    -- ink seen from it? The frames of panels, the edges of painted ones line a gutter; nothing lines
    -- the white between two borderless drawings, between the lines of a text, through a face.
    local function isLined(q0, q1)
        local depth = math.max(2, math.floor(v.page_across * 0.03))
        -- (each side: where it is seen from, inwards, and the part of the region on that side)
        local sides = { { q0 - 1, -1, c0, q0 - 1 }, { q1 + 1, 1, q1 + 1, c1 } }
        for pass = 1, 2 do
            for _, side in ipairs(sides) do
                local from, step, s0, s1 = unpack(side)
                local part = vertical and { x0 = s0, y0 = r.y0, x1 = s1, y1 = r.y1 }
                    or { x0 = r.x0, y0 = s0, x1 = r.x1, y1 = s1 }
                local pv = newView(map, part, vertical)
                if pass == 1 and hasFrameLine(pv, from, step, math.min(depth, s1 - s0 - 1))
                        or pass == 2 and hasSlantedFrame(pv, from, step) then
                    return true
                end
            end
        end
        return false
    end
    local gutters = {}
    local between -- (see isBetweenFrames(): told when a clean band asks)
    local c = c0
    while c <= c1 do
        if lineState(c) == 0 then
            c = c + 1
        else
            -- a quiet band, and its longest clean part
            local b0 = c
            local clean0, clean1, run0
            while c <= c1 do
                local state = lineState(c)
                if state == 0 then break end
                if state == 2 then
                    run0 = run0 or c
                    if not clean0 or c - run0 > clean1 - clean0 then
                        clean0, clean1 = run0, c
                    end
                else
                    run0 = nil
                end
                c = c + 1
            end
            local b1 = c - 1
            local middle = (b0 + b1) / 2
            -- only bands with ink on both sides cut the region
            if b0 > c0 and b1 < c1 then
                if clean0 and clean1 - clean0 + 1 >= min_size then
                    -- (rows only between frames: the speech of a borderless panel stands over its
                    -- figures; one thinner than 1.5 times the least width of a gutter, if lined)
                    if between == nil then
                        between = vertical or isBetweenFrames(map, r, vertical)
                    end
                    if between and (clean1 - clean0 + 1 >= 1.5 * min_size or isLined(clean0, clean1)) then
                        table.insert(gutters, { g0 = clean0, g1 = clean1, clean = true })
                    end
                elseif b1 - b0 + 1 >= min_size and b0 - c0 >= min_panel and c1 - b1 >= min_panel
                        and not (vertical and map.fold and b0 <= map.fold.x1 and b1 >= map.fold.x0)
                        and inkedLength(b0, b1) <= bridged -- (crossed by a few drawings)
                        and inkedLength(b0 - border, b0 - 1) >= bordered
                        and inkedLength(b1 + 1, b1 + border) >= bordered
                        and not endsInFrame(b0, b1)
                        and not isCrossedByFrame(v, middle, middle, math.floor((b1 - b0) / 2))
                        and not isCrossedByBox(v, middle, middle, math.floor((b1 - b0) / 2)) then
                    table.insert(gutters, { g0 = b0, g1 = b1, clean = false })
                end
            end
        end
    end
    return gutters
end

--[[ The slanted gutters ]]

-- The black ink of line a of a view from c to d across: the ink of the map that is black, not the
-- gray of a tone
local function lineBlack(v, a, c, d)
    local pixels, da, dc = v.pixels, v.da, v.dc
    local n = 0
    for cc = math.max(c, v.c0), math.min(d, v.c1) do
        if pixels[a * da + cc * dc] ~= 0 and isBlack(v, a, cc) then
            n = n + 1
        end
    end
    return n
end

-- The measures of the bands tried as slanted gutters: a band of a view goes from c_start, on its
-- first line, to c_end, on its last one, half pixels wide on each side of its middle. The lines of
-- a band that ink crosses (black ink, if black: a tone may fill the band), one line in step, and
-- their ink; nothing if more than limit:
local function countCrossed(v, c_start, c_end, half, limit, step, black)
    local a0, a1 = v.a0, v.a1
    local slope = (c_end - c_start) / (a1 - a0)
    local crossed, total = 0, 0
    for a = a0, a1, step do
        local c = lineAt(c_start, a0, slope, a)
        local n = lineInk(v, a, c - half, c + half)
        if n > 0 and (not black or lineBlack(v, a, c - half, c + half) > 0) then
            crossed = crossed + 1
            total = total + n
            if crossed > limit then
                return
            end
        end
    end
    return crossed, total
end

-- The lines of a band with a border before it, and after it (ink within BORDER_REACH of it), one
-- line in step: 0, 0 if more than limit lines have none on a side
local function countBordered(v, c_start, c_end, half, step, limit)
    local a0, a1 = v.a0, v.a1
    local slope = (c_end - c_start) / (a1 - a0)
    local before, after, lines = 0, 0, 0
    for a = a0, a1, step do
        local c = lineAt(c_start, a0, slope, a)
        if lineInk(v, a, c - half - BORDER_REACH, c - half - 1) > 0 then before = before + 1 end
        if lineInk(v, a, c + half + 1, c + half + BORDER_REACH) > 0 then after = after + 1 end
        lines = lines + 1
        if lines - math.min(before, after) > limit then
            return 0, 0
        end
    end
    return before, after
end

-- As countBordered(), for a band that a tone fills: the lines with a black line before the band,
-- and after it (four pixels thick at most: a frame, not the edge of a drawing); 0, 0 as soon as
-- one of them cannot reach need any more, even if all the lines left had one
local function countBlackBordered(v, c_start, c_end, half, need)
    local a0, a1 = v.a0, v.a1
    local slope = (c_end - c_start) / (a1 - a0)
    local before, after = 0, 0
    for a = a0, a1 do
        local c = lineAt(c_start, a0, slope, a)
        local n = lineBlack(v, a, c - half - 6, c - half - 1)
        if n > 0 and n <= 4 then before = before + 1 end
        n = lineBlack(v, a, c + half + 1, c + half + 6)
        if n > 0 and n <= 4 then after = after + 1 end
        if math.min(before, after) + a1 - a < need then
            return 0, 0
        end
    end
    return before, after
end

-- How many of the lines across from c to d (columns, for a vertical gutter) have ink in the end
-- lines of the region of a slanted search (i = 1: its first lines, 2: its last ones): counted once
-- for all its bands, as sums from its first line across
local function countInkedAtEnd(s, i, c, d)
    local v = s.v
    local a0, a1, c0, c1 = v.a0, v.a1, v.c0, v.c1
    c, d = math.max(c, c0), math.min(d, c1)
    if c > d then
        return 0
    end
    if not s.inked[i] then
        local q0, q1 = i == 1 and a0 or a1 - v.ends + 1, i == 1 and a0 + v.ends - 1 or a1
        local sums = ffi.new("int32_t[?]", c1 - c0 + 2)
        for cc = c0, c1 do
            sums[cc - c0 + 1] = sums[cc - c0] + (rect(v, q0, q1, cc, cc) > 0 and 1 or 0)
        end
        s.inked[i] = sums
    end
    return s.inked[i][d - c0 + 1] - s.inked[i][c - c0]
end

-- Is there a frame at an end of the region of a slanted search (i: 1 or 2), around c: a line all
-- across a band that ends there, in the end lines?
local function isFrameAtEnd(s, i, c)
    local v, reach = s.v, s.reach
    return countInkedAtEnd(s, i, c - reach, c + reach)
        >= FRAME_ACROSS * math.max(0, math.min(v.c1, c + reach) - math.max(v.c0, c - reach) + 1)
end

-- Does a band of a slanted search end in a frame, at an end of the region where it is not quiet (a
-- band through a panel ends in its frame, a gutter between the frames of two panels)? And is it
-- quiet at its first end, and at its last one?
local function endsInFrame(s, c_start, c_end, half)
    local quiet0 = countInkedAtEnd(s, 1, c_start - half, c_start + half) == 0
    local quiet1 = countInkedAtEnd(s, 2, c_end - half, c_end + half) == 0
    return not quiet0 and isFrameAtEnd(s, 1, c_start) or not quiet1 and isFrameAtEnd(s, 2, c_end), quiet0, quiet1
end

-- Is a band of a slanted search within a panel: ending in a frame, or closed at both ends by
-- frames, see isClosedBand()? And is it quiet at its first end, and at its last one?
local function endsInPanel(s, c_start, c_end, half)
    local in_frame, quiet0, quiet1 = endsInFrame(s, c_start, c_end, half)
    return in_frame or isClosedBand(s.v, c_start, c_end, half, true), quiet0, quiet1
end

--[[
Tries the band along the line through (ca, aa), at slope (across per along), width wide, as a
slanted gutter: crossed by drawings over BRIDGED of its length at most, lined by panel borders on
both sides along BORDERED of it (the white parts of a drawing, between the lines of a hatching, are
many more than the gutters), not ending within a panel, and not crossed by a thin line all across
it (the frame of an inset laid over it), see isCrossedByFrame(), nor by a framed box, see
isCrossedByBox(). A band crossed over more of its length may be filled with a tone there (the
background of a flashback page...): only the black ink that crosses it counts then, if black lines
run along it on both sides, the frames. The cheap tests come first, most lines cross drawings. A
gutter is added to those found as {px, py, qx, qy, clean}: the line through (px, py) and (qx, qy),
and whether nothing crosses it.
--]]
local function trySlantedLine(s, ca, aa, slope, width)
    local v, tried, sampled = s.v, s.tried, s.sampled
    local len = v.len
    local half = math.max(0, math.floor(width / 2) - 1)
    local c_start, c_end = lineAt(ca, aa, slope, v.a0), lineAt(ca, aa, slope, v.a1)
    -- (room for a panel on both sides, wherever the line is moved to below)
    if math.max(c_start, c_end) + 3 - v.c0 < s.min_side or v.c1 + 3 - math.min(c_start, c_end) < s.min_side then
        return
    end
    -- (a line is tried once, unless it ended in a panel: for one that failed the cheap tests
    -- below, with the half width kept here, that is told only when the line comes again)
    local key = c_start * 65536 + c_end
    local pending = tried[key]
    if pending == true or pending and not endsInPanel(s, c_start, c_end, pending) then
        tried[key] = true
        return
    end
    tried[key] = nil
    -- (ending in a frame: told at once)
    if endsInFrame(s, c_start, c_end, half) then
        return
    end
    -- (on a sample of one line in 8, with some margin)
    local before, after = 0, 0
    if countCrossed(v, c_start, c_end, half, sampled * (BRIDGED + 0.1), 8) then
        before, after = countBordered(v, c_start, c_end, half, 8, sampled * (1.15 - BORDERED))
    end
    if before < sampled * (BORDERED - 0.15) or after < sampled * (BORDERED - 0.15) then
        tried[key] = half
        return
    end
    if endsInPanel(s, c_start, c_end, half) then
        return
    end
    tried[key] = true
    local crossed, total = countCrossed(v, c_start, c_end, half, len * BRIDGED, 1)
    -- (crossed over more of its length: by a tone that fills it, between two frames?)
    local toned = not crossed
    if toned then
        crossed, total = countCrossed(v, c_start, c_end, half, len * BRIDGED, 1, true), s.noise + 1
        if not crossed then
            return
        end
    end
    -- (moved a little to cross the least ink)
    if crossed > 0 and not toned then
        local best_start, best_end = c_start, c_end
        for d0 = -2, 2 do
            for d1 = -2, 2 do
                local n, t = countCrossed(v, c_start + d0, c_end + d1, half, crossed, 1)
                if n and (n < crossed or n == crossed and t < total) then
                    best_start, best_end = c_start + d0, c_end + d1
                    crossed, total = n, t
                end
            end
        end
        c_start, c_end = best_start, best_end
    end
    local ends_in_panel, quiet0, quiet1 = endsInPanel(s, c_start, c_end, half)
    if ends_in_panel then
        return
    end
    if toned then
        before, after = countBlackBordered(v, c_start, c_end, half, len * BORDERED)
    else
        before, after = countBordered(v, c_start, c_end, half, 1, len * (1 - BORDERED))
    end
    if before < len * BORDERED or after < len * BORDERED
            or crossed > 0 and (isCrossedByFrame(v, c_start, c_end, half, true)
                or isCrossedByBox(v, c_start, c_end, half)) then
        return
    end
    table.insert(s.gutters, setLine({ clean = total <= s.noise and quiet0 and quiet1, width = width,
        crossed = crossed, len = len }, v, c_start, c_end))
end

-- The order in which slanted gutters are tried: the clean ones first, then the least crossed by
-- drawings, then the widest
local function isBetterGutter(g, h)
    if g.clean ~= h.clean then
        return g.clean
    end
    if g.crossed / g.len ~= h.crossed / h.len then
        return g.crossed / g.len < h.crossed / h.len
    end
    return g.width > h.width
end

--[[
The slanted gutters across a region: straight bands at an angle of SLANT at most (more vertical than
horizontal for a gutter between the panels of a tier, if vertical), from one side of the region to
the other, see trySlantedLine(). A gutter crosses every row (column) as a short gap in the ink,
between the frames of the panels: the candidates are the lines through such gaps in two of three
probe lines, a fifth, half and four fifths down the region. If steep, only the steeper gutters, up
to STEEP_SLANT, are looked for, through the gaps of the two probe lines farthest apart: those of a
fan of strips, tried where nothing else cuts (found keeps the gaps of the probe lines of the region
from a search to the next). Returns the gutters found, the best first, see isBetterGutter().
--]]
local function findSlantedGutters(map, r, vertical, steep, found)
    local v = newView(map, r, vertical)
    local size = v.page_across
    if v.len < 2 * v.page_along * PANEL_SIDE or v.c1 - v.c0 + 1 < 2 * size * PANEL_SIDE then
        return {}
    end
    local s = {
        v = v, tried = {}, gutters = {}, inked = {},
        min_side = size * PANEL_SIDE, -- (of a panel, across)
        noise = math.floor(v.len / 200),
        reach = frameReach(v),
        sampled = math.floor((v.a1 - v.a0) / 8) + 1, -- (lines in a sample of one in 8)
    }
    local probes, gaps = {}, found[vertical] or {}
    for i, share in ipairs({ 0.2, 0.5, 0.8 }) do
        probes[i] = v.a0 + math.floor(v.len * share)
        gaps[i] = gaps[i] or findGaps(v, probes[i], 1, v.gutter, math.floor(size * GUTTER_MAX_WIDTH))
    end
    found[vertical] = gaps
    local function try(c, a, slope, width)
        trySlantedLine(s, c, a, slope, width)
    end
    if steep then
        eachLineThroughGaps(probes, gaps, #probes - 1, SLANT, STEEP_SLANT, try)
    else
        eachLineThroughGaps(probes, gaps, 1, -1, SLANT, try)
    end
    table.sort(s.gutters, isBetterGutter)
    return s.gutters
end

--[[ The gutters seen from their frames ]]

local SIDES = { -1, 1 } -- (before and after a band)

-- The distance (1 to limit) of the first ink on line a of a view from c, going step (1 or -1)
-- across, or nil
local function firstInk(v, a, c, step, limit)
    if (step > 0 and lineInk(v, a, c + 1, c + limit) or lineInk(v, a, c - limit, c - 1)) == 0 then
        return
    end
    -- (the frames are a few pixels away: looked for pixel by pixel, in the region)
    local pixels, da, dc, c0, c1 = v.pixels, v.da, v.dc, v.c0, v.c1
    for k = 1, limit do
        local x = c + step * k
        if x >= c0 and x <= c1 and pixels[a * da + x * dc] ~= 0 then
            return k
        end
    end
end

-- The key of a table of counts with the highest count, those of the keys just below and above added
local function mostCommon(count)
    local best, most = nil, 0
    for d, n in pairs(count) do
        local around = n + (count[d - 1] or 0) + (count[d + 1] or 0)
        if around > most then
            best, most = d, around
        end
    end
    return best
end

-- Is (c, a) within a solid shape (the stroke of a big letter, a black fill): in the middle of a
-- 5x5 square of ink of the region?
local function isCore(v, a, c)
    return inkWithin(v, a - 2, a + 2, c - 2, c + 2) == 25
end

-- Is the band from c - half to c + half crossed by a solid shape on line a (looked for every step
-- pixels)?
local function isSolid(v, a, c, half, step)
    for cc = c - half, c + half, step do
        if isCore(v, a, cc) then
            return true
        end
    end
    return false
end

-- Is one of the three pixels of line a from c on (step 1 or -1 across) black?
local function isBlackNear(v, a, c, step)
    for k = 0, 2 do
        local cc = c + k * step
        if cc >= v.c0 and cc <= v.c1 and isBlack(v, a, cc) then
            return true
        end
    end
    return false
end

-- The bands tried as gutters seen from their frames are tables: c_start and c_end, the middle of
-- the band on the first and last lines of the view, slope, half (its width on each side of its
-- middle), a0 (the first line), and what the measures below add. The middle of a band on line a:
local function bandAt(b, a)
    return lineAt(b.c_start, b.a0, b.slope, a)
end

-- Is a band crossed over half its length, on one line in step? If letters are looked for, the lines
-- that solid shapes cross do not count, but must be LETTERS_LEAST of the band at least.
local function isMostlyCrossed(v, b, step, letters)
    local half, len = b.half, v.len
    local limit, n, solid = 0.5 * (len / step + 1), 0, 0
    for a = v.a0, v.a1, step do
        local c = bandAt(b, a)
        if lineInk(v, a, c - half, c + half) > 0 then
            if letters and isSolid(v, a, c, half, math.max(2, half)) then
                solid = solid + 1
            else
                n = n + 1
                if n > limit then
                    return true
                end
            end
        end
    end
    return letters and solid < LETTERS_LEAST * len / step
end

-- Does a band run white between two lines (ink within BORDER_REACH of it on both sides) in its
-- first and in its last quarter, on one line in 8 at least?
local function isLinedAtEnds(v, b, quarter)
    local half = b.half
    for _, from in ipairs({ v.a0, v.a1 - quarter }) do
        local lined = false
        for a = from, from + quarter, 8 do
            local c = bandAt(b, a)
            if lineInk(v, a, c - half, c + half) == 0 and lineInk(v, a, c - half - BORDER_REACH, c - half - 1) > 0
                    and lineInk(v, a, c + half + 1, c + half + BORDER_REACH) > 0 then
                lined = true
                break
            end
        end
        if not lined then
            return false
        end
    end
    return true
end

-- Measures a band on one line in step. Where it is white: b.before[a] and b.after[a], the depths of
-- the first ink before and after it, within reach (its frames, where they show). Where it is
-- crossed: b.is_crossed[a], and b.is_solid[a] if by a solid shape (if letters are looked for). And
-- b.crossed and b.solid, the lengths of the band crossed. Returns the most common depths before and
-- after it.
local function measureBand(v, b, step, letters, reach)
    local half = b.half
    local crossed, is_crossed, solid, is_solid, before, after = 0, {}, 0, {}, {}, {}
    local count_before, count_after = {}, {}
    for a = v.a0, v.a1, step do
        local c = bandAt(b, a)
        if lineInk(v, a, c - half, c + half) == 0 then
            local d = firstInk(v, a, c - half, -1, reach)
            before[a] = d
            if d then count_before[d] = (count_before[d] or 0) + 1 end
            d = firstInk(v, a, c + half, 1, reach)
            after[a] = d
            if d then count_after[d] = (count_after[d] or 0) + 1 end
        else
            crossed = crossed + step
            is_crossed[a] = true
            if letters and isSolid(v, a, c, half, 2) then
                solid = solid + step
                is_solid[a] = true
            end
        end
    end
    b.crossed, b.is_crossed, b.solid, b.is_solid = crossed, is_crossed, solid, is_solid
    b.before, b.after = before, after
    return mostCommon(count_before), mostCommon(count_after)
end

-- Has a band, measured on one line in 8, frames on both sides along a good part of it: the first
-- ink at the most common depth, give or take a pixel (most candidates do not: told before the
-- measure on one line in 2)?
local function isFramedOnSample(v, b, letters, reach)
    local m_before, m_after = measureBand(v, b, 8, letters, reach)
    local n_before, n_after, n_both = 0, 0, 0
    for a = v.a0, v.a1, 8 do
        local before = b.before[a] and m_before and math.abs(b.before[a] - m_before) <= 1
        local after = b.after[a] and m_after and math.abs(b.after[a] - m_after) <= 1
        if before then n_before = n_before + 8 end
        if after then n_after = n_after + 8 end
        if before and after then n_both = n_both + 8 end
    end
    local seen = math.max(v.len - b.solid, (1 - LETTERS_MOST) * v.len) -- (the length that no letter may hide)
    return math.min(n_before, n_after) >= 0.2 * seen and n_both >= 0.12 * seen
end

-- The frame along a side of a band: the straight line through the most depths of the first ink
-- (depths[a], on one line in 2), as its depth on the first line of the view and its slope, of
-- FRAME_SLANT at most (the frames of two panels are not quite parallel)
local function fitFrame(v, depths)
    local a0, a1 = v.a0, v.a1
    local best = { count = 0, depth = 0, slope = 0 }
    for s = -6, 6 do
        local slope = s * FRAME_SLANT / 6
        local count = {}
        for a = a0, a1, 2 do
            local d = depths[a]
            if d then
                -- (lineAt(d, a, slope, a0), written out: LuaJIT mostly interprets this loop (the keys of
                -- count), and lineAt() called this often from it may get blacklisted, and then every loop
                -- that calls it)
                local k = math.floor(d + slope * (a0 - a) + 0.5)
                count[k] = (count[k] or 0) + 1
            end
        end
        for k, n in pairs(count) do
            local around = n + (count[k - 1] or 0) + (count[k + 1] or 0)
            if around > best.count or around == best.count and math.abs(slope) < math.abs(best.slope) then
                best.count, best.depth, best.slope = around, k, slope
            end
        end
    end
    return best
end

-- The frames of a band measured on one line in 2: b.fits[i], the frame of side i (1: before the
-- band, 2: after it), see fitFrame(); b.framed[i][a], the lines where it shows, in runs of three at
-- least; b.first_framed and b.last_framed, the first and last lines where one of them shows;
-- b.depths[i], the depths measured on that side.
local function findFrames(v, b)
    local a0, a1 = v.a0, v.a1
    local depths, fits, framed = { b.before, b.after }, { fitFrame(v, b.before), fitFrame(v, b.after) }, { {}, {} }
    for i = 1, 2 do
        local run = 0
        for a = a0, a1 + 2, 2 do
            local d = a <= a1 and depths[i][a]
            if d and math.abs(lineAt(d, a, fits[i].slope, a0) - fits[i].depth) <= 1 then
                run = run + 1
            else
                for k = 1, run >= 3 and run or 0 do
                    framed[i][a - 2 * k] = true
                end
                run = 0
            end
        end
    end
    b.depths, b.fits, b.framed = depths, fits, framed
    for a = a0, a1, 2 do
        if framed[1][a] or framed[2][a] then
            b.first_framed = b.first_framed or a
            b.last_framed = a
        end
    end
end

-- Where the frame of side i of a band is on line a: as fitted, or as measured on a framed line
local function fittedFrame(b, i, a)
    return bandAt(b, a) + SIDES[i] * (b.half + b.fits[i].depth + math.floor(b.fits[i].slope * (a - b.a0) + 0.5))
end

local function measuredFrame(b, i, a)
    return bandAt(b, a) + SIDES[i] * (b.half + b.depths[i][a])
end

-- How does the frame of side i of a band end, followed from the framed line a (step 1 or -1): in a
-- solid shape that it touches ("touch"), or short of one, white between them (the white outline of
-- a letter: "halo")?
local function frameEnd(v, b, i, a, step)
    local white = 0
    for l = a + step, step > 0 and v.a1 or v.a0, step do
        local c = fittedFrame(b, i, l)
        if lineInk(v, l, c - 1, c + 1) > 0 then
            if white >= 2 then
                -- (ink again: a solid shape, within a few lines and pixels?)
                for k = 0, 6 do
                    local m = l + k * step
                    local cm = fittedFrame(b, i, m)
                    if isCore(v, m, cm) or isCore(v, m, cm - 3) or isCore(v, m, cm + 3) then
                        return "halo"
                    end
                end
            end
            white = 0
            if isCore(v, l, c) then
                return "touch"
            end
        else
            white = white + 1
            if white > 24 then
                return
            end
        end
    end
end

-- Does a letter hide a band from line from to line to: n lines crossed (of one in 2), k of them by
-- a solid shape, the frames stopping short of it before and after it, see lettersLength()?
local function isLetterRun(v, b, from, to, n, k)
    local framed = b.framed
    if n < 3 or k < 0.6 * n then
        return false
    end
    -- (frames close before it and after it: they go on behind the shape)
    local before_it, after_it = false, false
    for d = 2, 16, 2 do
        before_it = before_it or framed[1][from - d] or framed[2][from - d]
        after_it = after_it or framed[1][to + d] or framed[2][to + d]
    end
    if not (before_it and after_it) then
        return false
    end
    -- (how the nearest frame lines end, on both sides, before and after it: those that are lines,
    -- not the edge of a black shape)
    local halo, touch = false, false
    for i = 1, 2 do
        for _, e in ipairs({ { from - 2, -2, 1 }, { to + 2, 2, -1 } }) do
            for l = e[1], e[1] + 20 * e[2], e[2] do
                local c = framed[i][l] and measuredFrame(b, i, l)
                if c and (lineInk(v, l, c + SIDES[i] * 5, c + SIDES[i] * 5) == 0
                        or lineInk(v, l, c + SIDES[i] * 4, c + SIDES[i] * 4) == 0) then
                    local how = frameEnd(v, b, i, l, e[3])
                    halo, touch = halo or how == "halo", touch or how == "touch"
                    break
                end
            end
        end
    end
    return halo and not touch
end

--[[
The length of a band that the letters of a sound effect hide. Big letters are drawn over the page,
as solid shapes (strokes thicker than any frame or hatching: a 5x5 square of ink fits in them)
with a white outline: where one lies over a gutter, the frames stop short of it, white between them,
and go on behind it. The runs of lines that a solid shape crosses (those of a word: a few lines
apart, no frame between them, are one run), between the first and last framed lines of the band, are
hidden if frames show within a few lines before and after the run, and if those frame lines end
short of the shape, none touching it: the drawing of a panel, a figure standing in front of its
frame, the black shapes of a panel crossing a band between its speed lines touch the lines they
hide, or no line goes on behind them.
--]]
local function lettersLength(v, b)
    local framed, is_crossed, is_solid = b.framed, b.is_crossed, b.is_solid
    local length = 0
    local from, to, n, k, gap
    for a = b.first_framed or v.a1 + 1, b.last_framed or v.a1, 2 do
        if is_crossed[a] then
            if not from then
                from, n, k = a, 0, 0
            end
            to, n, gap = a, n + 1, 0
            if is_solid[a] then k = k + 1 end
        elseif from then
            gap = gap + 1
            if gap > 4 or framed[1][a] or framed[2][a] then
                if isLetterRun(v, b, from, to, n, k) then length = length + 2 * n end
                from = nil
            end
        end
    end
    return length
end

-- Is a band framed as a gutter is, seen being its length that nothing may hide: on each side along
-- FRAMES_SIDE of it, and on both at once along FRAMES_BOTH; and not as the white of a hatching is
-- (another line beyond each frame, as far as the band is wide)? Returns the length framed on both
-- sides, and whether frames show in the first and last quarters of the band on both sides; or
-- nothing.
local function framedLength(v, b, seen, quarter)
    local a0, a1, half, framed = v.a0, v.a1, b.half, b.framed
    local white = 2 * half + b.fits[1].depth + b.fits[2].depth - 1 -- (between the frames)
    local n, first, last, echo = { 0, 0 }, { 0, 0 }, { 0, 0 }, { 0, 0 }
    local n_both = 0
    for a = a0, a1, 2 do
        local both = true
        for i, side in ipairs(SIDES) do
            if framed[i][a] then
                n[i] = n[i] + 2
                if a < a0 + quarter then first[i] = first[i] + 2 end
                if a > a1 - quarter then last[i] = last[i] + 2 end
                local c = measuredFrame(b, i, a)
                local thick = 0
                while thick < 6 and lineInk(v, a, c + side * thick, c + side * thick) > 0 do
                    thick = thick + 1
                end
                local next_ink = firstInk(v, a, c + side * (thick - 1), side, math.floor(2 * white) + 1)
                if next_ink and next_ink - 1 >= 0.6 * white and next_ink - 1 <= 1.6 * white then
                    echo[i] = echo[i] + 2
                end
            else
                both = false
            end
        end
        if both then
            n_both = n_both + 2
        end
    end
    if n_both < FRAMES_BOTH * seen then
        return
    end
    local framed_ends = true
    for i = 1, 2 do
        if n[i] < FRAMES_SIDE * seen or echo[i] > 0.5 * n[i] then
            return
        end
        framed_ends = framed_ends and first[i] >= 0.1 * quarter and last[i] >= 0.1 * quarter
    end
    return n_both, framed_ends
end

-- Are the frames of a band black lines, along BLACK_FRAMES of where they show (not the gray of thin
-- speed lines, once the page is scaled down)?
local function hasBlackFrames(v, b)
    for i, side in ipairs(SIDES) do
        local black, lines = 0, 0
        for a = v.a0, v.a1, 2 do
            if b.framed[i][a] then
                lines = lines + 1
                if isBlackNear(v, a, measuredFrame(b, i, a), side) then
                    black = black + 1
                end
            end
        end
        if black < BLACK_FRAMES * lines then
            return false
        end
    end
    return true
end

--[[
The ends of a band beyond its first and last framed lines, where its frames do not show: what hides
them tells of a gutter going on under it if the end is crossed over FRAMES_HIDDEN of its lines at
most (a balloon is white inside, unlike a figure standing in front of the panels), or if a tone
fills it (the grain of a flashback: as many changes between ink and white from a pixel to the next
along the band as across it, unlike the strokes of a drawing, which run on) between the two frames,
which go on along it as black lines. Returns which ends a tone fills (1: the first, 2: the last: no
frame closes the band there), or nothing if an end is hidden by something else.
--]]
local function hiddenEnds(v, b)
    local pixels, da, dc, half = v.pixels, v.da, v.dc, b.half
    local toned = {}
    for t, tail in ipairs({ { v.a0, b.first_framed - 2 }, { b.last_framed + 2, v.a1 } }) do
        local lines, inked = 0, 0
        for a = tail[1], tail[2], 2 do
            lines = lines + 2
            if b.is_crossed[a] then inked = inked + 2 end
        end
        if lines > 0.1 * v.len and inked > FRAMES_HIDDEN * lines then
            local area, along, across = 0, 0, 0
            for a = tail[1] + 1, tail[2] do
                for c = math.max(v.c0 + 1, bandAt(b, a) - half), math.min(v.c1, bandAt(b, a) + half) do
                    local p = pixels[a * da + c * dc]
                    area = area + 1
                    if p ~= pixels[(a - 1) * da + c * dc] then along = along + 1 end
                    if p ~= pixels[a * da + (c - 1) * dc] then across = across + 1 end
                end
            end
            toned[t] = along >= 0.1 * area and across >= 0.1 * area and along <= 2 * across and across <= 2 * along
            for i = 1, 2 do
                local black = 0
                for a = tail[1], toned[t] and tail[2] or tail[1] - 1 do
                    if isBlackNear(v, a, fittedFrame(b, i, a) - 1, 1) then black = black + 1 end
                end
                toned[t] = toned[t] and black >= BLACK_FRAMES * (tail[2] - tail[1] + 1)
            end
            if not toned[t] then
                return
            end
        end
    end
    return toned
end

-- Does the frame at c on line a turn there: a thin straight line leaving it across the lines, away
-- from the band (side 1 or -1), as long as the smallest panel (min_side)?
local function isCorner(v, a, c, side, min_side)
    local c_from, c_to = math.min(c, c + side * (min_side - 1)), math.max(c, c + side * (min_side - 1))
    if c_from < v.c0 or c_to > v.c1 then
        return false
    end
    -- the share of the pixels from c_from to c_to with ink on the lines l0 to l1
    local function covered(l0, l1)
        local n = 0
        for cc = c_from, c_to do
            if inkWithin(v, l0, l1, cc, cc) > 0 then
                n = n + 1
            end
        end
        return n / min_side
    end
    for l = a - 4, a + 4 do
        if l - 1 >= v.a0 and l + 1 <= v.a1 and covered(l - 1, l + 1) >= FRAME_ACROSS
                and (covered(l - 6, l - 4) < 0.5 or covered(l + 4, l + 6) < 0.5) then
            return true
        end
    end
    return false
end

-- Does a drawing cross a band beyond a corner of its frames? A frame that turns away from the band
-- is the end of a panel (the gutter between two stacked panels ends where a figure stands beside
-- them), a frame that stops under a balloon or a sound effect goes on under it: the lines crossed
-- beyond a corner of each frame, until it resumes for 20 lines, are 2% of the band at most.
local function isCrossedBeyondCorner(v, b, min_side)
    local a0, a1, framed, is_crossed = v.a0, v.a1, b.framed, b.is_crossed
    for i, side in ipairs(SIDES) do
        local exposed = 0
        for a = a0, a1, 2 do
            for dir = -1, 1, 2 do
                -- (a is the end of a run of framed lines, a few lines from the end of the band)
                if framed[i][a] and not framed[i][a + 2 * dir] and a + 6 * dir >= a0 and a + 6 * dir <= a1
                        and isCorner(v, a, fittedFrame(b, i, a), side, min_side) then
                    local run, k = 0, a + 2 * dir
                    while k >= a0 and k <= a1 and run < 10 do
                        run = framed[i][k] and run + 1 or 0
                        if is_crossed[k] then exposed = exposed + 2 end
                        k = k + 2 * dir
                    end
                end
            end
        end
        if exposed > 0.02 * v.len then
            return true
        end
    end
    return false
end

--[[
Is a band hidden by what is drawn over it wherever its frames do not show, as a narrow gutter is by a
balloon? The frames then run up to its outline: a stretch of the band without frames, longer than the
widest gutter (a shorter one is a gutter across this one), is crossed where it begins and where it
ends, unless it reaches an end of the band there. A stretch that opens white where the frames stop
is no gutter going on under a drawing: the panels end there (the band goes on through a borderless
panel under a tier), or an inset with a white margin around it lies over the gutter. Frames show in
pieces half as long as the widest gutter at least: the letters of a balloon on both sides of a band
look framed for a line of text.
--]]
local function isHiddenWhereUnframed(v, b)
    local framed, is_crossed = b.framed, b.is_crossed
    local a0, last = v.a0, v.a0 + 2 * math.floor((v.a1 - v.a0) / 2) -- (the lines measured, one in 2)
    local widest = v.page_along * GUTTER_MAX_WIDTH
    local least = math.max(3, math.floor(widest / 4 + 0.5)) -- (lines measured in a piece of frame)
    -- the lines where a frame shows, in pieces of least lines measured at least
    local seen, run = {}, 0
    for a = a0, last + 2, 2 do
        if a <= last and (framed[1][a] or framed[2][a]) then
            run = run + 1
        else
            for k = 1, run >= least and run or 0 do
                seen[a - 2 * k] = true
            end
            run = 0
        end
    end
    -- the stretches without frames
    local from
    for a = a0, last + 2, 2 do
        if a <= last and not seen[a] then
            from = from or a
        elseif from then
            local to = a - 2
            if to - from + 2 > widest and not ((from == a0 or is_crossed[from] or is_crossed[from + 2])
                    and (to == last or is_crossed[to] or is_crossed[to - 2])) then
                return false
            end
            from = nil
        end
    end
    return true
end

-- What the searches for gutters seen from their frames need of a region, along a direction: its
-- view; the seven probe lines; min_gap and max_gap, the width of the gaps looked for across them;
-- reach, how far from a band its frames are looked for; min_side, the least width of a panel;
-- quarter, a quarter of the length of the bands; the lines tried, and the gutters found.
local function newFrameSearch(map, r, vertical)
    local v = newView(map, r, vertical)
    local max_gap = math.floor(v.page_across * GUTTER_MAX_WIDTH)
    local s = {
        v = v, probes = {}, tried = {}, gutters = {},
        min_gap = math.max(2, math.floor(v.page_across * FRAMES_GAP + 0.5)), max_gap = max_gap,
        reach = max_gap + BORDER_REACH,
        min_side = math.floor(v.page_across * PANEL_SIDE),
        quarter = math.floor(v.len / 4),
    }
    for i = 1, 7 do
        s.probes[i] = v.a0 + math.floor(v.len * i / 8)
    end
    return s
end

--[[
Tries the band along the line through (ca, aa), at slope (across per along), as a gutter seen from
the frames of the two panels it separates: on each side, the first ink is a straight line along it
(at up to FRAME_SLANT from it), wherever the band is not crossed. It is a gutter if it is crossed
over FRAMES_CROSSED of its length at most, framed as framedLength() tells, not closed at both ends
(see isClosedBand()), and if no framed box lies across it (see isCrossedByBox()). Its frames show in
its first and last quarters too; or else what hides them there tells of a gutter going on under it,
see hiddenEnds() and isCrossedBeyondCorner(). If letters, the lengths that the letters of a sound
effect hide are neither crossed nor unframed (the limits are for the rest of the band), and letters
must hide LETTERS_LEAST of the band at least, half of it at most, see lettersLength(). If strict (for
a narrow band, or one not looked for through two gaps): frames in the first and last quarters of the
band, black frames, and where they do not show, something drawn over the band that hides them, see
isHiddenWhereUnframed(). A gutter is added to those found as {px, py, qx, qy, framed}: the line
through (px, py) and (qx, qy), and the share of its length framed on both sides.
--]]
local function tryFramedLine(s, ca, aa, slope, width, letters, strict)
    local v = s.v
    local a0, a1, len = v.a0, v.a1, v.len
    local c_start, c_end = lineAt(ca, aa, slope, a0), lineAt(ca, aa, slope, a1)
    local key = math.floor(c_start / 3) * 65536 + math.floor(c_end / 3) -- (a few pixels apart: the same)
    if s.tried[key] then
        return
    end
    s.tried[key] = true
    -- (room for a panel on both sides)
    if math.max(c_start, c_end) + 1 - v.c0 < s.min_side or v.c1 + 1 - math.min(c_start, c_end) < s.min_side then
        return
    end
    local b = { c_start = c_start, c_end = c_end, slope = (c_end - c_start) / (a1 - a0), a0 = a0,
        half = math.max(0, math.floor(width / 2) - 1) }
    -- (the cheap tests first, most lines through gaps cross drawings: on one line in 16, then 4)
    if isMostlyCrossed(v, b, 16, letters) or isMostlyCrossed(v, b, 4, letters) then
        return
    end
    if strict and not letters and not isLinedAtEnds(v, b, s.quarter) then
        return
    end
    if not isFramedOnSample(v, b, letters, s.reach) then
        return
    end
    measureBand(v, b, 2, letters, s.reach)
    if not letters and b.crossed > FRAMES_CROSSED * len then
        return
    end
    findFrames(v, b)
    if strict and not letters and not isHiddenWhereUnframed(v, b) then
        return
    end
    local seen = len -- (the length of the band that no letter hides)
    if letters then
        seen = len - math.min(lettersLength(v, b), LETTERS_MOST * len)
        if seen == len or b.crossed - (len - seen) > FRAMES_CROSSED * seen then
            return
        end
    end
    local framed, framed_ends = framedLength(v, b, seen, s.quarter)
    if not framed or strict and not letters and not (framed_ends and hasBlackFrames(v, b)) then
        return
    end
    local toned -- (the ends of the band that a tone fills)
    if not framed_ends then
        toned = hiddenEnds(v, b)
        if not toned or isCrossedBeyondCorner(v, b, s.min_side) then
            return
        end
    end
    if isClosedBand(v, c_start, c_end, b.half, false, toned) or isCrossedByBox(v, c_start, c_end, b.half) then
        return
    end
    table.insert(s.gutters, setLine({ framed = framed / len }, v, c_start, c_end))
end

-- A gutter crossed by big drawings over more of its length than BRIDGED (the letters of a sound
-- effect, a figure, a balloon), in a region that nothing else cuts, may still be seen from the
-- frames of the two panels it separates, see tryFramedLine(). Candidates: the lines through the
-- white gaps of FRAMES_GAP of the page at least on two of seven probe lines, at a slope of SLANT at
-- most. Returns the gutters found.
local function findFramedGutters(map, r, vertical)
    local s = newFrameSearch(map, r, vertical)
    local gaps = {}
    for i, probe in ipairs(s.probes) do
        gaps[i] = findGaps(s.v, probe, 0, s.min_gap, s.max_gap)
    end
    eachLineThroughGaps(s.probes, gaps, 3, -1, SLANT, function(c, a, slope, width)
        tryFramedLine(s, c, a, slope, width, false, false)
    end)
    return s.gutters
end

-- The end of a gap from lo to hi on line a, followed eight lines at a time (step 1 or -1) while it
-- is white between two edges that go on: the last line, the middle of the gap there, its smallest
-- width
local function followGap(v, a, lo, hi, step)
    local pixels, da, dc = v.pixels, v.da, v.dc
    local last_a, narrowest = a, hi - lo + 1
    for b = a + 8 * step, step > 0 and v.a1 or v.a0, 8 * step do
        local m = hi - lo >= 8 and 3 or 1 -- (how far from its edges the gap is white, for sure)
        if hi - lo < 2 or lo - 3 < v.c0 or hi + 3 > v.c1 then
            break
        end
        local b0, b1 = math.min(b, b - 7 * step), math.max(b, b - 7 * step)
        if rect(v, b0, b1, lo + m, hi - m) > 0 or rect(v, b0, b1, lo - 3, lo + m - 1) == 0
                or rect(v, b0, b1, hi - m + 1, hi + 3) == 0 then
            break
        end
        -- (the edges on that line)
        local l, h
        for c = lo + m, lo - 3, -1 do
            if pixels[b * da + c * dc] ~= 0 then
                l = c + 1
                break
            end
        end
        for c = hi - m, hi + 3 do
            if pixels[b * da + c * dc] ~= 0 then
                h = c - 1
                break
            end
        end
        if not (l and h) then
            break
        end
        lo, hi, last_a = l, h, b
        narrowest = math.min(narrowest, h - l + 1)
    end
    return last_a, (lo + hi) / 2, narrowest
end

--[[
The gutters that the search above does not see, for the region where it finds none in either
direction. Candidates: the lines along the gaps of the probe lines that go on between two straight
edges for a tenth of the region, see followGap(). They are tried:
- as gutters that the letters of a sound effect hide, see tryFramedLine();
- on a black page, by the rules of the search above: its panels are light shapes with uneven edges,
  and a band along a gap followed between them fits where the lines through the gaps of two probe
  lines graze them;
- on a light page, those along gaps narrower than FRAMES_GAP (a narrow gutter under a balloon;
  followed only between two black lines: the gaps of a hatching are many), by the same rules, more
  strictly.
Returns the gutters found.
--]]
local function findHiddenGutters(map, r, vertical)
    local s = newFrameSearch(map, r, vertical)
    local v, min_gap, dark = s.v, s.min_gap, map.dark
    local lines = {}
    for _, probe in ipairs(s.probes) do
        for _, g in ipairs(findGaps(v, probe, 0, dark and min_gap or math.max(3, v.gutter), s.max_gap)) do
            local a_from, c_from, w_from, a_to, c_to, w_to = probe, 0, 0, probe, 0, 0
            if g.width >= min_gap or isBlackNear(v, probe, g.from - 1, -1) and isBlackNear(v, probe, g.to + 1, 1) then
                a_from, c_from, w_from = followGap(v, probe, g.from, g.to, -1)
                a_to, c_to, w_to = followGap(v, probe, g.from, g.to, 1)
            end
            if a_to - a_from >= 0.1 * v.len then
                local slope = (c_to - c_from) / (a_to - a_from)
                if math.abs(slope) <= SLANT then
                    local narrowest = math.min(w_from, w_to)
                    table.insert(lines, { c = c_from, a = a_from, slope = slope, narrow = narrowest < min_gap,
                        width = math.max(narrowest >= min_gap and min_gap or 3, math.floor(0.7 * narrowest)) })
                end
            end
        end
    end
    for _, letters in ipairs({ false, true }) do
        s.tried = {}
        for _, line in ipairs(lines) do
            if letters and not line.narrow or not letters and (line.narrow or dark) then
                tryFramedLine(s, line.c, line.a, line.slope, line.width, letters, line.narrow)
            end
        end
    end
    return s.gutters
end

--[[ The frames of strips ]]

-- A thin straight line of a view, followed pixel by pixel: the line through (c_ref, a_ref) at slope
-- (across per along), from a_from to a_to, a stroke at most thick pixels thick. Fills state, from
-- index 0 for a_from: 1 where the line shows, 2 where something crosses or touches it (more ink
-- than a line within its thickness of it), 0 where there is nothing. Returns its pieces, as {from,
-- to} (runs of the line 8 pixels long at least, gaps of 3 pixels at most within them), and their
-- total length.
local function traceLine(v, c_ref, a_ref, slope, a_from, a_to, thick, state)
    local pixels, da, dc, c0, c1 = v.pixels, v.da, v.dc, v.c0, v.c1
    local pieces, visible = {}, 0
    local from, last
    for a = a_from, a_to + 1 do
        local s = 0
        if a <= a_to then
            local c = math.max(c0, math.min(c1, lineAt(c_ref, a_ref, slope, a)))
            local i = a * da + c * dc
            -- (the ink nearest to where the line should be, two pixels away at most)
            local hit = pixels[i] ~= 0 and c or c > c0 and pixels[i - dc] ~= 0 and c - 1
                or c < c1 and pixels[i + dc] ~= 0 and c + 1
                or c - 1 > c0 and pixels[i - 2 * dc] ~= 0 and c - 2 or c + 1 < c1 and pixels[i + 2 * dc] ~= 0 and c + 2
            if hit then
                local lo, hi = math.max(c0, hit - thick), math.min(c1, hit + thick)
                s = rect(v, a, a, lo, hi) <= thick and 1 or 2
            end
            state[a - a_from] = s
        end
        if s == 1 and (not from or a - last <= 4) then
            from, last = from or a, a
        elseif from and (s == 1 or a - last > 4 or a > a_to) then
            if last - from >= 7 then
                table.insert(pieces, { from, last })
                visible = visible + last - from + 1
            end
            from, last = s == 1 and a or nil, a
        end
    end
    return pieces, visible
end

-- Does a gutter enter a region from one of its sides: a band of white lines (a gutter thick, at
-- most GUTTER_MAX_WIDTH of the page), from the side over 15% of the page, with a frame along it on
-- both sides (ink along 80% of it): the gutter between two panels stacked there?
local function hasInnerGutter(map, r)
    for _, vertical in ipairs({ false, true }) do
        local v = newView(map, r, vertical)
        local reach = math.floor(v.page_along * 0.15)
        for _, from in ipairs({ v.a0, v.a1 - reach + 1 }) do
            local to = from + reach - 1
            local function isLined(c)
                return math.max(inkWithin(v, from, to, c, c), inkWithin(v, from, to, c + 1, c + 1),
                    inkWithin(v, from, to, c + 2, c + 2)) >= 0.8 * reach
            end
            local run = 0
            for c = v.c0, from >= v.a0 and to <= v.a1 and v.c1 or v.c0 - 1 do
                if inkWithin(v, from, to, c, c) == 0 then
                    run = run + 1
                else
                    if run >= v.gutter and run <= v.page_across * GUTTER_MAX_WIDTH and isLined(c - run - 3)
                            and isLined(c) then
                        return true
                    end
                    run = 0
                end
            end
        end
    end
    return false
end

-- The pieces of thin lines along a view, in each of its stretches: the lines across (rows, for a
-- horizontal direction) with ink along half the stretch, and less than half as much a few lines
-- before or after, in strokes at most thick wide, with room for a panel (min_side) on both sides of
-- the region. Returns them as pairs of numbers: the middle of the stretch, the middle of the
-- stroke.
local function findLinePieces(v, stretches, thick, min_side)
    local a0, c0, c1, len = v.a0, v.c0, v.c1, v.len
    local points, ink_of = {}, {}
    for k = 0, stretches - 1 do
        local s0, s1 = a0 + math.floor(k * len / stretches), a0 + math.floor((k + 1) * len / stretches) - 1
        for c = c0 + min_side - thick - 1, c1 - min_side + thick + 1 do
            ink_of[c] = inkWithin(v, s0, s1, c, c)
        end
        local c = c0 + min_side
        while c <= c1 - min_side do
            local n = ink_of[c]
            if n >= 0.5 * (s1 - s0 + 1) and (ink_of[c - thick - 1] < 0.5 * n or ink_of[c + thick + 1] < 0.5 * n) then
                -- (the middle of the lines of the stroke)
                local from = c
                while c < c1 - min_side and ink_of[c + 1] >= 0.5 * (s1 - s0 + 1) do
                    c = c + 1
                end
                if c - from < thick then
                    points[#points + 1] = (s0 + s1) / 2
                    points[#points + 1] = (from + c) / 2
                end
            end
            c = c + 1
        end
    end
    return points
end

-- The straight lines along a view (at up to FRAME_SLANT from its direction) through the pieces of
-- STRIP_SEEN of its stretches at least, see findLinePieces(): as {c, slope}, c where the line is
-- across on line a_mid, those through the most pieces first
local function findLinesThroughPieces(v, points, stretches, a_mid)
    local c0, depth = v.c0, v.c1 - v.c0 + 1
    local lines = {}
    local votes = ffi.new("int32_t[?]", depth + 2)
    for j = -6, 6 do
        local slope = j * FRAME_SLANT / 6
        ffi.fill(votes, (depth + 2) * 4)
        for i = 1, #points, 2 do
            local b = lineAt(points[i + 1], points[i], slope, a_mid) - c0
            if b >= 0 and b < depth then
                votes[b + 1] = votes[b + 1] + 1
            end
        end
        for b = 1, depth do
            local n = votes[b]
            if n > 0 and n >= votes[b - 1] and n >= votes[b + 1]
                    and n + votes[b - 1] + votes[b + 1] >= STRIP_SEEN * stretches then
                table.insert(lines, { c = b - 1 + c0, slope = slope, votes = n + votes[b - 1] + votes[b + 1] })
            end
        end
    end
    table.sort(lines, function(g, h) return g.votes > h.votes end)
    return lines
end

-- Where a line of a strip search is, across, on line a
local function stripLineAt(s, line, a)
    return lineAt(line.c, s.a_mid, line.slope, a)
end

-- Is there ink next to a line where a piece of it ends, at a (dir 1: after it, -1: before it), or a
-- little further (the white outline of a balloon, of big letters): what hides the line there?
local function isLineHidden(s, line, a, dir)
    local c = stripLineAt(s, line, a)
    return inkWithin(s.v, math.min(a + dir, a + s.near * dir), math.max(a + dir, a + s.near * dir), c - 8, c + 8) > 0
end

-- Is there a frame across a line at b along it, on a side of it (-1: before the line, 1: after it):
-- a thin line from the line for as long as the smallest panel at least, never missing (hidden in
-- places, not ending in the white)? It may begin half as far from the line, under what hides their
-- corner.
local function isFrameAcross(s, line, b, side)
    local v, thick, min_side, other = s.v, s.thick, s.min_side, s.other
    local c = stripLineAt(s, line, b)
    local from, to = c + side * (thick + 1), c + side * (thick + s.half_side + min_side)
    from, to = math.max(v.c0, math.min(from, to)), math.min(v.c1, math.max(from, to))
    -- (cheap tests first: not on the page edge, ink along it, less ink beside it on a side)
    local n = b > s.edge and b < v.page_along - 1 - s.edge and to - from + 1 >= min_side
        and inkWithin(v, b, b, from, to) or 0
    if n < 0.5 * min_side or inkWithin(v, b - thick - 1, b - thick - 1, from, to) >= 0.5 * n
            and inkWithin(v, b + thick + 1, b + thick + 1, from, to) >= 0.5 * n then
        return false
    end
    local pieces = traceLine(s.across, b, c, -line.slope, from, to, thick, other)
    -- (from where it begins, for as long as the smallest panel)
    local begin = pieces[1] and (side > 0 and pieces[1][1] or pieces[#pieces][2])
    local missing, seen = 0, 0
    for k = 0, begin and min_side - 1 or -1 do
        local p = begin + side * k - from
        if p >= 0 and p <= to - from and other[p] == 1 then
            seen = seen + 1
        elseif p < 0 or p > to - from or other[p] == 0 then
            missing = missing + 1
        end
    end
    return begin and seen >= 0.25 * min_side and missing <= 0.1 * min_side
        and math.abs(begin - (side > 0 and from or to)) <= s.half_side
end

-- The mouth of a gutter in a line, between its pieces ending at e and beginning at f: frames across
-- leave the line to the same side at both ends of the gap (the corners of two panels stacked along
-- the line), white between them for as long as the smallest panel (their gutter). Returns the side.
local function findMouth(s, line, e, f)
    local thick, near, min_side = s.thick, s.near, s.min_side
    for dir = -1, f - e > near and 1 or -2, 2 do
        local b0, b1
        for b = e - 2, math.min(e + near, f) do
            if isFrameAcross(s, line, b, dir) then b0 = b break end
        end
        for b = f + 2, b0 and math.max(f - near, e) or f + 3, -1 do
            if isFrameAcross(s, line, b, dir) then b1 = b break end
        end
        if b1 and b1 - b0 > 2 * thick + 2 then
            local c = stripLineAt(s, line, b0)
            if inkWithin(s.v, b0 + thick + 1, b1 - thick - 1,
                    math.min(c + dir * (thick + 1), c + dir * (thick + min_side)),
                    math.max(c + dir * (thick + 1), c + dir * (thick + min_side))) == 0 then
                return dir
            end
        end
    end
end

-- The frame of a strip along its side at an end of its line (i: 1 or 2; side: that of the strip, -1
-- before the line, 1 after it; pieces: those of the line): where it is along the line, or "T" if it
-- goes on beyond the line. The outermost frame across, with nothing of the strip beyond it.
local function findCorner(s, line, pieces, side, i)
    local v, thick, near, short, other = s.v, s.thick, s.near, s.short, s.other
    local a0, a1, c0, c1 = v.a0, v.a1, v.c0, v.c1
    local e = i == 1 and pieces[1][1] or pieces[#pieces][2]
    local b_to = i == 1 and math.min(a1, math.max(e + near, a0 + s.reach))
        or math.max(a0, math.min(e - near, a1 - s.reach))
    for b = i == 1 and a0 or a1, b_to, i == 1 and 1 or -1 do
        local c = stripLineAt(s, line, b)
        local is_frame = isFrameAcross(s, line, b, side)
        -- (nothing of the strip beyond it: ink on a fifth of its lines at most)
        local d0, d1 = side < 0 and c0 or c + thick, side < 0 and c - thick or c1
        local o0, o1 = i == 1 and a0 or b + thick + 1, i == 1 and b - thick - 1 or a1
        if is_frame and inkWithin(v, o0, o1, d0, d1) > 0 then
            local beyond = 0
            for cc = d0, d1, 2 do
                if inkWithin(v, o0, o1, cc, cc) > 0 then
                    beyond = beyond + 2
                end
            end
            is_frame = beyond <= 0.2 * (d1 - d0 + 1)
        end
        if is_frame then
            -- (does it go on, on the other side of the line?)
            local from, to = math.max(c0, c - thick - short), math.min(c1, c + thick + short)
            traceLine(s.across, b, c, -line.slope, from, to, thick, other)
            local n = 0
            for k = thick + 1, thick + short do
                local p = c - side * k - from
                if p >= 0 and p <= to - from and other[p] ~= 0 then
                    n = n + 1
                end
            end
            return n >= 0.6 * short and "T" or b
        end
    end
end

local findStripFrames

-- Is line l of the lines of a strip search (those before it tried already) the frame of a strip
-- along a borderless picture, see findStripFrames()? Returns the cut along it, or nothing.
local function findStripCut(s, lines, l, points)
    local map, v, line, thick, near, reach = s.map, s.v, lines[l], s.thick, s.near, s.reach
    local a0, a1, c0, c1, len = v.a0, v.a1, v.c0, v.c1, v.len
    -- (one of the lines a few pixels apart, with pieces near both ends of the region)
    local new = true
    for k = 1, l - 1 do
        new = new and math.abs(line.c - lines[k].c) > 6 + math.abs(line.slope - lines[k].slope) * len / 2
    end
    local low, high = a1, a0
    for i = 1, new and #points or 0, 2 do
        if math.abs(points[i + 1] - line.c - line.slope * (points[i] - s.a_mid)) <= 1.5 then
            low, high = math.min(low, points[i]), math.max(high, points[i])
        end
    end
    local pieces, visible = {}, 0
    if low - a0 <= reach + near + len / s.stretches and a1 - high <= reach + near + len / s.stretches then
        pieces, visible = traceLine(v, line.c, s.a_mid, line.slope, a0, a1, thick, s.state)
    end
    if visible < STRIP_SEEN * len or pieces[1][1] - a0 > reach + near or a1 - pieces[#pieces][2] > reach + near then
        return
    end
    -- between its pieces a drawing hides the line or, where stacked panels are looked for, a gutter
    -- opens into it: the gutters all on a side, that of the stack
    local stack_side
    for i = 1, #pieces - 1 do
        local e, f = pieces[i][2], pieces[i + 1][1]
        local mouth = s.only_stacks and findMouth(s, line, e, f)
        if mouth and stack_side and stack_side ~= mouth
                or not mouth and not (isLineHidden(s, line, e, 1) and isLineHidden(s, line, f, -1)) then
            return
        end
        stack_side = mouth or stack_side
    end
    if s.only_stacks and not stack_side then
        return
    end
    -- the strip is the smaller part (side: -1 if before the line, 1 if after it), the picture the other
    local c_first, c_last = stripLineAt(s, line, a0), stripLineAt(s, line, a1)
    local c_low, c_high = math.min(c_first, c_last), math.max(c_first, c_last)
    local before = sliceRegion(map, s.r, v.vertical, c0, c_high + thick)
    local after = sliceRegion(map, s.r, v.vertical, c_low - thick, c1)
    if not (before and after) then
        return
    end
    local side = stack_side or regionArea(before) < regionArea(after) and -1 or 1
    local picture
    if side < 0 then
        picture = sliceRegion(map, s.r, v.vertical, c_low + thick + 1, c1)
    else
        picture = sliceRegion(map, s.r, v.vertical, c0, c_high - thick - 1)
    end
    if not (picture and isPanelSized(map, side < 0 and before or after) and isPanelSized(map, picture)) then
        return
    end
    -- the frame of the strip turns to its side at an end of the line at least, and goes on beyond
    -- the line at none
    if not stack_side then
        local first, second = findCorner(s, line, pieces, side, 1), findCorner(s, line, pieces, side, 2)
        if not (first or second) or first == "T" or second == "T" then
            return
        end
    end
    -- no gutter enters the picture, unless from panels stacked in it along a line (the next cut)
    local next_cut
    if hasInnerGutter(map, picture) then
        if not stack_side and not s.only_stacks then
            next_cut = findStripFrames(map, picture, true, true)[1] or findStripFrames(map, picture, false, true)[1]
        end
        if not next_cut then
            return
        end
    end
    -- (cut just beyond the frame, on the side of the picture; next: the line to cut the picture
    -- along then, on its side of this one, see cutRegion())
    local shift = -side * (thick + 1)
    return setLine({ framed = visible / len, next = next_cut, next_side = v.vertical and side or -side },
        v, c_first + shift, c_last + shift)
end

--[[
A framed strip beside a borderless picture whose figure stands over the frame of the strip (fists, a
hat, shoes, the letters of a sound effect): no gutter between them, and a frame on one side only. In
a region over STRIP_REGION of the page that nothing else cuts, the frame of the strip along the
picture is a thin straight line across the region (at up to FRAME_SLANT from a row, or from a column
if vertical), that shows along STRIP_SEEN of it at least, in pieces from near one of its ends to
near the other: where it does not show, a drawing crosses it (the line never stops in the white).
The strip is the smaller part. At one end of the line at least, the frame of the strip turns to the
side of the strip: a thin line across, from the line (or from under what hides their corner) along
the strip, not on the page edge, with nothing of the strip beyond it; at no end does such a line go
on beyond the line, on the side of the picture: a line of the drawing of a panel (a horizon, the
edge of a table) ends on the frame of the panel, which goes on on both sides.
No gutter enters the picture: panels stacked beside a figure are not a picture. Unless they are
stacked along such a line (only_stacks: the lines looked for in what would be the picture): a line
into which their gutters open, frames across leaving it to the same side at both ends of a gap of
the line, white between them for as long as the smallest panel; with the stack on that side and, on
the other, a picture that no gutter enters. The picture is then cut along it too (next), so that a
page of a wide panel, panels stacked under it and a figure standing over them all is cut into all of
them, or not at all.
Returns the lines found, as {px, py, qx, qy, framed, next, next_side}, to cut along: just beyond the
frame, on the side of the picture; framed is the share of the line that shows.
--]]
function findStripFrames(map, r, vertical, only_stacks)
    local v = newView(map, r, vertical)
    local min_side = math.floor(v.page_across * PANEL_SIDE) -- (of a panel, across)
    local thick = math.max(3, math.floor(math.min(map.w, map.h) * LINE_WIDTH + 0.5)) -- (of a frame line, at most)
    local found = {}
    if v.c1 - v.c0 + 1 < 2 * min_side + thick or v.len < 4 * min_side then
        return found
    end
    local s = {
        map = map, r = r, v = v, across = newView(map, r, not vertical), only_stacks = only_stacks,
        stretches = 16, a_mid = math.floor((v.a0 + v.a1) / 2),
        min_side = min_side, half_side = math.floor(min_side / 2), thick = thick,
        edge = math.floor(v.page_along * PAGE_EDGE), -- (a line this close to the page edge is on it)
        short = math.max(12, 3 * thick), -- (a frame that goes on this far beyond a line is not turning there)
        near = 2 * thick + 4, -- (how close two lines meeting in a corner come)
        reach = math.floor(0.15 * v.len), -- (how far from an end of the region a corner may be)
        state = ffi.new("uint8_t[?]", v.len + 1), other = ffi.new("uint8_t[?]", v.c1 - v.c0 + 2),
    }
    local points = findLinePieces(v, s.stretches, thick, min_side)
    local lines = findLinesThroughPieces(v, points, s.stretches, s.a_mid)
    for l = 1, #lines do
        local cut = findStripCut(s, lines, l, points)
        if cut then
            table.insert(found, cut)
        end
    end
    return found
end

--[[ The cuts ]]

local cutRegion

-- Cuts a region along a line: a slanted gutter, a gutter seen from its frames or the frame of a
-- strip, {px, py, qx, qy}, if there is room for a panel on both sides, and if it is clean or not
-- along the seam at the fold of a double page (within BORDER_REACH of it at both ends), see
-- bridgeFold(). Each side is then cut as a map of its own, see sideMap(); the side of line.next, if
-- any, along that line first, see findStripFrames(). Returns whether the region was cut.
local function cutAlongLine(map, r, line, depth, leaves, cuts)
    local px, py, qx, qy = line.px, line.py, line.qx, line.qy
    local fold = map.fold
    if fold and not line.clean and px >= fold.x0 - BORDER_REACH and px <= fold.x1 + BORDER_REACH
            and qx >= fold.x0 - BORDER_REACH and qx <= fold.x1 + BORDER_REACH then
        return false
    end
    local before = sideBox(map, r, px, py, qx, qy, 1)
    local after = before and isPanelSized(map, before) and sideBox(map, r, px, py, qx, qy, -1)
    if not (after and isPanelSized(map, after)) then
        return false
    end
    cutRegion(sideMap(map, before, px, py, qx, qy, 1, line.framed), before, depth + 1, leaves, cuts,
        line.next_side == 1 and line.next)
    cutRegion(sideMap(map, after, px, py, qx, qy, -1, line.framed), after, depth + 1, leaves, cuts,
        line.next_side == -1 and line.next)
    if cuts then
        table.insert(cuts, { px = px, py = py, qx = qx, qy = qy, clean = line.clean })
    end
    return true
end

-- The lines that a search finds in a region in both directions (in the vertical one first, or else
-- last), the best first; the arguments after vertical_first are for the search
local function findBothWays(find, isBetter, map, r, vertical_first, ...)
    local lines = find(map, r, vertical_first, ...)
    for _, line in ipairs(find(map, r, not vertical_first, ...)) do
        table.insert(lines, line)
    end
    table.sort(lines, isBetter)
    return lines
end

local function isBetterFramed(g, h)
    return g.framed > h.framed
end

--[[
Cuts a region that no clean straight gutter cuts along the first line that leaves room for a panel
on both sides, see cutAlongLine(): the line that goes with the cut that made the region (first), if
any; a slanted gutter, a clean one or, if the region has no bridged straight gutter either (uncut),
a bridged one; then, if uncut, a gutter seen from its frames, or one that letters hide, in a big
region; a steeper slanted gutter; the frame of a strip beside a borderless picture, in a bigger
region. Returns whether the region was cut.
--]]
local function cutAlongLines(map, r, depth, leaves, cuts, first, uncut)
    local function cut(lines, only_clean)
        for _, line in ipairs(lines) do
            if (line.clean or not only_clean) and cutAlongLine(map, r, line, depth, leaves, cuts) then
                return true
            end
        end
        return false
    end
    if first and cutAlongLine(map, r, first, depth, leaves, cuts) then
        return true
    end
    local gaps = {} -- (those of the probe lines of the two slanted searches)
    if cut(findBothWays(findSlantedGutters, isBetterGutter, map, r, true, false, gaps), not uncut) then
        return true
    end
    if not uncut then
        return false
    end
    if regionArea(r) >= FRAMES_REGION * map.w * map.h
            and (cut(findBothWays(findFramedGutters, isBetterFramed, map, r, true))
                or cut(findBothWays(findHiddenGutters, isBetterFramed, map, r, true))) then
        return true
    end
    if cut(findBothWays(findSlantedGutters, isBetterGutter, map, r, true, true, gaps)) then
        return true
    end
    return regionArea(r) >= STRIP_REGION * map.w * map.h
        and cut(findBothWays(findStripFrames, isBetterFramed, map, r, false))
end

-- Cuts a region along its straight gutters, those of findGutters() that are clean, or else those
-- that are not, across the rows or else the columns: only those next to a part that may be a panel,
-- the others are the gaps of a hatching, or between the lines of a text, within a part; and of the
-- clean ones, not those between a text and its picture. Returns whether the region was cut.
local function cutAlongGutters(map, r, gutters, vertical, clean, depth, leaves, cuts)
    local first, last = vertical and r.x0 or r.y0, vertical and r.x1 or r.y1
    local function isThin(part)
        return not part or (vertical and part.x1 - part.x0 + 1 or part.y1 - part.y0 + 1)
            < (vertical and map.w or map.h) * PANEL_SIDE
    end
    -- the parts between the gutters
    local kept, thin = {}, {}
    local from = first
    for _, g in ipairs(gutters) do
        if g.clean == clean then
            table.insert(kept, g)
            thin[#kept] = isThin(sliceRegion(map, r, vertical, from, g.g0 - 1))
            from = g.g1 + 1
        end
    end
    thin[#kept + 1] = isThin(sliceRegion(map, r, vertical, from, last))
    -- the gutters that cut: not those between two thin parts
    local cutting = {}
    for i, g in ipairs(kept) do
        if not (thin[i] and thin[i + 1]) then
            table.insert(cutting, g)
        end
    end
    -- nor, of the clean ones, those that would cut a part made of small marks only, see
    -- isMadeOfSmallMarks(), off a part that is not thin: the text beside a picture belongs to it (a
    -- narration over its picture, the text of a balloon as high as its panel)
    if clean and #cutting > 0 then
        local thick, marks = {}, {} -- (the parts between the gutters that cut)
        from = first
        for i = 1, #cutting + 1 do
            local part = sliceRegion(map, r, vertical, from, cutting[i] and cutting[i].g0 - 1 or last)
            thick[i] = not isThin(part)
            marks[i] = thick[i] and isMadeOfSmallMarks(map, part)
            from = cutting[i] and cutting[i].g1 + 1
        end
        local left = {}
        for i, g in ipairs(cutting) do
            if not (thick[i] and thick[i + 1] and (marks[i] or marks[i + 1])) then
                table.insert(left, g)
            end
        end
        cutting = left
    end
    local bands, parts = {}, {}
    from = first
    for _, g in ipairs(cutting) do
        table.insert(parts, sliceRegion(map, r, vertical, from, g.g0 - 1))
        from = g.g1 + 1
        -- (the coverage audit adds the ink in a bridged gutter to a panel)
        table.insert(bands, vertical and { x0 = g.g0, y0 = r.y0, x1 = g.g1, y1 = r.y1, clean = clean }
            or { x0 = r.x0, y0 = g.g0, x1 = r.x1, y1 = g.g1, clean = clean })
    end
    if #bands == 0 then
        return false
    end
    table.insert(parts, sliceRegion(map, r, vertical, from, last))
    for _, part in ipairs(parts) do
        cutRegion(map, part, depth + 1, leaves, cuts)
    end
    if cuts then
        for _, band in ipairs(bands) do
            table.insert(cuts, band)
        end
    end
    return true
end

-- The thickness of the thickest of the gutters that are clean, or of those that are not
local function thickest(gutters, clean)
    local thickness = 0
    for _, g in ipairs(gutters) do
        if g.clean == clean then
            thickness = math.max(thickness, g.g1 - g.g0 + 1)
        end
    end
    return thickness
end

-- Recursive XY-cut of a region along its gutters, adding the regions that can't be cut to leaves
-- (each with its map: that of its side of the slanted cuts) and, if cuts is a table, the cuts to
-- it. Along clean straight gutters if any, in the direction of the thickest one; or else along
-- another line, see cutAlongLines(); or else along bridged straight gutters. first: the line to cut
-- the region along first, if any.
function cutRegion(map, r, depth, leaves, cuts, first)
    local rows, columns = findGutters(map, r, false), findGutters(map, r, true)
    local clean = true
    local th, tv = thickest(rows, true), thickest(columns, true)
    if th == 0 and tv == 0 and depth <= MAX_DEPTH then
        clean = false
        th, tv = thickest(rows, false), thickest(columns, false)
        if cutAlongLines(map, r, depth, leaves, cuts, first, th == 0 and tv == 0) then
            return
        end
    end
    if th == 0 and tv == 0 or depth > MAX_DEPTH
            or not cutAlongGutters(map, r, tv > th and columns or rows, tv > th, clean, depth, leaves, cuts) then
        r.map = map
        table.insert(leaves, r)
    end
end

--[[
The gutter between two parts a and b of a region, seen along the lines l0 to l1 of a view (those they
share): on each line, the first run of background between z0 and z1 across with one part on each side
of it (partAt(x, y, a, b): the part, a or b, that the ink at (x, y) belongs to, if any). Returns the
share of the lines that have such a run, and the share of them along which its straighter edge
follows a straight line, within two pixels: the frame of a panel does, the outline of a figure, of a
balloon or of a beam of light does not.
--]]
local function gutterBetween(v, l0, l1, z0, z1, a, b, partAt)
    local pixels, da, dc, vertical = v.pixels, v.da, v.dc, v.vertical
    local before, after, at = {}, {}, {} -- (the edges of the run on the lines that have one, those lines)
    local function partOn(l, c) -- (that of the ink at c across on line l)
        if vertical then
            return partAt(c, l, a, b)
        end
        return partAt(l, c, a, b)
    end
    for l = l0, l1 do
        -- (the ink before a run, but the first one, is the ink that ended the run before: one stretch
        -- of the line, so one component, and the same part)
        local start, known, ink_part
        for z = z0, z1 + 1 do
            if z <= z1 and (z < v.c0 or z > v.c1 or pixels[l * da + z * dc] == 0) then
                start = start or z
            elseif start then
                local p0 = ink_part
                if not known then
                    p0 = partOn(l, start - 1)
                end
                local p1 = partOn(l, z)
                if p0 and p1 and p0 ~= p1 then
                    before[l], after[l] = start, z - 1
                    table.insert(at, l)
                    break
                end
                start, known, ink_part = nil, true, p1
            end
        end
    end
    if #at == 0 then
        return 0, 0
    end
    -- (a line through an edge on two of a few of the lines that have the run, followed by the edge)
    local function straight(edge)
        local most = 0
        local places = { 0.1, 0.3, 0.5, 0.7, 0.9 }
        for s = 1, #places do
            for t = s + 1, #places do
                local i = at[1 + math.floor(places[s] * (#at - 1))]
                local j = at[1 + math.floor(places[t] * (#at - 1))]
                if j > i then
                    local slope = (edge[j] - edge[i]) / (j - i)
                    local on = 0
                    for _, l in ipairs(at) do
                        if math.abs(edge[l] - edge[i] - slope * (l - i)) <= 2 then
                            on = on + 1
                        end
                    end
                    most = math.max(most, on)
                end
            end
        end
        return most
    end
    local lines = l1 - l0 + 1
    return #at / lines, math.max(straight(before), straight(after)) / lines
end

--[[
Are two framed parts of a region separate panels, with a gutter between them, rather than pieces of
one panel (its frame broken by a sound effect, by its drawing; a balloon with a white halo around it;
two light areas of a panel on a black page, with a dark figure between them)? Apart in both directions,
or sharing hardly any lines (a tenth of the smaller one: they touch at a corner, diagonal neighbours of
a grid), they are. Otherwise, side by side or one above the other: a gutter's width apart at most,
they are pieces of one panel if the band between them is crossed over BRIDGED of the lines they share
(the rest of its drawing joins them); far apart (more than the widest gutter), they are separate if
they hardly face each other across the background (something else lies between them); and else, if a
gutter runs between them, however thin, see gutterBetween(): its straighter edge on a straight line
along 60% of the lines they share, and along 70% of those where the background parts them (it parts
the teeth of two interlocking pieces of a panel at two levels, by turns).
--]]
local function areSeparated(map, r, a, b, partAt)
    local wide = math.floor(math.min(map.w, map.h) * GUTTER_MAX_WIDTH + 0.5)
    local shared_w = math.min(a.x1, b.x1) - math.max(a.x0, b.x0) + 1
    local shared_h = math.min(a.y1, b.y1) - math.max(a.y0, b.y0) + 1
    if shared_w < 0 and shared_h < 0 then
        return true
    end
    -- (side by side, or else one above the other: seen along their gutter)
    local side_by_side = shared_w < 0
    if shared_w >= 0 and shared_h >= 0 then
        side_by_side = shared_h / math.min(a.y1 - a.y0 + 1, b.y1 - b.y0 + 1)
            > shared_w / math.min(a.x1 - a.x0 + 1, b.x1 - b.x0 + 1)
    end
    local v = newView(map, r, side_by_side)
    local a_a0, a_a1, a_c0, a_c1 = alongAcross(a, side_by_side)
    local b_a0, b_a1, b_c0, b_c1 = alongAcross(b, side_by_side)
    local l0, l1 = math.max(a_a0, b_a0), math.min(a_a1, b_a1) -- (the lines they share)
    if l1 - l0 + 1 < 0.1 * math.min(a_a1 - a_a0 + 1, b_a1 - b_a0 + 1) then
        return true
    end
    -- (across: where the first one ends, where the other starts, and the gap between their boxes)
    local lo, hi = math.min(a_c1, b_c1), math.max(a_c0, b_c0)
    local gap = hi - lo - 1
    if gap >= 1 and gap <= wide and countInked(v, l0, l1, lo + 1, hi - 1) > BRIDGED * (l1 - l0 + 1) then
        return false
    end
    local clear, straight = gutterBetween(v, l0, l1, math.min(lo, hi) - wide, math.max(lo, hi) + wide,
        a, b, partAt)
    if gap > wide and clear < 0.1 then
        return true
    end
    return straight >= 0.6 and straight >= 0.7 * clear
end

--[[
Trims a framed part of a region off another part that its box lies over, where it holds nothing there
but the margin of a scan: on an old scan the paper darkens towards the edges of the sheet, and that
margin, taken for ink, is joined to the frame of the panel next to it, whose box then reaches over the
panel above or below it. The part gives up the strip of its box beyond an edge of the other part (the
one that costs it the least area, and less than half of it) if its ink there all lies within
PANEL_SIDE of the page of the page edges that the strip runs to: thinner than any panel, along the
edge, it is margin. owns(part, x, y): is the ink at (x, y) the part's? Returns whether it was trimmed.
--]]
local function trimOffPart(map, part, other, owns)
    -- (the strips of the box of the part beyond each edge of the other part that crosses it, each with
    -- the side of the part it moves and where to)
    local strips = {}
    if other.y1 >= part.y0 and other.y1 < part.y1 then
        table.insert(strips, { side = "y0", to = other.y1 + 1,
            x0 = part.x0, y0 = part.y0, x1 = part.x1, y1 = other.y1 })
    end
    if other.y0 > part.y0 and other.y0 <= part.y1 then
        table.insert(strips, { side = "y1", to = other.y0 - 1,
            x0 = part.x0, y0 = other.y0, x1 = part.x1, y1 = part.y1 })
    end
    if other.x1 >= part.x0 and other.x1 < part.x1 then
        table.insert(strips, { side = "x0", to = other.x1 + 1,
            x0 = part.x0, y0 = part.y0, x1 = other.x1, y1 = part.y1 })
    end
    if other.x0 > part.x0 and other.x0 <= part.x1 then
        table.insert(strips, { side = "x1", to = other.x0 - 1,
            x0 = other.x0, y0 = part.y0, x1 = part.x1, y1 = part.y1 })
    end
    local strip
    for _, s in ipairs(strips) do
        if 2 * regionArea(s) < regionArea(part) and (not strip or regionArea(s) < regionArea(strip)) then
            strip = s
        end
    end
    if not strip then
        return false
    end
    -- (the ink of the strip but along the page edges at its ends)
    local x0, y0, x1, y1 = strip.x0, strip.y0, strip.x1, strip.y1
    if strip.side == "y0" or strip.side == "y1" then
        local margin = math.floor(map.w * PANEL_SIDE)
        x0, x1 = math.max(x0, margin), math.min(x1, map.w - 1 - margin)
    else
        local margin = math.floor(map.h * PANEL_SIDE)
        y0, y1 = math.max(y0, margin), math.min(y1, map.h - 1 - margin)
    end
    local inkIn, ink, stride = map.inkIn, map.ink, map.ink_stride
    for y = y0, y1 do
        if x0 <= x1 and inkIn(x0, y, x1, y) > 0 then
            local row = ink + y * stride
            for x = x0, x1 do
                if row[x] ~= 0 and owns(part, x, y) then
                    return false
                end
            end
        end
    end
    part[strip.side] = strip.to
    return true
end

--[[
A region that no gutter cuts may still hold several panels: connected to one another by a drawing or
a sound effect over their gutter, or laid out so that no straight line divides them (a pinwheel),
they are separate connected components, framed: on three sides, or on two for big ones (at least
PICTURE_SIDE of the page wide and high). A framed component inside another one is part of it (a
caption...), unless it is as big as a picture: then the outer one is a container (a frame around the
page, a big panel with insets). Parts that overlap more than PANEL_OVERLAP of the smaller one, or
that no gutter separates, see areSeparated(), are pieces of one panel: one part (the ink of the
components of no part, a letter, a balloon, the dots of a tone, counts for the part whose box holds
it). The region is split into these parts if there are two at least holding SPLIT_INK of its ink:
otherwise it is a single panel, with insets or with drawings that look framed (the block letters of a
sound effect...). A part whose box lies over another one with the margin of a scan only gives that
strip up, see trimOffPart(). Returns the parts, or the region alone.
--]]
local function splitRegion(map, r)
    local framed = {}
    local components, componentAt, arrays = findComponents(map, r)
    for _, c in ipairs(components) do
        local big = c.x1 - c.x0 + 1 >= map.w * PICTURE_SIDE and c.y1 - c.y0 + 1 >= map.h * PICTURE_SIDE
        -- (a component as high as a framed panel, or big: on two sides)
        local needed = big and 2 or c.y1 - c.y0 + 1 >= map.h * FRAMED_HEIGHT and 3
        if needed and countFramedSides(map, c, needed) >= needed then
            table.insert(framed, c)
        end
    end
    if #framed < 2 then
        freeArrays(arrays)
        return { r }
    end
    local function isInside(a, b)
        return overlapArea(a, b) >= 0.8 * regionArea(a) and regionArea(b) > regionArea(a)
    end
    for _, a in ipairs(framed) do
        for _, b in ipairs(framed) do
            if a ~= b and isInside(b, a) and isPicture(map, b) then
                a.container = true
                break
            end
        end
    end
    local parts = {}
    for _, a in ipairs(framed) do
        local part = not a.container
        if part then
            for _, b in ipairs(framed) do
                if b ~= a and not b.container and isInside(a, b) then
                    part = false
                    break
                end
            end
        end
        if part then
            table.insert(parts, a)
        end
    end
    -- which of two parts a and b the ink at (x, y) belongs to: the one that holds its component; for a
    -- component of no part, the one whose box holds most of the box of the component, and half of it
    -- at least
    local owner = {} -- (the parts, by the id of the components they hold)
    for _, part in ipairs(parts) do
        owner[part.id] = part
    end
    local function partAt(x, y, a, b)
        local id, x0, y0, x1, y1 = componentAt(x, y)
        if not id then
            return
        end
        local part = owner[id]
        if part then
            return (part == a or part == b) and part or nil
        end
        local in_a, in_b = boxOverlapArea(x0, y0, x1, y1, a), boxOverlapArea(x0, y0, x1, y1, b)
        if 2 * math.max(in_a, in_b) < (x1 - x0 + 1) * (y1 - y0 + 1) then
            return
        end
        return in_a > in_b and a or in_b > in_a and b or nil
    end
    -- (two parts found apart stay so until one of them widens: their boxes are the same, and the
    -- components that the widened part takes from another one belong to neither of them)
    local apart = {}
    for _, part in ipairs(parts) do
        apart[part] = {}
    end
    local merged = true
    while merged do
        merged = false
        for i = 1, #parts do
            for j = i + 1, #parts do
                local a, b = parts[i], parts[j]
                if not apart[a][b] then
                    if overlapArea(a, b) > PANEL_OVERLAP * math.min(regionArea(a), regionArea(b))
                            or not areSeparated(map, r, a, b, partAt) then
                        widenRegion(a, b)
                        for id, part in pairs(owner) do
                            if part == b then
                                owner[id] = a
                            end
                        end
                        table.remove(parts, j)
                        apart[a] = {}
                        for _, part in ipairs(parts) do
                            apart[part][a] = nil
                        end
                        merged = true
                        break
                    end
                    apart[a][b] = true
                end
            end
            if merged then break end
        end
    end
    if #parts < 2 then
        freeArrays(arrays)
        return { r }
    end
    local inkIn = map.inkIn
    local held = 0 -- (the ink in the parts)
    for i, a in ipairs(parts) do
        held = held + inkIn(a.x0, a.y0, a.x1, a.y1)
        for j = i + 1, #parts do
            local b = parts[j]
            local x0, y0 = math.max(a.x0, b.x0), math.max(a.y0, b.y0)
            local x1, y1 = math.min(a.x1, b.x1), math.min(a.y1, b.y1)
            if x0 <= x1 and y0 <= y1 then
                held = held - inkIn(x0, y0, x1, y1)
            end
        end
    end
    if held < SPLIT_INK * inkIn(r.x0, r.y0, r.x1, r.y1) then
        freeArrays(arrays)
        return { r }
    end
    -- (the ink of a part is that of the components it is made of)
    local function owns(part, x, y)
        local id = componentAt(x, y)
        return id and owner[id] == part
    end
    for _, part in ipairs(parts) do
        part.framed = true
        for _, other in ipairs(parts) do
            if other ~= part and overlapArea(part, other) > 0 then
                trimOffPart(map, part, other, owns)
            end
        end
    end
    freeArrays(arrays)
    return parts
end

--[[ The coverage audit ]]

-- The ink of a box (bounds included) that none of the panels covers, counted pixel by pixel
local function inkOutside(map, panels, x0, y0, x1, y1)
    local ink, stride = map.ink, map.ink_stride
    local n = 0
    for y = y0, y1 do
        local row = ink + y * stride
        for x = x0, x1 do
            if row[x] ~= 0 then
                local covered = false
                for _, p in ipairs(panels) do
                    if x >= p.x0 and x <= p.x1 and y >= p.y0 and y <= p.y1 then
                        covered = true
                        break
                    end
                end
                if not covered then
                    n = n + 1
                end
            end
        end
    end
    return n
end

-- The ink left out of the panels in each cell of a grid over the page (cells of cell pixels, gw
-- across and gh down), or nothing if none is: the ink of the cell that no panel covers, in the
-- printed area of the page
local function findLeftOut(map, panels, cell, gw, gh)
    local inkIn = map.inkIn
    -- (a panel at a time over the cells it covers: the ink of each cell in the panel covering most of
    -- it, and how many panels cover a part of it)
    local in_panel = ffi.new("int32_t[?]", gw * gh)
    local covering = ffi.new("int32_t[?]", gw * gh)
    for _, p in ipairs(panels) do
        for cy = math.floor(p.y0 / cell), math.floor(p.y1 / cell) do
            local y0 = cy * cell
            local iy0, iy1 = math.max(y0, p.y0), math.min(map.h - 1, y0 + cell - 1, p.y1)
            for cx = math.floor(p.x0 / cell), math.floor(p.x1 / cell) do
                local x0 = cx * cell
                local ix0, ix1 = math.max(x0, p.x0), math.min(map.w - 1, x0 + cell - 1, p.x1)
                local c = cy * gw + cx
                in_panel[c] = math.max(in_panel[c], inkIn(ix0, iy0, ix1, iy1))
                covering[c] = covering[c] + 1
            end
        end
    end
    local left_out = ffi.new("int32_t[?]", gw * gh)
    local any = false
    -- (the cells of the printed area: not the noise along the edges of a scan, see trimMargins())
    local printed = map.printed
    for cy = math.floor(printed.y0 / cell), math.floor(printed.y1 / cell) do
        local y0 = cy * cell
        local y1 = math.min(map.h - 1, y0 + cell - 1)
        for cx = math.floor(printed.x0 / cell), math.floor(printed.x1 / cell) do
            local x0 = cx * cell
            local x1 = math.min(map.w - 1, x0 + cell - 1)
            local c = cy * gw + cx
            -- (the ink of the cell less that of the panel covering most of it; but in a cell that
            -- panels share (they abut, or overlap along a slanted gutter: rare), the ink of one of them
            -- may be in another one: there, the ink that none of them covers)
            local n = inkIn(x0, y0, x1, y1) - in_panel[c]
            if n > 0 and covering[c] > 1 then
                n = inkOutside(map, panels, x0, y0, x1, y1)
            end
            if n > 0 then
                left_out[c] = n
                any = true
            end
        end
    end
    return any and left_out
end

-- The groups of cells with ink left out that are less than gap cells apart, as {x0, y0, x1, y1,
-- ink}: their box, in cells, and their ink
local function groupLeftOut(left_out, gw, gh, gap)
    local groups = {}
    local seen = ffi.new("uint8_t[?]", gw * gh)
    local stack = {}
    for start = 0, gw * gh - 1 do
        if left_out[start] > 0 and seen[start] == 0 then
            seen[start] = 1
            stack[1] = start
            local sp = 1
            local group = { x0 = gw, y0 = gh, x1 = -1, y1 = -1, ink = 0 }
            while sp > 0 do
                local c = stack[sp]
                sp = sp - 1
                group.ink = group.ink + left_out[c]
                local cx, cy = c % gw, math.floor(c / gw)
                group.x0, group.x1 = math.min(group.x0, cx), math.max(group.x1, cx)
                group.y0, group.y1 = math.min(group.y0, cy), math.max(group.y1, cy)
                for ny = math.max(0, cy - gap), math.min(gh - 1, cy + gap) do
                    for nx = math.max(0, cx - gap), math.min(gw - 1, cx + gap) do
                        local nc = ny * gw + nx
                        if left_out[nc] > 0 and seen[nc] == 0 then
                            seen[nc] = 1
                            sp = sp + 1
                            stack[sp] = nc
                        end
                    end
                end
            end
            table.insert(groups, group)
        end
    end
    return groups
end

--[[
Coverage audit: the content left out of the panels (sound effects sticking out, the ink in bridged
gutters, chapter titles, captions) is the ink outside them in the printed area of the page (not the
noise along the edges of a scan, see trimMargins()), in cells of AUDIT_CELL of the page, grouped
when they are less than AUDIT_GROUP of the page apart. A group within AUDIT_NEAR of a panel widens it
(by at most AUDIT_WIDEN of its area); a framed group is a panel the cuts missed; another one widens
the panel within AUDIT_FAR of it (by at most its area), else becomes a panel if big enough; smaller
groups far from the panels are left out (page numbers...), and those with ink over less than
AUDIT_INK of their area (bits of borders, lines crossing gutters). A panel is widened over
AUDIT_OVER of another one at most (a caption or a strip title set between panels, the dark margin of
a scan beside them, do not widen one over the next).
--]]
local function auditCoverage(map, panels, info)
    local cell = math.max(2, math.floor(math.min(map.w, map.h) * AUDIT_CELL))
    local gw, gh = math.ceil(map.w / cell), math.ceil(map.h / cell)
    local left_out = findLeftOut(map, panels, cell, gw, gh)
    if not left_out then
        return
    end
    local gap = math.max(1, math.floor(math.min(map.w, map.h) * AUDIT_GROUP / cell))
    local near = math.max(cell, map.w * AUDIT_NEAR)
    local far = math.max(cell, map.h * AUDIT_FAR)
    for _, cells in ipairs(groupLeftOut(left_out, gw, gh, gap)) do
        local group = trimRegion(map, cells.x0 * cell, cells.y0 * cell,
            math.min(map.w - 1, (cells.x1 + 1) * cell - 1), math.min(map.h - 1, (cells.y1 + 1) * cell - 1))
        if group and cells.ink >= AUDIT_INK * regionArea(group) then
            local is_panel = isPanelSized(map, group) and isFramed(map, group)
            -- the panel it widens the least, among those close to it (nearer for a panel)
            local best, best_growth
            for _, p in ipairs(panels) do
                local dx = math.max(0, p.x0 - group.x1, group.x0 - p.x1)
                local dy = math.max(0, p.y0 - group.y1, group.y0 - p.y1)
                local close = dx <= near and dy <= near
                if close or not is_panel and dx <= far and dy <= far then
                    local union = { x0 = p.x0, y0 = p.y0, x1 = p.x1, y1 = p.y1 }
                    widenRegion(union, group)
                    local growth = regionArea(union) - regionArea(p)
                    if growth <= (close and AUDIT_WIDEN or 1) * regionArea(p)
                            and (not best or growth < best_growth) then
                        -- (not over another panel)
                        local over = false
                        for _, q in ipairs(panels) do
                            if q ~= p and overlapArea(union, q) - overlapArea(p, q) > AUDIT_OVER * regionArea(q) then
                                over = true
                                break
                            end
                        end
                        if not over then
                            best, best_growth = p, growth
                        end
                    end
                end
            end
            if best then
                widenRegion(best, group)
                if info then table.insert(info.widened, group) end
            elseif isPanelSized(map, group) then
                group.framed = is_panel and regionArea(group)
                table.insert(panels, group)
                if info then table.insert(info.added, group) end
            elseif info then
                table.insert(info.left_out, group)
            end
        end
    end
end

--[[ The page ]]

--[[
The printed area of a page: its content but for the noise along the edges of a scan, the shadow of the
binding, the edge of the sheet. What lies within MARGIN of the page of a page edge, before a strip
without ink (but for noise, as much as a clean gutter may have) a gutter's width at least along that
edge, is that noise: a panel that bleeds off the page is not parted from the edge by such a strip. The
strips are looked at between the margins of the two other edges, which the same noise may cross. The
cuts still see the whole content (the regions they leave depend on where it ends): the printed area
only tells where panels bleed, see countFramedSides(), and what the coverage audit looks at. Returns
its box: the content, or a box within it.
--]]
local function trimMargins(map, content)
    local inkIn = map.inkIn
    local page = math.min(map.w, map.h)
    local band, strip = math.floor(page * MARGIN), gutterWidth(page)
    local x0, y0, x1, y1 = content.x0, content.y0, content.x1, content.y1
    -- (the lines the strips are looked at along: not in the margins of the two other edges)
    local lx0, lx1 = math.max(x0, band), math.min(x1, map.w - 1 - band)
    local ly0, ly1 = math.max(y0, band), math.min(y1, map.h - 1 - band)
    if lx0 > lx1 or ly0 > ly1 then
        return content
    end
    -- (a pixel a line per 400 pixels of its length, as in a clean gutter, see findGutters())
    local noise_x, noise_y = strip * math.floor((ly1 - ly0 + 1) / 400), strip * math.floor((lx1 - lx0 + 1) / 400)
    -- is the strip of the columns a to b (of the rows if not vertical) without ink?
    local function isClean(vertical, a, b)
        if vertical then
            return inkIn(a, ly0, b, ly1) <= noise_x
        end
        return inkIn(lx0, a, lx1, b) <= noise_y
    end
    -- the line after the last strip without ink that starts by the line last, the strips looked for
    -- from the side of the content at from, inwards (step 1 or -1)
    local function after(vertical, from, step, last)
        local side, c = from, from
        while (last - c) * step >= 0 do
            if isClean(vertical, math.min(c, c + (strip - 1) * step), math.max(c, c + (strip - 1) * step)) then
                side = c + strip * step
                c = side
            else
                c = c + step
            end
        end
        return side
    end
    local px0 = after(true, x0, 1, math.min(band, x1 - strip))
    local px1 = after(true, x1, -1, math.max(map.w - 1 - band, x0 + strip))
    local py0 = after(false, y0, 1, math.min(band, y1 - strip))
    local py1 = after(false, y1, -1, math.max(map.h - 1 - band, y0 + strip))
    if px0 == x0 and px1 == x1 and py0 == y0 and py1 == y1 then
        return content
    end
    return trimRegion(map, px0, py0, px1, py1) or content
end

-- Is a region a painted box with nothing but text in it (white letters on black: a box of a text
-- page, not a picture)? Ink over 75% of it, its white in short runs (3% of the page at most) along
-- every row, in three lines of text at least: bands of rows with white between rows without any.
local function isTextBox(map, r)
    local inkIn, ink, stride = map.inkIn, map.ink, map.ink_stride
    local x0, x1 = r.x0 + 2, r.x1 - 2
    if x0 > x1 or inkIn(r.x0, r.y0, r.x1, r.y1) < 0.75 * regionArea(r) then
        return false
    end
    local lines, in_line = 0, false
    for y = r.y0 + 2, r.y1 - 2 do
        if inkIn(x0, y, x1, y) == x1 - x0 + 1 then
            in_line = false
        else
            local run = 0
            for x = x0, x1 do
                run = ink[y * stride + x] == 0 and run + 1 or 0
                if run > map.w * 0.03 then
                    return false
                end
            end
            lines = in_line and lines or lines + 1
            in_line = true
        end
    end
    return lines >= 3
end

-- A region of the map as a box of the bitmap, {x, y, w, h}: one map pixel more on each side, not to
-- cut the panel border
local function toBitmap(map, r)
    local f = map.f
    local x0 = math.max(0, (r.x0 - 1) * f)
    local y0 = math.max(0, (r.y0 - 1) * f)
    local x1 = r.x1 >= map.w - 2 and map.width or math.min(map.width, (r.x1 + 2) * f)
    local y1 = r.y1 >= map.h - 2 and map.height or math.min(map.height, (r.y1 + 2) * f)
    return { x = x0, y = y0, w = x1 - x0, h = y1 - y0 }
end

local function toBitmapAll(map, regions)
    local boxes = {}
    for i, r in ipairs(regions) do
        boxes[i] = toBitmap(map, r)
    end
    return boxes
end

-- The regions of the content of a page that no gutter cuts, see cutRegion(), split into their
-- framed parts, see splitRegion(). Returns those that may be panels: framed (or painted: pictures
-- with ink over half of them, as good as framed), each with framed, its area before the coverage
-- audit widens it, or as big as pictures (borderless); and the others (sound effects, captions,
-- page numbers...), whose content is for the coverage audit.
local function findCandidates(map, content, cuts)
    local leaves = {}
    cutRegion(map, content, 0, leaves, cuts)
    local panels, others = {}, {}
    for _, leaf in ipairs(leaves) do
        local leaf_map = leaf.map -- (only the ink on its side of slanted gutters)
        for _, r in ipairs(splitRegion(leaf_map, leaf)) do
            local is_panel = false
            if isPanelSized(map, r) then
                local framed = r.framed or isFramed(leaf_map, r)
                    or isPicture(map, r) and leaf_map.inkIn(r.x0, r.y0, r.x1, r.y1) >= 0.5 * regionArea(r)
                r.framed = framed and regionArea(r)
                is_panel = framed or isPicture(map, r)
            end
            table.insert(is_panel and panels or others, r)
        end
    end
    return panels, others
end

-- The strips without a frame join the panel they lie along: a region that is a panel only by its
-- size, see findCandidates(), under STRIP of the page thick and twice as long at least (the title
-- lettering over a splash panel, a narration strip, a title banner whose frame does not show), along
-- a side of exactly one panel as long as it (within the widest gutter at both ends), that far from it
-- at most (or over it by half as much), is part of that panel.
local function joinStrips(map, panels)
    local slack = math.floor(math.min(map.w, map.h) * GUTTER_MAX_WIDTH)
    for i = #panels, 1, -1 do
        local s = panels[i]
        local w, h = s.x1 - s.x0 + 1, s.y1 - s.y0 + 1
        -- (a strip across the page, or down it)
        local across, down = h < map.h * STRIP and w >= 2 * h, w < map.w * STRIP and h >= 2 * w
        if not s.framed and (across or down) then
            local found, count = nil, 0
            for _, p in ipairs(panels) do
                if p ~= s then
                    local along, apart
                    if across then
                        along = math.abs(p.x0 - s.x0) <= slack and math.abs(p.x1 - s.x1) <= slack
                        apart = math.max(p.y0 - s.y1, s.y0 - p.y1)
                    else
                        along = math.abs(p.y0 - s.y0) <= slack and math.abs(p.y1 - s.y1) <= slack
                        apart = math.max(p.x0 - s.x1, s.x0 - p.x1)
                    end
                    if along and apart >= -slack / 2 and apart <= slack then
                        found, count = p, count + 1
                    end
                end
            end
            if count == 1 then
                widenRegion(found, s)
                table.remove(panels, i)
            end
        end
    end
end

-- The class of a page, from its content and its panels: "unframed" if framed panels cover less than
-- FRAMED_AREA of the content (text, title and illustration pages); "single" if fewer than two of
-- them are pictures (a box of text is not one): a panel alone, with captions or sound effects, or a
-- splash page (the insets laid on its picture are part of it, see splitRegion()); or else "panels",
-- the panels then sorted from the biggest. And the share of the content that framed panels cover.
local function classifyPage(map, content, panels)
    local framed_area, pictures = 0, 0
    for _, r in ipairs(panels) do
        if r.framed then
            framed_area = framed_area + r.framed
            if isPicture(map, r) and not isTextBox(r.map or map, r) then
                pictures = pictures + 1
            end
        end
    end
    local framed = framed_area / regionArea(content)
    if framed_area < FRAMED_AREA * regionArea(content) then
        return "unframed", framed
    end
    table.sort(panels, function(a, b) return regionArea(a) > regionArea(b) end)
    if pictures < 2 then
        return "single", framed
    end
    return "panels", framed
end

--[[
Returns the bounding boxes of the panels found in a bitmap (none if the page is not made of panels),
and the page class: "panels", "single" (one panel, or a splash page), "unframed" (text page, title
page, illustration) or "empty"; then whether the page is dark, the largest share of a side that is
dark, and the ink map (to free its arrays). dark, profile: see newInkMap(). If info is a table, it
gets the details of the detection, for debugging: the page class, the candidate regions, the gutters
cut, the content added to panels or left out, the seam at the fold of a double page, all in bitmap
pixels.
--]]
local function analysePage(bmp, dark, info, profile)
    local map = newInkMap(bmp, dark, profile)
    if not map then
        return {}, "empty"
    end
    local cuts = info and {}
    if info then
        info.scale, info.dark = map.f, map.dark
        info.fold = map.fold and toBitmap(map, map.fold)
        info.widened, info.added, info.left_out = {}, {}, {}
    end
    local class, panels = "empty", {}
    local content = trimRegion(map, 0, 0, map.w - 1, map.h - 1)
    if content then
        map.printed = trimMargins(map, content)
        local others, framed
        panels, others = findCandidates(map, content, cuts)
        if info then
            info.candidates, info.rejected = toBitmapAll(map, panels), toBitmapAll(map, others)
        end
        joinStrips(map, panels)
        auditCoverage(map, panels, info)
        class, framed = classifyPage(map, content, panels)
        if info then
            info.framed = framed
        end
    end
    if info then
        info.page_class = class
        local straight, slanted = {}, {}
        for _, c in ipairs(cuts) do
            if c.px then
                table.insert(slanted, { x0 = c.px * map.f, y0 = c.py * map.f, x1 = c.qx * map.f, y1 = c.qy * map.f,
                    clean = c.clean })
            else
                table.insert(straight, c)
            end
        end
        info.cuts, info.slanted = toBitmapAll(map, straight), slanted
        info.widened, info.added = toBitmapAll(map, info.widened), toBitmapAll(map, info.added)
        info.left_out = toBitmapAll(map, info.left_out)
    end
    return toBitmapAll(map, class == "panels" and panels or {}), class, map.dark, map.dark_edges, map
end

local PanelDetection = {}

--[[--
Find the panels of a page.

@param bmp the page: a WILLUSBITMAP, 8-bit gray or 24-bit color (KOPTContext's src)
@tparam[opt] table info if given, gets the details of the detection, for debugging: `page_class`
("panels", "single", "unframed" or "empty"), `scale` (the factor the page was scaled down by), `dark`
(a dark page), `inverted` (the page analysed the other way: a light page as light panels on a black
background, a page taken for dark as a light one), `framed` (the share of the content that framed
panels cover) and, as arrays of `{x, y, w, h}` boxes in bitmap pixels, `candidates` and `rejected`
(the regions that may be panels, and the others), `cuts` (the
straight gutters cut along), `widened`, `added` and `left_out` (the content that the coverage audit
gave to a panel, made a panel, or left out); `slanted` has the other lines cut along, as
`{x0, y0, x1, y1, clean}`; `fold`, on a double page, the `{x, y, w, h}` box of the seam at the fold
where the picture runs across it, from its first row given the ink of its two sides to its last one
@tparam[opt] table profile what is known of the book the page is from, every field optional (an
empty profile is as none): `page_aspect`, the usual width / height of its pages. In a book of upright
pages (`page_aspect` under 1), a page wider than high and at least 1.7 times as wide for its height
as they are is a double page, two pages scanned as one image: the white seam where they meet is no
gutter where the picture runs across the fold (a wide strip, a spread), but it still cuts where the
white runs through it (between the panels of the two pages, or their margins), and all along it
where the frames of panels run along it (two pages, each with its own panels). Without the profile,
a double page cannot be told from a wide strip whose middle gutter is a real one.
@treturn table array of `{x, y, w, h}` boxes in bitmap pixels, unsorted; empty if the page is not
made of panels (it is shown whole)
--]]
function PanelDetection.findPanels(bmp, info, profile)
    local panels, class, dark, dark_edges, map = analysePage(bmp, nil, info, profile)
    -- (the arrays of the maps freed as soon as done with, not to wait for the garbage collector)
    if map then
        freeArrays(map.arrays)
    end
    -- a page that is not made of panels may be one, analysed the other way: black gutters or bleeds
    -- on a light page (dark along a side at least) may join the panels, the light regions of a black
    -- background; and a page taken for dark by its border may be a light one (a strip cropped tight to
    -- its frames has them along its border)
    if (class == "single" or class == "unframed") and (dark or dark_edges and dark_edges >= DARK_SIDE) then
        local other_info = info and {}
        local other_panels, other_class, _, _, other_map = analysePage(bmp, not dark, other_info, profile)
        if other_map then
            freeArrays(other_map.arrays)
        end
        -- (panels covering most of the page: its gutters were dark, not drawings on a light page)
        local area = 0
        for _, panel in ipairs(other_panels) do
            area = area + panel.w * panel.h
        end
        if other_class == "panels" and area >= DARK_COVERAGE * bmp.width * bmp.height then
            if info then
                for k, v in pairs(other_info) do info[k] = v end
                info.fold = other_info.fold -- (none too)
                info.inverted = true
            end
            return other_panels
        end
    end
    return panels
end

return PanelDetection
