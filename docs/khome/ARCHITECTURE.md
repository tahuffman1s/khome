# khome architecture

How khome is put together, and the device facts it relies on. Facts marked *verified*
were checked against sources in November 2026; facts marked *unproven* are assumptions
that `DEVICE_TEST.md` must settle on real hardware.

## The pieces

```
upstart ── khome.conf (task, "start on starting lab126_gui")
             └─ khome.sh  the supervisor, runs from /var/tmp/khome
                  ├─ koreader.sh --framework_stop   (KHOME=1)  →  reader.lua + plugins
                  ├─ khomerecovery.sh   Recovery menu (FBInk)
                  ├─ khomeupdate.sh     the one updater
                  ├─ USB lending        (exit code 86)
                  └─ app hand-off       (fb:<id>, ui:<id>, Jobman)
```

| On the Kindle | From | What |
|---|---|---|
| `/etc/upstart/khome.conf` | `platform/kindle/khome/khome.conf` | The only file khome adds outside the user storage. Removed by Uninstall. |
| `/mnt/us/khome/bin/*.sh` | `platform/kindle/khome/bin/` | Supervisor, library, Recovery, installer, updater |
| `/mnt/us/khome/release.cfg` | written by the build | Update channel. Replaced by every update. |
| `/mnt/us/khome/khome.cfg` | copied once from `khome.cfg.sample` | The user's settings. Never shipped, never replaced. |
| `/mnt/us/khome/khome.log` | | Supervisor, installer and updater log (trimmed to 300 lines) |
| `/mnt/us/khome/reader/` | this fork | The reading engine and khome's plugins, with the settings, history, fonts and installed apps. `git-rev` is the engine version, `khome-version` is khome's. Up to khome 0.4 this was `/mnt/us/koreader/`: the supervisor moves what the owner had there into the new place at its first start (`kh_move_in` in `khomelib.sh`), and only when that folder was khome's (it holds `khome-version`). A KOReader of the owner's own in `/mnt/us/koreader/` is never read or written. |
| `/mnt/us/documents/khome*.sh` | `platform/kindle/khome/documents/` | Library items (scriptlets): khome, Install, Update, Check Versions, Uninstall |
| `/mnt/us/extensions/khome/` | `platform/kindle/khome/kual-extension/` | The same for KUAL on older jailbreaks |
| `/var/local/khome/` | | State that must survive reboots: the failed-start counter, store session (mode 600) |
| `/var/tmp/khome/`, `/var/tmp/khome.*` | | Script copies, FBInk copy, flags for this boot (tmpfs: gone after a reboot) |

## Boot

*Verified* (PW4 5.13.2 rootfs dump, the KindleModding PW6 diagram, Jobman's source):

- Kindles run **upstart 0.6.6**. There are no `.override` files and no `manual` stanza,
  and a job cannot be shadowed: the job name is the file name in `/etc/upstart`.
- `lab126` starts the daemons KOReader needs (`powerd`, `deviced`, `wifid`, `cmd`,
  `volumd`, and `mtp` on newer models). X and `blanket` come later, then `lab126_gui`,
  which is a collapse point: `kb`, `pillow`, `framework` (the Java UI), and on newer
  firmware the home app, all hang off it. `stop lab126_gui` stops those and nothing else.
- Jobman's recovery hooks much earlier (`mounted_userstore and display_ready and
  loaded_touch`) by deleting the `start on` line of `system_setup_after_shpm.conf`, and
  restarts the boot chain itself afterwards.

khome's hook is different, and edits no stock file: `khome.conf` is a **task** that
starts on **`starting lab126_gui`**. Upstart blocks the job that emitted `starting`
until every task started by that event has finished. So:

- While the supervisor runs, the Kindle's interface is held back: it has not started,
  so it never flashes on screen. Everything KOReader needs is already up.
- The moment the supervisor ends (khome's files are gone, `KHOME_OFF` exists, "Kindle
  screen" was chosen, Recovery timed out), the stock boot simply continues.
- `stop lab126_gui` while it is held back would wait on us while we wait on it. The
  supervisor therefore only stops it when `status lab126_gui` says `start/running`
  (the case after a manual start from the Kindle's interface), and the tests fail on
  any attempt to stop it while held.
- An app that needs the Kindle's interface, asked for while it is held back, makes the
  supervisor exit and leave a helper behind (`khome.sh --resume-app`), which opens the
  app and then asks upstart for khome again.

*Unproven:* that nothing in newer firmware reboots or shows a repair screen because
`lab126_gui` sits in `starting` for hours (the 5.13.2 monitors only fire on failed
stops); that the boot splash stops drawing; behaviour on the Colorsoft, where X and
`blanket` are reported to keep writing to the screen.

Inside KOReader, `STOP_FRAMEWORK=yes` makes `frameworkStopped()` register
`com.lab126.kaf frameworkStarted=1` and unload blanket's `splash` and `screensaver`
modules. *Verified:* without that, `powerd` ignores the power button.

## Never strand: the ways back

| Situation | What happens |
|---|---|
| khome crashes | Started again after `RESTART_DELAY` seconds |
| `MAX_FAILS` failed starts in a row, counted across reboots in `/var/local/khome/fails` | Recovery |
| khome is up but unusable | Five power-button presses in eight seconds (counted from `powerd`'s `goingToScreenSaver`/`outOfScreenSaver` events) stop it and open Recovery |
| Recovery ignored for `RECOVERY_TIMEOUT` seconds, or it cannot be drawn | The Kindle's interface starts |
| A file or folder `KHOME_RECOVERY` (or `RECOVERY`) on the drive | Recovery at the next start |
| A file or folder `KHOME_OFF` on the drive | The Kindle boots stock; khome only from its Library item |
| The `khome` folder is deleted | The boot job does nothing: stock boot |
| khome's own shell library is missing | The supervisor asks for the Kindle's interface and exits |

A start counts as healthy after `HEALTHY_AFTER` seconds; that resets the counter.

Recovery (`khomerecovery.sh`) draws with FBInk's built-in font, in text rows, so it
needs no fonts or images. With FBInk's grid known it uses tap zones; otherwise (only
`eips`) the highlight moves down the list and any tap or button chooses. Touches are
read by `dd` from every `/dev/input/event*` and decoded with `od` and `awk`: only real
presses count, so a chattering sensor cannot choose anything.

*Unproven:* that touch coordinates equal screen pixels on every model (KOReader lists
quirks for some); that 16-byte input events are right for every kernel
(`KHOME_EVENT_SIZE` overrides it).

## Safe mode

`KHOME_SAFE=1` for one session: only built-in plugins load (khome's own are on the
built-in list) and user patches are skipped. Nothing is written to settings.

## USB

- **Mass-storage Kindles** cannot export the drive while KOReader runs from it.
  KOReader's own flow is reused: `Device:canToggleMassStorage()` is true in a khome
  session with `KHOME_USB=storage`, `MassStorage:start()` quits with **exit code 86**,
  and the supervisor wakes `volumd` (`SIGCONT`), explains on screen, and waits for the
  drive to leave `/proc/mounts` and come back.
  *Unproven and the biggest open risk:* that `volumd` exports the drive by itself with
  the framework stopped. KOReader SIGSTOPs it precisely because it does (issue #3220),
  but one report from a Kindle with X removed says it does nothing. If it does not, the
  fallback is to show the Kindle's interface for the duration.
- **MTP Kindles** serve files while the drive stays mounted. The supervisor detects
  them by an `mtp` job in `/etc/upstart` (or `USB_MODE=mtp`), tells KOReader
  (`KHOME_USB=mtp`), and `koreader.sh` then leaves `volumd` alone.
  *Unproven:* the detection, and that MTP keeps serving without the framework.
- **Wi-Fi:** `khome_transfer.lua` is a small non-blocking HTTP server polled from
  KOReader's event loop, alive only while its screen is open. Uploads stream to disk.
  Every request that changes anything needs the session's 80-bit token (in the QR code
  as a URL fragment). File names are sanitised and limited to book types; nothing is
  overwritten; the firewall port is opened for the session only.

## Versions and updates

- khome's version is `khome.version` plus tags `vMAJOR.MINOR.PATCH`
  (`tools/khome-version.sh`). The engine version stays KOReader's (`tools/describe.sh`
  matches only `vYYYY.MM` tags), so nothing that parses `git-rev` changes.
- A release is `khome-<build>-v<version>.zip` for `kindlehf`, `kindlepw2` and `kindle`,
  plus `sha256sums.txt`, published by `.github/workflows/khome.yml` on a tag.
- `khomeupdate.sh` is the only updater. It picks the build like `Kindle:otaModel`,
  refuses tags that are not khome releases and zips that are not khome packages,
  requires a published sha256, resumes partial downloads, unpacks over the existing
  folders and removes files the new version no longer ships. A package with a file
  outside `khome/`, `documents/khome*` and `extensions/khome/` is refused. KOReader's OTA is off on
  Kindle.
- From the UI, `Device:khomeRequest("update")` leaves a request and quits; the
  supervisor runs the updater with progress on screen, then re-executes itself from the
  new version's scripts.
- Up to 0.4.1 the engine was in `koreader/` (`applications/koreader` on a PocketBook).
  The updaters up to 0.4.0 take today's packages for something that isn't khome;
  0.4.1's install them and leave the old engine folder whole, and this version's first
  start moves the settings out of it (`kh_move_in`; `move_in` in `khome.app`). So the
  way here from Settings goes through 0.4.1; from anything older it is a copy by hand.

## Sleep-screen pictures and Reader Backdrop

`khome_sleeppics.lua` owns one folder (`/mnt/us/screensavers` on a Kindle) and points
KOReader's sleep screen at it (`screensaver_type = "random_image"`). Pictures get there
three ways: from Reader Backdrop, through the Wi-Fi transfer page (a picture is checked
by its first bytes and filed there instead of with the books), or copied over USB.

`khome_readerbackdrop.lua` uses the feed the site offers for KOReader plugins
(`/api/koreader/images?page=N`, `Authorization: Bearer <key>`), which answers
`{ images = [{ title, url }], has_next, next_page }`. *Verified live, 2026-11-28:*

- The feed only answers KOReader's own client string; anything else, even that string
  with a word added, gets 403 "Unrecognised KOReader client string". khome therefore
  makes the request with KOReader's own network code (`ssl.https`), which sends that
  string by itself, with the certificate checked against KOReader's bundled authorities
  and the host name checked. It does not pretend to be anything it isn't.
- The site's terms forbid scraping and bulk downloading and say keys are personal. One
  feed page is fetched when the user asks, pages are remembered for the session,
  requests are at least two seconds apart, and only the pictures on the screen being
  looked at are downloaded, one at a time, from a short list of hosts.
- There are no thumbnails in the feed: a preview is the full picture (around 1 MB).
  Up to 24 are cached, and choosing a picture already looked at copies it from there.
- The key lives in `/var/local/khome/readerbackdrop.key` (mode 600), is never logged,
  and can be typed or read from a `readerbackdrop.key` file copied over USB (which is
  then deleted).

## The clock

Without the Kindle's interface nothing keeps the time right. `khome_time.lua` runs the
device's NTP tool (`ntpdate` on Kindles, busybox `ntpd` elsewhere) in the background
when Wi-Fi connects, at most every six hours, with a 30-second watchdog; on success it
writes the hardware clock and calls the Kindle's `setdate`. The time zone is a fixed
offset the user picks (`khome_utc_offset`), applied to the process through `TZ` at
every start: there is no time zone database to use, so no daylight-saving rules.

## Interface and plugins

| Plugin | Role |
|---|---|
| `khome.koplugin` | System features and their logic: device info, Wi-Fi, KPM, power, versions and updates, Wi-Fi transfer |
| `khomeui.koplugin` | The interface: UI kit, shell (status bar, bottom bar), Home, Library, Settings, first run, the reading menu |
| `khomestore.koplugin` | Store data layer: providers behind a facade that only ever returns provably DRM-free titles |
| `inkterm.koplugin` | Terminal: VT engine, PTY, screen and keys |

Plugins talk through KOReader events (`KhomeLibraryChanged`, `KhomeShowTab`,
`KhomeHome`, `khomeWifiTransfer`, `InkTermOpen`) and through `ui.<plugin name>`.

### The on-screen keyboard

`khomeui_keyboard.lua` takes the place of KOReader's `VirtualKeyboard` on touch
screens: it sets `VirtualKeyboard.khome_replacement`, which `InputText` (one marked
line) and the terminal look for. Devices without a touch screen keep KOReader's, which
can be worked with a direction pad.

- **One widget, not one per key.** `Layout.build` turns a KOReader layout file
  (`ui/data/keyboardlayouts`, unchanged: languages, layers, input methods) into a list
  of rectangles that tile the board, so every point belongs to a key.
- **A key types on "touch"**, the gesture the detector sends the moment a contact
  lands, for every contact. What the touch becomes later (tap, pan, swipe, a two-finger
  gesture) is swallowed. A "tap" with no touch before it (emulator scripts, Debug
  mode's clicks) types too. KOReader's keyboard types on "tap", which only comes when
  the finger has lifted and the touch was neat; a slide over a plain key typed nothing.
- **A layer is drawn once** into a picture shared by every keyboard object (up to 8
  kept). Showing the keyboard or changing layer is one copy and one "ui" refresh.
- **A pressed key** is inverted straight on the screen with an "a2" refresh and put
  back 0.15 s later with a "ui" one; nothing waits for either. Not yet looked at on a
  real screen (`DEVICE_TEST.md` H).
- **Holding** a key with other characters opens a popup (a window of its own); the one
  picked replaces the character already typed (`delChar`, then `addChars`). Holding
  Backspace or an arrow repeats every 0.1 s while `gesture_detector.contact_count`
  says a finger is down, and stops at any gesture that ends a contact.
- Settings are KOReader's: `keyboard_layout`, `keyboard_layouts`,
  `keyboard_key_compact`, `keyboard_key_font_size`, `keyboard_key_bold`,
  `keyboard_key_border`, `flash_keyboard`, `ges_tap_interval_on_keyboard_ms` (here: the
  time within which the same key again is taken for a bounce; 0, the default, is off).
  Swiping on a key for another character is gone: a hasty touch was taken for a swipe.
- A fault while handling a touch is caught: the touch is dropped and text boxes opened
  after that get KOReader's keyboard until khome starts again. `khome_keyboard = false`
  in the settings file (no screen sets it) keeps KOReader's keyboard for good.

### Inside a book

The book itself is KOReader's reader, untouched. `khomeui_reader.lua` changes what is
around it, without editing a KOReader file:

- **The menu.** KOReader's touch zones and Menu key call `onTapShowMenu`,
  `onSwipeShowMenu`, `onPressMenu` and `onKeyPressShowMenu` on the reader's menu
  module, and `onTapShowConfigMenu` and `onSwipeShowConfigMenu` on its settings
  module. When a book opens, `Reader.attach(ui)` replaces those six on that one
  reader with a function that shows khome's reading menu. KOReader's `onShowMenu` and
  the `ShowConfigMenu` event are left alone: "More" uses them.
- **Pages** (Contents, Bookmarks, Text) are ordinary `Kit.Page`s. With no shell on
  screen the kit gives them a full-screen window of their own.
- **The line at the bottom** is KOReader's status bar. Its settings are changed once
  (`khome_reader_footer` records that) to a thin progress line with one item, and that
  item is khome's own text, added with `addAdditionalFooterContent`.

If an upstream merge renames one of those functions, the menu falls back to KOReader's
own (nothing breaks); `khomeui_reading.lua` and `khomeui_reader_spec.lua` fail and say so.

## Store

The Store offers **free sources only** (the owner's decision): the Store tab lists free
libraries from `khomestore_opds.lua` and opens them in KOReader's catalog browser.
No shop is connected and nothing is bought. The provider interface, the DRM-free gate
and the mock provider remain for a future shop; the eBooks.com placeholder was removed.

## Store facts (verified November 2026, from search excerpts; re-read before relying on them)

These are kept for the day a shop is connected.

- eBooks.com uses Readium LCP and Adobe DRM; publishers default to DRM. It also sells
  DRM-free EPUB/PDF (`/en-us/drm-free/`), shown on a book page as "drm free" or
  "drm free, digitally watermarked".
- No public catalog, purchase or library API, and no OPDS feed. Affiliates are offered
  an undocumented API for cover, description and price.
- The affiliate program is run in-house. ISBN link form:
  `https://www.ebooks.com/aff.asp?AID=<id>&term=<ISBN>`. No add-to-cart link form.
- Terms of Use allow links to the home page only; anything else needs permission or an
  affiliate account. The customer licence forbids circumventing protection.
- `robots.txt` is an allow-list ending in `Disallow: /` for everyone else: a
  device-side fetcher is not allowed without an agreed channel.
- Standard Ebooks' OPDS feed needs a Patrons Circle login (HTTP Basic); only its
  new-releases Atom/RSS feeds are public. Project Gutenberg's OPDS start is
  `https://www.gutenberg.org/ebooks/search.opds/`; it asks apps for a proper user-agent
  and says the XML feeds are to be retired in 2027.

## Homebrew facts (from the brief; not re-verified)

Scriptlets are `.sh` files in `documents/` with `# Name:` and `# Author:` headers,
their output shown on screen. KPM is `/var/local/kmc/bin/kpm`, with its database at
`/mnt/us/kmc/kpm/kpm.db`. Jobman lives in `/mnt/us/jobman`; its own boot job copies it
to `/tmp/jobman` and runs `./jobman --recovery "<reason>"`, which khome's Recovery does
too. Jobman blocks Amazon updates by renaming `/usr/bin/otaupd` and `/usr/bin/otav3`
(*verified* from its source); khome does not do this itself yet.

## PocketBook

khome on a PocketBook is the same plugins on the same engine, with a different device
side. It runs on the owner's InkPad Lite (PB970, rooted) since 2026-11-29; the Wi-Fi
and terminal notes below were seen there. Nothing else here has been checked on a
device; `DEVICE_TEST.md` section P is the list of what must be proven.

```
PocketBook's apps ── applications/khome.app            the launcher (KHOME=1)
                       └─ reader.lua + plugins          in applications/khome
firmware, at boot ── system/bin/bookshelf.app           only if the owner turned it on:
                       └─ exec khome.app --boot          a 3-line forwarder (KHOME_BOOT=1)
                            ├─ reader.lua + plugins
                            └─ exec /ebrmain/bin/bookshelf.app   the PocketBook's own home
```

| On the PocketBook | From | What |
|---|---|---|
| `applications/khome.app` | `platform/pocketbook/khome/khome.app` | The launcher: the one entry in the apps list. Runs from a copy in `/tmp`. |
| `applications/khome/` | this fork | Engine and plugins. Settings live here too (the storage is FAT). Up to khome 0.4 this was `applications/koreader/`: the launcher moves what the owner had there into the new place at its first start (`move_in`), and only when that folder was khome's (it holds `khome-version`). A KOReader of the owner's own (`applications/koreader/`, `applications/koreader.app`, `system/bin/koreader.app`) is never read or written, and an update that carries any of those names is refused. |
| `applications/khome/khome/boot-forwarder.sh`, `release.cfg` | `platform/pocketbook/khome/bookshelf.app`, `release.cfg` | The forwarder, kept here until asked for; the update channel. |
| `applications/khome/khome.log`, `khome.fails`, `khome.stock-once` | | Launcher log, count of unusable starts, "the PocketBook's home next time". |
| `system/bin/khome.app` | `platform/pocketbook/khome/system_khome.app` | "Open with" from the PocketBook's library: forwards to the launcher. |
| `system/bin/bookshelf.app` | copied by khome when the owner turns the switch on | The forwarder, in the firmware's slot. Never in a release zip. |

What differs from a Kindle is in one table, `khome_platform.lua` (name, paths,
features); screens ask `Platform.has(...)` / `Kit.deviceHas(...)` and reword their
strings with `Platform.text` / `Kit.deviceText`. A PocketBook has no supervisor, no
Recovery, no KPM or Jobman, no blocking of the maker's updates, keeps its own clock
and zone, and draws its own sleep screen. KOReader has no list of Wi-Fi networks
there, so khome brings its own (`khome_pbwifi.lua`, below).

### Facts

*Verified* in PocketBook's SDK header (`inkview.h`, SDK 6.3.0, B288 branch):
`USERBOOKSHELF` is `/mnt/ext1/system/bin/bookshelf.app` and `SYSTEMBOOKSHELF` is
`/ebrmain/bin/bookshelf.app`; `MSG_START_SERVICES` is `0x600`; `iv_ipc_cmd(long, long)`;
`GetSerialNumber()`, `GetSoftwareVersion()`, `GetDeviceModel()`.

*Reported by others, on other models* (InkPad 3 fw 6.5 and InkPad 4 fw 6.8, by the
author of the Washi home screen; EinkHome; KOReader issue #11742), **not checked here**:

- The firmware's monitor runs the user's `bookshelf.app` instead of its own when the
  file exists, and knows its home screen by that process.
- The stock home screen sends `iv_ipc_cmd(0x600, 0)` once. Only then does the monitor
  start `taskmgr.app`, which owns the Home button and the "connect to a computer"
  window. A home screen that doesn't send it leaves both dead; the report says only
  "reset settings" brought the device back (it deletes `system/` and empties
  `applications/`; books stay).
- When the home screen exits, the monitor starts it again.
- Apps run as an unprivileged user; `/mnt/secure` is closed to them; the storage is
  FAT, so nothing on it can be made private. On cable-in the running app gets
  `EVT_BACKGROUND`, and `EVT_EXIT` if the owner picks the computer connection.
- An unrooted app gets no PTY (KOReader issue #11394), so no terminal.

*Unproven:* all of the above on an InkPad Lite (PB970, firmware 6.x), which nobody is
known to have tried; what the monitor does when the home screen closes for a computer
connection; whether a firmware update keeps `system/bin/bookshelf.app`; whether the
device's busybox has `sha256sum` and a `tar` with gzip (backups need the latter).

### Wi-Fi (seen on the owner's InkPad Lite, PB970, firmware U6.8.4644, 2026-12-01)

`khome_pbwifi.lua` gives the PocketBook a list of networks and keeps Wi-Fi honest.
What it relies on, all tried on that device:

- `GetWiFiScanResults(NULL)` lists the networks in the air (quality 0..5, security);
  `GetNetList(file)` writes the saved ones as `wifi.N.essid` / `wifi.N.security`;
  `NetInfo()->name` and `GetNetState()` (2 = connected) say what is in use. These only
  answer inside a running app: a separate process crashes on the first call.
- `netagent net sel -s SSID` joins a saved network (about 2 s);
  `netagent net add -s '"SSID"' -k '"password"'` joins a new one, saves it if that
  worked, and exits with the firmware's error number (37 wrong password, 27 timeout;
  up to about a minute). Unquoted, the password is refused (37). It can't add a network
  without a password (`-k ""` fails, no `-k` crashes) and `-S` (hex name) crashes: an
  open network is joined in the PocketBook's own `settings_wifi.app`, run with khome
  waiting (taps are dropped for a second afterwards, then khome is drawn again).
  `net_configurator.app` is no use: run by hand it scans, turns Wi-Fi *off* and exits.
- netagent prints its arguments, the password too, on its error output: those
  commands send all output to `/dev/null` and are never logged.
- **The firmware turns Wi-Fi off after a few idle minutes unless the app calls
  `NetMgrPing()`.** KOReader only pings when it turned Wi-Fi on itself, so a connection
  the PocketBook made at start-up was dropped with nothing telling khome, which kept
  showing Wi-Fi as on. khome now pings every 30 s whenever Wi-Fi is on, reports changes
  (NetworkConnected / NetworkDisconnected), and joins the same network again when the
  connection went without the owner turning Wi-Fi off (sleep, idle timer).
- "Wi-Fi off" also powers the radio down (`WiFiPower(0)`): pbjb wraps `netagent` and
  turns a plain `disconnect` into "later, when nothing uses the network".

### Sleep, power-off and start-up pictures (seen on the PB970, U6.8.4644)

`khome_pblogos.lua`. Switched off / starting: `global.cfg` names
`system/logo/{offlogo,bootlogo}/<name>.bmp` on the storage (825×1200 grayscale BMP);
khome renders the owner's picture into an 8-bit BMP over that file, keeping the
original as `<name>.bmp.khome-original`. The power-off picture is **not** the sleep
picture (tried). Asleep: the task manager draws `taskmgr_lock_background` (and
`_landscape`) from the theme (`/ebrmain/themes/Line.pbt`). A `.pbt` is
`"PocketBookTheme\1"`, u32 index end, u32 cfg size, u32 cfg offset, u32 cfg packed, an
index (u32 size, u32 offset, u32 packed, name, padded to 4) and zlib-compressed
resources; a picture is u16 width, height, depth (8, or 0x8008 with a 1-bit mask),
bytes per row, then rows. khome writes `system/themes/khome.pbt`, the theme in use with
the two backgrounds replaced; the owner chooses it once. The firmware reads it again
after `NotifyConfigChanged()` (tried), so a new picture shows at the next sleep.
`global.cfg` carries a checksum and is never written.

### Terminals (rooted PocketBooks, opt-in)

khome runs as `reader` (uid 101), and `/dev/ptmx` is `root:root 0660`, re-made at every
start: no terminal, and SSH logins without a shell. On a PocketBook rooted with pbjb
(setuid `/mnt/secure/su`, which runs `su /bin/sh -c …` for any app without asking),
**Settings → Apps and tools → Allow terminals** (`khome_pbterminals.lua`) sets
`/dev/ptmx` to 666 and adds `/mnt/secure/etc/init.d/95-khome-ptmx.sh` (pbjb runs that
folder at start-up) to do so again each time. Off removes khome's script only (it
carries a marker) and sets 660 back. Not offered without `su`.

## Apps and the app store

The Apps tab is a grid of apps (`khome_apps.lua`). An app is a folder with `app.json`
(id, name, version, icon, devices, min_khome, order) and `main.lua` returning
`{ open(ctx), available(ctx) }`; ctx gives the app its manifest, folder, the shell,
the UI kit and its own settings. Built-in apps live in
`plugins/khomeui.koplugin/apps/`; installed ones in `<KOReader data>/khome-apps/`.
A downloaded app can't take a built-in's id.

`khome_appstore.lua` reads each repository's `apps.json` (for `owner/name`:
`https://github.com/owner/name/releases/latest/download/apps.json`), keeps only
well-formed entries (https URLs, 64-hex sha256), downloads with khome_selfupdate's
HTTPS client, checks size and sha256, unpacks with libarchive refusing absolute paths,
`..`, links and oversize archives, checks the unpacked `app.json` names the same id and
version, then swaps the folder in. The repository format and the release workflow are
in the separate `tahuffman1s/khome-apps` repository (a GitHub template). Apps run inside
khome with its rights; adding a repository other than khome's own asks first.

### Debug mode (any device)

`khome_debug.lua`, off unless turned on in Settings → Apps and tools. On: Remote
access starts, the device stays awake (KOReader's AutoSuspend paused, standby
prevented; on a PocketBook `BanSleep` and `PostponeTimedPoweroff` every 20 s, on a
Kindle `preventScreenSaver`), and khome runs Lua scripts dropped in
`<var_tmp>/khome-debug/in/` (mode 700, owned by khome's user) as coroutines with the
emulator driver's helpers, writing `out/<id>.txt` and screenshots. The computer's side
is `tools/khome-tests/device.sh` and `device_view.py` (a page on 127.0.0.1 showing the
screen; clicks become taps). Access is by SSH key only. Needed on a PocketBook in
particular: InkView answers only inside the running app.

"Show the screen in a browser" (`khome_view.lua`, its own switch, only while Debug mode
is on) serves the same kind of page from the device itself: a small HTTP server on
port 8765 inside khome, polled from UIManager, that answers `/` (the page), `/shot` (a
PNG of the screen) and `POST /act` (tap, hold, swipe, Home). Every request must carry
the key in the address (`?k=`, 8 characters from `/dev/urandom`, new each time the
page is turned on, never stored in settings); the address is shown on the Debug mode
screen and written to `<var_tmp>/khome-debug/view-address` for someone logged in over
SSH. It is plain HTTP on the local network. On a Kindle the port is opened in the
firewall while the page is on. Debug mode going off stops it.

### Starting with the PocketBook, and never stranding

Off unless the owner turns it on (Settings → Apps and tools). On: khome copies the
forwarder into the slot and verifies the copy. The forwarder checks that the launcher
is whole (last line, `sh -n`) and `exec`s it, so the launcher is the process the
firmware started; the engine is its child, as in KOReader's own launcher.

| Situation | What happens |
|---|---|
| khome asks ("Show the PocketBook's own screen") | The launcher becomes the PocketBook's home (`exec`), until the device restarts. The request is also kept on the storage, in case the firmware doesn't hand over at once. |
| A start nobody could use | `khome.fails` goes up by one before every start as the home screen, and back to 0 at the first tap or button press (`khome_pocketbook.lua`): a khome that draws but can't be operated must not keep the device. |
| Two of those in a row | The next start is without add-ons. |
| Three in a row | The PocketBook's own home, at every start, until khome is opened as an app and used. |
| The count can't be written, khome's files are gone, the launcher is damaged | The PocketBook's own home. |
| A file `KHOME_OFF` on the storage | The PocketBook's own home. |
| Someone else's home screen is in the slot | khome never replaces or removes it; the switch isn't offered. |
| The storage goes away under khome (computer connection) | The launcher waits for it and starts khome again. |

As the home screen, khome sends `MSG_START_SERVICES` itself, once per run of the
device (`frontend/device/pocketbook/device.lua`, marked `khome:`).

### Updates

There is no shell updater: a PocketBook's own tools can't be counted on for HTTPS or
unzip. `khome_selfupdate.lua` asks GitHub for the latest release with KOReader's
network code (certificate and host name checked; redirects followed by hand, HTTPS
only), downloads `khome-<build>-<tag>.zip` in a background process, checks size and
sha256 against the published value, and only then leaves it as
`ota/khome-update.zip` with the checksum beside it. At the next start the launcher
checks the sum again when the device has `sha256sum`, refuses anything that isn't a
khome package, has files outside `applications/` and `system/`, or brings a file for
the firmware's own slots, unpacks with khome's `unpack`, and removes files the new
version no longer ships. Upstream KOReader's updater is off on PocketBook too.

### Credentials

There is no private place on a PocketBook for an unrooted app, and khome stores no
credentials there today: the Reader Backdrop key belongs to the sleep-screen section,
which a PocketBook doesn't have, and no shop is connected.
