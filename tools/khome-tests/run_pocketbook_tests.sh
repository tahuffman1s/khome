#!/bin/sh
# Off-device tests for khome's PocketBook side: the real launcher (khome.app) and the
# real boot forwarder (bookshelf.app) run under busybox sh against a fake PocketBook:
# a fake storage, a fake reading engine that follows a script, and stand-ins for the
# PocketBook's own home screen and tools.
#   sh tools/khome-tests/run_pocketbook_tests.sh
REPO="$(cd "$(dirname "$0")/../.." && pwd)"
SRC="$REPO/platform/pocketbook/khome"
BASE="${KHOME_TEST_DIR:-/tmp/khome-pb-sim}"
PASS=0
FAIL=0

command -v busybox >/dev/null 2>&1 || { echo "busybox is needed (the PocketBook's shell)."; exit 1; }
command -v zip >/dev/null 2>&1 || { echo "zip is needed to build the test updates."; exit 1; }
command -v unzip >/dev/null 2>&1 || { echo "unzip is needed (it stands in for khome's unpack tool)."; exit 1; }

check() { # description, command...
    desc="$1"; shift
    if "$@"; then PASS=$((PASS + 1)); echo "  ok   $desc"; else FAIL=$((FAIL + 1)); echo "  FAIL $desc"; fi
}
count() { n="$(grep -c -- "$1" "$T/calls" 2>/dev/null)"; echo "${n:-0}"; }
calls() { count '^khome '; }
call_has() { grep -q -- "$1" "$T/calls" 2>/dev/null; }
nth_call() { grep '^khome ' "$T/calls" 2>/dev/null | sed -n "${1}p"; }
stock_calls() { count '^stock'; }
fails_val() { cat "$K/khome.fails" 2>/dev/null || echo none; }
log_has() { grep -q -- "$1" "$K/khome.log" 2>/dev/null; }
screen_has() { grep -q -- "$1" "$T/screen" 2>/dev/null; }

mkdir -p "$BASE" && rm -rf "${BASE:?}"/*
# The launcher runs itself again through the shell (from its copy in /tmp): make that
# shell busybox's too, as on the device.
mkdir -p "$BASE/bb"
ln -s "$(command -v busybox)" "$BASE/bb/sh"
BB_SH="$BASE/bb/sh"

# A fake PocketBook. Plan lines for the fake engine: "<exit code> <what happens>"
#   none      nothing            input     someone used khome (the count goes back to 0)
#   stock     asked for the PocketBook's own screen
#   nocode    ends without saying how (a hard crash)
#   usb       the storage goes away for a moment (connected to a computer)
#   devreboot the whole device restarts (the launcher dies with it)
setup() { # name, plan lines...
    T="$BASE/$1"; shift
    E="$T/ext1"
    K="$E/applications/khome"
    rm -rf "$T"
    mkdir -p "$K/ota" "$K/khome" "$E/system/bin" "$T/tmp" "$T/bin"
    cp "$SRC/khome.app" "$E/applications/khome.app"
    cp "$SRC/bookshelf.app" "$K/khome/boot-forwarder.sh"
    echo "v0.2.0" >"$K/khome-version"
    echo "ELF" >"$K/luajit"
    printf 'applications/khome.app\napplications/khome/reader.lua\napplications/khome/old-file.lua\n' >"$K/ota/package.index"
    echo "old" >"$K/old-file.lua"
    : >"$T/plan"
    for l in "$@"; do echo "$l" >>"$T/plan"; done
    cat >"$K/reader.lua" <<'EOS'
#!/bin/sh
echo "khome args=[$*] KHOME=$KHOME BOOT=$KHOME_BOOT SAFE=$KHOME_SAFE cwd=$(pwd)" >>"$FAKE_T/calls"
line="$(head -n 1 "$FAKE_T/plan")"; sed -i 1d "$FAKE_T/plan"
if [ -z "$line" ]; then
    # Nothing left to play: leave for the PocketBook's own screen, so a test never hangs.
    echo "plan-empty" >>"$FAKE_T/calls"
    line="0 stock"
fi
set -- $line
case "${2:-none}" in
    input) echo 0 >khome.fails ;;
    stock) echo stock >"$KHOME_VAR_TMP/khome.action" ;;
    usb)
        ( mv "$PWD" "$PWD.away"; sleep 2; mv "$PWD.away" "$PWD" ) &
        ;;
    devreboot) kill -9 "$PPID"; exit 0 ;;
esac
[ "$2" = nocode ] || echo "${1:-0}" >"$KO_EXIT_CODE"
exit "${1:-0}"
EOS
    chmod +x "$K/reader.lua"
    # khome's own tools, as stand-ins.
    printf '#!/bin/sh\necho "fbink $*" >>"$FAKE_T/screen"\n' >"$K/fbink"
    cat >"$K/unpack" <<'EOS'
#!/bin/sh
echo "unpack $1 in $(pwd)" >>"$FAKE_T/calls"
case "$1" in
    -l) unzip -Z1 "$2" ;;
    -x | -X) unzip -q -o "$2" ;;
    *) exit 1 ;;
esac
EOS
    chmod +x "$K/fbink" "$K/unpack"
    # The PocketBook's own home screen.
    printf '#!/bin/sh\necho "stock args=[$*] pid=$$" >>"$FAKE_T/calls"\n' >"$T/stock.app"
    printf '#!/bin/sh\necho "iv2sh $*" >>"$FAKE_T/calls"\n' >"$T/bin/iv2sh"
    chmod +x "$T/stock.app" "$T/bin/iv2sh"
}

# Runs the launcher the way the PocketBook would. Sets RC.
launch() { # args...
    # In a subshell with its messages thrown away: a test that "restarts the device"
    # kills the launcher, and the shell would report that.
    (
        FAKE_T="$T" KHOME_US="$E" KHOME_VAR_TMP="$T/tmp" KHOME_STOCK_HOME="$T/stock.app" \
            KHOME_IV2SH="$T/bin/iv2sh" KHOME_SH="$BB_SH" KHOME_RESTART_DELAY=0 KHOME_USB_POLL=1 \
            timeout 60 "$BB_SH" "$E/applications/khome.app" "$@" >"$T/out" 2>&1
        exit $?
    ) 2>/dev/null
    RC=$?
}
# A restart of the device: everything in /tmp is gone.
reboot_device() { rm -rf "${T:?}/tmp"; mkdir -p "$T/tmp"; }

mkzip() { # name, version, files... (paths inside the package)
    name="$1"; version="$2"; shift 2
    w="$T/build-$name"
    rm -rf "$w"; mkdir -p "$w/applications/khome/ota" "$w/applications/khome/khome" "$w/system/bin"
    echo "#!/bin/sh" >"$w/applications/khome/reader.lua.new"
    cp "$K/reader.lua" "$w/applications/khome/reader.lua"
    cp "$K/fbink" "$K/unpack" "$K/luajit" "$w/applications/khome/"
    cp "$SRC/khome.app" "$w/applications/khome.app"
    cp "$SRC/bookshelf.app" "$w/applications/khome/khome/boot-forwarder.sh"
    echo "# forwarder of $version" >>"$w/applications/khome/khome/boot-forwarder.sh"
    echo "$version" >"$w/applications/khome/khome-version"
    cp "$SRC/system_khome.app" "$w/system/bin/khome.app"
    rm -f "$w/applications/khome/reader.lua.new"
    for f in "$@"; do
        mkdir -p "$w/$(dirname "$f")"
        echo "extra $version" >"$w/$f"
    done
    (cd "$w" && find applications -type f | sort >applications/khome/ota/package.index.tmp &&
        mv applications/khome/ota/package.index.tmp applications/khome/ota/package.index &&
        echo applications/khome/ota/package.index >>applications/khome/ota/package.index &&
        zip -q -r "$T/$name.zip" .)
}
stage() { # zip [sha256 | "good" | "none"]
    cp "$1" "$K/ota/khome-update.zip"
    case "${2:-good}" in
        good) sha256sum "$1" | awk '{print $1}' >"$K/ota/khome-update.zip.sha256" ;;
        none) : ;;
        *) echo "$2" >"$K/ota/khome-update.zip.sha256" ;;
    esac
}

echo "Opened from the PocketBook's apps"
setup app-normal "0 none"
launch
check "khome started once" [ "$(calls)" = 1 ]
check "as a khome session, not as the home screen" call_has "KHOME=1 BOOT= SAFE= "
check "ran from the engine folder" call_has "cwd=$K"
check "ran from a copy of the launcher in /tmp" [ -f "$T/tmp/khome.app" ]
check "ended cleanly" [ "$RC" = 0 ]
check "the PocketBook's own home screen was never started by us" [ "$(stock_calls)" = 0 ]
check "left no pid file behind" [ ! -e "$T/tmp/khome.pid" ]
check "logged" log_has "Closed."

setup app-book "85 none" "0 none"
launch "/mnt/ext1/Books/a book.epub"
check "the book goes to the first start" sh -c "sed -n 1p '$T/calls' | grep -q 'args=\[/mnt/ext1/Books/a book.epub\]'"
check "a restart starts khome again" [ "$(calls)" = 2 ]
check "...without opening the book a second time" sh -c "grep '^khome ' '$T/calls' | sed -n 2p | grep -q 'args=\[\]'"

setup app-crash "1 none" "1 none" "1 nocode"
launch
check "three starts, then it gives up" [ "$(calls)" = 3 ]
check "the third without add-ons" sh -c "grep '^khome ' '$T/calls' | sed -n 3p | grep -q 'SAFE=1'"
check "the first two with them" sh -c "grep '^khome ' '$T/calls' | sed -n 2p | grep -q 'SAFE= '"
check "says so on screen" screen_has "khome could not start"
check "a crash that left no exit code counts as one" [ "$RC" = 42 ]
check "gives the screen back by ending (never starts the home screen itself)" [ "$(stock_calls)" = 0 ]

setup app-safe "0 none"
: >"$E/KHOME_SAFE"
launch
check "a file named KHOME_SAFE starts khome without add-ons" call_has "SAFE=1"
check "for that start only: the file is gone" [ ! -e "$E/KHOME_SAFE" ]

setup app-missing
rm -f "$K/reader.lua"
launch
check "khome's files missing: no start, and it says so" sh -c "[ $(calls) = 0 ] && grep -q 'files are missing' '$T/screen'"
check "ends with an error" [ "$RC" = 1 ]

setup app-second "0 none"
sleep 30 &
live=$!
echo "$live" >"$T/tmp/khome.pid"
launch "/mnt/ext1/b.epub"
kill "$live" 2>/dev/null
check "khome already running: no second copy" [ "$(calls)" = 0 ]
check "the running one is told which book to open" grep -q "/mnt/ext1/b.epub" "$T/tmp/.khome.open"
check "...and brought to the front" call_has "iv2sh SetActiveTask $live 0"

echo "Started by the PocketBook as its home screen"
setup boot-normal "85 input" "0 stock"
launch --boot -firmware-arg
check "khome started" [ "$(calls)" = 2 ]
check "as the home screen" call_has "KHOME=1 BOOT=1"
check "the firmware's arguments are not taken for a book" sh -c "! grep '^khome ' '$T/calls' | grep -q firmware-arg"
check "a restart of khome starts it again" log_has "Started by the PocketBook as its home screen"
check "then, on request, the PocketBook's own home screen" [ "$(stock_calls)" = 1 ]
check "...which gets the firmware's arguments" call_has "stock args=\[-firmware-arg\]"
check "remembered until the device restarts" [ -e "$T/tmp/khome.stock" ]
launch --boot
check "asked again in the same run of the device: the PocketBook's home, no khome" sh -c "[ $(calls) = 2 ] && [ $(stock_calls) = 2 ]"
reboot_device
echo "0 stock" >"$T/plan"
launch --boot
check "after a restart of the device: khome again" [ "$(calls)" = 3 ]

setup boot-count "0 stock"
launch --boot
check "a start counts as failed until someone has used khome" [ "$(fails_val)" = 1 ]
setup boot-count2 "85 input" "0 stock"
launch --boot
check "using khome sets the count back (then the next start counts again)" [ "$(fails_val)" = 1 ]

setup boot-crash "1 none" "1 none" "1 none" "1 none"
launch --boot
check "three starts nobody could use, then no more" [ "$(calls)" = 3 ]
check "the last of them without add-ons" sh -c "grep '^khome ' '$T/calls' | sed -n 3p | grep -q 'SAFE=1'"
check "then the PocketBook's own home screen" [ "$(stock_calls)" = 1 ]
check "says why on screen" screen_has "khome could not start 3 times"
check "the count is kept" [ "$(fails_val)" = 3 ]
reboot_device
launch --boot
check "next start of the device: the PocketBook's own home screen, no khome" sh -c "[ $(calls) = 3 ] && [ $(stock_calls) = 2 ]"
echo "0 input" >"$T/plan"
launch
check "opening khome as an app and using it..." [ "$(fails_val)" = 0 ]
reboot_device
echo "0 stock" >"$T/plan"
launch --boot
check "...makes it the home screen again" [ "$(calls)" = 5 ]

setup boot-hang "0 devreboot" "0 devreboot" "0 devreboot" "0 none"
launch --boot; reboot_device
launch --boot; reboot_device
launch --boot; reboot_device
check "three forced restarts of a khome that hangs" [ "$(calls)" = 3 ]
launch --boot
check "the fourth start is the PocketBook's own home screen" sh -c "[ $(calls) = 3 ] && [ $(stock_calls) = 1 ]"

setup boot-off "0 none"
: >"$E/KHOME_OFF"
launch --boot -x
check "a file named KHOME_OFF: the PocketBook's own home screen, no khome" sh -c "[ $(calls) = 0 ] && [ $(stock_calls) = 1 ]"

setup boot-missing "0 none"
rm -f "$K/luajit"
launch --boot
check "khome's files missing: the PocketBook's own home screen" sh -c "[ $(calls) = 0 ] && [ $(stock_calls) = 1 ]"

setup boot-nocount "0 none"
mkdir "$K/khome.fails"
launch --boot
check "the count can't be saved: no khome (it would have no safety net)" sh -c "[ $(calls) = 0 ] && [ $(stock_calls) = 1 ]"
check "logged" log_has "can't be saved"

setup boot-once "0 none"
: >"$K/khome.stock-once"
launch --boot
check "a request left for the next start: the PocketBook's own home screen" sh -c "[ $(calls) = 0 ] && [ $(stock_calls) = 1 ]"
check "the request is used up" [ ! -e "$K/khome.stock-once" ]
check "it holds until the device restarts" [ -e "$T/tmp/khome.stock" ]

setup boot-usb "0 usb" "0 stock"
launch --boot
check "closed while a computer borrows the storage: khome waits and starts again" [ "$(calls)" = 2 ]
check "logged" log_has "The storage is back"
check "nothing was treated as a crash" sh -c "! grep -q 'unexpectedly' '$K/khome.log'"

echo "Coming from khome 0.4 or older (the engine was in applications/koreader)"
# What such a PocketBook looks like once the new release has been copied onto it.
old_install() {
    O="$E/applications/koreader"
    mkdir -p "$O/settings" "$O/plugins/khome.koplugin" "$O/plugins/mine.koplugin" "$O/khome-apps/browser" "$O/ota"
    echo "v0.4.0" >"$O/khome-version"; echo "old engine" >"$O/reader.lua"; echo "ELF" >"$O/luajit"
    echo 'return { mine = true }' >"$O/settings.reader.lua"; echo "a setting" >"$O/settings/one.lua"
    echo "old plugin" >"$O/plugins/khome.koplugin/main.lua"; echo "my plugin" >"$O/plugins/mine.koplugin/main.lua"
    echo "an app" >"$O/khome-apps/browser/main.lua"; echo "old log" >"$O/khome.log"; echo 2 >"$O/khome.fails"
    mkdir -p "$K/plugins/khome.koplugin"; echo "new plugin" >"$K/plugins/khome.koplugin/main.lua"
    printf '#!/bin/sh\nexec /bin/sh /mnt/ext1/applications/khome.app "$@"\n' >"$E/system/bin/koreader.app"
}
setup movein "0 none"; old_install
launch
check "khome started, from its own folder" sh -c "[ $(calls) = 1 ] && grep -q 'cwd=$K' '$T/calls'"
check "settings came along" sh -c "grep -q mine '$K/settings.reader.lua' && [ -f '$K/settings/one.lua' ]"
check "the owner's plugin and installed app came along" sh -c "[ -f '$K/plugins/mine.koplugin/main.lua' ] && [ -f '$K/khome-apps/browser/main.lua' ]"
check "the log and the count of failed starts came along" sh -c "grep -q 'old log' '$K/khome.log' && [ -f '$K/khome.fails' ]"
check "what the new version ships was not replaced by the old copy" sh -c "! grep -q 'old engine' '$K/reader.lua' && grep -q 'new plugin' '$K/plugins/khome.koplugin/main.lua'"
check "the old folder is gone" [ ! -e "$E/applications/koreader" ]
check "the old 'open with' forwarder still leads to khome" grep -q "applications/khome.app" "$E/system/bin/koreader.app"
check "said so on screen, and logged" sh -c "grep -q 'own folder' '$T/screen' && grep -q 'Moved in' '$K/khome.log'"
setup movein-boot "0 stock"; old_install
launch --boot
check "the same when started as the home screen" sh -c "[ $(calls) = 1 ] && grep -q mine '$K/settings.reader.lua' && [ ! -e '$E/applications/koreader' ]"

echo "A KOReader of the owner's own, next to khome"
setup beside "0 none"
mkdir -p "$E/applications/koreader/settings"
echo "KOReader's own" >"$E/applications/koreader/reader.lua"; echo "ELF" >"$E/applications/koreader/luajit"
echo 'return { theirs = true }' >"$E/applications/koreader/settings.reader.lua"
echo "KOReader's launcher" >"$E/applications/koreader.app"; echo "KOReader's own" >"$E/system/bin/koreader.app"
(cd "$E" && find applications/koreader applications/koreader.app system -type f | sort | while read -r f; do sha256sum "$f"; done) >"$T/before"
mkzip new v0.3.0
stage "$T/new.zip"
launch
(cd "$E" && find applications/koreader applications/koreader.app system/bin/koreader.app -type f | sort | while read -r f; do sha256sum "$f"; done) >"$T/after"
check "khome started and updated itself" sh -c "[ $(calls) = 1 ] && [ \"\$(cat '$K/khome-version')\" = v0.3.0 ]"
check "KOReader's folder, launcher and 'open with' entry: not one file added, changed or removed" cmp -s "$T/before" "$T/after"
check "khome took no settings from it" [ ! -e "$K/settings.reader.lua" ]
check "khome's own 'open with' forwarder arrived under khome's name" grep -q "applications/khome.app" "$E/system/bin/khome.app"
for stray in applications/koreader/reader.lua applications/koreader.app system/bin/koreader.app; do
    setup "update-over-koreader" "0 none"
    mkzip over v0.3.0 "$stray"
    stage "$T/over.zip"
    launch
    check "a package with $stray in it: refused, nothing written" sh -c "[ \"\$(cat '$K/khome-version')\" = v0.2.0 ] && [ ! -e '$E/$stray' ] && grep -q 'write over KOReader' '$K/khome.log'"
done

echo "Updates"
setup update-good "85 none" "0 none"
mkzip new v0.3.0 applications/khome/new-file.lua
echo "mine" >"$K/settings.reader.lua"
stage "$T/new.zip"
launch
check "the waiting update was unpacked" [ "$(cat "$K/khome-version")" = v0.3.0 ]
check "new files arrived" [ -f "$K/new-file.lua" ]
check "files the new version no longer ships are gone" [ ! -e "$K/old-file.lua" ]
check "the owner's settings are untouched" [ "$(cat "$K/settings.reader.lua")" = mine ]
check "the package is removed afterwards" sh -c "[ ! -e '$K/ota/khome-update.zip' ] && [ ! -e '$K/ota/khome-update.zip.sha256' ]"
check "it was unpacked onto the storage, before khome started" sh -c "sed -n 1,2p '$T/calls' | grep -q 'unpack -x in $E'"
check "no start-with-the-PocketBook file appeared by itself" [ ! -e "$E/system/bin/bookshelf.app" ]
check "khome started afterwards" [ "$(calls)" -ge 1 ]
check "logged" log_has "Updated to v0.3.0"

setup update-slot "0 none"
mkzip new v0.3.0
cp "$K/khome/boot-forwarder.sh" "$E/system/bin/bookshelf.app"
stage "$T/new.zip"
launch
check "our own forwarder in the firmware's slot is kept current" grep -q "forwarder of v0.3.0" "$E/system/bin/bookshelf.app"
setup update-foreign-slot "0 none"
mkzip new v0.3.0
echo "#!/bin/sh someone else's home screen" >"$E/system/bin/bookshelf.app"
stage "$T/new.zip"
launch
check "someone else's home screen in that slot is left alone" grep -q "someone else" "$E/system/bin/bookshelf.app"

setup update-badsum "0 none"
mkzip new v0.3.0
stage "$T/new.zip" 0000000000000000000000000000000000000000000000000000000000000000
launch
check "checksum mismatch: nothing unpacked" [ "$(cat "$K/khome-version")" = v0.2.0 ]
check "the damaged package is thrown away" [ ! -e "$K/ota/khome-update.zip" ]
check "khome still starts" [ "$(calls)" = 1 ]
check "logged" log_has "checksum mismatch"

setup update-nosum "0 none"
mkzip new v0.3.0
stage "$T/new.zip" none
launch
check "no checksum: nothing unpacked" sh -c "[ \"\$(cat '$K/khome-version')\" = v0.2.0 ] && [ ! -e '$K/ota/khome-update.zip' ]"

setup update-notkhome "0 none"
mkdir -p "$T/w/applications/khome"; echo x >"$T/w/applications/khome/reader.lua"
(cd "$T/w" && zip -q -r "$T/plain.zip" .)
stage "$T/plain.zip"
launch
check "not a khome package: refused" sh -c "[ \"\$(cat '$K/khome-version')\" = v0.2.0 ] && grep -q \"isn't a khome package\" '$K/khome.log'"

setup update-stray "0 none"
mkzip stray v0.3.0 Books/evil.txt
stage "$T/stray.zip"
launch
check "files outside khome's folders: refused, nothing written" sh -c "[ \"\$(cat '$K/khome-version')\" = v0.2.0 ] && [ ! -e '$E/Books/evil.txt' ]"

setup update-home "0 none"
mkzip home v0.3.0 system/bin/bookshelf.app
stage "$T/home.zip"
launch
check "a package that brings its own home screen: refused" sh -c "[ \"\$(cat '$K/khome-version')\" = v0.2.0 ] && [ ! -e '$E/system/bin/bookshelf.app' ]"
check "logged" log_has "part of the PocketBook's own software"

setup update-launcher "0 none"
mkzip new v0.3.0
# The new version's launcher is different: it must take over after the update.
sed -i '2i echo "new-launcher $*" >>"$FAKE_T/calls"' "$T/build-new/applications/khome.app"
rm -f "$T/new.zip"; (cd "$T/build-new" && zip -q -r "$T/new.zip" .)
stage "$T/new.zip"
launch
check "after an update the new launcher carries on" call_has "new-launcher"
check "and khome starts once" [ "$(calls)" = 1 ]

setup update-boot "0 stock"
mkzip new v0.3.0
stage "$T/new.zip"
launch --boot
check "as the home screen, too, the update goes in first" sh -c "[ \"\$(cat '$K/khome-version')\" = v0.3.0 ] && [ $(calls) = 1 ]"

echo "The boot forwarder (system/bin/bookshelf.app)"
# The real file, with its two fixed paths pointed at the fake device.
forwarder() { # args...
    sed -e "s|/mnt/ext1|$E|g" -e "s|/ebrmain/bin/bookshelf.app|$T/stock.app|" -e "s|/bin/sh |$BB_SH |g" \
        "$SRC/bookshelf.app" >"$T/forwarder"
    FAKE_T="$T" KHOME_US="$E" KHOME_VAR_TMP="$T/tmp" KHOME_STOCK_HOME="$T/stock.app" KHOME_SH="$BB_SH" \
        KHOME_RESTART_DELAY=0 KHOME_USB_POLL=1 timeout 60 "$BB_SH" "$T/forwarder" "$@" >"$T/out" 2>&1
}
setup fwd-normal "0 stock"
forwarder -a
check "hands over to khome's launcher, as the home screen" call_has "BOOT=1"
check "and from there to the PocketBook's own, with the firmware's arguments" call_has "stock args=\[-a\]"
setup fwd-off "0 none"
: >"$E/KHOME_OFF"
forwarder
check "KHOME_OFF: the PocketBook's own home screen, khome's launcher not even run" sh -c "[ $(calls) = 0 ] && [ $(stock_calls) = 1 ] && [ ! -e '$K/khome.log' ]"
setup fwd-gone "0 none"
rm -rf "$E/applications"
forwarder
check "khome deleted: the PocketBook's own home screen" [ "$(stock_calls)" = 1 ]
setup fwd-cut "0 none"
head -n 60 "$SRC/khome.app" >"$E/applications/khome.app"
forwarder
check "a launcher cut short (a damaged copy): the PocketBook's own home screen" sh -c "[ $(calls) = 0 ] && [ $(stock_calls) = 1 ]"
setup fwd-broken "0 none"
{ sed '$d' "$SRC/khome.app"; echo 'if then fi ((('; echo '# khome-launcher-end'; } >"$E/applications/khome.app"
forwarder
check "a launcher that isn't valid shell: the PocketBook's own home screen" sh -c "[ $(calls) = 0 ] && [ $(stock_calls) = 1 ]"
check "the forwarder never mentions a path outside the storage and the firmware's home" sh -c "! grep -v '^#' '$SRC/bookshelf.app' | grep -E '/(etc|usr|var|mnt/secure)/' "
check "the real forwarder carries the mark khome recognises it by" grep -q '^# khome-boot-forwarder' "$SRC/bookshelf.app"
check "the real launcher ends with the line the forwarder looks for" [ "$(tail -n 1 "$SRC/khome.app")" = "# khome-launcher-end" ]

echo
echo "passed: $PASS  failed: $FAIL"
[ "$FAIL" -eq 0 ]
