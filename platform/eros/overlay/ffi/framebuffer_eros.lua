--[[
Framebuffer for the eros e-ink driver (/dev/fb0: 1200x825, 8-bit grey, see
docs/eink-driver.md in the eros repository).

All the work is KOReader's own: ffi/framebuffer_linux.lua maps the framebuffer and
ffi/framebuffer_mxcfb.lua sends the updates. The eros driver keeps the three calls of
the stock PocketBook driver, and they are exactly the ones KOReader's old PocketBook
code path uses (refresh_pocketbook, pocketbook_mxc_wait_for_update_complete,
isB288). This file only gets framebuffer_mxcfb to take that path without the device
calling itself a PocketBook, and adds a second way of sending updates.

Two ways to send an update, chosen with `update_api` (the launcher passes EROS_FB):

  "mxcfb"   (default) the stock calls, through KOReader's mxc_update. Behaves like
            KOReader did on a PocketBook before InkView: a flashing update waits for
            itself to finish, a GC16 update first waits for the one before it.
  "native"  the driver's own EROS_IOC_UPDATE. Nothing ever waits: the driver starts
            idle pixels on the next panel frame and re-targets busy ones itself, so
            a tap is answered while the previous page is still settling. Not the
            default until the driver has been seen drawing on the device.

The first update after start is always sent as a full flashing GC16 of the whole
screen, whatever was asked for: the driver assumes a white panel at boot and says the
first update should drive every pixel.
--]]

local ffi = require("ffi")
local C = ffi.C

require("ffi/posix_h")
require("ffi/eros_eink_h")

local function yes() return true end

-- <errno.h>, Linux; not in ffi/posix_h.lua.
local EBUSY = 16

local framebuffer = {
    update_api = "mxcfb",
    -- Longest we wait for the panel when something asks us to (ms).
    wait_timeout_ms = 5000,
    _eros_first_update = true,
    _eros_req = nil,
    _eros_wait = nil,
}

-- Stock waveform ids (what the mxcfb code path hands us) to the driver's own modes.
-- The same table the driver uses for the stock calls (docs/eink-driver.md, section 3).
local native_waveform = {
    [1] = C.EROS_WF_DU,
    [2] = C.EROS_WF_GC16,
    [3] = C.EROS_WF_GC16,   -- GC4
    [4] = C.EROS_WF_A2,
    [5] = C.EROS_WF_GL16,
    [6] = C.EROS_WF_DU,     -- A2IN
    [7] = C.EROS_WF_DU,     -- A2OUT
    [8] = C.EROS_WF_DU4,
    [13] = C.EROS_WF_GL16,
    [14] = C.EROS_WF_GC16,  -- GS16
}

local function eros_wait(fb, marker)
    fb._eros_wait.marker = marker
    fb._eros_wait.timeout_ms = fb.wait_timeout_ms
    return C.ioctl(fb.fd, C.EROS_IOC_WAIT, fb._eros_wait)
end

local fast_text = os.getenv("EROS_FAST_TEXT") == "1"

local function refresh_native(fb, is_flashing, waveform_mode, x, y, w, h)
    local bb = fb.full_bb or fb.bb
    x, y, w, h = bb:getBoundedRect(x, y, w, h)
    x, y, w, h = bb:getPhysicalRect(x, y, w, h)
    if w <= 1 or h <= 1 then
        fb.debug("discarding bogus refresh region, w:", w, "h:", h)
        return
    end

    local wf = native_waveform[tonumber(waveform_mode or 2)] or C.EROS_WF_GC16
    local flags = 0
    if is_flashing then
        flags = C.EROS_UPD_FULL
    elseif wf == C.EROS_WF_GC16 and fast_text then
        -- Black/white changes go the quick way, pixel by pixel. Quicker, but text
        -- drawn with DU ghosts visibly (seen on the device 2026-12-08), so only
        -- with EROS_FAST_TEXT=1.
        flags = C.EROS_UPD_AUTO_FAST
    end

    local req = fb._eros_req
    req.x, req.y, req.width, req.height = x, y, w, h
    req.waveform = wf
    req.flags = flags
    req.marker = fb:_get_next_marker()
    req.reserved = 0
    fb.debug(string.format("eros update: %ux%u @ (%u, %u) marker %u waveform %u flags %u",
        w, h, x, y, req.marker, wf, flags))

    if C.ioctl(fb.fd, C.EROS_IOC_UPDATE, req) == -1 then
        local err = ffi.errno()
        if err == EBUSY then
            -- 64 updates in flight: let the panel catch up, then try once more.
            eros_wait(fb, C.EROS_WAIT_ALL)
            if C.ioctl(fb.fd, C.EROS_IOC_UPDATE, req) == 0 then return end
            err = ffi.errno()
        end
        fb.debug("EROS_IOC_UPDATE failed:", ffi.string(C.strerror(err)))
    end
end

function framebuffer:init()
    -- framebuffer_mxcfb chooses its code path by asking the device what it is. Stand in
    -- front of the device for the length of that question, answering "a PocketBook";
    -- everything else is passed on to the real device.
    local device = self.device
    self.device = setmetatable({ isPocketBook = yes }, { __index = device })
    framebuffer.parent.init(self)
    self.device = device

    self._eros_req = ffi.new("struct eros_update_req")
    self._eros_wait = ffi.new("struct eros_wait")

    local send = self.mech_refresh
    if self.update_api == "native" then
        send = refresh_native
        self.mech_wait_update_complete = eros_wait
    end
    self.mech_refresh = function(fb, is_flashing, waveform_mode, x, y, w, h, dither)
        if fb._eros_first_update then
            fb._eros_first_update = false
            local bb = fb.full_bb or fb.bb
            return send(fb, true, C.WAVEFORM_MODE_GC16, 0, 0, bb:getWidth(), bb:getHeight(), dither)
        end
        return send(fb, is_flashing, waveform_mode, x, y, w, h, dither)
    end
end

--- Size, temperature, state and fault count as the driver reports them, or nil.
function framebuffer:getErosInfo()
    local info = ffi.new("struct eros_info")
    if C.ioctl(self.fd, C.EROS_IOC_INFO, info) ~= 0 then return nil end
    return {
        width = info.width,
        height = info.height,
        frame_rate = info.frame_rate,
        temperature = info.temperature,
        state = info.state,
        faults = info.faults,
        waveform_name = ffi.string(info.waveform_name),
    }
end

return require("ffi/framebuffer_mxcfb"):extend(framebuffer)
