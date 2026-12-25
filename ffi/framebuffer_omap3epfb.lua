-- OMAP3611 (Bookeen Cybook Odyssey HD FrontLight, CYBOY3F-BK).
-- The omap3epfb framebuffer writes pixels like a normal fbdev, but an e-ink
-- update has to be requested through a private ioctl on /dev/fb0:
--   _IOWR('O', 0x83, struct omap3epfb_area_t)  = 0xc0184f83
-- struct: { int x1, y1, x2, y2; int mode; int extra; }  (x2/y2 are edges)
local ffi = require("ffi")
local C = ffi.C

ffi.cdef[[
struct omap3epfb_area_t {
    int x1, y1, x2, y2;
    int mode;
    int extra;
};
]]

local framebuffer = {}

local EPFB_UPDATE_AREA = 0xc0184f83

local function epfb_update(fb, x, y, w, h)
    x, y, w, h = fb.bb:getBoundedRect(x, y, w, h)
    x, y, w, h = fb.bb:getPhysicalRect(x, y, w, h)
    local area = ffi.new("struct omap3epfb_area_t")
    area.x1 = x
    area.y1 = y
    area.x2 = x + w - 1
    area.y2 = y + h - 1
    area.mode = 0
    area.extra = 0
    C.ioctl(fb.fd, EPFB_UPDATE_AREA, area)
end

function framebuffer:refreshPartialImp(x, y, w, h)
    epfb_update(self, x, y, w, h)
end

function framebuffer:refreshFullImp(x, y, w, h)
    epfb_update(self, x, y, w, h)
end

return require("ffi/framebuffer_linux"):extend(framebuffer)
