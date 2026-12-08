#!/usr/bin/env python3
"""khome for eros: make the eros package out of the PocketBook one.

  python3 platform/eros/package.py khome-pocketbook-v1.2.3.zip [OUTDIR]

eros is its owner's own system for the PocketBook InkPad Lite (PB970): its own
kernel and e-ink driver, no PocketBook firmware. It runs the same ARM build as the
"pocketbook" target (soft-float, /lib/ld-linux.so.3), so the package is that build,
minus what only works with PocketBook's firmware underneath, plus the files in
platform/eros/overlay (the launcher, its root helper and settings). The device layer
itself is part of every build (frontend/device/eros/), like any other device's.

Result: OUTDIR/khome-eros-<version>.zip (default OUTDIR: the current folder), laid
out like the card it is copied to:

  applications/khome/      khome, with eros/ added
  eros/khome.conf.example  settings for the launcher

The overlay only adds files: if one would replace a file of the PocketBook build,
nothing is written and the exit status is 1.
"""
import os
import sys
import zipfile

HERE = os.path.dirname(os.path.abspath(__file__))
OVERLAY = os.path.join(HERE, "overlay")
TREE = "applications/khome/"

# Only works with PocketBook's firmware underneath (InkView, its app list, its
# updater's staging files). A name is a file or a whole folder.
DROP = [
    "libs/libinkview-compat.so",
    "fbdepth",
    "khome-browser",
    "plugins/pocketbooksync.koplugin",
    "ota/khome-update.zip",
    "ota/khome-update.zip.sha256",
    "ota/khome-update.zip.tag",
]


def dropped(rel):
    return any(rel == d or rel.startswith(d + "/") for d in DROP)


def main(argv):
    if len(argv) not in (2, 3):
        sys.stderr.write(__doc__)
        return 2
    src, outdir = argv[1], (argv[2] if len(argv) == 3 else ".")
    name = os.path.basename(src)
    if not name.startswith("khome-pocketbook-v"):
        sys.stderr.write("package.py: needs the pocketbook build (khome-pocketbook-v*.zip), not %s\n" % name)
        return 2

    with zipfile.ZipFile(src) as zin:
        version = zin.read(TREE + "khome-version").decode().split()[0]
        overlay = []
        for d, _dirs, files in os.walk(OVERLAY):
            for f in files:
                path = os.path.join(d, f)
                overlay.append((TREE + os.path.relpath(path, OVERLAY).replace(os.sep, "/"), path))
        overlay.sort()
        names = set(zin.namelist())
        clash = [arc for arc, _ in overlay if arc in names]
        if clash:
            sys.stderr.write("package.py: the overlay would replace the PocketBook build's %s\n" % ", ".join(clash))
            return 1

        os.makedirs(outdir, exist_ok=True)
        out = os.path.join(outdir, "khome-eros-%s.zip" % version)
        kept = 0
        with zipfile.ZipFile(out + ".part", "w", zipfile.ZIP_DEFLATED) as zout:
            for info in zin.infolist():
                if not info.filename.startswith(TREE) or dropped(info.filename[len(TREE):]):
                    continue
                zout.writestr(info, zin.read(info), compress_type=zipfile.ZIP_DEFLATED)
                kept += 1
            for arc, path in overlay:
                zout.write(path, arc)
            zout.write(os.path.join(HERE, "khome.conf.example"), "eros/khome.conf.example")
        os.replace(out + ".part", out)
    print("%s: %d files from %s, %d from the overlay" % (out, kept, name, len(overlay)))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
