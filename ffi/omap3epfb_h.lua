-- omap3epfb: OMAP3 e-paper framebuffer user-space ABI.
--
-- The declarations below are the omap3epfb-user.h header of the omap3epfb
-- driver (MM Solutions; the Nook Simple Touch kernel ships the same driver).
-- The ABI was confirmed on a Bookeen Cybook Odyssey HD FrontLight (OMAP3611):
-- ioctl(fb0, _IOWR('O', 0x83, struct omap3epfb_update_area)) == 0xc0184f83.

require("ffi").cdef[[
struct omap3epfb_update_area {
    unsigned int x0;
    unsigned int y0;
    unsigned int x1;
    unsigned int y1;
    unsigned int wvfid;     // waveform ID, one of the OMAP3EPFB_WVFID_* below
    unsigned int threshold; // threshold for B&W images; 0 = greyscale (gamma)
};
static const unsigned OMAP3EPFB_IO_REQ_AREA_UPDATE = 3222818691;
static const unsigned OMAP3EPFB_WVFID_GC = 0;
static const unsigned OMAP3EPFB_WVFID_GU = 1;
static const unsigned OMAP3EPFB_WVFID_DU = 2;
static const unsigned OMAP3EPFB_WVFID_A2 = 3;
static const unsigned OMAP3EPFB_WVFID_GL = 4;
static const unsigned OMAP3EPFB_WVFID_X1 = 5;
static const unsigned OMAP3EPFB_WVFID_X2 = 6;
static const unsigned OMAP3EPFB_WVFID_VU = 128;
static const unsigned OMAP3EPFB_WVFID_AUTO = 256;
static const unsigned OMAP3EPFB_THRESHOLD_GRAY = 0;
]]
