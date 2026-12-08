--[[
POSIX symbol bridge for Windows builds.

frontend/ui/time.lua, frontend/device/generic/device.lua and friends reach
POSIX entry points through `ffi.C`. On Linux that works because LuaJIT's
default handle chain ends in libc. On Windows the default chain only covers
the executable, lua51.dll, ucrtbase.dll, kernel32.dll, user32.dll and
gdi32.dll, so almost nothing declared by `ffi/posix_h.lua` resolves and the
first user blows up with

    cannot resolve symbol 'clock_gettime'

`platform/win32/posix-shim.c` builds a DLL that exports the POSIX names
(aliased over `shim_*` internals through a module definition file). The few
remaining names live in real system libraries. This module installs a proxy
in place of `ffi.C` that searches, in order:

    libs/posix-shim.dll   the shim itself (must win: it owns the fd table)
    ws2_32                socket helpers we do not wrap
    ucrtbase              the CRT everything else in the tree allocates from
    shell32               path helpers
    msvcrt                legacy CRT entry points, last resort only
    the original ffi.C    LuaJIT's default handle chain

The position of `ucrtbase` right after the shim is load-bearing. `msvcrt.dll`
is the *legacy* CRT: it exports `malloc`, `free`, `strdup`, `getenv` and
friends, but its heap is completely separate from the one in `ucrtbase.dll`.
LuaJIT's own default handle chain ends in `ucrtbase.dll`, so any name we let
`msvcrt` claim first gets silently re-pointed at the wrong heap. That is a
guaranteed `STATUS_HEAP_CORRUPTION` (0xC0000374) as soon as one library's
allocation is released by the other, which is exactly what `blitbuffer.lua`
does: `Png.decodeFromFile` hands out a pointer from `liblodepng.dll`'s
`malloc` (ucrtbase), `setAllocated(1)` marks it owned, and `bb:free()` runs
`C.free(self.data)`. With `msvcrt` ahead of `ucrtbase` that was
`msvcrt!free` on a ucrtbase pointer and boot died inside `setWindowIcon`.

Notes on the two hazards this is designed around:

* `CLibrary.__index` never returns nil. It raises `missing declaration for
  symbol 'x'` when the name was never `ffi.cdef`'d, and `cannot resolve
  symbol 'x': ...` when it was declared but the library does not export it.
  Only the second one means "try the next library"; the first must be
  re-raised so undeclared names keep stock semantics.
* Constants declared with `static const` live in LuaJIT's declaration table,
  not in a DLL, so any handle answers them and they need no special casing.
  But `ffi.cdef` calls made *after* the swap land on the original object, so
  we keep it around as the last fallback instead of dropping it.
--]]

local ffi = require("ffi")

if ffi.os ~= "Windows" then
    return
end

-- Capture the stock object *before* installing the proxy. A proxy whose
-- fallback read the global `ffi.C` would index itself forever.
local realC = ffi.C

local NODECL = "missing declaration for symbol"

local function is_nodecl(err)
    return type(err) == "string" and err:find(NODECL, 1, true) ~= nil
end

-- Libraries we can live without: if the shim has not been staged, or a
-- system DLL is missing, we just skip it and keep booting.
local function tryload(name)
    local ok, lib = pcall(ffi.load, name)
    if ok then
        return lib
    end
    return nil
end

local handles = {}
local function add(lib, label)
    if lib then
        table.insert(handles, { lib = lib, label = label })
    end
end

add(tryload("posix-shim"), "posix-shim")
add(tryload("ws2_32"), "ws2_32")
add(tryload("ucrtbase"), "ucrtbase")
add(tryload("shell32"), "shell32")
add(tryload("shlwapi"), "shlwapi")
add(tryload("msvcrt"), "msvcrt")

local C = {}
setmetatable(C, {
    __index = function(_, sym)
        local nodecl
        for _, h in ipairs(handles) do
            local ok, val = pcall(function() return h.lib[sym] end)
            if ok then
                rawset(C, sym, val)
                return val
            end
            -- `sym` is never declared: no library can help, keep the stock error.
            if is_nodecl(val) then
                nodecl = true
                break
            end
        end
        if not nodecl then
            local ok, val = pcall(function() return realC[sym] end)
            if ok then
                rawset(C, sym, val)
                return val
            end
            if val:find(NODECL, 1, true) then
                nodecl = true
            end
        end
        if nodecl then
            -- Re-raise through the original object so the message and the
            -- error level match an unpatched LuaJIT.
            return realC[sym]
        end
        error("cannot resolve symbol '" .. sym .. "' from any POSIX bridge library", 2)
    end,
})

rawset(ffi, "C", C)
