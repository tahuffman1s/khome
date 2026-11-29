#!/bin/sh
# "Open with KOReader" in the PocketBook's own library ends up here; khome opens the book.
exec /bin/sh /mnt/ext1/applications/khome.app "$@"
