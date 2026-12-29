-- Automatically generated with ffi-cdecl.

require("ffi").cdef[[
struct omap3epfb_update_area {
  unsigned x0;
  unsigned y0;
  unsigned x1;
  unsigned y1;
  unsigned wvfid;
  unsigned threshold;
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
