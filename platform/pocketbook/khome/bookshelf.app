#!/bin/sh
# khome-boot-forwarder 1
#
# The PocketBook starts this file as its home screen when it is at
# system/bin/bookshelf.app on the internal storage. khome puts it there when "Start
# khome when the PocketBook starts" is turned on, and takes it away when it is turned
# off. Deleting this file brings the PocketBook's own home screen back for good.
#
# All it does is hand over to khome's launcher, which decides between khome and the
# PocketBook's own home screen. The launcher takes this process over (exec), as the
# firmware knows its home screen by this process. If khome is not there, is switched
# off, or its launcher is damaged, the PocketBook's own home screen starts, exactly as
# if this file did not exist.
KHOME=/mnt/ext1/applications/khome.app
if [ -f "$KHOME" ] && [ ! -e /mnt/ext1/KHOME_OFF ] &&
    [ "$(tail -n 1 "$KHOME" 2>/dev/null)" = "# khome-launcher-end" ] &&
    /bin/sh -n "$KHOME" 2>/dev/null; then
    exec /bin/sh "$KHOME" --boot "$@"
fi
exec /ebrmain/bin/bookshelf.app "$@"
