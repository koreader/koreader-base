local bit = require("bit")
local ffi = require("ffi")
local lfs = require("libs/libkoreader-lfs")
local ffiUtil = require("ffi/util")
local C = ffi.C

require("ffi/posix_h")

local band = bit.band
local bor = bit.bor
local bxor = bit.bxor

-- Values of the grayscale vinfo field for a 32bpp fb on Kindle color panels
local GRAYSCALE_COLOR = 0x0
local GRAYSCALE_COLOR_NIGHTMODE = 0x3

local framebuffer = {
    -- pass device object here for proper model detection:
    device = nil,

    mech_poweron = nil,
    mech_wait_update_complete = nil,
    mech_wait_update_submission = nil,
    mech_wait_update_mdp = nil,
    wait_for_submission_before = false,
    wait_for_submission_after = false,
    waveform_a2 = nil,
    waveform_fast = nil,
    waveform_ui = nil,
    waveform_partial = nil,
    waveform_flashui = nil,
    waveform_full = nil,
    waveform_color = nil,
    waveform_color_reagl = nil,
    waveform_reagl = nil,
    waveform_night = nil,
    waveform_flashnight = nil,
    night_is_reagl = nil,
    -- Kindle color panels: whether the driver is in its color night mode (c.f., _MTK_SetColorNightmode)
    color_nightmode = false,
    -- Kindle color panels: night mode updates that may still be in progress (c.f., _waitForOverlaps)
    night_updates = nil,
    mech_refresh = nil,
    -- start with an invalid marker value to avoid doing something stupid on our first update
    marker = 0,
    -- used to avoid waiting twice on the same marker
    dont_wait_for_marker = nil,
    -- Set by frontend to 3 on Pocketbook Color Lux that refreshes based on bytes (not based on pixel)
    refresh_pixel_size = 1,
    -- Used to enforce an alignment constraint on devices with quirky drivers
    alignment_constraint = nil,
    dither_alignment_constraint = 8,

    -- We recycle ffi cdata
    marker_data = nil,
    update_data = nil,
    submission_data = nil,
    mdp_data = nil,

    -- CFA post-processing flag
    CFA_PROCESSING_FLAG = 0,

    -- Bookeen readers use a separate device for controlling the display
    disp_fd = nil,
}

--[[ refresh list management: --]]

-- Returns an incrementing marker value, w/ a sane wraparound for an uint32_t.
function framebuffer:_get_next_marker()
    local marker = self.marker + 1
    if marker > 0xFFFFFFFF then
        marker = 1
    end

    self.marker = marker
    return marker
end

-- Returns true if waveform_mode arg matches the UI waveform mode for the current device
-- NOTE: This is to avoid explicit comparison against device-specific waveform constants in mxc_update()
function framebuffer:_isUIWaveFormMode(waveform_mode)
    return waveform_mode == self.waveform_ui
end

-- Returns true if waveform_mode arg matches the FlashUI waveform mode for the current device
function framebuffer:_isFlashUIWaveFormMode(waveform_mode)
    return waveform_mode == self.waveform_flashui
end

-- Returns true if waveform_mode arg matches the REAGL waveform mode for the current device
function framebuffer:_isREAGLWaveFormMode(waveform_mode)
    return waveform_mode == self.waveform_reagl
end

-- Returns true if the night waveform mode for the current device requires a REAGL promotion to FULL
function framebuffer:_isNightREAGL()
   return self.night_is_reagl
end

-- Returns true if waveform_mode arg matches the partial waveform mode for the current device
function framebuffer:_isPartialWaveFormMode(waveform_mode)
    return waveform_mode == self.waveform_partial
end

-- Returns true if waveform_mode arg matches the full waveform mode for the current device
function framebuffer:_isFullWaveFormMode(waveform_mode)
    return waveform_mode == self.waveform_full
end

-- Returns true if waveform_mode arg matches the fast waveform mode for the current device
function framebuffer:_isFastWaveFormMode(waveform_mode)
    return waveform_mode == self.waveform_fast
end

-- Returns true if waveform_mode arg does *NOT* match the A2 or fast waveform mode for the current device
function framebuffer:_isNotFastWaveFormMode(waveform_mode)
    return waveform_mode ~= self.waveform_a2 and waveform_mode ~= self.waveform_fast
end

-- Returns true if waveform_mode arg does *NOT* match the A2 waveform mode for the current device
function framebuffer:_isNotA2WaveFormMode(waveform_mode)
    return waveform_mode ~= self.waveform_a2
end

-- Returns true if waveform_mode arg matches a Kaleido-specific waveform mode for the current device
function framebuffer:_isKaleidoWaveFormMode(waveform_mode)
    return waveform_mode == self.waveform_color or waveform_mode == self.waveform_color_reagl
end

-- Returns true if w & h are equal or larger than our visible screen estate (i.e., we asked for a full-screen update)
function framebuffer:_isFullScreen(w, h)
    -- NOTE: fb:getWidth() & fb:getHeight() return the viewport size, but obey rotation, which means we can't rely on them directly.
    --       fb:getScreenWidth() & fb:getScreenHeight return the full screen size, without the viewport, and in the default rotation, which doesn't help either.
    -- Settle for getWidth() & getHeight() w/ rotation handling, like what bb:getPhysicalRect() does...
    if band(self:getRotationMode(), 1) == 1 then w, h = h, w end

    if w >= self:getWidth() and h >= self:getHeight() then
        return true
    else
        return false
    end
end

--[[ handlers for the power management API of the eink driver --]]

local function kobo_nxp_wakeup_epdc()
    -- First integer is the toggle, second is the poweroff delay in ms (only relevant when toggling power *off*, we just need it to make sscanf happy).
    ffiUtil.writeToSysfs("1,0", "/sys/class/graphics/fb0/power_state")
end

local function kobo_mtk_wakeup_epdc()
    ffiUtil.writeToSysfs("fiti_power 1", "/proc/hwtcon/cmd")
end

--[[ handlers for the wait API of the eink driver --]]

-- Kindle's MXCFB_WAIT_FOR_UPDATE_COMPLETE_PEARL == 0x4004462f
local function kindle_pearl_mxc_wait_for_update_complete(fb, marker)
    -- Wait for a specific update to be completed
    fb.marker_data[0] = marker

    return C.ioctl(fb.fd, C.MXCFB_WAIT_FOR_UPDATE_COMPLETE_PEARL, fb.marker_data)
end

-- Kobo's MXCFB_WAIT_FOR_UPDATE_COMPLETE_V1 == 0x4004462f
local function kobo_mxc_wait_for_update_complete(fb, marker)
    -- Wait for a specific update to be completed
    fb.marker_data[0] = marker

    return C.ioctl(fb.fd, C.MXCFB_WAIT_FOR_UPDATE_COMPLETE_V1, fb.marker_data)
end

-- Kobo's Mk7 MXCFB_WAIT_FOR_UPDATE_COMPLETE_V3
local function kobo_mk7_mxc_wait_for_update_complete(fb, marker)
    -- Wait for a specific update to be completed
    fb.marker_data.update_marker = marker

    return C.ioctl(fb.fd, C.MXCFB_WAIT_FOR_UPDATE_COMPLETE_V3, fb.marker_data)
end

-- Specialized variant for funky devices with an unreliable ioctl, where we're hoping doing this in pairs like Nickel *might* help...
-- NOTE: This is yet another attempt at dealing with those spurious timeouts...
--       FWIW, I can still randomly encounter those, even when doing this.
--       Which makes sense, as I have actually reproduced these in Nickel myself...
local function kobo_mk7_unreliable_mxc_wait_for_update_complete(fb, marker)
    -- If we can, wait for the *previous* marker first...
    if marker > 1 then
        -- Marker sanity check (the driver handles that, too, but it'll throw an EINVAL)
        fb.debug("refresh: wait for completion of buddy marker", marker - 1)
        fb.marker_data.update_marker = marker - 1
        if C.ioctl(fb.fd, C.MXCFB_WAIT_FOR_UPDATE_COMPLETE_V3, fb.marker_data) == -1 then
            local err = ffi.errno()
            fb.debug("MXCFB_WAIT_FOR_UPDATE_COMPLETE ioctl failed:", ffi.string(C.strerror(err)))
        end
    end

    -- Wait for a specific update to be completed
    fb.marker_data.update_marker = marker

    return C.ioctl(fb.fd, C.MXCFB_WAIT_FOR_UPDATE_COMPLETE_V3, fb.marker_data)
end

-- Kobo's HWTCON_WAIT_FOR_UPDATE_COMPLETE
local function kobo_mtk_wait_for_update_complete(fb, marker)
    -- Wait for a specific update to be completed
    fb.marker_data[0] = marker

    return C.ioctl(fb.fd, C.HWTCON_WAIT_FOR_UPDATE_COMPLETE, fb.marker_data)
end

-- Pocketbook's MXCFB_WAIT_FOR_UPDATE_COMPLETE_PB... with a twist.
local function pocketbook_mxc_wait_for_update_complete(fb, marker)
    -- Wait for a specific update to be completed
    -- NOTE: While the ioctl *should* only expect to read an uint32_t, some kernels still write back as if it were a struct,
    --       like on newer MXCFB_WAIT_FOR_UPDATE_COMPLETE ioctls...
    --       So, account for that by always passing an address to a mxcfb_update_marker_data struct to make the write safe.
    --       Given the layout of said struct (marker first), this thankfully works out just fine...
    --       c.f., https://github.com/koreader/koreader/issues/6000 & https://github.com/koreader/koreader/pull/6669
    fb.marker_data.update_marker = marker

    return C.ioctl(fb.fd, C.MXCFB_WAIT_FOR_UPDATE_COMPLETE_PB, fb.marker_data)
end

-- Remarkable MXCFB_WAIT_FOR_UPDATE_COMPLETE
local function remarkable_mxc_wait_for_update_complete(fb, marker)
    -- Wait for a specific update to be completed
    fb.marker_data.update_marker = marker

    return C.ioctl(fb.fd, C.MXCFB_WAIT_FOR_UPDATE_COMPLETE, fb.marker_data)
end

-- BQ Cervantes MXCFB_WAIT_FOR_UPDATE_COMPLETE == 0x4004462f
local function cervantes_mxc_wait_for_update_complete(fb, marker)
    -- Wait for a specific update to be completed
    fb.marker_data[0] = marker

    return C.ioctl(fb.fd, C.MXCFB_WAIT_FOR_UPDATE_COMPLETE, fb.marker_data)
end


-- NOTE: This is a *poll*, not a blocking wait: DISP_CMD_EINK_GET_UPDATE_STATUS simply
--       returns disp_eink.update_status, which the vendor driver sets to 1 in
--       eink_refresh_pwr_ctrl and back to 0 once the panel is off again
--       (disp_eink.c:1658/1679). There is no marker or collision mechanism at all, so
--       there is nothing to wait *for* -- we can only wait for the panel to go idle.
--
--       Two hard requirements follow, both learned the hard way (typing froze the UI):
--
--       1. It MUST be bounded. The status flag is only cleared by the refresh thread
--          via down(power_off_sem); if that thread is wedged, or if the update we are
--          waiting on was rejected before it ever reached the queue (-EAGAIN out of
--          eink_dequeueBuffer when all NUM_BUFFER_SLOTS == 4 slots are busy), the flag
--          never clears and this loop spins forever -- taking the whole single-threaded
--          Lua main loop with it. The device looks frozen because it *is* frozen.
--       2. usleep(10) is far too tight. A GC16 flash on this panel is ~450-800ms, so 10us
--          means ~50k-80k ioctl syscalls per flash, each one taking disp_ioctl's
--          copy_from_user of 8 longs. That is pure contention with the very refresh
--          thread we are waiting on, on a single-core A8 whose cpufreq was just pinned
--          by Disp_eink_update. Poll on a sane interval instead.
local BOOKEEN_WAIT_INTERVAL_US = 10 * 1000       -- 10ms, i.e. one jiffy at HZ=100
local BOOKEEN_WAIT_TIMEOUT_US  = 2 * 1000 * 1000 -- 2s, ~2.5x the slowest GC16 flash
local function bookeen_mxc_wait_for_update_complete(fb)
    local upd = ffi.new("struct mxcfb_update_data_bookeen[1]")
    upd[0].u0 = 0
    local waited = 0
    while C.ioctl(fb.disp_fd, C.DISP_CMD_EINK_GET_UPDATE_STATUS, upd) > 0 do
        if waited >= BOOKEEN_WAIT_TIMEOUT_US then
            -- Bail out rather than hang. A stale busy flag is survivable: the next
            -- refresh will simply be composited against a slightly stale panel.
            fb.debug("DISP_CMD_EINK_GET_UPDATE_STATUS still busy after",
                     BOOKEEN_WAIT_TIMEOUT_US / 1000, "ms; giving up on this wait")
            return -1
        end
        C.usleep(BOOKEEN_WAIT_INTERVAL_US)
        waited = waited + BOOKEEN_WAIT_INTERVAL_US
    end
    return 0
end

-- Kindle's MXCFB_WAIT_FOR_UPDATE_COMPLETE == 0xc008462f
local function kindle_carta_mxc_wait_for_update_complete(fb, marker)
    -- Wait for a specific update to be completed
    fb.marker_data.update_marker = marker

    return C.ioctl(fb.fd, C.MXCFB_WAIT_FOR_UPDATE_COMPLETE, fb.marker_data)
end

-- Kindle's MXCFB_WAIT_FOR_UPDATE_SUBMISSION == 0x40044637
local function kindle_mxc_wait_for_update_submission(fb, marker)
    -- Wait for a specific update to be submitted
    fb.submission_data[0] = marker

    return C.ioctl(fb.fd, C.MXCFB_WAIT_FOR_UPDATE_SUBMISSION, fb.submission_data)
end

-- Kindle MTK's MXCFB_WAIT_FOR_MDP_COMPLETION == 0x4004464D
local function kindle_mtk_wait_for_mdp_completion(fb, marker)
    -- Wait until the driver is done reading the framebuffer for a specific update
    fb.mdp_data[0] = marker

    return C.ioctl(fb.fd, C.MXCFB_WAIT_FOR_MDP_COMPLETION_MTK, fb.mdp_data)
end

-- Kobo's HWTCON_WAIT_FOR_UPDATE_SUBMISSION
local function kobo_mtk_wait_for_update_submission(fb, marker)
    -- Wait for a specific update to be submitted
    fb.submission_data[0] = marker

    return C.ioctl(fb.fd, C.HWTCON_WAIT_FOR_UPDATE_SUBMISSION, fb.submission_data)
end

-- Stub version that simply sleeps for 2.5ms
-- This is roughly ten times the amount of time a real *NOP* WAIT_FOR_UPDATE_COMPLETE would take.
-- An effective one could block for ~150ms to north of 500ms, depending on the waveform mode of the waited on marker.
local function stub_mxc_wait_for_update_complete(fb, marker, us)
    return C.usleep(us or 2500)
end

-- Wait for completion of the updates sent in night mode that overlap this (native) region, and are still in progress.
function framebuffer:_waitForOverlaps(x, y, w, h)
    local in_progress = {}
    for _, upd in ipairs(self.night_updates) do
        if x < upd.x + upd.w and upd.x < x + w and y < upd.y + upd.h and upd.y < y + h then
            self.debug("refresh: wait for completion of overlapping marker", upd.marker)
            if self:mech_wait_update_complete(upd.marker) == -1 then
                local err = ffi.errno()
                self.debug("MXCFB_WAIT_FOR_UPDATE_COMPLETE ioctl failed:", ffi.string(C.strerror(err)))
            end
            if upd.marker == self.marker then
                self.dont_wait_for_marker = upd.marker
            end
        else
            table.insert(in_progress, upd)
        end
    end
    self.night_updates = in_progress
end

--[[ refresh functions ]]--

-- Kindle's MXCFB_SEND_UPDATE == 0x4048462e
-- Kobo's MXCFB_SEND_UPDATE == 0x4044462e
-- Pocketbook's MXCFB_SEND_UPDATE == 0x4040462e
-- Cervantes MXCFB_SEND_UPDATE == 0x4044462e
local function mxc_update(fb, ioc_cmd, ioc_data, is_flashing, waveform_mode, x, y, w, h, dither)
    local bb = fb.full_bb or fb.bb

    -- NOTE: If we're requesting hardware dithering on a partial update, make sure the rectangle is using
    --       coordinates aligned to the previous multiple of 8, and dimensions aligned to the next multiple of 8.
    --       Otherwise, some unlucky coordinates will play badly with the PxP's own alignment constraints,
    --       leading to a refresh where content appears to have moved a few pixels to the side...
    --       (Sidebar: this is probably a kernel issue, the EPDC driver is responsible for the alignment fixup,
    --       c.f., epdc_process_update @ drivers/video/fbdev/mxc/mxc_epdc_v2_fb.c on a Kobo Mk. 7 kernel...).
    -- And regardless of alignment constraints, make sure the rectangle is strictly bounded inside the screen.
    x, y, w, h = bb:getBoundedRect(x, y, w, h, dither and fb.dither_alignment_constraint or fb.alignment_constraint)
    -- The ioctl operates in the native rotation, so, make sure we rotate the rectangle as needed
    x, y, w, h = bb:getPhysicalRect(x, y, w, h)

    -- NOTE: Discard empty or bogus regions, as they might murder some kernels with extreme prejudice...
    -- (c.f., https://github.com/NiLuJe/FBInk/blob/5449a03d3be28823991b425cd20aa048d2d71845/fbink.c#L1755).
    -- We have practical experience of that with 1x1 pixel blocks on Kindle PW2 and KV,
    -- c.f., koreader/koreader#1299 and koreader/koreader#1486
    if w <= 1 or h <= 1 then
        fb.debug("discarding bogus refresh region, w:", w, "h:", h)
        return
    end

    -- Wake the EPDC up manually (don't ask me why this would make any sort of sense, it's simply what Nickel does on devices where we *can* do it...)
    -- NOTE: Technically, it makes a little more sense when you put it in context of *how* Nickel does that: it's not actually tied to the refresh or the wait there,
    --       but to *touch* input: on any registered *touch* input (physical buttons are exempt, for some reason), Nickel will forcibly awaken the EPDC,
    --       unless that was already done less than roughly 1.5s ago.
    --       Think of something like some properly implemented & tuned kernels with the interactive cpufreq governor that will boost on touch input, for instance.
    --       In practice, that still trips *very* close to the ioctl (but may not always come *before* a [wait -> refresh -> wait] sandwich;
    --       e.g., I mostly see it before the refresh on NXP & sunxi, but I mostly see it in front of everything on MTK).
    --       TL;DR: Because, on devices flagged !hasReliableMxcWaitFor, we were seeing deadlock issues with refreshes that aren't necessarily tied to input,
    --       (and for simplicity's sake), we simply unconditionally do this here as early possible.
    -- NOTE: This might be a gigantic red herring, and simply a case of the very few extra cpu cycles involved throwing off the race...
    if fb.mech_poweron then
        fb:mech_poweron()
    end

    w = w * fb.refresh_pixel_size

    -- NOTE: If we're trying to send a:
    --         * true FULL update,
    --         * GC16_FAST update (i.e., popping-up a menu),
    --       then wait for submission of previous marker first.
    -- NOTE: This is mainly used on Kindles
    local marker = fb.marker
    -- NOTE: Technically, we might not always want to wait for *exactly* the previous marker
    --       (we might actually want the one before that), but in the vast majority of cases, that's good enough,
    --       and saves us a lot of annoying and hard-to-get-right heuristics anyway ;).
    -- Make sure it's a valid marker, to avoid doing something stupid on our first update.
    -- Also make sure we haven't already waited on this marker ;).
    if fb.wait_for_submission_before
      and (is_flashing or fb:_isUIWaveFormMode(waveform_mode))
      and (marker ~= 0 and marker ~= fb.dont_wait_for_marker) then
        fb.debug("refresh: wait for submission of (previous) marker", marker)
        if fb:mech_wait_update_submission(marker) == -1 then
            local err = ffi.errno()
            fb.debug("MXCFB_WAIT_FOR_UPDATE_SUBMISSION ioctl failed:", ffi.string(C.strerror(err)))
        end
        -- NOTE: We don't set dont_wait_for_marker here,
        --       as we *do* want to chain wait_for_submission & wait_for_complete in some rare instances...
    end

    -- NOTE: If we're trying to send a:
    --         * REAGL update,
    --         * GC16 update (so far, the constant value for that one is universal),
    --         * Full-screen, flashing UI update,
    --       then wait for completion of previous marker first.
    -- Again, make sure the marker is valid, too.
    if (fb:_isREAGLWaveFormMode(waveform_mode)
      or waveform_mode == C.WAVEFORM_MODE_GC16
      or (is_flashing and fb:_isFlashUIWaveFormMode(waveform_mode) and fb:_isFullScreen(w, h)))
      and fb.mech_wait_update_complete
      and (marker ~= 0 and marker ~= fb.dont_wait_for_marker) then
        fb.debug("refresh: wait for completion of (previous) marker", marker)
        if fb:mech_wait_update_complete(marker) == -1 then
            local err = ffi.errno()
            fb.debug("MXCFB_WAIT_FOR_UPDATE_COMPLETE ioctl failed:", ffi.string(C.strerror(err)))
        end
    end

    -- NOTE: When an update overlaps one that's still in progress, the Kindle MTK driver redraws the overlap on its own,
    --       with AUTO for most waveform modes (c.f., hwtcon_core_create_collision_task).
    --       In night mode, that usually ends up as GCK16_PARTIAL, i.e., a flash of the changed pixels.
    if fb.night_mode and fb.night_updates then
        fb:_waitForOverlaps(x, y, w, h)
    end

    ioc_data.update_mode = is_flashing and C.UPDATE_MODE_FULL or C.UPDATE_MODE_PARTIAL
    ioc_data.waveform_mode = waveform_mode or C.WAVEFORM_MODE_GC16
    ioc_data.update_region.left = x
    ioc_data.update_region.top = y
    ioc_data.update_region.width = w
    ioc_data.update_region.height = h
    marker = fb:_get_next_marker()
    ioc_data.update_marker = marker

    -- Handle promotion to Kaleido waveform modes.
    -- We assume the dither flag is only set on image content, so we rely on that as our main trigger.
    -- REAGL (via partial) => GLRC16
    -- GC16  (via full)    => GCC16
    -- NOTE: That leaves ui & flashui alone, which suits us just fine in order not to affect and slow down the FM,
    --       while still making manual flashing refreshes via diagonal swipes automatically switch to CFA modes when relevant.
    --       For instance, anything based on a mosaic view (say, History), will refresh with ui/flashui on its own (so no CFA),
    --       but since it is a view flagged as `dithered`, a manual refresh *will* use GCC16 ;).
    if dither and fb.device:hasKaleidoWfm() and fb:isColorEnabled() then
        if fb:_isREAGLWaveFormMode(waveform_mode) then
            -- NOTE: If we wanted to be really fancy, we could check if fb is actually grayscale or not
            --       (e.g., lerp/nearest bb to 1x1 and see if r==g==b?).
            --       It's probably much much simpler to just set the dither flag when ReaderHighlight draws something, though ;).
            waveform_mode = fb.waveform_color_reagl
            ioc_data.waveform_mode = waveform_mode
        elseif fb:_isFullWaveFormMode(waveform_mode) then
            waveform_mode = fb.waveform_color
            ioc_data.waveform_mode = waveform_mode
        end

        -- Boost saturation for CFA modes
        if fb:_isKaleidoWaveFormMode(waveform_mode) then
            ioc_data.flags = bor(ioc_data.flags, fb.CFA_PROCESSING_FLAG)
        end
    end

    -- Handle night mode shenanigans
    if fb.night_mode then
        -- We're in nightmode!
        -- If the device can do HW inversion safely, and doesn't already handle setting the flag automatically, do that!
        if fb.device:canHWInvert() and not fb:getHWNightmode() and not fb.night_needs_sw_invert then
            ioc_data.flags = bor(ioc_data.flags, C.EPDC_FLAG_ENABLE_INVERSION)
        end

        -- Leave Kaleido waveform modes alone
        if not fb:_isKaleidoWaveFormMode(waveform_mode) then
            -- Enforce a nightmode-specific mode (usually, GC16), to limit ghosting, where appropriate (i.e., partial & flashes).
            -- There's nothing much we can do about crappy flashing behavior on some devices, though (c.f., base/#884),
            -- that's in the hands of the EPDC. Kindle PW2+ behave sanely, for instance, even when flashing on AUTO or GC16 ;).
            if fb:_isPartialWaveFormMode(waveform_mode) then
                waveform_mode = fb.waveform_night
                ioc_data.waveform_mode = waveform_mode
                -- And handle devices like the KOA2/PW4, where night is a REAGL waveform that needs to be FULL...
                if fb:_isNightREAGL() then
                    ioc_data.update_mode = C.UPDATE_MODE_FULL
                end
            elseif waveform_mode == C.WAVEFORM_MODE_GC16 or is_flashing then
                waveform_mode = fb.waveform_flashnight
                ioc_data.waveform_mode = waveform_mode
            elseif fb.color_nightmode and fb:_isUIWaveFormMode(waveform_mode) then
                -- GL16 isn't loaded when the driver is in night mode
                waveform_mode = fb.waveform_night
                ioc_data.waveform_mode = waveform_mode
            end
        end
    end

    -- Handle promotion to FULL for the specific waveform modes that require it...
    -- NOTE: We need to do this here, because we rely on the pre-promotion actual is_flashing in previous heuristics.
    if fb:_isREAGLWaveFormMode(waveform_mode) or fb:_isKaleidoWaveFormMode(waveform_mode) then
        -- NOTE: REAGL & Kaleido updates (almost) always need to be full.
        ioc_data.update_mode = C.UPDATE_MODE_FULL
    end

    -- Recap the actual details of the ioctl, vs. what UIManager asked for...
    fb.debug(string.format("mxc_update: %ux%u region @ (%u, %u) with marker %u (WFM: %u & UPD: %u)", w, h, x, y, marker, ioc_data.waveform_mode, ioc_data.update_mode))

    if C.ioctl(fb.fd, ioc_cmd, ioc_data) == -1 then
        local err = ffi.errno()
        fb.debug("MXCFB_SEND_UPDATE ioctl failed:", ffi.string(C.strerror(err)))
    end

    -- NOTE: No need to keep track of FULL updates, we wait for their completion right below.
    if fb.night_mode and fb.night_updates and ioc_data.update_mode == C.UPDATE_MODE_PARTIAL then
        table.insert(fb.night_updates, { marker = marker, x = x, y = y, w = w, h = h })
        if #fb.night_updates > 32 then
            -- This one is long done
            table.remove(fb.night_updates, 1)
        end
    end

    -- NOTE: We want to fence off FULL updates.
    --       Mainly to mimic stock readers, but also because there's a good reason to do it:
    --       forgoing that can yield slightly "jittery" looking screens when multiple flashes are shown on screen and not in sync.
    --       To achieve that, we could simply store this marker, and wait for it on the *next* refresh,
    --       ensuring the wait would potentially be shorter, or even null.
    --       In practice, we won't actually be busy for a bit after most (if not all) flashing refresh calls,
    --       so we can instead afford to wait for it right now, which *will* block for a while,
    --       but will save us an ioctl before the next refresh, something which, even if it didn't block at all,
    --       would possibly end up being more detrimental to latency/reactivity.
    if ioc_data.update_mode == C.UPDATE_MODE_FULL
      and fb.mech_wait_update_complete then
        fb.debug("refresh: wait for completion of marker", marker)
        if fb:mech_wait_update_complete(marker) == -1 then
            local err = ffi.errno()
            fb.debug("MXCFB_WAIT_FOR_UPDATE_COMPLETE ioctl failed:", ffi.string(C.strerror(err)))
        end
        -- And make sure we won't wait for it again, in case the next refresh trips one of our wait_for_*  heuristics ;).
        fb.dont_wait_for_marker = marker
    end

    -- NOTE: For PARTIAL, as long as they're not DU/A2, we'll instead just wait for the update's submission, if that's available.
    -- NOTE: This is mainly used on (MTK) Kobos.
    if fb.wait_for_submission_after
      and ioc_data.update_mode == C.UPDATE_MODE_PARTIAL
      and fb:_isNotFastWaveFormMode(waveform_mode)
      and (marker ~= 0 and marker ~= fb.dont_wait_for_marker) then
        fb.debug("refresh: wait for submission of marker", marker)
        if fb:mech_wait_update_submission(marker) == -1 then
            local err = ffi.errno()
            fb.debug("MXCFB_WAIT_FOR_UPDATE_SUBMISSION ioctl failed:", ffi.string(C.strerror(err)))
        end
    end

    -- NOTE: Jotting down some notes about the flickering of disappearing highlights on Kobo MTK:
    -- * Waiting for complete *before* Fast helps when we do HL -> UnHL -> UI
    -- * Waiting for complete *before* UI helps when we do HL -> UI (i.e., when we elide the UnHL)
    -- Both are... pretty bad for latency, though.
    -- * Waiting for submission *after* Fast doesn't help.
    -- * Waiting for complete *after* Fast helps everywhere, but obviously murders latency, too.
    -- FWIW, Nickel does (using AUTO everywhere): Complete -> HL -> Submission -> UI -> Complete -> UnHL -> Submission
    -- * Doing something similar with our usual DU + AUTO combos doesn't help.
    -- NOTE: Much like on lab126 MTK, bumping UIManager:yieldToEPDC to something along the lines of 175ms helps,
    --       but is also obviously not desirable latency-wise.
    --       Interestingly enough, lab126 devices are affected the *other* way around:
    --       they tend to optimize *out* the highlight, instead of having trouble dealing with the unhighlight...
    -- In a fun twist, the flickers are gone in night mode -_-".
    -- NOTE: This doesn't happen when CFA processing is disabled
    --       (at which point, it starts to look like lab126 MTK, where highlights are often optimized out...),
    --       so I guess this all comes from the CFA processing :/.
end

local function refresh_k51(fb, is_flashing, waveform_mode, x, y, w, h)
    -- only for Amazon's driver, try to mostly follow what the stock reader does...
    if waveform_mode == C.WAVEFORM_MODE_REAGL then
        -- If we're requesting WAVEFORM_MODE_REAGL, it's REAGL all around!
        fb.update_data.hist_bw_waveform_mode = waveform_mode
        fb.update_data.hist_gray_waveform_mode = waveform_mode
    else
        fb.update_data.hist_bw_waveform_mode = C.WAVEFORM_MODE_DU
        fb.update_data.hist_gray_waveform_mode = C.WAVEFORM_MODE_GC16_FAST
    end
    -- And we're only left with true full updates to special-case.
    if waveform_mode == C.WAVEFORM_MODE_GC16 then
        fb.update_data.hist_gray_waveform_mode = waveform_mode
    end

    -- NOTE: Enable the appropriate flag when requesting an any->2bit update.
    -- Since we mainly use DU for highlights, the color decimation quantization will effectively crush antialiasing on text,
    -- avoiding making the text look fuzzy during the refresh (it'll instead look blockier, because of the lack of AA).
    -- The higher density the screen is, the better this approach will look vs. fuzzy refresh artifacts ;).
    -- In the very few cases we use A2 (i.e., the keyboard), using FORCE_MONOCHROME would be actively harmful:
    -- we only highlight a border around the key, so we don't actually modify the glyph;
    -- since non-GC updates leave untouched pixels alone, we leave the glyph (and its AA!) alone.
    -- If we used FORCE_MONOCHROME, it would affect the whole rectangle, crushing the AA,
    -- and the A2 update would have to pick up the modified pixels, leading to worse results.
    if waveform_mode == C.WAVEFORM_MODE_DU then
        fb.update_data.flags = C.EPDC_FLAG_FORCE_MONOCHROME
    else
        fb.update_data.flags = 0
    end

    return mxc_update(fb, C.MXCFB_SEND_UPDATE, fb.update_data, is_flashing, waveform_mode, x, y, w, h)
end

local function refresh_zelda(fb, is_flashing, waveform_mode, x, y, w, h, dither)
    -- Only for Amazon's driver, try to mostly follow what the stock reader does...
    if waveform_mode == C.WAVEFORM_MODE_ZELDA_GLR16 or waveform_mode == C.WAVEFORM_MODE_ZELDA_GLD16 then
        -- If we're requesting WAVEFORM_MODE_ZELDA_GLR16, it's REAGL all around!
        fb.update_data.hist_bw_waveform_mode = waveform_mode
        fb.update_data.hist_gray_waveform_mode = waveform_mode
    else
        fb.update_data.hist_bw_waveform_mode = C.WAVEFORM_MODE_DU
        fb.update_data.hist_gray_waveform_mode = C.WAVEFORM_MODE_GC16 -- NOTE: GC16_FAST points to GC16
    end

    -- Did we request HW dithering on a device where it works?
    if dither and fb.device:canHWDither() then
        fb.update_data.dither_mode = C.EPDC_FLAG_USE_DITHERING_ORDERED
        if waveform_mode == C.WAVEFORM_MODE_ZELDA_A2 or waveform_mode == C.WAVEFORM_MODE_DU then
            fb.update_data.quant_bit = 1
        else
            fb.update_data.quant_bit = 7
        end
    else
        fb.update_data.dither_mode = C.EPDC_FLAG_USE_DITHERING_PASSTHROUGH
        fb.update_data.quant_bit = 0
    end
    -- Enable the REAGLD algo when requested
    if waveform_mode == C.WAVEFORM_MODE_ZELDA_GLD16 then
        fb.update_data.flags = C.EPDC_FLAG_USE_ZELDA_REGAL
    -- Enable the appropriate flag when requesting an any->2bit update, provided we're not dithering.
    elseif waveform_mode == C.WAVEFORM_MODE_DU and not dither then
        fb.update_data.flags = C.EPDC_FLAG_FORCE_MONOCHROME
    else
        fb.update_data.flags = 0
    end

    return mxc_update(fb, C.MXCFB_SEND_UPDATE_ZELDA, fb.update_data, is_flashing, waveform_mode, x, y, w, h, dither)
end

local function refresh_rex(fb, is_flashing, waveform_mode, x, y, w, h, dither)
    -- Only for Amazon's driver, try to mostly follow what the stock reader does...
    if waveform_mode == C.WAVEFORM_MODE_ZELDA_GLR16 or waveform_mode == C.WAVEFORM_MODE_ZELDA_GLD16 then
        -- If we're requesting WAVEFORM_MODE_ZELDA_GLR16, it's REAGL all around!
        fb.update_data.hist_bw_waveform_mode = waveform_mode
        fb.update_data.hist_gray_waveform_mode = waveform_mode
    else
        fb.update_data.hist_bw_waveform_mode = C.WAVEFORM_MODE_DU
        fb.update_data.hist_gray_waveform_mode = C.WAVEFORM_MODE_GC16 -- NOTE: GC16_FAST points to GC16
    end

    -- Did we request HW dithering on a device where it works?
    if dither and fb.device:canHWDither() then
        fb.update_data.dither_mode = C.EPDC_FLAG_USE_DITHERING_ORDERED
        if waveform_mode == C.WAVEFORM_MODE_ZELDA_A2 or waveform_mode == C.WAVEFORM_MODE_DU then
            fb.update_data.quant_bit = 1
        else
            fb.update_data.quant_bit = 7
        end
    else
        fb.update_data.dither_mode = C.EPDC_FLAG_USE_DITHERING_PASSTHROUGH
        fb.update_data.quant_bit = 0
    end
    -- Enable the REAGLD algo when requested
    if waveform_mode == C.WAVEFORM_MODE_ZELDA_GLD16 then
        fb.update_data.flags = C.EPDC_FLAG_USE_ZELDA_REGAL
    -- Enable the appropriate flag when requesting an any->2bit update, provided we're not dithering.
    elseif waveform_mode == C.WAVEFORM_MODE_DU and not dither then
        fb.update_data.flags = C.EPDC_FLAG_FORCE_MONOCHROME
    else
        fb.update_data.flags = 0
    end

    return mxc_update(fb, C.MXCFB_SEND_UPDATE_REX, fb.update_data, is_flashing, waveform_mode, x, y, w, h, dither)
end

-- Large dithered flashui refreshes on Kindle color panels use the CFA waveform modes (c.f., refresh_mtk),
-- large meaning at least this fraction of the screen.
local KINDLE_CFA_UI_MIN_AREA = 0.25

local function refresh_mtk(fb, is_flashing, waveform_mode, x, y, w, h, dither)
    -- On color panels, the framework may have switched the driver's night mode behind our back,
    -- and each mode only loads its own waveforms, so make sure it matches ours.
    if fb.setHWNightmode == fb._MTK_SetColorNightmode then
        fb:setHWNightmode(fb.night_mode)
    end

    -- On color panels, send large dithered flashui refreshes as full, so that mxc_update promotes them to GCC16,
    -- like dithered full refreshes (e.g., a page of covers in the FM, with "Flash when displaying covers").
    -- NOTE: Non-flashing ui refreshes are left alone: as REAGL, they'd become GLRC16 *full* updates,
    --       which visibly blink on every repaint (e.g., while selecting text on a page with a color highlight).
    if dither and is_flashing and fb.waveform_color and fb.device:hasKaleidoWfm() and fb:isColorEnabled()
      and waveform_mode == fb.waveform_flashui
      and w * h >= KINDLE_CFA_UI_MIN_AREA * fb:getWidth() * fb:getHeight() then
        waveform_mode = fb.waveform_full
    end

    -- Actually unused by the driver...
    if waveform_mode == C.MTK_WAVEFORM_MODE_GLR16 or waveform_mode == C.MTK_WAVEFORM_MODE_GLD16 then
        -- If we're requesting MTK_WAVEFORM_MODE_GLR16, it's REAGL all around!
        fb.update_data.hist_bw_waveform_mode = waveform_mode
        fb.update_data.hist_gray_waveform_mode = waveform_mode
    else
        fb.update_data.hist_bw_waveform_mode = C.MTK_WAVEFORM_MODE_DU
        fb.update_data.hist_gray_waveform_mode = C.MTK_WAVEFORM_MODE_GC16 -- NOTE: GC16_FAST points to GC16
    end

    -- On color panels, dithering partial updates causes artifacts.
    if dither and fb.device:hasColorScreen() and not is_flashing and not fb:_isREAGLWaveFormMode(waveform_mode) then
        dither = nil
    end

    -- Enable the appropriate flag when requesting an any->2bit update, provided we're not dithering.
    -- NOTE: See FBInk note about DITHER + MONOCHROME
    if waveform_mode == C.MTK_WAVEFORM_MODE_DU and not dither then
        fb.update_data.flags = C.EPDC_FLAG_FORCE_MONOCHROME
    else
        fb.update_data.flags = 0
    end

    -- Did we request HW dithering?
    -- NOTE: Not on color panels with color rendering enabled: there, the CFA pipeline already dithers on its own,
    --       so HW dithering is redundant at best, and removes color at worst:
    --       * On the Scribe Colorsoft (Linux 6.6), the MDP normally maps colors onto the color filter in hardware
    --         (RDMA1 -> EINK COLOR -> WROT1, then the CFA driver dithers that to 4-bit in software),
    --         but a dithering request (on a non-inverted update) reroutes it through RDMA1 -> DITHER0 -> WROT1 instead,
    --         which skips the color engine entirely, so the panel only ever gets luminance: everything turns gray,
    --         whatever the waveform mode.
    --       * On the Colorsoft (Linux 5.15), the software CFA mapping runs *before* the MDP, and already dithers to 4-bit
    --         (with a per-pixel color-info bit in the low bits). MDP Y4 dithering would just dither that output again
    --         for GCC16 (folding the color-info bit into the value it dithers), and its output is discarded for GLRC16,
    --         whose CFA REAGL pass (hwtcon_mdp_regal_handle) re-reads the undithered CFA output.
    --       We keep passing the dither hint to mxc_update, though, as that's what triggers the switch to CFA waveform modes.
    if dither and fb.device:canHWDither() and not (fb.device:hasColorScreen() and fb:isColorEnabled()) then
        fb.update_data.flags = bor(fb.update_data.flags, C.MTK_EPDC_FLAG_USE_DITHERING_Y4)
    end

    if fb.swipe_animations then
        -- The MTK Driver will crash if given a area smaller than the number of steps.
        -- If direction is L/R and w is smaller or if it is U/D and h is smaller
        -- Being as one genneraly will only want animations on a larger area, and I am too
        -- lazy to test for direction, disable animations when w or h is less than steps.
        -- Do not animate flashing refreshes: they must clean the panel.
        -- The driver doesn't support animations in night mode.
        if not is_flashing and not fb.color_nightmode and w >= fb.update_data.swipe_data.steps and h >= fb.update_data.swipe_data.steps then
            fb.update_data.flags = bor(fb.update_data.flags, C.MTK_EPDC_FLAG_ENABLE_SWIPE)
        end
        fb.swipe_animations = false
    end

    local ret = mxc_update(fb, C.MXCFB_SEND_UPDATE_MTK, fb.update_data, is_flashing, waveform_mode, x, y, w, h, dither)

    -- Highlights are reverted right after being refreshed (c.f., UIManager:yieldToEPDC),
    -- so make sure the driver is done reading the framebuffer before we let anyone touch it again.
    if fb.mech_wait_update_mdp and (waveform_mode == fb.waveform_fast or waveform_mode == fb.waveform_a2) then
        if fb:mech_wait_update_mdp(fb.marker) == -1 then
            local err = ffi.errno()
            fb.debug("MXCFB_WAIT_FOR_MDP_COMPLETION ioctl failed:", ffi.string(C.strerror(err)))
        end
    end

    return ret
end

-- Enable swipe animations. They will be reset at the next refresh.
function framebuffer:_MTK_SetSwipeAnimations(enabled)
    self.swipe_animations = enabled
end

-- Set the swipe animation direction. This is sticky
function framebuffer:_MTK_SetSwipeDirection(left)
    local swipe_direction = left and C.MTK_SWIPE_LEFT or C.MTK_SWIPE_RIGHT
    -- Account for KOReader rotation not matching the FB rotation with some bit trickery.
    -- Alternatively here is a LUT:
    -- local lut = { -- L R D U
    --                { 2,3,0,1},
    --                { 0,1,3,2},
    --                { 3,2,1,0},
    --                { 1,0,2,3}
    --             }
    -- swipe_direction = lut[self.cur_rotation_mode][swipe_direction]
    local rota = self.cur_rotation_mode
    if rota ~= self.DEVICE_ROTATED_UPRIGHT then
        if rota == self.DEVICE_ROTATED_UPSIDE_DOWN then
            swipe_direction = bxor(swipe_direction, 1)
        elseif bor(swipe_direction, 1) == bor(rota, 1) then
            swipe_direction = bxor(swipe_direction, 3)
        else
            swipe_direction = bxor(swipe_direction, 2)
        end
    end
    --self.debug("MTK Rota:", rota, "Swipe:", swipe_direction, "Comp:", swipe_direction)
    self.update_data.swipe_data.direction = swipe_direction
end

-- Don't let the driver silently upgrade to REAGL
function framebuffer:_MTK_ToggleFastMode(toggle)
    local flags = ffi.new("uint32_t[1]", bor(C.UPDATE_FLAGS_FAST_MODE, toggle and C.UPDATE_FLAGS_MODE_FAST_FLAG or 0))

    if C.ioctl(self.fd, C.MXCFB_SET_UPDATE_FLAGS_MTK, flags) == -1 then
        local err = ffi.errno()
        self.debug("MXCFB_SET_UPDATE_FLAGS_MTK ioctl failed:", ffi.string(C.strerror(err)))
    end
end

-- setHWNightmode for the 32bpp fb of color panels.
-- NOTE: Unlike GRAYSCALE_8BIT_INVERTED, GRAYSCALE_COLOR_NIGHTMODE doesn't invert anything: the driver expects content
--       that's already dark, and complains about EPDC_FLAG_ENABLE_INVERSION on color content, hence night_needs_sw_invert.
function framebuffer:_MTK_SetColorNightmode(toggle)
    local vinfo = self._vinfo
    local grayscale = toggle and GRAYSCALE_COLOR_NIGHTMODE or GRAYSCALE_COLOR
    local ret = C.ioctl(self.fd, C.FBIOGET_VSCREENINFO, vinfo)
    if ret == 0 and vinfo.grayscale ~= grayscale then
        -- NOTE: The driver waits for every pending update to complete before switching.
        vinfo.grayscale = grayscale
        ret = C.ioctl(self.fd, C.FBIOPUT_VSCREENINFO, vinfo)
    end
    if ret ~= 0 then
        -- Not fatal: when in day mode, the driver replaces the night waveform modes with their day versions.
        local err = ffi.errno()
        self.debug("Failed to set the grayscale flag to", grayscale, ffi.string(C.strerror(err)))
    end
    self.color_nightmode = toggle and ret == 0 or false
end

function framebuffer:_MTK_GetColorNightmode()
    return self.color_nightmode
end

local function refresh_kobo(fb, is_flashing, waveform_mode, x, y, w, h)
    -- Enable the appropriate flag when requesting a REAGLD waveform (WAVEFORM_MODE_REAGLD on the Aura)
    if waveform_mode == C.WAVEFORM_MODE_REAGLD then
        fb.update_data.flags = C.EPDC_FLAG_USE_AAD
    elseif waveform_mode == C.WAVEFORM_MODE_DU then
        -- As well as when requesting an any->2bit waveform
        fb.update_data.flags = C.EPDC_FLAG_FORCE_MONOCHROME
    else
        fb.update_data.flags = 0
    end

    return mxc_update(fb, C.MXCFB_SEND_UPDATE_V1_NTX, fb.update_data, is_flashing, waveform_mode, x, y, w, h)
end

local function refresh_kobo_mk7(fb, is_flashing, waveform_mode, x, y, w, h, dither)
    -- Did we request HW dithering?
    if dither then
        fb.update_data.dither_mode = C.EPDC_FLAG_USE_DITHERING_ORDERED
        if waveform_mode == C.WAVEFORM_MODE_A2 or waveform_mode == C.WAVEFORM_MODE_DU then
            fb.update_data.quant_bit = 1
        else
            fb.update_data.quant_bit = 7
        end
    else
        fb.update_data.dither_mode = C.EPDC_FLAG_USE_DITHERING_PASSTHROUGH
        fb.update_data.quant_bit = 0
    end
    -- Enable the appropriate flag when requesting an any->2bit update, provided we're not dithering.
    -- NOTE: As of right now (FW 4.9.x), WAVEFORM_MODE_GLD16 appears not to be used by Nickel,
    --       so we don't have to care about EPDC_FLAG_USE_REGAL
    -- NOTE: We barely ever actually request A2 updates anymore (on any platform, actually), but,
    --       on Mk. 7 specifically, we want to avoid stacking EPDC_FLAGs,
    --       because the kernel is buggy (c.f., https://github.com/NiLuJe/FBInk/blob/96a2cd6a93f5184c595c0e53a844fd883adfd75b/fbink.c#L2422-L2440).
    if waveform_mode == C.WAVEFORM_MODE_DU and not dither then
        fb.update_data.flags = C.EPDC_FLAG_FORCE_MONOCHROME
    else
        fb.update_data.flags = 0
    end

    return mxc_update(fb, C.MXCFB_SEND_UPDATE_V2, fb.update_data, is_flashing, waveform_mode, x, y, w, h, dither)
end

local function monza_time_ms(ts)
    C.clock_gettime(C.CLOCK_MONOTONIC, ts)
    return tonumber(ts.tv_sec) * 1000 + tonumber(ts.tv_nsec) / 1000000
end

local function refresh_kobo_mtk(fb, is_flashing, waveform_mode, x, y, w, h, dither)
    -- Rapid UI updates can leave overlapping text on the Libra Colour.
    -- Only wait during a burst, and skip markers already fenced by mxc_update.
    local ts = fb.monza_clock
    if ts and waveform_mode == fb.waveform_ui and fb.monza_last_refresh
        and fb.marker ~= 0 and fb.marker ~= fb.dont_wait_for_marker
        and monza_time_ms(ts) - fb.monza_last_refresh < 450 then
        fb:refreshWaitForLastImp()
    end

    -- Did we request HW dithering?
    if dither and fb.device:canHWDither() then
        fb.update_data.flags = bor(fb.update_data.flags, C.HWTCON_FLAG_USE_DITHERING)

        -- NOTE: We only use A2 for the virtual keyboard, and Nickel forgoes dithering in that context.
        if waveform_mode == C.HWTCON_WAVEFORM_MODE_DU then
            fb.update_data.dither_mode = C.HWTCON_FLAG_USE_DITHERING_Y8_Y1_S
        else
            fb.update_data.dither_mode = C.HWTCON_FLAG_USE_DITHERING_Y8_Y4_S
        end
    else
        fb.update_data.flags = 0
        fb.update_data.dither_mode = 0
    end

    --[[
    -- Disable CFA processing on A2/DU
    -- NOTE: Well, that leads to... interesting... results when used @ 32bpp...
    --       The driver seems to have trouble choosing the right working buffer,
    --       so you get to see a lot of weird crap ;).
    if waveform_mode == C.HWTCON_WAVEFORM_MODE_A2 or waveform_mode == C.HWTCON_WAVEFORM_MODE_DU then
        fb.update_data.flags = bor(fb.update_data.flags, C.HWTCON_FLAG_CFA_SKIP)
    end
    --]]

    local result = mxc_update(fb, C.HWTCON_SEND_UPDATE, fb.update_data, is_flashing, waveform_mode, x, y, w, h, dither)
    if ts then
        fb.monza_last_refresh = monza_time_ms(ts)
    end
    return result
end

local function refresh_pocketbook(fb, is_flashing, waveform_mode, x, y, w, h)
    -- TEMP_USE_AMBIENT, not that there was ever any other choice...
    fb.update_data.temp = C.TEMP_USE_AMBIENT
    -- Enable the appropriate flag when requesting a REAGLD waveform (EPDC_WFTYPE_AAD on PB631)
    if waveform_mode == C.EPDC_WFTYPE_AAD then
        fb.update_data.flags = C.EPDC_FLAG_USE_AAD
    elseif waveform_mode == C.WAVEFORM_MODE_DU then
        -- As well as when requesting an any->2bit waveform
        --- @note: Much like on rM, it appears faking 24°C instead of relying on ambient temp leads to lower latency
        fb.update_data.temp = 24
        fb.update_data.flags = C.EPDC_FLAG_FORCE_MONOCHROME
    else
        fb.update_data.flags = 0
    end

    return mxc_update(fb, C.MXCFB_SEND_UPDATE, fb.update_data, is_flashing, waveform_mode, x, y, w, h)
end

local function refresh_remarkable(fb, is_flashing, waveform_mode, x, y, w, h)
    if waveform_mode == C.WAVEFORM_MODE_DU then
       fb.update_data.temp = C.TEMP_USE_REMARKABLE
    else
       fb.update_data.temp = C.TEMP_USE_AMBIENT
    end
    return mxc_update(fb, C.MXCFB_SEND_UPDATE, fb.update_data, is_flashing, waveform_mode, x, y, w, h)
end

local function refresh_cervantes(fb, is_flashing, waveform_mode, x, y, w, h)
    if waveform_mode == C.WAVEFORM_MODE_DU then
        fb.update_data.flags = C.EPDC_FLAG_FORCE_MONOCHROME
    else
        fb.update_data.flags = 0
    end
    return mxc_update(fb, C.MXCFB_SEND_UPDATE, fb.update_data, is_flashing, waveform_mode, x, y, w, h)
end


local function refresh_bookeen(fb, is_flashing, waveform_mode, x, y, w, h)
    local bb = fb.full_bb or fb.bb
    -- Make sure the rectangle is strictly bounded inside the screen, then rotate it into
    -- the native rotation the ioctl operates in (c.f., mxc_update).
    x, y, w, h = bb:getBoundedRect(x, y, w, h, fb.alignment_constraint)
    x, y, w, h = bb:getPhysicalRect(x, y, w, h)

    if w <= 1 or h <= 1 then
        return
    end

    local mode = waveform_mode or C.EINK_GC16_MODE

    -- The update_region we pass is *ignored* unless EINK_RECTANGLE_MODE is set: the
    -- driver only copies our coordinates into the queue slot inside
    -- `if (mode & EINK_RECTANGLE_MODE)` (disp_eink.c:1965), and otherwise overwrites
    -- the slot rect with the whole panel (x 0..EINK_PANEL_H, y 0..EINK_PANEL_W).
    -- Every waveindex composer then walks that rect, so without this flag *every*
    -- refresh is a full-panel composite no matter how small the dirty region --
    -- 480k pixels of work to invert one keyboard key.
    --
    -- It also breaks partial refresh outright for A2, which is the one composer that
    -- iterates the rect directly instead of masking a full-frame walk
    -- (eink_a2_update_waveindex, disp_eink.c:1198 vs eink_gc16_update_waveindex's
    -- masked full walk at 1236): with the default rect it touches every pixel and
    -- copies new->old for all of them.
    --
    -- Worse, that default rect is *transposed* -- a vendor bug. EINK_PANEL_W/H are
    -- runtime globals assigned from the panel's width/height (disp_eink.c:2377-2378),
    -- and every composer strides `offset = row * EINK_PANEL_W + col`, i.e. W is the
    -- stride and H the row count (see eink_set_8bit_dithering's explicit
    -- `y<EINK_PANEL_H //600` / `x<EINK_PANEL_W //800` at 2072). But the default
    -- assignment sets x_end = EINK_PANEL_H and y_end = EINK_PANEL_W (1979/1981),
    -- swapping them. On an 800x600 panel the A2 composer then walks to offset
    -- 799*800+599 = 639799 in a frame_width*frame_height == 480000 byte vmalloc'd
    -- buffer: a 156 KB overrun of wav_form_index and wav_last_frame on every
    -- rect-less A2 update. Passing our own rect avoids that path entirely.
    --
    -- Our x/y are already in the driver's convention: getPhysicalRect returns
    -- native-orientation coordinates, and the struct's coordinate words land in
    -- coordinate[0..3] == x_start/x_end/y_start/y_end exactly as eink_dequeueBuffer
    -- reads them (disp_ioctl copies 8 longs; the struct is 8 words, so the layout
    -- lines up word-for-word).
    mode = bor(mode, C.EINK_RECTANGLE_MODE)

    local refarea = ffi.new("struct mxcfb_update_data_bookeen[1]")
    refarea[0].u0 = 0
    refarea[0].u1 = fb.fd
    refarea[0].u2 = mode
    refarea[0].update_region.x_start = x;
    refarea[0].update_region.x_end   = x + w;
    refarea[0].update_region.y_start = y;
    refarea[0].update_region.y_end   = y + h;

    local rv = C.ioctl(fb.disp_fd, C.DISP_CMD_EINK_UPDATE, refarea)
    if rv < 0 then
        local err = ffi.errno()
        -- -EAGAIN means eink_dequeueBuffer found no free slot (all NUM_BUFFER_SLOTS == 4
        -- are busy) and *silently dropped* this update: no queue entry, no waveform
        -- compose, and crucially update_status untouched. Two consequences:
        --
        --   * We must not fall through to the wait below on any other error either, since
        --     there is no update of ours to wait for and the flag may already be 0 (or
        --     stuck at 1 from someone else's work).
        --   * A dropped update is a *lost* refresh, not a deferred one. The driver never
        --     retries and KOReader's own bookkeeping assumes the ioctl took effect, so the
        --     panel keeps whatever was there -- e.g. a keyboard key left inverted. That is
        --     the visible half of the freeze even once the hang itself is fixed.
        --
        -- So wait for the panel to drain (bounded) and try once more. One retry is enough:
        -- a slot is freed by eink_FreeBuffer at the end of every eink_refresh_pwr_ctrl
        -- pass, so by the time update_status reads 0 the queue cannot still be full.
        if err == C.EAGAIN then
            fb.debug("DISP_CMD_EINK_UPDATE: all 4 driver slots busy, draining then retrying")
            if bookeen_mxc_wait_for_update_complete(fb) == 0 then
                rv = C.ioctl(fb.disp_fd, C.DISP_CMD_EINK_UPDATE, refarea)
            end
            if rv < 0 then
                fb.debug("DISP_CMD_EINK_UPDATE retry failed:",
                         ffi.string(C.strerror(ffi.errno())), "- dropping this refresh")
                return
            end
        else
            fb.debug("DISP_CMD_EINK_UPDATE ioctl failed:", ffi.string(C.strerror(err)))
            return
        end
    end

    if is_flashing then
        bookeen_mxc_wait_for_update_complete(fb)
    end

    return
end

--[[ framebuffer API ]]--

function framebuffer:refreshPartialImp(x, y, w, h, dither)
    self.debug("refresh: partial", x, y, w, h, dither)
    self:mech_refresh(false, self.waveform_partial, x, y, w, h, dither)
end

function framebuffer:refreshFlashPartialImp(x, y, w, h, dither)
    self.debug("refresh: partial w/ flash", x, y, w, h, dither)
    self:mech_refresh(true, self.waveform_partial, x, y, w, h, dither)
end

function framebuffer:refreshUIImp(x, y, w, h, dither)
    self.debug("refresh: ui-mode", x, y, w, h, dither)
    self:mech_refresh(false, self.waveform_ui, x, y, w, h, dither)
end

function framebuffer:refreshFlashUIImp(x, y, w, h, dither)
    self.debug("refresh: ui-mode w/ flash", x, y, w, h, dither)
    self:mech_refresh(true, self.waveform_flashui, x, y, w, h, dither)
end

function framebuffer:refreshFullImp(x, y, w, h, dither)
    self.debug("refresh: full", x, y, w, h, dither)
    self:mech_refresh(true, self.waveform_full, x, y, w, h, dither)
end

function framebuffer:refreshFastImp(x, y, w, h, dither)
    self.debug("refresh: fast", x, y, w, h, dither)
    self:mech_refresh(false, self.waveform_fast, x, y, w, h, dither)
end

function framebuffer:refreshA2Imp(x, y, w, h, dither)
    self.debug("refresh: A2", x, y, w, h, dither)
    self:mech_refresh(false, self.waveform_a2, x, y, w, h, dither)
end

function framebuffer:refreshWaitForLastImp()
    if self.mech_wait_update_complete and self.dont_wait_for_marker ~= self.marker then
        self.debug("refresh: waiting for previous update", self.marker)
        self:mech_wait_update_complete(self.marker)
        self.dont_wait_for_marker = self.marker
    end
end

-- Detect Allwinner boards. Those emulate mxcfb API in a custom driver (poorly).
function framebuffer:isB288(fb)
    require("ffi/mxcfb_pocketbook_h")
    -- On a real MXC driver, it returns -EINVAL
    return C.ioctl(self.fd, C.EPDC_GET_UPDATE_STATE, ffi.new("uint32_t[1]")) == 0
end

function framebuffer:init()
    framebuffer.parent.init(self)

    if self.device:isKindle() then
        require("ffi/mxcfb_kindle_h")

        self.mech_refresh = refresh_k51
        self.mech_wait_update_complete = kindle_pearl_mxc_wait_for_update_complete
        self.mech_wait_update_submission = kindle_mxc_wait_for_update_submission
        -- Kindles wait for submission of the *previous* marker
        self.wait_for_submission_before = true

        self.waveform_a2 = C.WAVEFORM_MODE_A2
        self.waveform_fast = C.WAVEFORM_MODE_DU
        self.waveform_ui = C.WAVEFORM_MODE_GC16_FAST
        self.waveform_flashui = self.waveform_ui
        self.waveform_full = C.WAVEFORM_MODE_GC16
        self.waveform_night = C.WAVEFORM_MODE_GC16
        self.waveform_flashnight = self.waveform_night
        self.night_is_reagl = false

        if self.device:isREAGL() then
            self.mech_wait_update_complete = kindle_carta_mxc_wait_for_update_complete
            self.waveform_fast = C.WAVEFORM_MODE_DU -- NOTE: DU, because A2 looks terrible on REAGL devices. Older devices/FW may be using AUTO in this instance.
            self.waveform_reagl = C.WAVEFORM_MODE_REAGL
            self.waveform_partial = self.waveform_reagl
            -- NOTE: GL16_INV is available since FW >= 5.6.x only, but it'll safely fall-back to AUTO on older FWs.
            --       Most people with those devices should be running at least FW 5.9.7 by now, though ;).
            self.waveform_night = C.WAVEFORM_MODE_GL16_INV
            self.waveform_flashnight = C.WAVEFORM_MODE_GC16
        else
            self.waveform_fast = C.WAVEFORM_MODE_DU -- NOTE: DU, because A2 looks terrible on the Touch, and ghosts horribly. Framework is actually using AUTO for UI feedback inverts.
            self.waveform_partial = C.WAVEFORM_MODE_GL16_FAST -- NOTE: Depending on FW, might instead be AUTO w/ hist_gray_waveform_mode set to GL16_FAST
        end

        -- NOTE: Devices on the Rex platform essentially use the same driver as the Zelda platform, they're just passing a slightly smaller mxcfb_update_data struct
        if self.device:isZelda() or self.device:isRex() then
            if self.device:isZelda() then
                self.mech_refresh = refresh_zelda
            else
                self.mech_refresh = refresh_rex
            end

            self.waveform_a2 = C.WAVEFORM_MODE_ZELDA_A2
            self.waveform_fast = C.WAVEFORM_MODE_DU
            self.waveform_ui = C.WAVEFORM_MODE_AUTO
            -- NOTE: Possibly to bypass the possibility that AUTO, even when FULL, might not flash (something which holds true for a number of devices, especially on small regions),
            --       Zelda explicitly requests GC16 when flashing an UI element that doesn't cover the full screen...
            --       And it resorts to AUTO when PARTIAL, because GC16_FAST is no more (it points to GC16).
            self.waveform_flashui = C.WAVEFORM_MODE_GC16
            self.waveform_reagl = C.WAVEFORM_MODE_ZELDA_GLR16
            self.waveform_partial = self.waveform_reagl
            -- NOTE: Because we can't have nice things, we have to account for devices that do not actuallly support the fancy inverted waveforms...
            if self.device:isNightModeChallenged() then
                self.waveform_night = C.WAVEFORM_MODE_ZELDA_GL16_INV -- NOTE: Currently points to the bog-standard GL16, but one can hope...
                self.waveform_flashnight = C.WAVEFORM_MODE_GC16
            else
                self.waveform_night = C.WAVEFORM_MODE_ZELDA_GLKW16
                self.night_is_reagl = true
                self.waveform_flashnight = C.WAVEFORM_MODE_ZELDA_GCK16
            end
        end

        -- NOTE: Despite the vastly different SoC, lab126 did the sane thing, and designed the new driver after the mxcfb API ;).
        if self.device:isMTK() then
            self.mech_refresh = refresh_mtk

            self.waveform_a2 = C.MTK_WAVEFORM_MODE_A2
            self.waveform_fast = C.MTK_WAVEFORM_MODE_DU
            self.waveform_ui = C.WAVEFORM_MODE_AUTO
            self.waveform_flashui = self.waveform_ui
            -- NOTE: AUTO is a poor fit for UI refreshes on color panels: there, the driver picks from
            --       color_day_mode_wf_mode_table, which only contains DU (only for pure black & white content) and GC16,
            --       so anything antialiased ends up as GC16_PARTIAL, i.e., a flash of every changed pixel.
            --       (The B&W day_mode_wf_mode_table has GL16 in the row where the color table has GC16.)
            --       Request the non-flashing GL16 explicitly instead. flashui keeps using AUTO.
            -- NOTE: GL16 isn't loaded when the driver itself is in night mode, so mxc_update uses waveform_night there.
            if self.device:hasColorScreen() then
                self.waveform_ui = C.MTK_WAVEFORM_MODE_GL16
            end
            self.waveform_reagl = C.MTK_WAVEFORM_MODE_GLR16
            self.waveform_partial = self.waveform_reagl
            -- NOTE: We switch to nightmode globally, via the grayscale vinfo fb flag,
            --       as the driver uses that to make a few nightmode-specific decisions:
            --         * Proper pattern color for the halftone grid
            --         * Automatic GCK16/GLKW16/DUNM waveform mode selection
            --         * Disable the silent REAGL updates in nightmode
            --         * Use the proper waveform mode during animated swipes
            --         * Make better decisions for AUTO in nightmode
            self.waveform_night = C.MTK_WAVEFORM_MODE_GLKW16
            self.night_is_reagl = true
            self.waveform_flashnight = C.MTK_WAVEFORM_MODE_GCK16
            self.setSwipeAnimations = self._MTK_SetSwipeAnimations
            self.setSwipeDirection = self._MTK_SetSwipeDirection

            -- Kaleido panels (Colorsoft, Scribe Colorsoft)
            -- NOTE: The driver runs its CFA processing on every update made from an RGB framebuffer
            --       (unless EPDC_FLAG_SKIP_CFA is set), but it will only ever use the CFA waveform modes when explicitly asked to:
            --       AUTO never picks them, and it doesn't detect color content by itself
            --       (that code is compiled out on the Colorsoft, and never called on the Scribe Colorsoft).
            --       It even complains in the kernel log when it gets GLR16 with CFA enabled ("GLRC16 should be used for color content").
            --       As on Kobo, these are only ever used *conditionally* (c.f., the dither flag in mxc_update).
            --       Unlike on Kobo, there's no extra CFA post-processing flag to set, so CFA_PROCESSING_FLAG stays at 0.
            -- NOTE: Older B&W MTK kernels may not know about these modes at all
            --       (the PW5 FW 5.14 headers this file is based on don't define them).
            if self.device:hasColorScreen() then
                self.waveform_color = C.MTK_WAVEFORM_MODE_GCC16
                self.waveform_color_reagl = C.MTK_WAVEFORM_MODE_GLRC16
            end

            -- On color panels, the fb is 32bpp, which the generic setHWNightmode doesn't handle.
            -- NOTE: Left in day mode, the driver replaces every night waveform mode we request with its day version.
            if self.device:hasColorScreen() and self.device:canModifyFBInfo() and self.fb_bpp == 32 then
                self.setHWNightmode = self._MTK_SetColorNightmode
                self.getHWNightmode = self._MTK_GetColorNightmode
                -- The frontend restores this on exit
                self.color_nightmode = self._vinfo.grayscale == GRAYSCALE_COLOR_NIGHTMODE
                self.night_needs_sw_invert = true
                self.night_updates = {}
                -- Send page turns as PARTIAL, so that the unchanged background is left alone,
                -- at the cost of more ghosting between full refreshes.
                self.night_is_reagl = false
            end
        end

        -- Keep our data structures around, and setup constants
        if self.mech_refresh == refresh_k51 then
            self.update_data = ffi.new("struct mxcfb_update_data")
            -- TEMP_USE_PAPYRUS on Touch/PW1, TEMP_USE_AUTO on PW2 (same value in both cases, 0x1001)
            self.update_data.temp = C.TEMP_USE_AUTO
        elseif self.mech_refresh == refresh_zelda then
            self.update_data = ffi.new("struct mxcfb_update_data_zelda")
            self.update_data.temp = C.TEMP_USE_AMBIENT
        elseif self.mech_refresh == refresh_rex then
            self.update_data = ffi.new("struct mxcfb_update_data_rex")
            self.update_data.temp = C.TEMP_USE_AMBIENT
        elseif self.mech_refresh == refresh_mtk then
            self.update_data = ffi.new("struct mxcfb_update_data_mtk")
            self.update_data.temp = C.TEMP_USE_AMBIENT
            -- The stock reader uses 12. valid values are 1 - 60
            self.update_data.swipe_data.steps = 12
        end
        if self.mech_wait_update_complete == kindle_pearl_mxc_wait_for_update_complete then
            self.marker_data = ffi.new("uint32_t[1]")
        elseif self.mech_wait_update_complete == kindle_carta_mxc_wait_for_update_complete then
            self.marker_data = ffi.new("struct mxcfb_update_marker_data")
            -- NOTE: 0 seems to be a fairly safe assumption for "we don't care about collisions".
            --       On a slightly related note, the EPDC_FLAG_TEST_COLLISION flag is for dry-run collision tests, never set it.
            self.marker_data.collision_test = 0
        end
        if self.mech_wait_update_submission == kindle_mxc_wait_for_update_submission then
            self.submission_data = ffi.new("uint32_t[1]")
        end
        -- NOTE: On color panels, the driver only reads the framebuffer a while after an update was submitted,
        --       in its own thread, with extra work around that read (cache maintenance, CFA color mapping)
        --       The 1 ms UIManager:yieldToEPDC isn't nearly enough, so the driver either reads the already reverted highlight,
        --       or a mix of both (striped, half-inverted icons).
        --       The driver has an ioctl to wait for exactly that, which we use after fast & A2 updates (c.f., refresh_mtk).
        if self.device:isMTK() and self.device:hasColorScreen() then
            self.mech_wait_update_mdp = kindle_mtk_wait_for_mdp_completion
            self.mdp_data = ffi.new("uint32_t[1]")
        end
    elseif self.device:isKobo() then
        require("ffi/mxcfb_kobo_h")

        self.mech_refresh = refresh_kobo
        self.mech_wait_update_complete = kobo_mxc_wait_for_update_complete

        self.waveform_a2 = C.WAVEFORM_MODE_A2
        self.waveform_fast = C.WAVEFORM_MODE_DU
        self.waveform_ui = C.WAVEFORM_MODE_AUTO
        self.waveform_flashui = self.waveform_ui
        self.waveform_full = C.WAVEFORM_MODE_GC16
        self.waveform_partial = C.WAVEFORM_MODE_AUTO
        self.waveform_night = C.WAVEFORM_MODE_GC16
        self.waveform_flashnight = self.waveform_night
        self.night_is_reagl = false

        if self.device:isREAGL() then
            self.waveform_reagl = C.WAVEFORM_MODE_REAGLD
            self.waveform_partial = self.waveform_reagl
            self.waveform_fast = C.WAVEFORM_MODE_DU -- Mainly menu HLs, compare to Kindle's use of AUTO or DU also in these instances ;).
        end

        -- NOTE: There's a fun twist to Mark 7 devices:
        --       They do use GLR16 update modes (i.e., REAGL), but they do NOT need/do the PARTIAL -> FULL trick...
        --       We handle that by NOT setting waveform_reagl (so _isREAGLWaveFormMode never matches), and just customizing waveform_partial.
        --       Nickel doesn't wait for completion of previous markers on those PARTIAL GLR16, so that's enough to keep our heuristics intact,
        --       while still doing the right thing everywhere ;).
        --       Turns out there's a good reason for that: the EPDC will fence REAGL updates internally (possibly via the PxP).
        --       This makes interaction between partial and other modes slightly finicky in practice in some corner-cases,
        --       (c.f., the SkimTo/Button widgets workaround where we batch a button's 'fast' highlight with the reader's 'partial',
        --       and then fence *that batch* manually to avoid the (REAGL) 'partial' being delayed by the button's 'fast' highlight).
        if self.device:isMk7() then
            self.mech_refresh = refresh_kobo_mk7
            if self.device:hasReliableMxcWaitFor() then
                self.mech_wait_update_complete = kobo_mk7_mxc_wait_for_update_complete
            else
                -- Funky variant that will do this in pairs, like Nickel itself...
                -- Spoiler alert: doesn't actually prevent timeouts.
                -- Which means this branch and imp is basically for show,
                -- as it'll be replaced by stub_mxc_wait_for_update_complete below...
                self.mech_wait_update_complete = kobo_mk7_unreliable_mxc_wait_for_update_complete
            end

            self.waveform_partial = C.WAVEFORM_MODE_REAGL
            self.waveform_fast = C.WAVEFORM_MODE_DU -- A2 is much more prone to artifacts on Mk. 7 than before, because everything's faster.
                                                    -- Nickel sometimes uses DU, but never w/ the MONOCHROME flag, so, do the same.
                                                    -- Plus, DU + MONOCHROME + INVERT is much more prone to the Mk. 7 EPDC bug where some/all
                                                    -- EPDC flags just randomly go bye-bye...
        end

        if self.device:hasEclipseWfm() then
            self.waveform_night = C.WAVEFORM_MODE_GLKW16
            self.waveform_flashnight = C.WAVEFORM_MODE_GCK16
        end

        -- If the (NXP) device has a sysfs knob to control the EPDC power, use it
        if lfs.attributes("/sys/class/graphics/fb0/power_state", "mode") ~= nil then
            -- Conditional, because it's only available on some of the later boards with NXP SoCs (ca., Mk. 9 & 10)...
            -- (Usually, those boards are flagged !hasReliableMxcWaitFor...)
            self.mech_poweron = kobo_nxp_wakeup_epdc
        end

        -- Do the right thing on MTK, which exposes fairly similar APIs.
        if self.device:isMTK() then
            self.mech_refresh = refresh_kobo_mtk
            if self.device.model == "Kobo_monza" then
                self.monza_clock = ffi.new("struct timespec")
            end
            self.mech_wait_update_complete = kobo_mtk_wait_for_update_complete
            self.mech_wait_update_submission = kobo_mtk_wait_for_update_submission
            -- Kobos wait for submission of the *just sent* marker
            self.wait_for_submission_after = true

            -- Regardless of dithering, there appears to be an off-by-one issue somewhere in the driver,
            -- so partial refreshes at exact coordinates will sometimes be cut-off one pixel short...
            -- That can obviously lead to leftover stale content visible on screen,
            -- so, just enforce larger refresh regions on our side...
            self.alignment_constraint = 16
            self.dither_alignment_constraint = 16

            self.waveform_a2 = C.HWTCON_WAVEFORM_MODE_A2
            self.waveform_fast = C.HWTCON_WAVEFORM_MODE_DU
            self.waveform_ui = C.HWTCON_WAVEFORM_MODE_AUTO
            self.waveform_flashui = self.waveform_ui
            self.waveform_full = C.HWTCON_WAVEFORM_MODE_GC16
            -- REAGL is *always* available
            self.waveform_reagl = C.HWTCON_WAVEFORM_MODE_GLR16
            self.waveform_partial = self.waveform_reagl
            -- Eclipse waveform modes are *always* available
            self.waveform_night = C.HWTCON_WAVEFORM_MODE_GLKW16
            self.waveform_flashnight = C.HWTCON_WAVEFORM_MODE_GCK16
            self.night_is_reagl = true
            -- Kaleido waveform modes are only ever used *conditionally*
            self.waveform_color = C.HWTCON_WAVEFORM_MODE_GCC16
            self.waveform_color_reagl = C.HWTCON_WAVEFORM_MODE_GLRC16

            self.mech_poweron = kobo_mtk_wakeup_epdc

            -- The Elipsa 2E was the first MTK device, and it does... a few things differently :/.
            if self.device.model == "Kobo_condor" then
                -- It doesn't use WAIT_FOR_UPDATE_SUBMISSION
                self.wait_for_submission_after = false
                -- It does *NOT* enforce FULL on REAGL updates
                self.waveform_reagl = nil
                self.night_is_reagl = false
                -- For some mysterious reason, Eclipse waveform modes are completely broken outside of 32bpp.
                -- (This is no longer a concern on later devices, as they no longer allow switching to 8bpp at all).
                if self.fb_bb ~= 32 then
                    -- Trust @katadelos and let AUTO figure it out (https://github.com/koreader/koreader-base/pull/1768)
                    self.waveform_night = C.HWTCON_WAVEFORM_MODE_AUTO
                    self.waveform_flashnight = C.HWTCON_WAVEFORM_MODE_AUTO
                end
            end

            -- NOTE: Can't use hasKaleidoWfm, it's set *after* we instantiate...
            if self.device:hasColorScreen() then
                if self:noCFAPostProcess() then
                    -- Just stomp the flag if the user wants to forgo post-processing
                    self.CFA_PROCESSING_FLAG = 0 -- Or C.HWTCON_FLAG_CFA_EINK_G1
                else
                    self.CFA_PROCESSING_FLAG = C.HWTCON_FLAG_CFA_EINK_G2
                end
            end
        end

        local bypass_wait_for = self:getMxcWaitForBypass()
        -- If the user (or a device cap check) requested bypassing the MXCFB_WAIT_FOR_UPDATE_COMPLETE ioctls, do so.
        if bypass_wait_for then
            -- The stub implementation just fakes this ioctl by sleeping for a tiny amount of time instead... :/.
            self.mech_wait_update_complete = stub_mxc_wait_for_update_complete
        end

        -- Keep our data structures around, and setup constants
        if self.mech_refresh == refresh_kobo then
            self.update_data = ffi.new("struct mxcfb_update_data_v1_ntx")
            self.update_data.alt_buffer_data.virt_addr = nil
            -- TEMP_USE_AMBIENT, not that there was ever any other choice on Kobo...
            self.update_data.temp = C.TEMP_USE_AMBIENT
        elseif self.mech_refresh == refresh_kobo_mk7 then
            self.update_data = ffi.new("struct mxcfb_update_data")
            -- TEMP_USE_AMBIENT, not that there was ever any other choice on Kobo...
            self.update_data.temp = C.TEMP_USE_AMBIENT
        elseif self.mech_refresh == refresh_kobo_mtk then
            self.update_data = ffi.new("struct hwtcon_update_data")
        end
        if self.mech_wait_update_complete == kobo_mxc_wait_for_update_complete or self.mech_wait_update_complete == kobo_mtk_wait_for_update_complete then
            self.marker_data = ffi.new("uint32_t[1]")
        elseif self.mech_wait_update_complete == kobo_mk7_mxc_wait_for_update_complete or self.mech_wait_update_complete == kobo_mk7_unreliable_mxc_wait_for_update_complete then
            self.marker_data = ffi.new("struct mxcfb_update_marker_data")
            -- NOTE: 0 seems to be a fairly safe assumption for "we don't care about collisions".
            --       On a slightly related note, the EPDC_FLAG_TEST_COLLISION flag is for dry-run collision tests, never set it.
            self.marker_data.collision_test = 0
        end
        if self.mech_wait_update_submission == kobo_mtk_wait_for_update_submission then
            self.submission_data = ffi.new("uint32_t[1]")
        end
    elseif self.device:isPocketBook() then
        require("ffi/mxcfb_pocketbook_h")

        self.mech_refresh = refresh_pocketbook
        self.mech_wait_update_complete = pocketbook_mxc_wait_for_update_complete

        self.waveform_a2 = C.WAVEFORM_MODE_A2
        self.wf_level_max = 3
        local level = self:getWaveformLevel()
        -- Level 0 is most conservative.
        -- This is what inkview does on all platforms.
        -- Slow (>150ms on B288 Carta).
        if level == 0 then
            self.waveform_fast = C.WAVEFORM_MODE_GC16
            self.waveform_partial = C.WAVEFORM_MODE_GC16
        elseif level == 1 then
            self.waveform_fast = C.WAVEFORM_MODE_DU
            self.waveform_partial = C.WAVEFORM_MODE_GC16
        elseif level == 2 then
            self.waveform_fast = C.WAVEFORM_MODE_DU
            self.waveform_partial = self:isB288() and C.WAVEFORM_MODE_GS16 or C.WAVEFORM_MODE_GC16
        -- Level 3 is most aggressive.
        -- Fast (>80ms on B288 Carta), but flickers and may be buggy.
        elseif level == 3 then
            self.waveform_fast = C.WAVEFORM_MODE_DU
            self.waveform_partial = C.WAVEFORM_MODE_GL16
        end

        self.waveform_ui = self.waveform_partial
        self.waveform_flashui = C.WAVEFORM_MODE_GC16
        self.waveform_full = C.WAVEFORM_MODE_GC16
        self.waveform_night = C.WAVEFORM_MODE_GC16
        self.waveform_flashnight = self.waveform_night
        self.night_is_reagl = false

        -- Keep our data structures around, and setup constants
        self.update_data = ffi.new("struct mxcfb_update_data")
        -- NOTE: We update temp at runtime on PB
        self.marker_data = ffi.new("struct mxcfb_update_marker_data")
        -- NOTE: 0 seems to be a fairly safe assumption for "we don't care about collisions".
        --       On a slightly related note, the EPDC_FLAG_TEST_COLLISION flag is for dry-run collision tests, never set it.
        self.marker_data.collision_test = 0
    elseif self.device:isRemarkable() then
        require("ffi/mxcfb_remarkable_h")

        self.mech_refresh = refresh_remarkable
        self.mech_wait_update_complete = remarkable_mxc_wait_for_update_complete

        self.waveform_a2 = C.WAVEFORM_MODE_A2
        self.waveform_fast = C.WAVEFORM_MODE_DU
        self.waveform_ui = C.WAVEFORM_MODE_GL16
        self.waveform_flashui = C.WAVEFORM_MODE_GC16
        self.waveform_full = C.WAVEFORM_MODE_GC16
        self.waveform_partial = C.WAVEFORM_MODE_GL16
        self.waveform_night = C.WAVEFORM_MODE_GC16
        self.waveform_flashnight = self.waveform_night
        self.night_is_reagl = false

        self.wf_level_max = 3
        local level = self:getWaveformLevel()
        -- The best quality but much slower refresh.
        if level == 0 then
            self.waveform_fast = C.WAVEFORM_MODE_GC16
            self.waveform_partial = C.WAVEFORM_MODE_GC16
        -- Good quality for contents while still having decently fast "fast" refresh mode without losing any color.
        elseif level == 1 then
            self.waveform_fast = C.WAVEFORM_MODE_GL16
            self.waveform_partial = C.WAVEFORM_MODE_GC16
        -- Level 2 was the setting before levels were introduced, fast refresh mode loses color on color-enabled devices.
        elseif level == 2 then
            self.waveform_fast = C.WAVEFORM_MODE_DU
            self.waveform_partial = C.WAVEFORM_MODE_GL16
        -- Fastest refresh, but more ghosting and artifacts, and color is lost on color-enabled devices.
        elseif level == 3 then
            self.waveform_fast = C.WAVEFORM_MODE_DU
            self.waveform_partial = C.WAVEFORM_MODE_DU
        end

        -- Keep our data structures around
        self.update_data = ffi.new("struct mxcfb_update_data")
        -- NOTE: We update temp at runtime on rM
        self.marker_data = ffi.new("struct mxcfb_update_marker_data")
        -- NOTE: 0 seems to be a fairly safe assumption for "we don't care about collisions".
        --       On a slightly related note, the EPDC_FLAG_TEST_COLLISION flag is for dry-run collision tests, never set it.
        self.marker_data.collision_test = 0
    elseif self.device:isCervantes() then
        require("ffi/mxcfb_cervantes_h")

        self.mech_refresh = refresh_cervantes
        self.mech_wait_update_complete = cervantes_mxc_wait_for_update_complete

        self.waveform_a2 = C.WAVEFORM_MODE_A2
        self.waveform_fast = C.WAVEFORM_MODE_DU
        self.waveform_ui = C.WAVEFORM_MODE_AUTO
        self.waveform_flashui = self.waveform_ui
        self.waveform_full = C.WAVEFORM_MODE_GC16
        self.waveform_partial = C.WAVEFORM_MODE_AUTO
        self.waveform_night = C.WAVEFORM_MODE_GC16
        self.waveform_flashnight = self.waveform_night
        self.night_is_reagl = false

        -- Keep our data structures around, and setup constants
        self.update_data = ffi.new("struct mxcfb_update_data")
        self.update_data.temp = C.TEMP_USE_AMBIENT
        self.marker_data = ffi.new("uint32_t[1]")
    elseif self.device:isBookeen() then
        require("ffi/mxcfb_bookeen_h")

        self.disp_fd = C.open("/dev/disp", C.O_RDWR)
        assert(self.disp_fd ~= -1, "cannot open display!")

        self.mech_refresh = refresh_bookeen
        self.mech_wait_update_complete = bookeen_mxc_wait_for_update_complete

        -- NOTE: refreshA2Imp postdates this port; without this, A2 updates would fall back
        --       to a full GC16 flash in refresh_bookeen.
        --
        -- We deliberately do *not* use EINK_A2_MODE here, even though it exists and the
        -- panel has an A2 waveform. The vendor driver auto-promotes it: when an
        -- EINK_A2_MODE (or EINK_SHORT_DU_MODE) update finishes and the slot queue has
        -- gone empty, eink_refresh_wav_form_1 arms internal_update_sem
        -- (disp_eink.c:1713) and internal_update_thread then msleep(300) and issues an
        -- unsolicited *full-screen EINK_GC16_MODE* flash behind our back
        -- (disp_eink.c:1783). The virtual keyboard is the only thing in KOReader that
        -- ever asks for "a2" (virtualkeyboard.lua:375), and it asks twice per keystroke
        -- via VirtualKey:invert -- so every single key tap queued a ~450-800ms
        -- full-panel GC16 flash ~300ms later, while onTapSelect's forceRePaint kept
        -- pushing more updates into a 4-slot queue. That is the freeze.
        --
        -- DU is the right primitive for key highlights anyway: it is the driver's fast
        -- mono mode, it is not subject to the auto-flush, and under
        -- AWF_WAVEFORM_SUPPORTED (which this BSP sets, disp_eink.h:7) A2 does not even
        -- get its own composer -- disp_eink.c:1546 routes it through
        -- eink_gc16_update_waveform_awf exactly like DU does.
        self.waveform_a2 = bor(C.EINK_DU_MODE, C.EINK_LOCAL_MODE)
        self.waveform_fast = C.EINK_DU_MODE
        self.waveform_ui = bor(C.EINK_GC16_MODE, C.EINK_LOCAL_MODE)
        self.waveform_flashui = C.EINK_GC16_MODE
        self.waveform_full = C.EINK_GC16_MODE
        self.waveform_partial = bor(C.EINK_GC16_MODE, C.EINK_LOCAL_MODE)
        self.waveform_night = C.EINK_GC16_MODE
        self.waveform_flashnight = self.waveform_night
        self.night_is_reagl = false

        -- NOTE: Unlike every other mxcfb target, we do *not* allocate update_data/marker_data here:
        --       mxcfb_bookeen_h defines neither struct. refresh_bookeen builds its own
        --       `struct mxcfb_update_data_bookeen`, and the vendor driver has no marker/collision
        --       mechanism at all (bookeen_mxc_wait_for_update_complete just polls).
    else
        error("unknown device type")
    end
end

return require("ffi/framebuffer_linux"):extend(framebuffer)
