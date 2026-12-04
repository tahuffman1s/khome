# khome plan

Milestones from `KHOME_PROMPT.md` §6, with acceptance criteria and where each stands.
"Off-device" means proven by the test suites and the emulator. **khome has run on one
real Kindle**: the owner's Paperwhite, 11th generation ("PW5"), since 2026-11-29 (it
starts, and Home, the Library, the sleep screen and the Reader Backdrop gallery have
been used on it). That is use, not a test pass: every device-only check is listed in
`docs/khome/DEVICE_TEST.md`, none has been ticked yet, and a milestone is only *done*
once its section there has been ticked on hardware. No other model has been tried.

Status words: **done** (on a device), **built** (code and off-device tests complete),
**partly** (some of it built), **not started**.

## Decisions from the owner (2026-11-28)

1. Test target: the default, `kindlehf` (firmware 5.16.3+) first; `kindlepw2` and
   `kindle` are kept building.
2. eBooks.com is **left out for now**: the Store offers free sources only (the owner's
   decision later the same day). The provider interface and the mock stay for a future
   shop; the unsent request draft is kept in `docs/khome/EBOOKS_COM_REQUEST.md`.
3. No SSH on the test Kindle: everything is tested off-device, and the owner runs
   `docs/khome/DEVICE_TEST.md` by hand.
4. The Kindle cross-toolchain and KOReader's build container are **not** to be used
   locally. Real packages are built by CI only.

## 1. Boot, Recovery, USB/MTP, Wi-Fi transfer: built

| Acceptance | State |
|---|---|
| A cold boot lands on khome home in no more time than stock | Built: the boot job holds `lab126_gui` back, so Amazon's interface never starts. Timing is a device check. |
| Killing khome 3 times brings up Recovery | Built and tested off-device (crash loop, reboot loop, counter across reboots). |
| Deleting khome's files over USB brings back the stock UI | Built and tested off-device. |
| Recovery: start, safe mode, USB, Kindle UI once, uninstall, Jobman | Built; tap zones and a scanning fallback. Touch mapping per model is a device check. |
| Deliberate trigger that doesn't slow boot | Built: five quick power-button presses, a `KHOME_RECOVERY` file, or Settings. |
| USB, mass-storage Kindles: plug in, copy, eject, book is in the library, no Kindle UI | Built: exit code 86, supervisor lends the drive through `volumd`. **Whether `volumd` exports without the framework is unproven** (research found conflicting reports); see DEVICE_TEST. |
| USB, MTP Kindles | Partly: `volumd` is left running and the session is flagged MTP. Detection and whether MTP keeps serving are device checks. Library refresh after an MTP copy is not wired yet. |
| Wi-Fi transfer page with QR code | Built and tested end to end in the emulator (curl and a real browser). |

## 2. Packaging, CI, installer: built

| Acceptance | State |
|---|---|
| Release zip contains `khome/`, `documents/`, `extensions/khome/` | Built; the packaging recipe was run on a mock tree and the result checked by `check_release_zip.sh`. A real cross-build has only been set up in CI. |
| Reboot/power-off patch folded into core | Built. |
| Own version, shown as "khome 1.2.0 (engine: KOReader 2026.07)" | Built (`khome.version`, `tools/khome-version.sh`, `khome_version.lua`). |
| One updater; upstream builds never offered | Built: KOReader's OTA is off on Kindle; `khomeupdate.sh` refuses anything that is not a khome release; sha256 mandatory; resumable. |
| Updates screen with release notes and a gentle badge | Built (Settings, Updates; "New" badge on the Settings row). KPM app updates are in the Apps tab, not underneath. |
| CI builds three Kindle targets, runs specs and suites, publishes releases with sha256 sums | Working (`.github/workflows/khome.yml`): green on every push since 2026-11-29, and it published 0.1.0. |
| Install: copy, tap Install, progress, reboot into welcome; idempotent | Built and tested off-device. The progress is the Library item's text output, not a custom full-screen drawing. |
| Uninstall restores stock exactly, keeps books | Built and tested off-device (only `/etc/upstart/khome.conf` is ever added). |

## 3. Interface, Settings, welcome: built

| Acceptance | State |
|---|---|
| Own interface, no third-party UI plugins | Built: UI kit, shell (status bar, five-tab bar, page stack), Home, Library, quick settings. Walked through in the emulator by `khomeui_tour.lua`. |
| Settings sections in plain language | Built: all eleven sections, every row with a one-line explanation (`khomeui_sections.lua`). Few reading settings are surfaced here; the rest are in the book's menu. |
| First run: language, Wi-Fi, time zone, font size, 3-screen tour | Built (`khomeui_firstrun.lua`). Time zone is a fixed offset the user picks, with no daylight-saving rules. khome's own strings are English only, so the language step changes KOReader's strings. |
| E-ink rules (9 mm targets, no animation, refresh policy, font scaling) | Built into the kit; real refresh behaviour is a device check. |
| Library covers | Built 2026-11-29: covers are sized first (at least 21 mm wide when two rows fit, so 2 rows of 4 on a 6.8" screen instead of 3 rows of 5), each with its title on up to two lines, the author when there is room, and a progress bar for a book being read (`Books.coverGrid`). |
| Reading screen | Built 2026-11-29 (`khomeui_reader.lua`, walked through by `khomeui_reading.lua`): a tap at the top or bottom of a page opens khome's reading menu instead of KOReader's two menus (Home, Contents, Bookmarks, Search, Text, Bookmark this page, More; the khome status bar on top, which opens Quick settings). Contents, Bookmarks and Text are khome pages. The line at the bottom of the page is KOReader's status bar set up once to show a thin progress line and "Page 26 of 253 · 10%". Still KOReader's own: Search, the word-lookup and highlight pop-ups, everything under More, and "Page view" for PDFs (it opens KOReader's bottom panel). No core file is changed: the plugin replaces, on the open reader, the functions KOReader's touch zones call. |
| On-screen keyboard | Built 2026-12-04 (`khomeui_keyboard.lua`): khome's own, in place of KOReader's on touch screens, because that one was slow and lost touches. A key types when the finger lands; a layer is drawn once and kept; KOReader's layouts and languages are used as they are. Specs (`khomeui_keyboard`) and an emulator walk at Kindle and PocketBook sizes; **not yet typed on with a finger on either device** (`DEVICE_TEST.md` H and P1). |
| Hidden books | Built: hold a book, "Hide this book"; listed under Sort and filter, Hidden books. Hidden books stay off Home too. |
| First start | KOReader's own quick-start guide no longer opens first in a khome session (it would have, on a Kindle, before khome's welcome). |
| Tests | Specs cover the screens' logic (`khomeui_logic`) and the list maths, library scanner, sort, filter, search and groups (`khomeui_books`); the three emulator walkthroughs cover the screens themselves. |

## 4. Store: built, free sources and the reader's own websites

| Acceptance | State |
|---|---|
| The reader's own websites | Built: any website can be added to the Store tab (`khomestore_sites.lua`); it opens in the Browser app from the apps repository (1.2.0 or newer), or in the catalog browser when its address is a book catalog. Walked in the emulator (`khomeui_store_sites.lua`, and with the Browser in khome-apps' `browser_emu.sh`); not yet tried on a device. |
| Free catalogs preloaded and useful on day one | Built: the Store tab lists the free libraries and opens them in the catalog browser; Wi-Fi and USB transfer are one tap away. |
| Provider interface, realistic mock, DRM-free gate | Built and tested, unused by the Store tab for now (no shop is connected). |
| Shop screens (search, book page, QR buy, My eBooks) | Not built: there is no shop. They return with a shop. |
| Catalogs | Project Gutenberg, Standard Ebooks (needs a patron login), and libraries in Polish, Spanish and French. The last three answered when checked on 2026-11-28; Project Gutenberg was down for maintenance then, so its address is unverified. |
| Back from a library | Returns to the Store tab (a marked hook in the catalog browser). Covered by a spec, not yet tried against a live catalog. |
| Downloaded books | Fixed 2026-11-28: books from a free library were saved to the device's top folder, where the Library doesn't look, so they only showed under "Continue reading". They now go to the library folder, the Library refreshes when one arrives, and any book opened from elsewhere is listed too. |
| Kindle Store books | Counted during the library scan and explained (Home when empty, Library's count line, Settings, Storage) instead of silently missing. They are not listed one by one. |

## 5. Apps, plugins, Jobman, terminal: mostly built

| Acceptance | State |
|---|---|
| Terminal (InkTerm) | Built and tested in the emulator. |
| KPM apps | Built: Apps tab lists, installs, updates, opens and removes; `koreader` is "Separate from khome" (khome lives in its own folder and leaves it alone). The actions still use the starter's plain result dialogs. |
| Plugin manager | Partly: add-ons on/off and safe mode are built. Marking third-party add-ons and installing from a curated list are not. |
| Framebuffer apps without the Kindle UI | Built in the supervisor; only Jobman uses it from the UI. KPM apps still open through the Kindle UI. |
| X11/GTK apps | Hand-off to the Kindle UI. No minimal X session. |
| Jobman | Launch built (Apps, Settings, Recovery). Native screen for update blocking built (Settings, Updates). SSH is left to Jobman. |

## 6. Polish, docs, release: partly

| Item | State |
|---|---|
| `docs/khome/` INSTALL, USER_GUIDE, TROUBLESHOOTING, ARCHITECTURE, DEVICE_TEST | Written. No pictures yet. |
| Brand: logo and icons in `resources/khome/` | Logo (`logo.svg`, a house with an open book) on the welcome and About screens, plus tab icons. The text-only boot message and Recovery don't show it. |
| Small extras | Dictionary download and "Connect to Calibre" are one tap away in Settings; both open the reading engine's own screens. |
| Sleep-screen pictures | Built: a picture folder KOReader's sleep screen draws from at random; a gallery browser for Reader Backdrop through its feed for KOReader plugins (the user's own key, kept private; requests made by KOReader's own network code, which is the only client the feed accepts); pictures sent over Wi-Fi are filed there too. Checked live in the emulator with a real key on 2026-11-28 (20 pictures listed, previews shown, one installed). On a Kindle: untested, and each preview is a full picture of about a megabyte, so screens will be slow. |
| Automatic time | Built (`khome_time.lua`): set from the internet whenever Wi-Fi connects, at most every six hours, with a toggle and "Set the time now" in Settings, Display. Untested for real: it needs root and the Kindle's `ntpdate`, so off-device only the command choice, the schedule and the failure path are covered. |
| Mocked plugin tests ported to busted | Partly (KPM, versions, system). The starter's mocked suite still runs. |
| CI | Runs on every push. The first run built all three Kindle packages; its test job needed the regular busybox instead of busybox-static. |
| First release | 0.1.0 was tagged on 2026-11-29 at the owner's request, before any device pass. Its notes say so. 0.1.1 followed the same day, after the owner ran khome on a Paperwhite (11th generation): two fixes from using it there. A pass of `DEVICE_TEST.md` is still owed. |

## 7. PocketBook: built, untested on a device

Asked for by the owner on 2026-11-29 (they have an InkPad Lite, PB970), with starting
at boot. Nothing below has run on a PocketBook: section P of `DEVICE_TEST.md` is owed.

| Acceptance | State |
|---|---|
| khome runs as an app, no root, nothing of the PocketBook changed | Built: `khome.app` launcher (crash loop, safe mode, single instance), tested under busybox against a fake PocketBook (`run_pocketbook_tests.sh`). |
| One interface: the same screens, saying "PocketBook" | Built: `khome_platform.lua` holds what differs; Kindle-only things (Recovery, KPM, Jobman, Amazon updates, time zone, sleep screen, network list) are left out. Walked through in the emulator by `khomeui_pocketbook.lua`, which fails on any leftover Kindle wording. |
| Starts with the PocketBook | Built, off by default: the firmware's own slot for a home screen, behind a forwarder. Falls back to the PocketBook's home after three unusable starts, on `KHOME_OFF`, on request, and whenever its own files or counter are in doubt. **The mechanism is reported on other models only**; see ARCHITECTURE. |
| Updates | Built: khome downloads and checks the release itself, the launcher unpacks it. Tested with a fake internet and fake packages. |
| Packages | `khome-pocketbook` and `khome-pocketbookhf` are built and checked by CI and published with each release. |
| Terminal | Left out where the device gives no terminal (most unrooted PocketBooks). |
| Not built | The PocketBook's own apps in the Apps tab; setting the PocketBook's sleep or boot picture; books on the SD card are only found if the library folder is changed. |

## What "done" means (§7)

On a jailbroken Kindle a first-time user can: copy one folder and tap Install; land on
khome's home without ever seeing Amazon's UI; join Wi-Fi, then find, buy (DRM-free)
and read a book; move books over USB or Wi-Fi; update everything from one screen;
recover from any failure without a computer; and open the terminal, SSH in, manage
apps and plugins, and launch Jobman from the normal menus.
