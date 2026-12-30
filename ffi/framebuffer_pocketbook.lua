local ffi = require("ffi")
local BB = require("ffi/blitbuffer")
local inkview = ffi.load("inkview")
local C = ffi.C

require("ffi/linux_fb_h")
require("ffi/posix_h")

local uint8pt_rodata = ffi.typeof("const uint8_t*")

local framebuffer = {
    panel_has_color = true,
}

local function _getPhysicalRect(fb, x, y, w, h)
    local bb = fb.full_bb or fb.bb
    x, y, w, h = bb:getBoundedRect(x, y, w, h)
    return bb:getPhysicalRect(x, y, w, h)
end

local function _hasColorInPhysicalRect(bb, px, py, pw, ph)
    if not bb or pw <= 0 or ph <= 0 then
        return false
    end
    local bpp = bb:getBytesPerPixel()
    if bpp == 3 or bpp == 4 then
        local base = ffi.cast(uint8pt_rodata, bb.data)
        local stride = tonumber(bb.stride)
        local row_start = py * stride + px * bpp
        local row_span = (pw - 1) * bpp
        for _ = 1, ph do
            for idx = row_start, row_start + row_span, bpp do
                local r = base[idx]
                if r ~= base[idx + 1] or r ~= base[idx + 2] then
                    return true
                end
            end
            row_start = row_start + stride
        end
    end
    return false
end

local function _shouldUseColorRefresh(fb, px, py, pw, ph)
    local bb = fb.full_bb or fb.bb
    local rect_has_color = _hasColorInPhysicalRect(bb, px, py, pw, ph)
    local is_page_sized = (pw * ph) >= (bb.w * bb.h * 0.5)

    local use_color = fb.panel_has_color or rect_has_color

    if is_page_sized then
        fb.panel_has_color = rect_has_color
    elseif rect_has_color then
        fb.panel_has_color = true
    end

    return use_color, rect_has_color
end

local function _adjustAreaColours(fb)
    if fb.device.hasColorScreen() then
        fb.debug("adjusting image color saturation")

        inkview.adjustAreaDefault(fb.data, fb._finfo.line_length, fb._vinfo.width, fb._vinfo.height)
    end
end

local function _restoreRawBB(dst_bb, saved_bb)
    ffi.copy(dst_bb.data, saved_bb.data, dst_bb.stride * dst_bb.h)
    saved_bb:free()
end

-- InkView queues updates for a worker thread, which merges the ones it finds waiting: it copies
-- each into the EPDC's framebuffer, then sends a single update for their bounding box.
-- On Rockchip, each copy goes to a different buffer and only the last one is sent, so the rest of
-- the bounding box shows whatever that buffer held before (koreader/koreader#16468).
-- So only queue an update once the worker has taken the previous one. That's much shorter than
-- waiting for the screen to finish it (WaitForUpdateComplete).
local function _waitForQueuedUpdate(fb)
    if not fb.merges_updates then return end
    for _ = 1, 1000 do
        if inkview.hw_is_update_pending() == 0 then return end
        C.usleep(1000)
    end
    fb.debug("inkview's update queue is still busy after 1s")
end

local function _updatePartial(fb, x, y, w, h, dither)
    x, y, w, h = _getPhysicalRect(fb, x, y, w, h)

    fb.debug("refresh: inkview partial", x, y, w, h, dither)

    _waitForQueuedUpdate(fb)

    if fb.device.hasColorScreen() then
        local use_color, rect_has_color = _shouldUseColorRefresh(fb, x, y, w, h)
        if use_color then
            local full_bb, saved_bb
            if rect_has_color then
                -- inkview.adjustAreaDefault updates buffer in-place, with additional refreshes mangling content.
                -- We need to restore the original buffer to make sure it won't be adjusted twice.
                full_bb = fb.full_bb or fb.bb
                saved_bb = full_bb:copy()
                _adjustAreaColours(fb)
            end
            inkview.PartialUpdateHQ(x, y, w, h)
            if saved_bb then
                _restoreRawBB(full_bb, saved_bb)
            end
            return
        end
    end

    inkview.PartialUpdate(x, y, w, h)
end

local function _updateFull(fb, x, y, w, h, dither)
    fb.debug("refresh: inkview full", x, y, w, h, dither)

    _waitForQueuedUpdate(fb)

    if fb.device.hasColorScreen() then
        local full_bb = fb.full_bb or fb.bb
        local use_color, rect_has_color = _shouldUseColorRefresh(fb, 0, 0, full_bb.w, full_bb.h)
        if use_color then
            local saved_bb
            if rect_has_color then
                saved_bb = full_bb:copy()
                _adjustAreaColours(fb)
            end
            inkview.FullUpdateHQ()
            if saved_bb then
                _restoreRawBB(full_bb, saved_bb)
            end
            return
        end
    end

    inkview.FullUpdate()
end

local function _updateFast(fb, x, y, w, h, dither)
    x, y, w, h = _getPhysicalRect(fb, x, y, w, h)

    fb.debug("refresh: inkview fast", x, y, w, h, dither)

    _waitForQueuedUpdate(fb)

    inkview.DynamicUpdate(x, y, w, h)
end

-- The firmware's libhwconfig.so has NEON routines (epdc_neon_*), run by inkview's screen
-- updates, that don't preserve d8-d15 as the ARM ABI requires. JIT traces keep values in
-- those across C calls, so a trace spanning a screen update can carry on with garbage.
-- Where they're present, keep the update functions interpreted: no trace can span them.
local function _hasNeonEpdc()
    local ok, hwconfig = pcall(ffi.load, "hwconfig")
    if not ok then return false end
    pcall(ffi.cdef, "void epdc_neon_0_step(void);")
    return (pcall(function() return hwconfig.epdc_neon_0_step end))
end

local function _mergesUpdates()
    local ok, hwconfig = pcall(ffi.load, "hwconfig")
    if not ok then return false end
    pcall(ffi.cdef, "int device_epdc(void); int hw_is_update_pending(void);")
    local EPDC_ROCKCHIP = 9
    local has_epdc, epdc = pcall(function() return hwconfig.device_epdc() end)
    return has_epdc and epdc == EPDC_ROCKCHIP
        and (pcall(function() return inkview.hw_is_update_pending end))
end

function framebuffer:init()
    self._finfo = ffi.new("struct fb_fix_screeninfo")
    self._vinfo = ffi.new("struct fb_var_screeninfo")

    local finfo = self._finfo
    local vinfo = self._vinfo

    self.debug("Initialize inkview screen")
    inkview.OpenScreen()

    if _hasNeonEpdc() then
        self.debug("firmware's epdc_neon_* clobber d8-d15: screen updates run without JIT")
        jit.off(_updatePartial)
        jit.off(_updateFull)
        jit.off(_updateFast)
        jit.off(_adjustAreaColours)
    end

    self.merges_updates = _mergesUpdates()

    local pb_fb = inkview.GetTaskFramebuffer(inkview.GetCurrentTask())

    self._finfo.line_length = pb_fb.scanline
    self._vinfo.xres = pb_fb.width
    self._vinfo.yres = pb_fb.height
    self.fb_size = self._finfo.line_length * self._vinfo.yres

    self._vinfo.width = pb_fb.width
    self._vinfo.height = pb_fb.height


    local bpp = pb_fb.depth

    self.data = pb_fb.addr
    self.bb = BB.new(pb_fb.width, pb_fb.height, BB["TYPE_BB"..bpp] or BB["TYPE_BBRGB"..bpp], self.data, pb_fb.scanline, pb_fb.width)

    self.blitbuffer_rotation_mode = self.bb:getRotation()
    self.screen_size = self:getRawSize()
    self.native_rotation_mode = self.forced_rotation and self.forced_rotation.default or self.DEVICE_ROTATED_UPRIGHT
    self.cur_rotation_mode = self.native_rotation_mode


    self.debug("FB info (post fixup)", {
        fb_size = self.fb_size,
        xres = vinfo.xres,
        yres = vinfo.yres,
        xoffset = vinfo.xoffset,
        yoffset = vinfo.yoffset,
        bpp = bpp,
        xres_virtual = vinfo.xres,
        yres_virtual = vinfo.yres,
        line_length = finfo.line_length,
        stride_pixels = finfo.line_length,
        smem_len = finfo.smem_len,
        type = finfo.type,
        mmio_len = finfo.mmio_len,
        rotate = vinfo.rotate,
        width_mm = vinfo.width,
        height_mm = vinfo.height,
    })
end

function framebuffer:close(reinit)
    if self.bb ~= nil then
        self.bb:free()
        self.bb = nil
    end
end

--[[ framebuffer API ]]--

function framebuffer:refreshPartialImp(x, y, w, h, dither)
    _updatePartial(self, x, y, w, h, dither)
end

function framebuffer:refreshFlashPartialImp(x, y, w, h, dither)
    _updatePartial(self, x, y, w, h, dither)
end

function framebuffer:refreshUIImp(x, y, w, h, dither)
    _updatePartial(self, x, y, w, h, dither)
end

function framebuffer:refreshFlashUIImp(x, y, w, h, dither)
    _updatePartial(self, x, y, w, h, dither)
end

function framebuffer:refreshFullImp(x, y, w, h, dither)
    _updateFull(self, x, y, w, h, dither)
end

function framebuffer:refreshFastImp(x, y, w, h, dither)
    _updateFast(self, x, y, w, h, dither)
end

function framebuffer:refreshWaitForLastImp()
    if self.mech_wait_update_complete and self.dont_wait_for_marker ~= self.marker then
        self.debug("refresh: inkview waiting for previous update", self.marker)
        -- self:mech_wait_update_complete(self.marker)
        inkview.WaitForUpdateComplete()
        self.dont_wait_for_marker = self.marker
    end
end

return require("ffi/framebuffer_linux"):extend(framebuffer)
