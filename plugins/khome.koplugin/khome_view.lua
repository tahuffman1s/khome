--[[
Screen in a browser: a small web page, served by khome itself, that shows the device's
screen and takes clicks. A part of Debug mode (khome_debug.lua), with its own switch
on that screen; it runs only while Debug mode is on and the switch is on.

Anyone on the same Wi-Fi can reach the port, so every request must carry the key in
the address the Debug mode screen shows. The key is made new each time the page is
turned on (from /dev/urandom) and is kept nowhere but in memory and in Debug mode's
private folder (the file "view-address", for reading over SSH). The page is plain
HTTP: not for Wi-Fi you don't trust.

    local View = require("khome_view")
    View.wanted(), View.setWanted(on)   -- the switch (kept); on also starts it
    View.start(opts), View.stop(), View.isRunning()
    View.address()                      -- "http://192.168.1.20:8765/?k=…", or nil without Wi-Fi
    View.startIfWanted()                -- by Debug mode, when it starts watching

    View.action(query)                  -- what a request asks for, checked, or nil and why
    View.handle(method, target, key, act, shot)   -- status, content type, body

start{ host =, port =, act =, shot =, manual = true } is for tests: another address
to listen on ("127.0.0.1"), stand-ins for the screen, and no timer (call View.poll()).
--]]

local socket = require("socket")
local logger = require("logger")

local View = {}

View.DEFAULT_PORT = 8765
View.PORT_TRIES = 10
View.MAX_CONNECTIONS = 8
View.MAX_REQUEST = 8192   -- bytes of request we are willing to read
View.CLIENT_S = 5         -- how long a browser gets to send its request, or take the answer
View.KEY_LENGTH = 8
-- Letters and digits that can't be mistaken for one another when typed from the screen.
View.KEY_ALPHABET = "abcdefghjkmnpqrstuvwxyz23456789"

View.PAGE = [[<!doctype html>
<html><head><meta charset="utf-8"><title>khome device</title>
<style>
 :root { --bg:#f4f4f2; --fg:#111; --muted:#666; --line:#ccc; }
 @media (prefers-color-scheme: dark) { :root { --bg:#1b1b1b; --fg:#eee; --muted:#999; --line:#444; } }
 body { margin:0; font:15px system-ui, sans-serif; background:var(--bg); color:var(--fg);
        display:flex; flex-direction:column; align-items:center; gap:10px; padding:12px; }
 #bar { display:flex; gap:8px; flex-wrap:wrap; align-items:center; }
 button, select { font:inherit; padding:6px 12px; border:1px solid var(--line); border-radius:8px;
                  background:transparent; color:inherit; cursor:pointer; }
 #screen { display:block; max-height:calc(100vh - 110px); max-width:96vw; border:1px solid var(--line);
           border-radius:6px; background:#fff; cursor:crosshair; user-select:none; -webkit-user-drag:none; }
 #status { color:var(--muted); min-height:1.2em; }
</style></head><body>
<div id="bar">
 <button id="home">Home</button>
 <button id="refresh">Refresh</button>
 <label>Refresh every <select id="every">
   <option value="0">never</option><option value="2">2 s</option>
   <option value="4" selected>4 s</option><option value="10">10 s</option></select></label>
</div>
<div><img id="screen" alt="The device's screen" draggable="false"></div>
<div id="status">Connecting…</div>
<script>
const img = document.getElementById('screen'), status = document.getElementById('status');
const key = new URLSearchParams(location.search).get('k') || '';
let busy = false, timer = null, down = null;
function say(t) { status.textContent = t; }
async function refresh() {
  if (busy) return; busy = true;
  try {
    const r = await fetch('/shot?k=' + key + '&t=' + Date.now());
    if (!r.ok) throw new Error(await r.text());
    const blob = await r.blob();
    const old = img.src; img.src = URL.createObjectURL(blob); if (old) URL.revokeObjectURL(old);
    say('Updated ' + new Date().toLocaleTimeString());
  } catch (e) { say('No picture: ' + e.message); }
  busy = false;
}
async function act(what) {
  say('Sending…');
  try {
    const r = await fetch('/act?' + new URLSearchParams({ k: key, ...what }), { method:'POST' });
    if (!r.ok) throw new Error(await r.text());
  } catch (e) { say('Not sent: ' + e.message); return; }
  setTimeout(refresh, 600);
}
function frac(e) {
  const b = img.getBoundingClientRect();
  return { x: Math.min(0.999, Math.max(0.001, (e.clientX - b.left) / b.width)),
           y: Math.min(0.999, Math.max(0.001, (e.clientY - b.top) / b.height)) };
}
img.addEventListener('mousedown', e => { if (e.button === 0) down = frac(e); });
img.addEventListener('mouseup', e => {
  if (e.button !== 0 || !down) return;
  const up = frac(e), dx = up.x - down.x, dy = up.y - down.y;
  if (Math.hypot(dx, dy) < 0.04) act({ kind:'tap', x:down.x, y:down.y });
  else act({ kind:'swipe', x:down.x, y:down.y,
             direction: Math.abs(dx) > Math.abs(dy) ? (dx > 0 ? 'east' : 'west') : (dy > 0 ? 'south' : 'north') });
  down = null;
});
img.addEventListener('contextmenu', e => { e.preventDefault(); const p = frac(e); act({ kind:'hold', x:p.x, y:p.y }); });
document.getElementById('home').onclick = () => act({ kind:'home' });
document.getElementById('refresh').onclick = refresh;
function every() {
  clearInterval(timer);
  const s = +document.getElementById('every').value;
  if (s > 0) timer = setInterval(refresh, s * 1000);
}
document.getElementById('every').onchange = every;
refresh(); every();
</script></body></html>
]]

-- --------------------------------------------------------------------------
-- Requests

local function urlDecode(text)
    return (text:gsub("+", " "):gsub("%%(%x%x)", function(h) return string.char(tonumber(h, 16)) end))
end

--- "/act?kind=tap&x=0.5" -> "/act", { kind = "tap", x = "0.5" }
function View.parseTarget(target)
    local path, rest = tostring(target or ""):match("^([^?#]*)%??([^#]*)")
    local query = {}
    for name, value in (rest or ""):gmatch("([^&=]+)=([^&]*)") do
        query[urlDecode(name)] = urlDecode(value)
    end
    return path or "", query
end

-- A place on the screen as a fraction of it.
local function fraction(v)
    if type(v) ~= "string" or not v:match("^%d*%.?%d+$") then return nil end
    local n = tonumber(v)
    if not n or n < 0 or n > 1 then return nil end
    return n
end

local DIRECTIONS = { north = true, south = true, east = true, west = true }

--- What the page asked for: { kind = "tap" | "hold" | "swipe" | "home", x =, y =,
-- direction = }, or nil and why. Only numbers from 0 to 1 and words from fixed lists
-- get through.
function View.action(query)
    local kind = query.kind
    if kind == "home" then return { kind = "home" } end
    if kind ~= "tap" and kind ~= "hold" and kind ~= "swipe" then return nil, "unknown action" end
    local x, y = fraction(query.x), fraction(query.y)
    if not (x and y) then return nil, "bad position" end
    if kind == "swipe" then
        if not DIRECTIONS[query.direction] then return nil, "bad direction" end
        return { kind = kind, x = x, y = y, direction = query.direction }
    end
    return { kind = kind, x = x, y = y }
end

-- Compares all of both strings whatever they hold, so timing says nothing about the key.
local function sameKey(a, b)
    if type(a) ~= "string" or type(b) ~= "string" or #a ~= #b or #a == 0 then return false end
    local diff = 0
    for i = 1, #a do
        if a:byte(i) ~= b:byte(i) then diff = diff + 1 end
    end
    return diff == 0
end

local TEXT = "text/plain; charset=utf-8"

--- Answers one request. `act(action)` does it on the screen; `shot()` returns a PNG,
-- or nil and why.
function View.handle(method, target, key, act, shot)
    local path, query = View.parseTarget(target)
    if not sameKey(query.k, key) then
        return 403, TEXT, "Open the address the Debug mode screen shows: this one has no key, or an old one."
    end
    if method == "GET" and path == "/" then
        return 200, "text/html; charset=utf-8", View.PAGE
    elseif method == "GET" and path == "/shot" then
        local png, why = shot()
        if not png then return 502, TEXT, tostring(why or "no picture") end
        return 200, "image/png", png
    elseif method == "POST" and path == "/act" then
        local action, why = View.action(query)
        if not action then return 400, TEXT, why end
        act(action)
        return 200, TEXT, "ok"
    end
    return 404, TEXT, "not found"
end

--- A new key, or nil when the system has no randomness to give.
function View.newKey()
    local f = io.open("/dev/urandom", "rb")
    if not f then return nil end
    local n, key = #View.KEY_ALPHABET, {}
    local limit = 256 - (256 % n) -- bytes at or above this would favour some letters
    while #key < View.KEY_LENGTH do
        local byte = f:read(1)
        if not byte then f:close() return nil end
        local b = byte:byte()
        if b < limit then
            local i = b % n + 1
            key[#key + 1] = View.KEY_ALPHABET:sub(i, i)
        end
    end
    f:close()
    return table.concat(key)
end

-- --------------------------------------------------------------------------
-- The screen (inside khome)

local function screenAct(action)
    local Debug = require("khome_debug")
    if action.kind == "home" then
        local UIManager = require("ui/uimanager")
        UIManager:broadcastEvent(require("ui/event"):new("KhomeHome"))
    else
        Debug.gesture(action.kind, action.x, action.y, action.direction)
    end
end

local function screenShot()
    local Debug = require("khome_debug")
    local UIManager = require("ui/uimanager")
    local Screen = require("device").screen
    local path = Debug.dir() .. "/out/view.png"
    UIManager:forceRePaint()
    Screen:shot(path)
    local f = io.open(path, "rb")
    if not f then return nil, "The picture couldn't be taken." end
    local png = f:read("*a")
    f:close()
    os.remove(path)
    return png
end

-- --------------------------------------------------------------------------
-- The server

local REASONS = { [200] = "OK", [400] = "Bad Request", [403] = "Forbidden", [404] = "Not Found", [502] = "Bad Gateway" }

local state -- nil while off; { listener, port, key, conns, act, shot, poll, manual }

function View.isRunning()
    return state ~= nil
end

function View.port()
    return state and state.port
end

function View.key()
    return state and state.key
end

-- This device's address on the Wi-Fi. Nothing is sent: the system is only asked which
-- of its addresses it would use.
local function wifiAddress()
    local udp = socket.udp()
    if not udp then return nil end
    udp:settimeout(0)
    local ip
    if udp:setpeername("192.0.2.1", 9) then ip = udp:getsockname() end
    udp:close()
    if type(ip) == "string" and ip:match("^%d+%.%d+%.%d+%.%d+$") and ip ~= "0.0.0.0" and not ip:match("^127%.") then
        return ip
    end
    return nil
end

local function addressFile()
    return require("khome_debug").dir() .. "/view-address"
end

--- The address to open in a browser, or nil while there is no Wi-Fi.
function View.address()
    if not state then return nil end
    local ip = state.host ~= "*" and state.host or wifiAddress()
    if not ip then return nil end
    local address = string.format("http://%s:%d/?k=%s", ip, state.port, state.key)
    if address ~= state.written and not state.manual then
        -- For someone logged in over SSH. Debug mode's folder is private to khome.
        local f = io.open(addressFile(), "w")
        if f then
            f:write(address, "\n")
            f:close()
            state.written = address
        end
    end
    return address
end

-- The Kindle's firewall drops incoming connections; let ours in while the page is on
-- (the same rule as "Send books over Wi-Fi"). The port is a number we chose.
local function firewall(open, port)
    if not require("khome_platform").has("firewall") then return end
    local rule = string.format("INPUT -i wlan0 -p tcp --dport %d -j ACCEPT", port)
    -- Delete first in both cases, so a rule left by a crash is never doubled.
    os.execute("iptables -D " .. rule .. " >/dev/null 2>&1")
    if open then os.execute("iptables -A " .. rule .. " >/dev/null 2>&1") end
end

-- An action can turn the page off (a tap on its own switch): the browser that sent it
-- still gets its answer, so stop() leaves the connection being answered to us.
local function answer(c)
    local method, target = c.buf:match("^(%u+) (%S+) HTTP/1%.[01]\r?\n")
    local code, kind, body
    c.answering = true
    if method then
        local ok, a, b, d = pcall(View.handle, method, target, state.key, state.act, state.shot)
        if ok then
            code, kind, body = a, b, d
        else
            logger.warn("khome view:", a)
            code, kind, body = 502, TEXT, "khome couldn't do that."
        end
    else
        code, kind, body = 400, TEXT, "bad request"
    end
    -- The answer is small (a page, a picture of the screen): sent in one go, with a
    -- limit on how long a slow browser may hold khome up.
    c.sock:settimeout(View.CLIENT_S)
    c.sock:send(string.format(
        "HTTP/1.1 %d %s\r\nContent-Type: %s\r\nContent-Length: %d\r\nCache-Control: no-store\r\n" ..
        "X-Content-Type-Options: nosniff\r\nReferrer-Policy: no-referrer\r\nConnection: close\r\n\r\n",
        code, REASONS[code] or "Error", kind, #body) .. body)
end

--- A slice of work: new browsers, requests that have arrived, answers. Never waits
-- for a request. Returns true when something was answered.
function View.poll()
    if not state then return false end
    local mine = state
    local now = socket.gettime()
    while true do
        local client = state.listener:accept()
        if not client then break end
        if #state.conns >= View.MAX_CONNECTIONS then
            client:close()
        else
            client:settimeout(0)
            table.insert(state.conns, { sock = client, buf = "", since = now })
        end
    end
    local answered = false
    for i = #state.conns, 1, -1 do
        local c = state.conns[i]
        local data, err, partial = c.sock:receive(View.MAX_REQUEST)
        data = data or partial
        if data and #data > 0 then c.buf = c.buf .. data end
        local done = false
        -- What the page asks for is all in the first line; a body is never read.
        if c.buf:find("\r\n\r\n", 1, true) or c.buf:find("\n\n", 1, true) then
            answer(c)
            answered, done = true, true
        elseif (err and err ~= "timeout") or #c.buf > View.MAX_REQUEST or now - c.since > View.CLIENT_S then
            done = true
        end
        if done then
            c.sock:close()
            table.remove(mine.conns, i)
        end
        if state ~= mine then return answered end -- an action turned the page off
    end
    return answered
end

local function tick()
    if not state then return end
    local busy = View.poll()
    if not state then return end
    if not state.written then View.address() end -- Wi-Fi may come up after we start
    require("ui/uimanager"):scheduleIn((busy or #state.conns > 0) and 0.05 or 0.25, tick)
end

--- Starts the page. Returns true, or false and a sentence.
function View.start(opts)
    if state then return true end
    opts = opts or {}
    local key = View.newKey()
    if not key then return false, "The page couldn't be made safe to use, so it wasn't started." end
    local first = opts.port or View.DEFAULT_PORT
    local listener, port
    for try = first, first + (first == 0 and 0 or View.PORT_TRIES - 1) do
        listener = socket.bind(opts.host or "*", try, 8)
        if listener then
            local _addr, bound = listener:getsockname()
            port = tonumber(bound) or try
            break
        end
    end
    if not listener then return false, "The page couldn't start: its ports are in use." end
    listener:settimeout(0)
    state = {
        listener = listener, port = port, key = key, conns = {}, host = opts.host or "*",
        act = opts.act or screenAct, shot = opts.shot or screenShot, manual = opts.manual,
    }
    logger.info("khome view: listening on port", port)
    if not state.manual then
        firewall(true, port)
        View.address()
        require("ui/uimanager"):scheduleIn(0.25, tick)
    end
    return true
end

function View.stop()
    if not state then return end
    local old = state
    state = nil
    for _i, c in ipairs(old.conns) do
        if not c.answering then c.sock:close() end
    end
    old.listener:close()
    if not old.manual then
        require("ui/uimanager"):unschedule(tick)
        firewall(false, old.port)
        os.remove(addressFile())
    end
    logger.info("khome view: stopped")
end

-- --------------------------------------------------------------------------
-- The switch

function View.wanted()
    return G_reader_settings ~= nil and G_reader_settings:isTrue("khome_debug_view")
end

--- Turns the page on or off, and keeps the choice. Returns true, or false and a sentence.
function View.setWanted(on)
    G_reader_settings:saveSetting("khome_debug_view", on and true or false)
    if on then return View.start() end
    View.stop()
    return true
end

function View.startIfWanted()
    if not View.wanted() then return end
    local ok, why = View.start()
    if not ok then logger.warn("khome view:", why) end
end

return View
