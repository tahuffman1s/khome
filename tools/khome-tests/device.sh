#!/bin/sh
# Work on a real device running khome in Debug mode (Settings > Apps and tools), over
# SSH with your key. Runs on the computer, not on the device.
#
#   tools/khome-tests/device.sh [-d user@host] [-p port] <command> [args]
#
#   run <script.lua | ->   run a Lua script inside the running khome; prints its output
#                          (helpers: print wait tap hold swipe key event ui shot sh;
#                          see plugins/khome.koplugin/khome_debug.lua)
#   shot <out.png>         a screenshot of what the device shows now
#   log [lines]            the end of khome's log (default 60 lines)
#   sh <command...>        a shell command on the device
#   push <local> <remote>  copy a file to the device (no scp/sftp needed)
#   pull <remote> <local>  copy a file from the device
#   info                   what khome reports about itself and the device
#   view [page-port]       see the screen in your browser and use it with the mouse
#                          (http://127.0.0.1:8765/; device_view.py)
#
# The device defaults to $KHOME_DEVICE (user@host) and $KHOME_DEVICE_PORT (22).
# Exit code: 0 when the command (or script) worked.
set -u

TARGET="${KHOME_DEVICE:-}"
PORT="${KHOME_DEVICE_PORT:-22}"
TIMEOUT="${KHOME_DEVICE_TIMEOUT:-120}"
while getopts "d:p:t:" opt; do
    case "$opt" in
        d) TARGET="$OPTARG" ;; p) PORT="$OPTARG" ;; t) TIMEOUT="$OPTARG" ;;
        *) sed -n '2,24p' "$0"; exit 2 ;;
    esac
done
shift $((OPTIND - 1))
[ -n "$TARGET" ] || { echo "Say which device: -d user@host, or set KHOME_DEVICE." >&2; exit 2; }
[ $# -ge 1 ] || { sed -n '2,24p' "$0"; exit 2; }
CMD="$1"; shift

dev() { ssh -o BatchMode=yes -o ConnectTimeout=10 -o LogLevel=ERROR -p "$PORT" "$TARGET" "$@"; }
# The same, reading nothing: ssh would otherwise swallow a script waiting on stdin.
devn() { dev "$@" </dev/null; }

# khome's debug folder on this device (/tmp on a PocketBook, /var/tmp on a Kindle).
debug_dir() {
    devn 'for d in /tmp/khome-debug /var/tmp/khome-debug; do [ -d "$d/in" ] && { echo "$d"; exit 0; }; done; exit 1' \
        || { echo "Debug mode isn't on: turn it on in khome (Settings > Apps and tools)." >&2; exit 1; }
}

# Sends a script (stdin) to khome and prints what it printed; 0 if it ended with "-- ok".
run_script() {
    dir="$(debug_dir)" || exit 1
    id="dev$(date +%s)$$"
    dev "cat > '$dir/in/$id.lua.tmp' && mv '$dir/in/$id.lua.tmp' '$dir/in/$id.lua'" || exit 1
    devn "i=0; while [ ! -f '$dir/out/$id.txt' ] && [ \$i -lt $TIMEOUT ]; do sleep 1; i=\$((i+1)); done
         if [ -f '$dir/out/$id.txt' ]; then cat '$dir/out/$id.txt'; rm -f '$dir/out/$id.txt'; else echo '-- error: no answer (is khome running?)'; rm -f '$dir/in/$id.lua'; fi" \
        > "${TMPDIR:-/tmp}/khome-device.$$" || { rm -f "${TMPDIR:-/tmp}/khome-device.$$"; exit 1; }
    cat "${TMPDIR:-/tmp}/khome-device.$$"
    last="$(tail -n 1 "${TMPDIR:-/tmp}/khome-device.$$")"
    rm -f "${TMPDIR:-/tmp}/khome-device.$$"
    [ "$last" = "-- ok" ]
}

case "$CMD" in
    run)
        src="${1:--}"
        if [ "$src" = "-" ]; then run_script; else run_script < "$src"; fi
        ;;
    shot)
        out="${1:?shot needs a file name for the picture}"
        result="$(printf 'shot("now")\n' | run_script)" || { echo "$result" >&2; exit 1; }
        path="$(echo "$result" | sed -n 's/^shot: //p' | head -n 1)"
        [ -n "$path" ] || { echo "$result" >&2; exit 1; }
        devn "cat '$path' && rm -f '$path'" > "$out" && echo "$out"
        ;;
    log)
        n="${1:-60}"
        devn "for f in /mnt/ext1/applications/khome/crash.log /mnt/us/khome/reader/crash.log /mnt/us/khome/khome.log; do
                 [ -f \"\$f\" ] && { echo \"== \$f\"; tail -n $n \"\$f\"; }; done"
        ;;
    sh)
        dev "$*"
        ;;
    push)
        [ $# -eq 2 ] || { echo "push <local> <remote>" >&2; exit 2; }
        dev "cat > '$2'" < "$1"
        ;;
    pull)
        [ $# -eq 2 ] || { echo "pull <remote> <local>" >&2; exit 2; }
        dev "cat '$1'" > "$2"
        ;;
    view)
        exec python3 -I "$(dirname "$0")/device_view.py" -d "$TARGET" -p "$PORT" --port "${1:-8765}"
        ;;
    info)
        run_script <<'EOF'
local Device = require("device")
local Platform = require("khome_platform")
local Version = require("khome_version")
print("device", Platform.id(), Device.model, Device.screen:getWidth() .. "x" .. Device.screen:getHeight())
print("khome", Version.current and Version.current() or "?")
print("user", (io.popen("id -un"):read("*l")))
local NM = require("ui/network/manager")
print("wifi on", NM:isWifiOn(), "connected", NM:isConnected())
local SSH = require("khome_ssh")
print("ssh", SSH.isRunning(), SSH.user() .. "@port " .. SSH.port())
EOF
        ;;
    *)
        echo "Unknown command: $CMD" >&2; sed -n '2,24p' "$0"; exit 2 ;;
esac
