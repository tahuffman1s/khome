#!/usr/bin/env python3
"""See a device's screen on the computer and use it with the mouse.

The device must run khome in Debug mode (Settings > Apps and tools). This serves a
page on http://127.0.0.1:<port>/ (this computer only) that shows the device's screen
and sends what you do to khome over SSH, with your key:

    click          tap there
    right-click    hold there (a long press)
    drag           swipe in that direction
    buttons        Home, refresh the picture, and how often it refreshes itself

    python3 tools/khome-tests/device_view.py [-d user@host] [-p ssh-port] [--port 8765]

Normally started by `tools/khome-tests/device.sh view`. Standard library only.
"""

import argparse
import http.server
import json
import os
import shlex
import subprocess
import sys
import tempfile
import threading
import time
import urllib.parse

PAGE = """<!doctype html>
<html><head><meta charset="utf-8"><title>khome device</title>
<style>
 :root { --bg:#f4f4f2; --fg:#111; --muted:#666; --line:#ccc; }
 @media (prefers-color-scheme: dark) { :root { --bg:#1b1b1b; --fg:#eee; --muted:#999; --line:#444; } }
 body { margin:0; font:15px system-ui, sans-serif; background:var(--bg); color:var(--fg);
        display:flex; flex-direction:column; align-items:center; gap:10px; padding:12px; }
 #bar { display:flex; gap:8px; flex-wrap:wrap; align-items:center; }
 button, select { font:inherit; padding:6px 12px; border:1px solid var(--line); border-radius:8px;
                  background:transparent; color:inherit; cursor:pointer; }
 #wrap { position:relative; }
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
<div id="wrap"><img id="screen" alt="The device's screen" draggable="false"></div>
<div id="status">Connecting…</div>
<script>
const img = document.getElementById('screen'), status = document.getElementById('status');
let busy = false, timer = null, down = null;
function say(t) { status.textContent = t; }
async function refresh() {
  if (busy) return; busy = true;
  try {
    const r = await fetch('/shot?t=' + Date.now());
    if (!r.ok) throw new Error(await r.text());
    const blob = await r.blob();
    const old = img.src; img.src = URL.createObjectURL(blob); if (old) URL.revokeObjectURL(old);
    say('Updated ' + new Date().toLocaleTimeString());
  } catch (e) { say('No picture: ' + e.message); }
  busy = false;
}
async function act(body) {
  say('Sending…');
  try {
    const r = await fetch('/act', { method:'POST', headers:{'Content-Type':'application/json'}, body:JSON.stringify(body) });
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
"""


class Device:
    """Talks to khome's debug folder over one shared SSH connection."""

    def __init__(self, target, port, timeout=60):
        self.target, self.port, self.timeout = target, str(port), timeout
        self.control = os.path.join(tempfile.mkdtemp(prefix="khome-view-"), "ssh")
        self.lock = threading.Lock()
        self.dir = None
        self.count = 0

    def ssh(self, command, stdin=None):
        args = ["ssh", "-o", "BatchMode=yes", "-o", "ConnectTimeout=10", "-o", "LogLevel=ERROR",
                "-o", "ControlMaster=auto", "-o", "ControlPath=" + self.control, "-o", "ControlPersist=120",
                "-p", self.port, self.target, command]
        r = subprocess.run(args, input=stdin, capture_output=True, timeout=self.timeout + 15)
        if r.returncode != 0:
            raise RuntimeError(r.stderr.decode(errors="replace").strip() or "ssh failed")
        return r.stdout

    def debug_dir(self):
        if self.dir is None:
            out = self.ssh('for d in /tmp/khome-debug /var/tmp/khome-debug; do '
                           '[ -d "$d/in" ] && { echo "$d"; exit 0; }; done; exit 1').decode().strip()
            if not out:
                raise RuntimeError("Debug mode isn't on: turn it on in khome (Settings > Apps and tools).")
            self.dir = out
        return self.dir

    def run(self, script):
        """Runs Lua inside khome; returns its printed lines (without the last '-- ok')."""
        with self.lock:
            self.count += 1
            rid = "view%d%d" % (int(time.time()), self.count)
        d = shlex.quote(self.debug_dir())
        out = self.ssh(
            "cat > {d}/in/{i}.lua.tmp && mv {d}/in/{i}.lua.tmp {d}/in/{i}.lua && "
            "n=0; while [ ! -f {d}/out/{i}.txt ] && [ $n -lt {t} ]; do sleep 0.2 2>/dev/null || sleep 1; n=$((n+1)); done; "
            "cat {d}/out/{i}.txt 2>/dev/null || echo '-- error: no answer (is khome running?)'; "
            "rm -f {d}/out/{i}.txt {d}/in/{i}.lua".format(d=d, i=rid, t=self.timeout * 5),
            stdin=script.encode()).decode(errors="replace").splitlines()
        if not out or out[-1] != "-- ok":
            raise RuntimeError("\n".join(out) or "no answer")
        return out[:-1]

    def shot(self):
        lines = self.run('shot("view")\n')
        path = next((l[6:] for l in lines if l.startswith("shot: ")), None)
        if not path:
            raise RuntimeError("no screenshot")
        return self.ssh("cat {p} && rm -f {p}".format(p=shlex.quote(path)))


def lua_number(v):
    v = float(v)
    if not 0 <= v <= 1:
        raise ValueError("position out of range")
    return "%.4f" % v


def make_handler(device):
    class Handler(http.server.BaseHTTPRequestHandler):
        def log_message(self, fmt, *args):
            pass

        def reply(self, code, body, kind="text/plain; charset=utf-8"):
            self.send_response(code)
            self.send_header("Content-Type", kind)
            self.send_header("Cache-Control", "no-store")
            self.end_headers()
            self.wfile.write(body if isinstance(body, bytes) else body.encode())

        def do_GET(self):
            path = urllib.parse.urlparse(self.path).path
            if path == "/":
                return self.reply(200, PAGE, "text/html; charset=utf-8")
            if path == "/shot":
                try:
                    return self.reply(200, device.shot(), "image/png")
                except Exception as e:  # noqa: BLE001 - shown on the page
                    return self.reply(502, str(e))
            self.reply(404, "not found")

        def do_POST(self):
            if urllib.parse.urlparse(self.path).path != "/act":
                return self.reply(404, "not found")
            try:
                length = min(int(self.headers.get("Content-Length", "0")), 4096)
                body = json.loads(self.rfile.read(length) or b"{}")
                kind = body.get("kind")
                if kind in ("tap", "hold"):
                    script = "%s(%s, %s)\n" % (kind, lua_number(body["x"]), lua_number(body["y"]))
                elif kind == "swipe":
                    direction = body.get("direction")
                    if direction not in ("north", "south", "east", "west"):
                        raise ValueError("bad direction")
                    script = 'swipe("%s", %s, %s)\n' % (direction, lua_number(body["x"]), lua_number(body["y"]))
                elif kind == "home":
                    script = 'event("KhomeHome")\n'
                else:
                    raise ValueError("unknown action")
                device.run(script)
                self.reply(200, "ok")
            except Exception as e:  # noqa: BLE001 - shown on the page
                self.reply(400, str(e))

    return Handler


def main():
    p = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    p.add_argument("-d", "--device", default=os.environ.get("KHOME_DEVICE"), help="user@host")
    p.add_argument("-p", "--ssh-port", default=os.environ.get("KHOME_DEVICE_PORT", "22"))
    p.add_argument("--port", type=int, default=8765, help="port of the page on this computer")
    a = p.parse_args()
    if not a.device:
        sys.exit("Say which device: -d user@host, or set KHOME_DEVICE.")
    device = Device(a.device, a.ssh_port)
    device.debug_dir()  # fail early, with the reason
    server = http.server.ThreadingHTTPServer(("127.0.0.1", a.port), make_handler(device))
    print("khome device view: http://127.0.0.1:%d/  (Ctrl+C to stop)" % a.port, flush=True)
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass


if __name__ == "__main__":
    main()
