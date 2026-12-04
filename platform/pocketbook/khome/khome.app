#!/bin/sh
# khome on a PocketBook: the launcher.
#
#   khome.app [book]    opened from the PocketBook's list of apps (or to open a book)
#   khome.app --boot    started by the PocketBook as its home screen (see below)
#
# Nothing of the PocketBook's own software is ever changed. khome is an app; the
# PocketBook's own home screen is always one step away:
#
#   - Closing khome, or khome failing to start, gives the PocketBook's screen back.
#   - "Start khome when the PocketBook starts" (Settings) puts a tiny forwarder
#     (bookshelf.app, next to this file in the source) into the place where the
#     firmware looks for a home screen of the owner's choosing:
#     system/bin/bookshelf.app on the internal storage. The forwarder runs this file
#     with --boot, and this file decides at every start between khome and the
#     PocketBook's own home screen (go_stock below lists the reasons for the latter).
#     Deleting that one file, or a file named KHOME_OFF at the top of the storage,
#     turns it off again; so does three failed starts in a row.
#
# Every path can be overridden with a KHOME_* variable, so the tests can run this
# against a fake PocketBook (tools/khome-tests/run_pocketbook_tests.sh).

# Work around PocketBook firmware 6.11.1480 rejecting executable-stack system libraries.
# See https://github.com/koreader/koreader/issues/15720#issuecomment-5059698020
export GLIBC_TUNABLES="${GLIBC_TUNABLES}${GLIBC_TUNABLES:+:}glibc.rtld.execstack=2"
export LC_ALL="en_US.UTF-8"

EXT1="${KHOME_US:-/mnt/ext1}"
TMP="${KHOME_VAR_TMP:-/tmp}"
# The reading engine (this KOReader fork) has its own folder next to this launcher. A
# KOReader the owner installs for themselves (applications/koreader) is theirs: khome
# never touches it.
KOREADER_DIR="${KHOME_KOREADER_DIR:-$EXT1/applications/khome}"
OLD_KOREADER_DIR="${KHOME_OLD_KOREADER_DIR:-$EXT1/applications/koreader}" # khome 0.4 and older
STOCK_HOME="${KHOME_STOCK_HOME:-/ebrmain/bin/bookshelf.app}"
INSTALLED="$EXT1/applications/khome.app"
SH="${KHOME_SH:-/bin/sh}"

LOG="$KOREADER_DIR/khome.log"
FAILS="$KOREADER_DIR/khome.fails"         # starts in a row nobody could use (kept across restarts)
STOCK_ONCE="$KOREADER_DIR/khome.stock-once" # "show the PocketBook's own home until the next restart"
STOCK_FLAG="$TMP/khome.stock"              # the same, once it is happening (gone after a restart)
ACTION="$TMP/khome.action"                 # what khome asked for as it closed
UPDATE_ZIP="$KOREADER_DIR/ota/khome-update.zip"

MAX_FAILS="${KHOME_MAX_FAILS:-3}"
RESTART_DELAY="${KHOME_RESTART_DELAY:-3}"
USB_POLL="${KHOME_USB_POLL:-2}"
# Restart and "special" exit codes of the reading engine.
RC_RESTART=85

MODE=app
if [ "$1" = --boot ]; then
    MODE=boot
    shift
fi

log() {
    [ -d "$KOREADER_DIR" ] || return 0
    echo "$(date '+%Y-%m-%d %H:%M:%S') [$MODE] $*" >>"$LOG" 2>/dev/null
}

# A message in the middle of the screen. Never needed for anything to work.
say() {
    [ -x "$KOREADER_DIR/fbink" ] || return 0
    "$KOREADER_DIR/fbink" -q -y -7 -pmh "$1" >/dev/null 2>&1
    [ -n "$2" ] && "$KOREADER_DIR/fbink" -q -y -5 -pm "$2" >/dev/null 2>&1
    return 0
}

# Hand the screen to the PocketBook's own home screen, for good (this process becomes
# it). Only ever called when started as the home screen.
#   go_stock "<why, for the log>" "$@"
go_stock() {
    log "PocketBook's own home screen: $1"
    shift
    cd / 2>/dev/null
    if [ -f "$STOCK_HOME" ]; then
        exec "$STOCK_HOME" "$@"
    fi
    # Nothing to hand over to (not a PocketBook?): just end.
    exit 0
}

fails_get() {
    n="$(cat "$FAILS" 2>/dev/null | tr -cd '0-9')"
    echo "${n:-0}"
}

# Writes the counter and makes sure it really was written: a counter that cannot be
# kept is no safety net at all.
fails_set() {
    echo "$1" >"$FAILS" 2>/dev/null
    sync
    [ "$(fails_get)" = "$1" ]
}

trim_log() {
    [ -f "$LOG" ] || return 0
    lines="$(wc -l <"$LOG" 2>/dev/null | tr -d ' ')"
    case "$lines" in '' | *[!0-9]*) return 0 ;; esac
    if [ "$lines" -gt 300 ]; then
        tail -n 300 "$LOG" >"$LOG.new" 2>/dev/null && mv -f "$LOG.new" "$LOG"
    fi
}

engine_present() {
    [ -f "$KOREADER_DIR/reader.lua" ] && [ -f "$KOREADER_DIR/luajit" ]
}

# --- started as the home screen: the checks that need nothing from the storage --------

if [ "$MODE" = boot ]; then
    # Asked for earlier in this run of the device.
    [ -e "$STOCK_FLAG" ] && go_stock "asked for until the next restart" "$@"
    # The switch anyone can make from a computer.
    [ -e "$EXT1/KHOME_OFF" ] && go_stock "a file named KHOME_OFF is on the storage" "$@"
    engine_present || go_stock "khome's files are missing" "$@"
fi

# --- run from a copy, so an update can replace this file while it runs ---------------

# The copy is put in place in one step (a rename): another khome may be running from it.
copy_launcher() { # from
    cp -pf "$1" "$TMP/khome.app.$$" 2>/dev/null && chmod 755 "$TMP/khome.app.$$" 2>/dev/null &&
        mv -f "$TMP/khome.app.$$" "$TMP/khome.app" 2>/dev/null && return 0
    rm -f "$TMP/khome.app.$$"
    return 1
}

if [ "$(dirname "$0")" != "$TMP" ] && [ -z "$KHOME_NO_RELOCATE" ]; then
    if copy_launcher "$0"; then
        if [ "$MODE" = boot ]; then
            exec "$SH" "$TMP/khome.app" --boot "$@"
        else
            exec "$SH" "$TMP/khome.app" "$@"
        fi
    fi
    # No copy could be made: carry on from here (updates then wait for a restart).
fi

# khome's own libraries first: InkView is the system's, and loads its own.
export LD_LIBRARY_PATH="${KOREADER_DIR}/libs${LD_LIBRARY_PATH+:}${LD_LIBRARY_PATH}"
# How a second start tells the running one which book to open.
export KO_PATH_OPEN_BOOK="$TMP/.khome.open"
export KO_EXIT_CODE="$TMP/.khome.exit"
export STARDICT_DATA_DIR="data/dict"
export KHOME=1

# --- opened while khome is already running: bring that one to the front ---------------

if [ "$MODE" = app ]; then
    running="$(cat "$TMP/khome.pid" 2>/dev/null | tr -cd '0-9')"
    if [ -n "$running" ] && [ -e "/proc/$running" ] && [ "$running" != "$$" ]; then
        echo "$@" >"$KO_PATH_OPEN_BOOK"
        iv2sh=/ebrmain/bin/iv2sh
        [ -f /usr/bin/iv2sh ] && iv2sh=/usr/bin/iv2sh
        [ -n "$KHOME_IV2SH" ] && iv2sh="$KHOME_IV2SH"
        exec "$iv2sh" SetActiveTask "$running" 0
    fi
fi

# Only on rooted devices: lets khome read touches directly (quicker, and the device
# can sleep longer between them). Without root nothing happens.
if [ -x /mnt/secure/su ] && [ -z "$KHOME_US" ]; then
    /mnt/secure/su /bin/chmod 644 /dev/input/* >/dev/null 2>&1
fi

# --- moving in from khome 0.4 and older ----------------------------------------------
#
# Those versions kept the reading engine, and with it the settings, reading history,
# fonts, dictionaries and installed apps, in applications/koreader. The first start of
# a newer khome moves all of that into khome's own folder and removes the old copy of
# the engine. Only a folder that khome itself made (it holds khome's version file) is
# ever looked at; a KOReader of the owner's own is left exactly as it is.

# Moves everything from one folder into another that the other doesn't have yet. What
# both have stays as it is in the other: those are the files the new version ships.
merge_into() { # from to
    [ -d "$1" ] || return 1
    mkdir -p "$2" 2>/dev/null || return 1
    m_list="$TMP/khome-merge.list"
    m_bad="$TMP/khome-merge.failed"
    rm -f "$m_bad"
    # Whole folders first (parents come before what is inside them), then single files.
    (cd "$1" && find . -type d) >"$m_list" 2>/dev/null || return 1
    while IFS= read -r m_f; do
        [ "$m_f" = . ] && continue
        [ -d "$1/$m_f" ] || continue # went along with its parent
        [ -e "$2/$m_f" ] && continue
        mv "$1/$m_f" "$2/$m_f" 2>/dev/null || : >"$m_bad"
    done <"$m_list"
    (cd "$1" && find . ! -type d) >"$m_list" 2>/dev/null || return 1
    while IFS= read -r m_f; do
        [ -e "$2/$m_f" ] && continue
        mv "$1/$m_f" "$2/$m_f" 2>/dev/null || : >"$m_bad"
    done <"$m_list"
    rm -f "$m_list"
    if [ -e "$m_bad" ]; then
        rm -f "$m_bad"
        return 1
    fi
    return 0
}

move_in() {
    [ -f "$OLD_KOREADER_DIR/khome-version" ] || return 0
    # Without the new engine in place there is nothing to move into.
    engine_present || return 0
    say "Moving khome into its own folder..." "This takes a moment."
    if ! merge_into "$OLD_KOREADER_DIR" "$KOREADER_DIR"; then
        sync
        log "Not everything could be moved from $OLD_KOREADER_DIR; it is kept, and khome tries again at its next start."
        return 1
    fi
    rm -rf "${OLD_KOREADER_DIR:?}"
    sync
    log "Moved in from $OLD_KOREADER_DIR. khome now lives in $KOREADER_DIR only."
    return 0
}

move_in

echo $$ >"$TMP/khome.pid"
trim_log

# --- a downloaded update, waiting to be unpacked ----------------------------------------
#
# khome's Updates screen downloads a release, checks it against the checksum
# published with it, and leaves it here with that checksum next to it. Nothing else is
# ever unpacked: the package must be a khome package, with files only where a khome
# package has them, and it can never turn on "start with the PocketBook" by itself.

update_discard() { # why
    log "Update not installed: $1"
    rm -f "$UPDATE_ZIP" "$UPDATE_ZIP.sha256" "$TMP/khome-update.list" "$TMP/khome-old.index"
}

apply_update() {
    [ -f "$UPDATE_ZIP" ] || return 0
    unpack="$KOREADER_DIR/unpack"
    list="$TMP/khome-update.list"
    old_index="$TMP/khome-old.index"

    want="$(head -n 1 "$UPDATE_ZIP.sha256" 2>/dev/null | tr -cd '0-9a-f')"
    if [ "${#want}" != 64 ]; then
        update_discard "it came without a checksum"
        return 1
    fi
    if command -v sha256sum >/dev/null 2>&1; then
        got="$(sha256sum "$UPDATE_ZIP" 2>/dev/null | awk '{print $1}')"
        if [ "$got" != "$want" ]; then
            update_discard "the download is damaged (checksum mismatch)"
            say "The khome update was damaged." "Nothing was changed."
            return 1
        fi
    else
        log "No sha256sum on this device: relying on the check khome made after downloading."
    fi
    if [ ! -x "$unpack" ]; then
        update_discard "the unpacking tool is missing"
        return 1
    fi
    if ! "$unpack" -l "$UPDATE_ZIP" >"$list" 2>/dev/null; then
        update_discard "the package can't be read"
        return 1
    fi
    if ! grep -qx 'applications/khome/reader.lua' "$list" ||
        ! grep -qx 'applications/khome/khome-version' "$list" ||
        ! grep -qx 'applications/khome.app' "$list"; then
        update_discard "it isn't a khome package for a PocketBook"
        return 1
    fi
    if grep -v -E '^(applications|system)/' "$list" | grep -q . || grep -q -F '..' "$list"; then
        update_discard "it has files where they don't belong"
        return 1
    fi
    if grep -q -E '^system/bin/(bookshelf|taskmgr|explorer|scanner|mpd|front-light)\.app$' "$list"; then
        update_discard "it would replace a part of the PocketBook's own software"
        return 1
    fi
    # KOReader's places are not khome's.
    if grep -q -E '^(applications/koreader(/|\.app$)|system/bin/koreader\.app$)' "$list"; then
        update_discard "it would write over KOReader"
        return 1
    fi

    say "Updating khome..." "This takes a few minutes."
    log "Unpacking the update."
    rm -f "$old_index"
    [ -f "$KOREADER_DIR/ota/package.index" ] && cp -f "$KOREADER_DIR/ota/package.index" "$old_index"
    if ! (cd "$EXT1" && "$unpack" -x "$UPDATE_ZIP" >/dev/null 2>&1); then
        sync
        log "Unpacking failed; khome may be half-updated."
        say "The khome update could not be finished." "Free some space and update again."
        rm -f "$UPDATE_ZIP" "$UPDATE_ZIP.sha256" "$list" "$old_index"
        return 1
    fi
    # Files the old version shipped and the new one doesn't.
    if [ -f "$old_index" ] && [ -f "$KOREADER_DIR/ota/package.index" ]; then
        grep -xvFf "$KOREADER_DIR/ota/package.index" "$old_index" |
            grep -E '^applications/(khome/|khome\.app$)' |
            while IFS= read -r f; do
                case "$f" in '' | *..*) continue ;; esac
                rm -f "${EXT1:?}/${f:?}"
            done
    fi
    rm -f "$UPDATE_ZIP" "$UPDATE_ZIP.sha256" "$list" "$old_index"
    # The forwarder in the firmware's slot is ours to keep current, when it is ours.
    slot="$EXT1/system/bin/bookshelf.app"
    fresh="$KOREADER_DIR/khome/boot-forwarder.sh"
    if [ -f "$slot" ] && [ -f "$fresh" ] && grep -q '^# khome-boot-forwarder' "$slot" 2>/dev/null; then
        cmp -s "$slot" "$fresh" || cp -f "$fresh" "$slot"
    fi
    sync
    log "Updated to $(head -n 1 "$KOREADER_DIR/khome-version" 2>/dev/null)."
    return 0
}

# After an update this file itself may be new: carry on as the new one.
restart_as_new() {
    [ -z "$KHOME_NO_RELOCATE" ] || return 0
    [ -f "$INSTALLED" ] || return 0
    cmp -s "$INSTALLED" "$0" && return 0
    copy_launcher "$INSTALLED" || return 0
    log "Carrying on with the new launcher."
    if [ "$MODE" = boot ]; then
        exec "$SH" "$TMP/khome.app" --boot "$@"
    fi
    exec "$SH" "$TMP/khome.app" "$@"
}

# --- one run of khome -----------------------------------------------------------------

# Runs the reading engine until it ends. Sets RC to how it ended: 0 closed, 85 wants to
# be started again, anything else a crash.
#   run_khome [book]
run_khome() {
    cd "$KOREADER_DIR" || {
        RC=1
        return
    }
    if [ -e crash.log ]; then
        tail -c 500000 crash.log >crash.log.new 2>/dev/null && mv -f crash.log.new crash.log
    fi
    rm -f "$KO_EXIT_CODE" "$ACTION"
    ./reader.lua "$@" >>crash.log 2>&1
    # The engine writes its exit code to a file: some firmwares mangle the real one.
    if [ -f "$KO_EXIT_CODE" ]; then
        RC="$(cat "$KO_EXIT_CODE" | tr -cd '0-9')"
        RC="${RC:-42}"
        rm -f "$KO_EXIT_CODE"
    else
        RC=42
    fi
    # Don't sit in the storage: a computer may be about to borrow it.
    cd / 2>/dev/null
}

safe_mode_wanted() {
    if [ -e "$EXT1/KHOME_SAFE" ]; then
        rm -rf "${EXT1:?}/KHOME_SAFE"
        return 0
    fi
    return 1
}

finish() {
    rm -f "$TMP/khome.pid"
    exit "${1:-0}"
}

# --- opened from the PocketBook's apps -----------------------------------------------

if [ "$MODE" = app ]; then
    crashes=0
    RC=$RC_RESTART
    while :; do
        if [ "$RC" = "$RC_RESTART" ]; then
            if apply_update; then restart_as_new "$@"; fi
        fi
        if ! engine_present; then
            log "khome's files are missing."
            say "khome's files are missing." "Copy khome onto the PocketBook again."
            finish 1
        fi
        unset KHOME_SAFE
        if safe_mode_wanted || [ "$crashes" -ge 2 ]; then
            export KHOME_SAFE=1
            log "Starting without add-ons."
        fi
        started="$(date +%s)"
        run_khome "$@"
        # A book is only opened by the first start.
        set --
        case "$RC" in
            0)
                log "Closed."
                finish 0
                ;;
            "$RC_RESTART") crashes=0 ;;
            *)
                ran=$(($(date +%s) - started))
                # Crashes long apart are separate accidents, not a pattern.
                [ "$ran" -ge 60 ] && crashes=0
                crashes=$((crashes + 1))
                log "khome stopped unexpectedly (code $RC, start $crashes of $MAX_FAILS)."
                if [ "$crashes" -ge "$MAX_FAILS" ]; then
                    say "khome could not start." "Your books are safe. Details are in khome.log."
                    sleep "$RESTART_DELAY"
                    finish "$RC"
                fi
                say "khome stopped unexpectedly." "Starting it again..."
                sleep "$RESTART_DELAY"
                ;;
        esac
    done
fi

# --- started by the PocketBook as its home screen -----------------------------------
#
# The way back is always the PocketBook's own home screen, and this process becomes it:
#   - khome asked for it ("Show the PocketBook's own screen")
#   - MAX_FAILS starts in a row that nobody could use. A start only counts as usable
#     once khome has seen a tap or a button: a khome that draws but can't be operated
#     must not keep the device. The count survives restarts of the device.
#   - the count can't be kept, or khome's files are gone
# Firmware arguments ("$@") are passed on to the PocketBook's home screen untouched and
# never to khome, which would take them for a book.

log "Started by the PocketBook as its home screen."
if [ -e "$STOCK_ONCE" ]; then
    rm -f "$STOCK_ONCE"
    : >"$STOCK_FLAG"
    go_stock "asked for until the next restart" "$@"
fi

RC=$RC_RESTART
while :; do
    if [ "$RC" = "$RC_RESTART" ]; then
        if apply_update; then restart_as_new "$@"; fi
    fi
    engine_present || go_stock "khome's files are missing" "$@"

    n="$(fails_get)"
    if [ "$n" -ge "$MAX_FAILS" ]; then
        say "khome could not start $MAX_FAILS times." "Open khome from the apps to try again."
        go_stock "khome could not be used $n times in a row" "$@"
    fi
    unset KHOME_SAFE
    if safe_mode_wanted || [ "$n" -eq $((MAX_FAILS - 1)) ]; then
        # The last try before giving up: without add-ons.
        export KHOME_SAFE=1
        log "Starting without add-ons."
    fi
    fails_set $((n + 1)) || go_stock "the count of failed starts can't be saved" "$@"

    export KHOME_BOOT=1
    run_khome

    if [ -f "$ACTION" ]; then
        action="$(head -n 1 "$ACTION")"
        rm -f "$ACTION"
        if [ "$action" = stock ]; then
            rm -f "$STOCK_ONCE"
            : >"$STOCK_FLAG"
            go_stock "asked for until the next restart" "$@"
        fi
    fi
    case "$RC" in
        "$RC_RESTART") continue ;;
        0)
            # Closed by the PocketBook itself: it is shutting down, or a computer is
            # borrowing the storage. Wait for the storage, then start again.
            sleep "$USB_POLL"
            if ! engine_present; then
                log "The storage is away (connected to a computer?). Waiting for it."
                while ! engine_present; do sleep "$USB_POLL"; done
                log "The storage is back."
            fi
            RC=$RC_RESTART
            ;;
        *)
            log "khome stopped unexpectedly (code $RC)."
            say "khome stopped unexpectedly." "Starting it again..."
            sleep "$RESTART_DELAY"
            ;;
    esac
done

# The forwarder checks for this last line: a launcher cut short is never run.
# khome-launcher-end
