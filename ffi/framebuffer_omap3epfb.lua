-- OMAP3611 e-paper framebuffer (omap3epfb), e.g. Bookeen Cybook Odyssey HD
-- FrontLight (CYBOY3F-BK).  Pixels are written like a normal fbdev; an e-ink
-- update is requested with the driver's private ioctl
-- OMAP3EPFB_IO_REQ_AREA_UPDATE (_IOWR('O', 0x83, struct omap3epfb_update_area)).
local ffi = require("ffi")
local C = ffi.C

require("ffi/posix_h") -- ioctl()
require("ffi/omap3epfb_h")

local framebuffer = {}

local function epfb_update(fb, x, y, w, h, wvfid)
    x, y, w, h = fb.bb:getBoundedRect(x, y, w, h)
    x, y, w, h = fb.bb:getPhysicalRect(x, y, w, h)
    local area = ffi.new("struct omap3epfb_update_area")
    area.x0 = x
    area.y0 = y
    area.x1 = x + w - 1
    area.y1 = y + h - 1
    area.wvfid = wvfid
    area.threshold = C.OMAP3EPFB_THRESHOLD_GRAY
    C.ioctl(fb.fd, C.OMAP3EPFB_IO_REQ_AREA_UPDATE, area)
end

function framebuffer:refreshPartialImp(x, y, w, h)
    -- greyscale update (no full-screen flash)
    epfb_update(self, x, y, w, h, C.OMAP3EPFB_WVFID_GU)
end

function framebuffer:refreshFullImp(x, y, w, h)
    -- full, flashing clean update
    epfb_update(self, x, y, w, h, C.OMAP3EPFB_WVFID_GC)
end

return require("ffi/framebuffer_linux"):extend(framebuffer)
