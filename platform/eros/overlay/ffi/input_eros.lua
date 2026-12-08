--[[
Input for khome on eros: a reader for Linux event devices (/dev/input/event*),
written with the FFI.

Every other Linux device KOReader runs on uses its C module libkoreader-input.so for
this; the PocketBook build of khome does not contain it (PocketBook input goes through
InkView). This file offers the part of that module's interface that
frontend/device/input.lua needs:

    input.open(path)             -> fd      (raises an error if it cannot be opened)
    input.fdopen(fd)
    input.close(fd)              -> true | nil, errno
    input.closeAll()
    input.waitForEvent(sec, usec) -> true, { event, ... }   something was read
                                     false, C.ETIME          nothing within the time
                                     false, errno            call again (EINTR) or poll failed

An event is { type, code, value, time = { sec, usec } }, as in <linux/input.h>.
No timers of its own: without input.setTimer, frontend/device/input.lua times
gestures with poll time-outs, as it does on a PocketBook.

Two things are done per device when it is opened, both best effort:
  * time stamps are switched to the monotonic clock (the one the interface runs on);
  * a multi-touch screen is noted as such, and its single-touch companion events
    (ABS_X, ABS_Y, BTN_TOUCH, which the kernel adds for old programs) are dropped:
    KOReader's touch code would take ABS_X for the position of the current slot.
--]]

local bit = require("bit")
local ffi = require("ffi")
local C = ffi.C

require("ffi/posix_h")
require("ffi/linux_input_h")

local band, bor, rshift = bit.band, bit.bor, bit.rshift

-- <linux/input.h>: EVIOCSCLOCKID = _IOW('E', 0xa0, int), and
-- EVIOCGBIT(EV_ABS, 8) = _IOR('E', 0x20 + EV_ABS, char[8]).
ffi.cdef[[
static const unsigned EROS_EVIOCSCLOCKID = 1074021792;
static const unsigned EROS_EVIOCGBIT_ABS_8 = 2148025635;
]]

-- POLLERR | POLLHUP | POLLNVAL (the last is not in ffi/posix_h.lua)
local POLL_GONE = 8 + 16 + 32

local MAX_FDS = 16
local BATCH = 64

local input = {}

local poll_fds = ffi.new("struct pollfd[?]", MAX_FDS)
local nfds = 0
local is_mt = {}    -- [fd] = true for multi-touch screens

local ev_buf = ffi.new("struct input_event[?]", BATCH)
local ev_size = ffi.sizeof("struct input_event")
local buf_size = ev_size * BATCH

local function add(fd)
    assert(nfds < MAX_FDS, "too many input devices")
    poll_fds[nfds].fd = fd
    poll_fds[nfds].events = C.POLLIN
    poll_fds[nfds].revents = 0
    nfds = nfds + 1

    local clock = ffi.new("int[1]", C.CLOCK_MONOTONIC)
    C.ioctl(fd, C.EROS_EVIOCSCLOCKID, clock)

    local abs_bits = ffi.new("uint8_t[8]")
    if C.ioctl(fd, C.EROS_EVIOCGBIT_ABS_8, abs_bits) >= 0 then
        local code = C.ABS_MT_POSITION_X
        if band(abs_bits[rshift(code, 3)], bit.lshift(1, band(code, 7))) ~= 0 then
            is_mt[fd] = true
        end
    end
end

local function remove(fd)
    for i = 0, nfds - 1 do
        if poll_fds[i].fd == fd then
            for j = i, nfds - 2 do
                poll_fds[j].fd = poll_fds[j + 1].fd
                poll_fds[j].events = poll_fds[j + 1].events
            end
            nfds = nfds - 1
            is_mt[fd] = nil
            return true
        end
    end
    return false
end

function input.open(path)
    local fd = C.open(path, bor(C.O_RDONLY, C.O_NONBLOCK, C.O_CLOEXEC))
    if fd < 0 then
        error("cannot open input device " .. tostring(path) .. ": " .. ffi.string(C.strerror(ffi.errno())))
    end
    add(fd)
    return fd
end

function input.fdopen(fd)
    add(fd)
    return fd
end

function input.close(fd)
    if not remove(fd) then
        return nil, C.ENODEV
    end
    C.close(fd)
    return true
end

function input.closeAll()
    for i = 0, nfds - 1 do
        C.close(poll_fds[i].fd)
    end
    nfds = 0
    is_mt = {}
end

--- True if the device behind fd reports multi-touch positions.
function input.isMultiTouch(fd)
    return is_mt[fd] == true
end

function input.waitForEvent(sec, usec)
    local timeout = -1
    if sec then
        -- Round up: a time-out that ends early makes the caller spin.
        timeout = math.ceil(sec * 1000 + (usec or 0) / 1000)
    end

    local n = C.poll(poll_fds, nfds, timeout)
    if n < 0 then
        return false, ffi.errno()
    elseif n == 0 then
        return false, C.ETIME
    end

    local events = {}
    local count = 0
    local gone
    for i = 0, nfds - 1 do
        local revents = poll_fds[i].revents
        if revents ~= 0 then
            local fd = poll_fds[i].fd
            local mt = is_mt[fd]
            local got_any = false
            while true do
                local len = tonumber(C.read(fd, ev_buf, buf_size))
                if len < ev_size then break end
                got_any = true
                for k = 0, math.floor(len / ev_size) - 1 do
                    local ev = ev_buf[k]
                    local etype, code = ev.type, ev.code
                    local drop = mt and ((etype == C.EV_ABS and code < C.ABS_MT_SLOT)
                        or (etype == C.EV_KEY and code == C.BTN_TOUCH))
                    if not drop then
                        count = count + 1
                        events[count] = {
                            type = etype,
                            code = code,
                            value = ev.value,
                            time = { sec = tonumber(ev.time.tv_sec), usec = tonumber(ev.time.tv_usec) },
                        }
                    end
                end
                if len < buf_size then break end
            end
            -- Readable, nothing to read, and the device says it is gone or broken.
            if not got_any and band(revents, POLL_GONE) ~= 0 then
                gone = gone or {}
                gone[#gone + 1] = fd
            end
        end
    end
    if gone then
        for _, fd in ipairs(gone) do
            remove(fd)
            C.close(fd)
        end
    end

    if count > 0 then
        return true, events
    end
    -- Only companion events, or a device that went away. The time asked for has not
    -- passed, so this is not a time-out: EINTR makes the caller work out how long is
    -- left and call again.
    return false, C.EINTR
end

return input
