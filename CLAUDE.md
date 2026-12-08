# khome

khome is this KOReader fork reshaped into a complete e-reader system for **jailbroken
Kindles**: it boots instead of Amazon's interface and provides a home screen, library,
store, apps, terminal and settings. Since 0.2.0 it also runs on **PocketBooks**, as an
app that needs no root and can be made the first screen (the firmware's own slot for a
home screen; off by default). The full brief is `KHOME_PROMPT.md`; milestones and
their state are in `PLAN.md`; every edit to upstream KOReader files is listed in
`KHOME_CHANGES.md`.

## Where things live

| Path | What |
|---|---|
| `platform/kindle/khome/` | Device side, POSIX sh: upstart job, supervisor (`bin/khome.sh`), Recovery, installer (`khomectl.sh`), updater (`khomeupdate.sh`), scriptlets, KUAL menu |
| `platform/pocketbook/khome/` | PocketBook device side, POSIX sh: the launcher (`khome.app`), the boot forwarder (`bookshelf.app`), the "open with" forwarder |
| `platform/eros/`, `frontend/device/eros/` | eros (the owner's own system for the PB970, its own kernel and e-ink driver): the device layer is a KOReader device like the others, chosen by `frontend/device.lua` when `/etc/eros/release` exists; `platform/eros/` has the launcher, its settings, and `package.py`, which makes the eros zip from the pocketbook build (`platform/eros/README.md`) |
| `plugins/khome.koplugin/` | System features: device info, Wi-Fi, KPM apps, power, updates, file transfer. `khome_platform.lua` is the one place that knows what differs between a Kindle and a PocketBook |
| `plugins/khomeui.koplugin/` | The interface: home, library, bottom bar, quick settings, Settings, first run, and the menu inside a book (`khomeui_reader.lua`). Also the shared UI kit (`khomekit.lua`) and the on-screen keyboard (`khomeui_keyboard.lua`), which takes the place of KOReader's |
| `plugins/khomeui.koplugin/apps/` | Built-in apps (Terminal, Remote access, Buttons, …): `app.json` + `main.lua` each, the same format as store apps (`khome_apps.lua`, `khome_appstore.lua`; repositories like `tahuffman1s/khome-apps`, a separate repo) |
| `plugins/khomestore.koplugin/` | Store data: free catalogs and the websites the reader added (`khomestore_sites.lua`; what the Store tab shows today), plus a provider interface, DRM-free gate and mock provider kept for a future shop |
| `plugins/inkterm.koplugin/` | Terminal: `vt.lua` (engine), `pty.lua` (shell), UI |
| `resources/khome/` | Logo, icons |
| `tools/khome-tests/` | Off-device test suites and the emulator driver (never shipped) |
| `spec/unit/khome_*_spec.lua`, `inkterm_*_spec.lua` | busted specs against the real KOReader modules |
| `docs/khome/` | INSTALL, USER_GUIDE, TROUBLESHOOTING, ARCHITECTURE, DEVICE_TEST |

Everything else is upstream KOReader. **Keep it mergeable**: put khome code in the
places above; when a core file must change, keep the change small, mark each hunk with
a `-- khome:` (Lua) or `# khome:` (sh/make) comment, and add a line to
`KHOME_CHANGES.md`. Prefer hooks, events and settings over rewrites.

## Rules that are not negotiable

- **Never brick, never strand.** Every boot path has an automatic way back to a
  working device. Every `/etc/upstart` change is undone by Uninstall. Never touch the
  bootloader, kernel or partitions. Refuse on "rootless" Kindles
  (`androidboot.veritymode` in `/proc/cmdline`). On a PocketBook nothing of the
  firmware is ever changed: khome only ever adds its own forwarder to the user's slot
  (`system/bin/bookshelf.app`), only when the owner turns that on, never ships it in a
  release, never replaces someone else's, and falls back to the PocketBook's own home
  screen whenever anything is in doubt. The one exception, on a **rooted** PocketBook
  only (pbjb's `su` present) and only when the owner turns on "Allow terminals": khome
  makes `/dev/ptmx` openable and adds its own start-up script to the jailbreak's
  folder (`/mnt/secure/etc/init.d/95-khome-ptmx.sh`); turning it off removes exactly
  that and puts the firmware's setting back. khome never uses root otherwise.
- **DRM and store terms.** Never strip, bypass or decrypt DRM; no DeACSM/DeDRM. Never
  scrape or automate a site whose terms forbid it. The store shows DRM-free titles only.
- **Security.** Credentials live in `/var/local/khome/` with mode 600, never in logs.
  HTTPS with certificate checks. Downloads are verified with sha256. A PocketBook has
  no private place for an app (its storage is FAT): khome stores no credentials there.
  On a **rooted** PocketBook only, a credential may live in `/mnt/secure/khome/` (ext2,
  owned by khome's user, mode 700/600, made once through pbjb's `su`); without root, a
  feature that needs one (the Reader Backdrop gallery) isn't offered.
- khome has run on one real Kindle so far: the owner's Paperwhite, 11th generation
  ("PW5"), since 2026-11-29. The checklist in `docs/khome/DEVICE_TEST.md` has not been
  worked through on it, and no other model has been tried. khome also runs on the
  owner's PocketBook InkPad Lite (PB970, firmware U6.8.4644, rooted with pbjb), starting
  at boot, since 2026-11-29; its Wi-Fi facts were seen there (`docs/khome/ARCHITECTURE.md`,
  PocketBook). No other PocketBook has been tried, and `DEVICE_TEST.md` section P has
  not been worked through.
  Anything that touches a device is written defensively and listed there.

## One interface for everyone

No beginner/advanced modes, and the same screens on every device: strings are written
for a Kindle and shown through `Platform.text` / `Kit.deviceText`, which put in the
name of the device in hand; what a device doesn't have is left out with
`Platform.has` / `Kit.deviceHas`, not greyed out. Every string a user reads is plain language: no jargon, no
file paths, no package ids in the normal UI. One obvious way to do each thing. Every
screen has a clear back/close. Every setting has a one-line explanation. Errors are one
sentence: what happened and what to do. E-ink rules: touch targets at least 9 mm
(`khomekit.touch_size()`), high contrast, no animation, partial refresh for small
changes and a full refresh periodically, and everything scales with the UI font size.

## Conventions

- **Shell** is POSIX `sh` that must run under the Kindle's busybox ash: no bashisms, no
  GNU-only flags. Every device path is overridable by a `KHOME_*` environment variable
  so the script can run against a fake Kindle in tests.
- **Lua** follows KOReader style (4 spaces, `local X = require(...)` at file top,
  `_()` for every user-visible string, `T()` templates, no globals). A plugin's folder
  is only on `package.path` while that plugin loads, and is appended for good once all
  plugins have loaded, so: require a plugin's own modules at file top, and require
  another khome plugin's modules lazily inside functions. Module file names carry the
  plugin prefix (`khome_*.lua`, `khomeui_*.lua`, `khomestore_*.lua`, `inkterm_*.lua`)
  so they never collide.
- A khome session is `os.getenv("KHOME") == "1"` (set by the supervisor). Outside it
  (emulator, plain KOReader) every khome feature must degrade politely instead of
  failing: no Kindle-only calls without a check.
- Device facts (paths, lipc services) are in `KHOME_PROMPT.md` §5 and
  `docs/khome/ARCHITECTURE.md`.

## Build and test

The host has no build tools; everything runs in the `khome-dev` toolbox container:

```sh
toolbox run -c khome-dev sh -c 'cd <repo> && <command>'
```

| Command | What |
|---|---|
| `./kodev build` | Build the SDL emulator (needed for specs and screenshots) |
| `./kodev test -b front <name>` | Run `spec/unit/<name>_spec.lua` (name without `_spec.lua`) |
| `sh tools/khome-tests/run_all.sh` | Every off-device khome suite below, in one go |
| `sh tools/khome-tests/run_tests.sh` | Supervisor, Recovery, installer under busybox against a fake Kindle |
| `sh tools/khome-tests/run_pocketbook_tests.sh` | PocketBook launcher and boot forwarder under busybox against a fake PocketBook |
| `sh tools/khome-tests/run_plugin_tests.sh` | `khome.koplugin` with mocked KOReader APIs |
| `sh tools/khome-tests/run_update_tests.sh <zips>` | Updater against real release zips |
| `python3 tools/khome-tests/vt_compare.py plugins/inkterm.koplugin` | Terminal engine vs `pyte` |
| `luajit tools/khome-tests/test_vt.lua plugins/inkterm.koplugin` (also `test_pty.lua`) | Terminal engine and PTY |
| `sh tools/khome-tests/emu.sh [-o outdir] script.lua` | Drive the emulator headless: taps and screenshots (script helpers are documented in `tools/khome-tests/emu/2-khome-emu-driver.lua`) |
| `sh tools/khome-tests/emu.sh -e KHOME_LIBRARY_DIR=<dir> tools/khome-tests/emu/khomeui_tour.lua <dir>` | Walk the whole interface with assertions (also `khomeui_sections.lua`, `khomeui_store_sites.lua` for the Store's websites, `khomeui_reading.lua` for the reading menu, `khomeui_keyboard.lua` for the on-screen keyboard, `khomeui_hide.lua`, and `khomeui_firstrun.lua` with `-e KHOME_FIRST_RUN=1`) |
| `sh tools/khome-tests/emu.sh -W 825 -H 1200 -D 150 -e KHOME_PLATFORM=pocketbook -e KHOME_LIBRARY_DIR=<dir> tools/khome-tests/emu/khomeui_pocketbook.lua <dir>` | Walk the interface as a PocketBook shows it (InkPad Lite size); fails on any leftover Kindle wording |
| `KHOME_DEVICE=root@<ip> sh tools/khome-tests/device.sh info` (also `run <script.lua>`, `shot <out.png>`, `log`, `sh`, `push`, `pull`, `view`) | Work on a real device with **Debug mode** on (Settings → Apps and tools): run Lua inside the running khome (same helpers as the emulator scripts), screenshots, its log; `view` shows the screen in a browser and takes clicks |
| `./kodev release kindlehf` (also `kindlepw2`, `kindle`, `pocketbook`, `pocketbookhf`) | Release zip. Needs the cross toolchain, which the owner does not want used locally: CI builds these. Check a zip with `tools/khome-tests/check_release_zip.sh` |

Every change comes with tests: a busted spec for Lua logic, a `tools/khome-tests` case
for shell, an emulator screenshot for UI. Every bug fixed gets a test. Look at the
screenshots: a UI change is not done until its screenshot has been read.

## Working agreements

- Work happens on the `khome` branch and is merged into `master`. Upstream KOReader is merged in from `https://github.com/koreader/koreader` (neither branch mirrors it any more).
- Small commits with clear messages. User-visible changes go in `CHANGELOG.md`.
- Ask before running third-party binaries downloaded from the internet, and before
  anything destructive on a real device.
