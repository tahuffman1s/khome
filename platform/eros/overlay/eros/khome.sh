#!/bin/sh
# khome on eros: the launcher. Started as root by /sbin/eros-khome (from
# /etc/eros/rc.local of the root filesystem) once the card is mounted:
#
#   sh /mnt/ext1/applications/khome/eros/khome.sh
#
# It lets the user "reader" at the screen, the input devices and the frontlight,
# starts the root helper (eros/helper.sh), then runs khome and starts it again
# whenever it ends, for as long as the device is on. What khome asks for on its way
# out (a word in $TMP/khome.action) is done here: poweroff, reboot.
#
# There is no other interface to fall back to. If khome cannot be kept running
# (KHOME_MAX_FAILS crashes in a row) the launcher stops and says so in the kernel
# log; the device is then reachable only through the USB shell and ssh that /init
# set up (docs/userspace.md).
#
# Its own lines go to the kernel log, which is the console of this device
# (tools/boot/fel-log.sh reads it). Settings: eros/khome.conf on the card, see
# eros/khome.conf.example there.
#
# Every path can be moved with a variable so khome/test/ can run this file on a
# computer against a fake device.

export PATH=${KHOME_PATH:-/sbin:/bin}

DIR=${KHOME_KOREADER_DIR:-$(cd "$(dirname "$0")/.." && pwd)}
CARD=${EROS_STORAGE:-/mnt/ext1}
TMP=${KHOME_VAR_TMP:-/tmp}
KMSG=${KHOME_KMSG:-/dev/kmsg}
VAR_LOCAL=${KHOME_VAR_LOCAL:-/var/local}
HELPER_DIR=${EROS_HELPER_DIR:-/run/khome}
FB_DEV=${EROS_FB_DEV:-/dev/fb0}
INPUT_DIR=${EROS_INPUT_DIR:-/dev/input}
BACKLIGHT_DIR=${EROS_BACKLIGHT_DIR:-/sys/class/backlight}

KHOME_USER=reader
KHOME_LOG=file
KHOME_DEBUG=0
KHOME_MAX_FAILS=5
KHOME_RESTART_DELAY=2
# Shorter than this and a run counts as a failed start.
KHOME_MIN_RUN=30
EROS_FB=${EROS_FB:-native}
EROS_TOUCH=${EROS_TOUCH:-}
EROS_FL_SWAP=${EROS_FL_SWAP:-0}
EROS_BYTECODE=${EROS_BYTECODE:-0}

CONF=${KHOME_CONF:-$CARD/eros/khome.conf}
# shellcheck disable=SC1090
[ -f "$CONF" ] && . "$CONF"

ACTION=$TMP/khome.action
PIDFILE=$TMP/khome.pid
OUT=$DIR/crash.log
RC_RESTART=85

log() {
	echo "khome: $*" >>"$KMSG"
}

if [ ! -f "$DIR/reader.lua" ] || [ ! -f "$DIR/luajit" ] || [ ! -f "$DIR/eros/init.lua" ]; then
	log "no khome for eros in $DIR"
	exit 1
fi

other=$(cat "$PIDFILE" 2>/dev/null)
if [ -n "$other" ] && [ "$other" != "$$" ] && kill -0 "$other" 2>/dev/null; then
	log "already running (pid $other)"
	exit 1
fi
echo $$ >"$PIDFILE"

# --- what the user "reader" needs to open ---------------------------------------------

grant() {
	# khome keeps small state files (its count of failed starts, a key) in
	# var_local/khome. On eros that is in memory and empty after every boot.
	mkdir -p "$VAR_LOCAL/khome"
	[ "$KHOME_USER" = root ] && return 0
	chgrp "$KHOME_USER" "$VAR_LOCAL/khome" && chmod 770 "$VAR_LOCAL/khome"
	# Groups as in /etc/group of the root filesystem: reader is in video and input.
	if [ -e "$FB_DEV" ]; then
		chgrp video "$FB_DEV" && chmod 660 "$FB_DEV"
	fi
	for f in "$INPUT_DIR"/event*; do
		[ -e "$f" ] || continue
		chgrp input "$f" && chmod 640 "$f"
	done
	for f in "$BACKLIGHT_DIR"/*/brightness; do
		[ -e "$f" ] || continue
		chgrp video "$f" && chmod 664 "$f"
	done
}

# --- the root helper -------------------------------------------------------------------

HELPER_PID=
start_helper() {
	[ -f "$DIR/eros/helper.sh" ] || return 0
	mkdir -p "$HELPER_DIR"
	sh "$DIR/eros/helper.sh" "$HELPER_DIR" "$KHOME_USER" &
	HELPER_PID=$!
}

stop_helper() {
	[ -n "$HELPER_PID" ] && kill "$HELPER_PID" 2>/dev/null
	HELPER_PID=
}

# --- one run of khome ------------------------------------------------------------------

# Files khome opens while it starts, read into memory ahead of it. Costs nothing if
# the list or the applet is missing.
warm_up() {
	[ -f "$DIR/eros/readahead.list" ] || return 0
	(
		cd "$DIR" || exit 0
		if [ "$EROS_BYTECODE" = 1 ] && [ -f cache/eros-bc/STAMP ]; then
			# The compiled copies are what will be read, not the source.
			# shellcheck disable=SC2046
			readahead $(sed 's:^\(frontend\|ffi\|common\|plugins\)/.*[.]lua$:cache/eros-bc/&:' eros/readahead.list) 2>/dev/null
		else
			# shellcheck disable=SC2046
			readahead $(cat eros/readahead.list) 2>/dev/null
		fi
	) &
}

# EROS_BYTECODE=1: khome's Lua, compiled once by this device's own LuaJIT, so that
# it is not parsed again at every start (eros/bytecode.lua). Made here when it is
# missing or was made for another version; khome works without it.
compile_lua() {
	[ "$EROS_BYTECODE" = 1 ] || return 0
	(
		cd "$DIR" || exit 0
		export LD_LIBRARY_PATH="$DIR/libs"
		if [ "$KHOME_USER" = root ]; then
			./luajit eros/precompile.lua check 2>&1
		else
			su "$KHOME_USER" -c "exec ./luajit eros/precompile.lua check" 2>&1
		fi
	) | while IFS= read -r line; do log "$line"; done
}

# Sets RC: 0 closed, 85 wants to be started again, anything else a crash.
run_khome() {
	cd "$DIR" || {
		RC=1
		return
	}
	rm -f "$ACTION"
	if [ "$KHOME_LOG" = kmsg ]; then
		out=$KMSG
	else
		out=$OUT
		if [ -f "$out" ]; then
			tail -c 200000 "$out" >"$out.new" 2>/dev/null && mv -f "$out.new" "$out"
		fi
	fi
	set --
	[ "$KHOME_DEBUG" = 1 ] && set -- -d

	# khome's libraries; the system's (glibc, libstdc++) come from the root filesystem.
	export LD_LIBRARY_PATH="$DIR/libs"
	# The eros device layer is chosen here: LuaJIT runs this file before reader.lua.
	export LUA_INIT="@eros/init.lua"
	export KHOME=1
	export KHOME_PLATFORM=eros
	export KHOME_VAR_TMP="$TMP"
	export EROS_FB EROS_TOUCH EROS_FL_SWAP EROS_BYTECODE EROS_FAST_TEXT
	export EROS_STORAGE="$CARD"
	export STARDICT_DATA_DIR=data/dict
	export TESSDATA_PREFIX="$DIR/data"
	export LC_ALL=C

	if [ "$KHOME_USER" = root ]; then
		HOME=$CARD ./luajit reader.lua "$@" >>"$out" 2>&1
	else
		# busybox su keeps the environment (no -l) and sets HOME, USER and the groups.
		su "$KHOME_USER" -c "exec ./luajit reader.lua $*" >>"$out" 2>&1
	fi
	RC=$?
	cd / 2>/dev/null
}

do_action() {
	case $1 in
	poweroff)
		log "powering off"
		stop_helper
		rm -f "$PIDFILE"
		sync
		poweroff -f
		exit 0
		;;
	reboot)
		log "restarting the device"
		stop_helper
		rm -f "$PIDFILE"
		sync
		reboot -f
		exit 0
		;;
	suspend)
		# TODO(eros): suspend. The kernel cannot sleep yet (no CONFIG_SUSPEND, no
		# B288 support for it in mainline); khome never asks for this today.
		log "suspend was asked for and is not there yet"
		;;
	"") ;;
	*)
		log "unknown request '$1' ignored"
		;;
	esac
}

trap 'stop_helper; rm -f "$PIDFILE"; exit 0' TERM INT

log "launcher started for $DIR (khome $(head -n 1 "$DIR/khome-version" 2>/dev/null), screen updates: $EROS_FB, user: $KHOME_USER)"
grant
start_helper
compile_lua

fails=0
while :; do
	unset KHOME_SAFE
	if [ "$fails" -ge 2 ]; then
		# Twice in a row: try without add-ons and user patches.
		export KHOME_SAFE=1
		log "starting without add-ons"
	fi
	warm_up
	started=$(date +%s)
	run_khome
	ran=$(($(date +%s) - started))

	action=
	[ -f "$ACTION" ] && action=$(head -n 1 "$ACTION")
	rm -f "$ACTION"
	log "khome ended with code $RC after ${ran}s${action:+ (asked for: $action)}"
	do_action "$action"

	case $RC in
	0 | "$RC_RESTART")
		fails=0
		;;
	*)
		if [ "$KHOME_LOG" != kmsg ] && [ -f "$OUT" ]; then
			tail -n 15 "$OUT" | while IFS= read -r line; do log "| $line"; done
		fi
		if [ "$ran" -ge "$KHOME_MIN_RUN" ]; then
			fails=1
		else
			fails=$((fails + 1))
		fi
		if [ "$fails" -ge "$KHOME_MAX_FAILS" ]; then
			log "khome could not be started $fails times in a row; giving up. The USB shell is the way in."
			stop_helper
			rm -f "$PIDFILE"
			exit 1
		fi
		;;
	esac
	# Devices that appeared since (a late touch controller) get their permissions too.
	grant
	sleep "$KHOME_RESTART_DELAY"
done
