#!/bin/sh
# khome on eros: the root helper. Started by eros/khome.sh, as root.
#
#   sh helper.sh DIRECTORY USER
#
# khome runs as an ordinary user. The few things it needs root for are asked for by
# name through the pipe DIRECTORY/ctl, which only USER's group may write to; this
# script knows exactly these requests and nothing else:
#
#   wifi up SSID [PASSPHRASE]   wifi down   wifi scan   wifi status
#                         -> /sbin/eros-wifi with the same words (docs/wifi.md)
#   clock "YYYY-MM-DD hh:mm:ss" | "hh:mm"
#                         -> date -s, then hwclock -u -w
#
# A request is one line, fields separated by the unit separator (0x1f):
#   ID <US> COMMAND [<US> ARGUMENT]...
# The answer is the file DIRECTORY/reply.ID: the exit code on the first line, then
# what the command printed. frontend/device/eros/device.lua is the other end.

export PATH=${KHOME_PATH:-/sbin:/bin}

dir=${1:-/run/khome}
user=${2:-reader}
wifi=${EROS_WIFI_SCRIPT:-/sbin/eros-wifi}
ctl=$dir/ctl
US=$(printf '\037')

mkdir -p "$dir" || exit 1
rm -f "$ctl" "$dir"/reply.*
mkfifo "$ctl" || exit 1
if [ "$user" != root ]; then
	# The user may write requests and read (and remove) the answers, nothing more.
	chgrp "$user" "$dir" "$ctl" && chmod 770 "$dir" && chmod 620 "$ctl"
fi

answer() { # id code file
	{
		echo "$2"
		cat "$3"
	} >"$dir/reply.$1.tmp" 2>/dev/null
	[ "$user" = root ] || chgrp "$user" "$dir/reply.$1.tmp"
	chmod 660 "$dir/reply.$1.tmp"
	mv -f "$dir/reply.$1.tmp" "$dir/reply.$1"
	rm -f "$3"
}

# Opened for reading and writing, so the pipe stays open between requests.
exec 3<>"$ctl"
while IFS=$US read -r id cmd a1 a2 a3 rest <&3; do
	case $id in
	"" | *[!0-9-]*) continue ;;
	esac
	out=$dir/out.$id
	code=2
	case $cmd in
	wifi)
		case $a1 in
		up)
			if [ -n "$a2" ] && [ -x "$wifi" ]; then
				if [ -n "$a3" ]; then
					"$wifi" up "$a2" "$a3" >"$out" 2>&1
				else
					"$wifi" up "$a2" >"$out" 2>&1
				fi
				code=$?
			fi
			;;
		down | scan | status)
			if [ -x "$wifi" ]; then
				"$wifi" "$a1" >"$out" 2>&1
				code=$?
			fi
			;;
		esac
		;;
	clock)
		case $a1 in
		[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]\ [0-9][0-9]:[0-9][0-9]:[0-9][0-9] | [0-9][0-9]:[0-9][0-9])
			date -s "$a1" >"$out" 2>&1
			code=$?
			[ "$code" = 0 ] && hwclock -u -w >>"$out" 2>&1
			;;
		esac
		;;
	esac
	[ -f "$out" ] || : >"$out"
	answer "$id" "$code" "$out"
done
