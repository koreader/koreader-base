local ffi = require("ffi")
local bit = require("bit")
local C = ffi.C

local android = require("android")
require("ffi/posix_h")
require("ffi/linux_input_h")

local input = {
    -- to trigger refreshes for certain Android framework events:
    device = nil,
    -- NOPs
    open = function() end,
    close = function() end,
    closeAll = function() end,
    fakeTapInput = function() end,
    -- Tell front that we're a custom imp with no concept of paths/fd
    is_ffi = true,
    -- Value of ABS_MT_PRESSURE at full pressure (there's no evdev device to query for it)
    pressure_max = 4095,
}

local inputQueue = {}

-- SDL event codes we may want to reuse
local SDL_TEXTEDITING = 770
local SDL_TEXTINPUT = 771
local SDL_IME_DELETE = 16385
local SDL_IME_SELECTION = 16386
local SDL_IME_COMPOSITION_REGION = 16387
local SDL_IME_STATE = 16388

local function genInputTimeval(ts)
    local timev = { sec = 0, usec = 0 }
    if ts then
        -- If we've got one, trust the native event's timestamp, they're guaranteed to be in the CLOCK_MONOTONIC timebase.
        -- ns to µs
        -- NOTE: Unlike the Java APIs, this is in nanoseconds!
        --       c.f., https://developer.android.com/ndk/reference/group/input#amotionevent_geteventtime
        local us = ts / 1000
        -- TimeVal, how I miss thee...
        timev.sec = math.floor(tonumber(us / 1000000))
        timev.usec = tonumber(us % 1000000)
    else
        -- Otherwise, synthetize one in the same time scale.
        -- TimeVal probably ought to be in base...
        local timespec = ffi.new("struct timespec")
        C.clock_gettime(C.CLOCK_MONOTONIC, timespec)
        timev.sec = tonumber(timespec.tv_sec)
        -- ns to µs
        timev.usec = math.floor(tonumber(timespec.tv_nsec / 1000))
    end

    return timev
end

local function genEmuEvent(evtype, code, value, timev, ts)
    local ev = {
        type = tonumber(evtype),
        code = tonumber(code),
        value = tonumber(value) or value,
        time = timev or genInputTimeval(ts),
    }
    table.insert(inputQueue, ev)
end

local function genEmuTextEvent(text, timev, ts)
    local ev = {
        type = C.EV_SDL,
        code = SDL_TEXTINPUT,
        value = tostring(text),
        time = timev or genInputTimeval(ts),
    }
    table.insert(inputQueue, ev)
end

local function genEmuEditingEvent(payload, timev, ts)
    local ev = {
        type = C.EV_SDL,
        code = SDL_TEXTEDITING,
        value = tostring(payload),
        time = timev or genInputTimeval(ts),
    }
    table.insert(inputQueue, ev)
end

-- Keep track of all the active pointers in the current gesture.
-- *hash*, key is a pointer *id* (i.e., its slot number),
-- value is the pointer's tool type (c.f., getToolType) if it is currently down (e.g., in contact), false if it is up, or nil if inactive.
local pointers = {}

local TOOL_TYPE_MAP = {
    [android.lib.AMOTION_EVENT_TOOL_TYPE_STYLUS]  = 1, -- TOOL_TYPE_PEN
    [android.lib.AMOTION_EVENT_TOOL_TYPE_ERASER] = 2, -- TOOL_TYPE_ERASER
}

local function getToolType(event, index)
    local tool = android.lib.AMotionEvent_getToolType(event, index)
    return TOOL_TYPE_MAP[tool] or 0 -- TOOL_TYPE_FINGER
end

-- Android normalizes pressure to a float (nominally in [0, 1]), scale it to an integer in [1, pressure_max], like evdev.
-- NOTE: Never 0, as that means hovering on some evdev devices (c.f., Input.pressure_event in front).
local function getPressure(event, index, history_index)
    local pressure = history_index and android.lib.AMotionEvent_getHistoricalPressure(event, index, history_index)
                         or android.lib.AMotionEvent_getPressure(event, index)
    return math.max(1, math.min(input.pressure_max, math.floor(pressure * input.pressure_max + 0.5)))
end

local function genTouchDownEvent(event, slot, index)
    local x = android.lib.AMotionEvent_getX(event, index)
    local y = android.lib.AMotionEvent_getY(event, index)
    local tool = pointers[slot]
    local pressure = tool ~= 0 and getPressure(event, index)
    local timev = genInputTimeval(android.lib.AMotionEvent_getEventTime(event))
    genEmuEvent(C.EV_ABS, C.ABS_MT_SLOT, slot, timev)
    genEmuEvent(C.EV_ABS, C.ABS_MT_TOOL_TYPE, tool, timev)
    genEmuEvent(C.EV_ABS, C.ABS_MT_TRACKING_ID, slot, timev)
    genEmuEvent(C.EV_ABS, C.ABS_MT_POSITION_X, x, timev)
    genEmuEvent(C.EV_ABS, C.ABS_MT_POSITION_Y, y, timev)
    if pressure then
        genEmuEvent(C.EV_ABS, C.ABS_MT_PRESSURE, pressure, timev)
    end
    genEmuEvent(C.EV_SYN, C.SYN_REPORT, 0, timev)
end

local function genTouchUpEvent(event, slot, index)
    local x = android.lib.AMotionEvent_getX(event, index)
    local y = android.lib.AMotionEvent_getY(event, index)
    local timev = genInputTimeval(android.lib.AMotionEvent_getEventTime(event))
    genEmuEvent(C.EV_ABS, C.ABS_MT_SLOT, slot, timev)
    genEmuEvent(C.EV_ABS, C.ABS_MT_TRACKING_ID, -1, timev)
    genEmuEvent(C.EV_ABS, C.ABS_MT_POSITION_X, x, timev)
    genEmuEvent(C.EV_ABS, C.ABS_MT_POSITION_Y, y, timev)
    genEmuEvent(C.EV_SYN, C.SYN_REPORT, 0, timev)
end

local function genTouchMoveEvent(event, timev, slot, index, x, y, pressure)
    genEmuEvent(C.EV_ABS, C.ABS_MT_SLOT, slot, timev)
    genEmuEvent(C.EV_ABS, C.ABS_MT_POSITION_X, x, timev)
    genEmuEvent(C.EV_ABS, C.ABS_MT_POSITION_Y, y, timev)
    if pressure then
        genEmuEvent(C.EV_ABS, C.ABS_MT_PRESSURE, pressure, timev)
    end
end

local function genTouchMoveFrame(event, timev, pointer_count, history_index)
    for i = 0, pointer_count - 1 do
        local slot = android.lib.AMotionEvent_getPointerId(event, i)
        local tool = pointers[slot]
        if tool then
            -- NOTE: May return a float for events w/ subpixel precision.
            local x = history_index and android.lib.AMotionEvent_getHistoricalX(event, i, history_index)
                          or android.lib.AMotionEvent_getX(event, i)
            local y = history_index and android.lib.AMotionEvent_getHistoricalY(event, i, history_index)
                          or android.lib.AMotionEvent_getY(event, i)
            local pressure = tool ~= 0 and getPressure(event, i, history_index)
            genTouchMoveEvent(event, timev, slot, i, x, y, pressure)
        end
    end
end

local function genEndTouchEvent(event, timev)
    genEmuEvent(C.EV_SYN, C.SYN_REPORT, 0, timev)
end

local function genAndroidCancelEvent(event)
    local timev = genInputTimeval(android.lib.AMotionEvent_getEventTime(event))
    -- We piggyback on this EV_MSC code, because our EV_MSC handler already handles it via Device.input:resetState(),
    -- which is *exactly* what we want to happen ;).
    genEmuEvent(C.EV_MSC, C.APP_CMD_LOST_FOCUS, 42, timev)
end

-- NOTE: As far as AMotionEvent_getPointerId is concerned, keep in mind that while the id (e.g., slot) that it returns
--       is constant across a pointer's lifetime (i.e., a single gesture), its index *can* and *will* vary across events!
--       (As it's literally an index to the native MotionEvent array where the data is stored).
-- NOTE: The documentation is not always super clear on the fact that the data is always at index 0 for
--       AMOTION_EVENT_ACTION_DOWN & AMOTION_EVENT_ACTION_UP, so, use the source, Luke! c.f., TouchInputMapper::dispatchMotion @
-- https://android.googlesource.com/platform//frameworks/native/+/master/services/inputflinger/reader/mapper/TouchInputMapper.cpp
local function motionEventHandler(motion_event)
    if android.isTouchscreenIgnored() then
        return
    end

    local action = android.lib.AMotionEvent_getAction(motion_event)
    local flags = bit.band(action, C.AMOTION_EVENT_ACTION_MASK)
    if flags == C.AMOTION_EVENT_ACTION_DOWN then
        -- Happens on the *first* contact of a gesture (data is always at index 0),
        local slot = android.lib.AMotionEvent_getPointerId(motion_event, 0)
        pointers[slot] = getToolType(motion_event, 0)
        genTouchDownEvent(motion_event, slot, 0)
    elseif flags == C.AMOTION_EVENT_ACTION_POINTER_DOWN then
        local pointer_index = bit.rshift(
                                        bit.band(action, C.AMOTION_EVENT_ACTION_POINTER_INDEX_MASK),
                                        C.AMOTION_EVENT_ACTION_POINTER_INDEX_SHIFT)
        local slot = android.lib.AMotionEvent_getPointerId(motion_event, pointer_index)
        pointers[slot] = getToolType(motion_event, pointer_index)
        genTouchDownEvent(motion_event, slot, pointer_index)
    elseif flags == C.AMOTION_EVENT_ACTION_UP then
        -- Happens once the *last* contact of a gesture has been lifted (data is always at index 0)
        local slot = android.lib.AMotionEvent_getPointerId(motion_event, 0)
        pointers[slot] = false
        genTouchUpEvent(motion_event, slot, 0)
    elseif flags == C.AMOTION_EVENT_ACTION_POINTER_UP then
        local pointer_index = bit.rshift(
                                        bit.band(action, C.AMOTION_EVENT_ACTION_POINTER_INDEX_MASK),
                                        C.AMOTION_EVENT_ACTION_POINTER_INDEX_SHIFT)
        local slot = android.lib.AMotionEvent_getPointerId(motion_event, pointer_index)
        pointers[slot] = false
        genTouchUpEvent(motion_event, slot, pointer_index)
    elseif flags == C.AMOTION_EVENT_ACTION_MOVE then
        -- This effectively gives us the size of the current MotionEvent array...
        local pointer_count = tonumber(android.lib.AMotionEvent_getPointerCount(motion_event))

        -- Useful for frequent events like drawing
        local history = tonumber(android.lib.AMotionEvent_getHistorySize(motion_event))
        for h = 0, history - 1 do
            local htimev = genInputTimeval(android.lib.AMotionEvent_getHistoricalEventTime(motion_event, h))
            genTouchMoveFrame(motion_event, htimev, pointer_count, h)
            genEndTouchEvent(motion_event, htimev)
        end

        -- There may be multiple pointers involved, only request the ts once
        local timev = genInputTimeval(android.lib.AMotionEvent_getEventTime(motion_event))
        genTouchMoveFrame(motion_event, timev, pointer_count)
        genEndTouchEvent(motion_event, timev)
    elseif flags == C.AMOTION_EVENT_ACTION_CANCEL then
        -- Invalidate the pointers, and push a custom event to notify front to do the same.
        -- NOTE: We preserve the actual table object to avoid garbage churn,
        --       as we're liable to see a similar amount of slots show up again later.
        for slot, _ in pairs(pointers) do
            pointers[slot] = nil
        end
        genAndroidCancelEvent(motion_event)
    end
end

local function keyEventHandler(key_event)
    local code = android.lib.AKeyEvent_getKeyCode(key_event)
    local action = android.lib.AKeyEvent_getAction(key_event)
    if code == C.AKEYCODE_VOLUME_UP
    or code == C.AKEYCODE_VOLUME_DOWN then
        if android.getVolumeKeysIgnored() then
            return 0 -- event not consumed
        end
    elseif code == C.AKEYCODE_MEDIA_PLAY_PAUSE
        or code == C.AKEYCODE_MEDIA_PLAY
        or code == C.AKEYCODE_MEDIA_PAUSE
        or code == C.AKEYCODE_MEDIA_STOP
        or code == C.AKEYCODE_MEDIA_NEXT
        or code == C.AKEYCODE_MEDIA_PREVIOUS
        or code == C.AKEYCODE_MEDIA_REWIND
        or code == C.AKEYCODE_MEDIA_FAST_FORWARD
        or code == C.AKEYCODE_HEADSETHOOK
        or code == C.AKEYCODE_POWER -- Normally third-party apps can't intercept the power button, but the Tolino Shine 3 (firmware 16.2.0) delivers it anyway.
    then
        return 0 -- event not consumed
    elseif code == C.AKEYCODE_MUTE
    or code == C.AKEYCODE_VOLUME_MUTE then
        if android.getVolumeKeysIgnored() then
            return 0
        else
            return 1
        end
    end
    if code == C.AKEYCODE_BACK and android.isBackButtonIgnored() then
        return 1
    end
    if action == C.AKEY_EVENT_ACTION_DOWN then
        genEmuEvent(C.EV_KEY, code, 1, nil, android.lib.AKeyEvent_getEventTime(key_event))
    elseif action == C.AKEY_EVENT_ACTION_UP then
        genEmuEvent(C.EV_KEY, code, 0, nil, android.lib.AKeyEvent_getEventTime(key_event))
    end
    return 1 -- event consumed
end

local function commandHandler(code, value)
    genEmuEvent(C.EV_MSC, code, value)
end

function input.waitForEvent(sec, usec)
    -- TimeVal's :tomsecs if we were passed one to begin with, otherwise, -1 => block
    local timeout = sec and math.floor(sec * 1000000 + usec + 0.5) / 1000 or -1

    -- Reset the queue
    inputQueue = {}

    -- Will point to the the raw fd number
    local fd     = ffi.new("int[1]")
    -- Will point to the poll events
    local events = ffi.new("int[1]")
    -- Will point to the data passed at addFd/attachLooper time, c.f., the android_poll_source struct definition.
    -- NOTE: Its id field is mostly redundant, as ALooper already returns the ident.
    --       And its process function can be used as a weird delayed callback mechanism, but ALooper already has native callback handling :?.
    --       TL;DR: We don't actually use it here.
    local source = ffi.new("struct android_poll_source*[1]")
    -- NOTE: Much like the C backend, we only process a *single* fd per waitForEvent iteration.
    --       Although, in the Android case, things are a bit more complex, because this is a wrapper around epoll:
    --       the backend actually accumulates every poll event in a single (inner) iteration, and enqueues those in a list.
    --       That list is what the public function processes, and it processes it item by item, returning one item per call.
    --       c.f., https://android.googlesource.com/platform/system/core/+/refs/heads/master/libutils/Looper.cpp
    -- NOTE: We don't use callbacks, so pollOnce is good enough for us, no need to resort to pollAll :).
    local poll_state = android.lib.ALooper_pollOnce(timeout, fd, events, ffi.cast("void**", source))
    if poll_state >= 0 then
        android.LOGI("pollOnce returned, fd:" .. tostring(fd[0]) .. ", events: " .. tostring(events[0]) .. ", source: " .. tostring(source[0]))
        -- NOTE: Since we actually want to process this in Lua-land (i.e., here), and not in C-land,
        --       we do *NOT* make use of the weird delayed callback mechanism afforded by the android_poll_source struct
        --       we pass as the data pointer to ALooper in the glue code when registering a polling source.
        --       Instead, we do everything here, which is why this may look eerily like the C functions
        --       process_cmd & process_input in the glue code.
        --       Sidebar: if you *actually* need to process stuff in C-land ASAP, use ALooper's native callback system.
        if poll_state == C.LOOPER_ID_MAIN then
            -- e.g., source[0].process(android.app, source[0]) where process would point to process_cmd
            local cmd = android.glue.android_app_read_cmd(android.app)
            while cmd ~= -1 do
                android.glue.android_app_pre_exec_cmd(android.app, cmd)
                commandHandler(cmd, 1)
                android.glue.android_app_post_exec_cmd(android.app, cmd)

                -- Should return -1 (EAGAIN) when we've drained the pipe
                cmd = android.glue.android_app_read_cmd(android.app)
            end
        elseif poll_state == C.LOOPER_ID_INPUT then
            -- e.g., source[0].process(android.app, source[0]) where process would point to process_input
            local event = ffi.new("AInputEvent*[1]")
            while android.lib.AInputQueue_getEvent(android.app.inputQueue, event) >= 0 do
                if android.lib.AInputQueue_preDispatchEvent(android.app.inputQueue, event[0]) == 0 then
                    local event_type = android.lib.AInputEvent_getType(event[0])
                    local handled = 1
                    if event_type == C.AINPUT_EVENT_TYPE_MOTION then
                        motionEventHandler(event[0])
                    elseif event_type == C.AINPUT_EVENT_TYPE_KEY then
                        handled = keyEventHandler(event[0])
                    end
                    android.lib.AInputQueue_finishEvent(android.app.inputQueue, event[0], handled)
                end
            end
        elseif poll_state == C.LOOPER_ID_USER then
            local message = ffi.new("unsigned char [4]")
            -- Similarly, read will return -1 (EAGAIN) when we've drained the pipe
            while C.read(fd[0], message, 4) == 4 do
                android.LOGI("Received user message" .. tostring(message[0]))
                if message[0] == C.AEVENT_POWER_CONNECTED then
                    commandHandler(C.AEVENT_POWER_CONNECTED, 0)
                elseif message[0] == C.AEVENT_POWER_DISCONNECTED then
                    commandHandler(C.AEVENT_POWER_DISCONNECTED, 0)
                elseif message[0] == C.AEVENT_DOWNLOAD_COMPLETE then
                    commandHandler(C.AEVENT_DOWNLOAD_COMPLETE, 0)
                elseif message[0] == C.AEVENT_TEXT_INPUT then
                    -- Dequeue any text committed via the IME bridge in MainActivity
                    local text = android.dequeueCommittedText()
android.LOGI("Dequeued committed text: " .. tostring(text))
                    if text and #text > 0 then
                        -- Forward as a UI TextInput event
                        genEmuTextEvent(text)
                    end
                elseif message[0] == C.AEVENT_IME_COMPOSITION then
                    -- Dequeue composing/preedit payload emitted by MainActivity
                    local payload = android.dequeueComposingText()
android.LOGI("Dequeued IME composition: " .. tostring(payload))
                    if payload and #payload > 0 then
                        genEmuEditingEvent(payload)
                    end
                elseif message[0] == C.AEVENT_IME_DELETE then
                    -- Dequeue IME deleteSurroundingText request (format: "<before>\t<after>")
                    local payload = android.dequeueImeDelete()
android.LOGI("Dequeued IME delete: " .. tostring(payload))
                    if payload and #payload > 0 then
                        genEmuEvent(C.EV_SDL, SDL_IME_DELETE, payload)
                    end
                elseif message[0] == C.AEVENT_IME_SELECTION then
                    -- Dequeue IME setSelection request (format: "<start>\t<end>")
                    local payload = android.dequeueImeSelection()
android.LOGI("Dequeued IME selection: " .. tostring(payload))
                    if payload and #payload > 0 then
                        genEmuEvent(C.EV_SDL, SDL_IME_SELECTION, payload)
                    end
                elseif message[0] == C.AEVENT_IME_COMPOSITION_REGION then
                    -- Dequeue IME setComposingRegion request (format: "<start>\t<end>")
                    local payload = android.dequeueImeComposingRegion()
android.LOGI("Dequeued IME composition region: " .. tostring(payload))
                    if payload and #payload > 0 then
                        genEmuEvent(C.EV_SDL, SDL_IME_COMPOSITION_REGION, payload)
                    end
                elseif message[0] == C.AEVENT_IME_STATE then
                    local payload = android.dequeueTextInputState()
android.LOGI("Dequeued IME state: " .. tostring(payload))
                    if payload and #payload > 0 then
                        genEmuEvent(C.EV_SDL, SDL_IME_STATE, payload)
                    end
                end
            end
        end
        if android.app.destroyRequested ~= 0 then
            android.LOGI("Engine thread destroy requested!")
            -- Do nothing, if this is set, we've already pushed an APP_CMD_DESTROY event that'll get handled in front.
        end
    elseif poll_state == C.ALOOPER_POLL_TIMEOUT then
        return false, C.ETIME
    elseif poll_state == C.ALOOPER_POLL_ERROR then
        android.LOGE("Encountered a polling error!")
        return
    end
    -- NOTE: We never set callbacks, and we never call wake, so no need to check for ALOOPER_POLL_CALLBACK & ALOOPER_POLL_WAKE

    if #inputQueue > 0 then
        -- We generated some actionable events
        return true, inputQueue
    else
        -- poll returned early, but without an event we actually use.
        -- Back to Input:waitEvent to recompute the timeout
        return false, C.EINTR
    end
end

return input
