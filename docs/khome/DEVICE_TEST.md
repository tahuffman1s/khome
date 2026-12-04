# khome on-device checklist

khome has run on one Kindle so far, a Paperwhite 11th generation ("PW5"), from
2026-11-29, but this list has not been worked through on it: no line is ticked. This
is everything that can only be proven on hardware, in the order to try it. Tick a line with the model, firmware and
date; write down anything that differs.

**Before starting**

- The Kindle is jailbroken and its Library items (scriptlets) or KUAL work.
- Know the way out: delete the `khome` folder over USB, or create a file named
  `KHOME_OFF` on the drive, and the Kindle boots as stock. If USB is not reachable,
  Jobman's own recovery or a serial console are the last resorts: read
  `TROUBLESHOOTING.md` first.
- Nothing below is destructive on its own, but the first boot test is the risky one.
  Do it with Jobman's recovery installed if possible.
- If SSH is available, `tail -f /mnt/us/khome/khome.log` and `/mnt/us/khome/reader/crash.log`
  while testing.

Commands marked `ssh$` are for a root shell on the Kindle.

## A. Before installing anything (read-only)

- [ ] `ssh$ initctl version` reports upstart 0.6.x.
- [ ] `ssh$ grep "start on" /etc/upstart/lab126_gui.conf`: note the line. (khome relies
      on the job existing, not on its condition.)
- [ ] `ssh$ status lab126_gui` prints `lab126_gui start/running` in the Kindle UI.
- [ ] `ssh$ ls /etc/upstart | grep -i mtp`: does this model have an `mtp` job? (khome's
      MTP detection.)
- [ ] `ssh$ grep -c androidboot.veritymode /proc/cmdline` is 0 (not a locked system).
- [ ] `ssh$ which od awk dd usleep mkfifo sha256sum unzip curl lipc-wait-event`: all
      present (Recovery and the updater need them).
- [ ] `ssh$ lipc-wait-event -m -s 0 com.lab126.powerd goingToScreenSaver,outOfScreenSaver`
      prints one line per power-button press.
- [ ] `ssh$ od -v -x /dev/input/eventN | head` while tapping: 16-byte events (8 words per
      event); note which device is the touch screen and whether X/Y are screen pixels.

## B. Install

- [ ] Copy the release zip's contents to the Kindle. `khome`, `documents` and
      `extensions` land at the top of the drive.
- [ ] Coming from khome 0.4.1 by Settings → Updates (not by copying): the update goes
      in, khome starts by itself afterwards, the settings, reading history, fonts and
      installed apps are all there, and the `koreader` folder is gone.
- [ ] Coming from khome 0.4.0 or older by copying (a `koreader` folder that was
      khome's): the same after the first start.
- [ ] With a KOReader of your own in `koreader`: it is exactly as it was after khome
      has started, updated and been uninstalled.
- [ ] Open **khome - Check Versions**: firmware, the right build, installed version.
- [ ] Open **khome - Install**: six numbered steps, all OK, then the Kindle restarts.
- [ ] `ssh$ ls -l /etc/upstart/khome.conf` exists; `mntroot` left the system read-only.
- [ ] Running Install again says "Already there" and changes nothing.

## C. Boot (the main risk)

- [ ] After the restart, khome appears **without the Kindle home screen showing first**.
- [ ] Time from power-on to khome home, and the same for stock (after `khomectl off`).
      khome must not be slower.
- [ ] `ssh$ status lab126_gui` says `start/starting` (held back) while khome runs.
- [ ] Leave khome running for an hour, and asleep overnight: no reboot, no repair
      screen, no Kindle UI appearing. (Watch `/var/local/upstart/*.restarts`.)
- [ ] The boot splash or spinner does not keep drawing over khome.
- [ ] Power button: sleep and wake work; the sleep screen shows, with no "Sleeping"
      box over it; frontlight returns.
- [ ] Wi-Fi: turn on, scan, join a new network, reconnect after sleep.
- [ ] Time and time zone are right.
- [ ] Colorsoft/Scribe only: nothing from the stock UI draws over khome.

## D. Ways back

- [ ] In khome: **Exit to the Kindle UI** → the Kindle home screen appears; khome stays
      away until restart; the **khome** Library item brings it back.
- [ ] Restart and Power off from khome work.
- [ ] `ssh$ killall -9 reader.lua` three times, a few seconds apart → **Recovery** appears.
- [ ] In Recovery, each button responds to a tap on *that* button (touch mapping).
      Try all: Start khome, Safe mode, Connect to a computer, Kindle screen, Restart.
- [ ] Recovery left alone for five minutes → the Kindle home screen appears.
- [ ] Five quick power-button presses while khome runs → Recovery. Normal single
      presses never trigger it.
- [ ] A file named `KHOME_RECOVERY` on the drive → Recovery at the next start, file gone.
- [ ] A file named `KHOME_OFF` → stock boot. Delete it → khome boots again.
- [ ] Rename the `khome` folder over USB → stock boot. Rename it back → khome boots.
- [ ] Safe mode: add-on plugins and patches are not loaded; khome's own are.
- [ ] Jobman from Recovery opens and returns (if Jobman is installed).

## E. USB

Mass-storage Kindles:

- [ ] Plug into a computer while khome runs: khome offers to connect. Accept.
- [ ] **Does the drive appear on the computer?** This is the unproven step: it relies
      on `volumd` exporting the drive with the Kindle UI stopped. If nothing appears,
      unplug and replug once. Record the result either way.
- [ ] Copy a book, eject: khome returns and the book is in the library.
- [ ] Unplug without ejecting: khome still returns.
- [ ] Tap to cancel before the computer sees the drive: khome returns.

MTP Kindles:

- [ ] `ssh$ grep USB /mnt/us/khome/khome.log` shows `mtp` was detected.
- [ ] Plug in while khome runs: the Kindle appears on the computer and files copy.
- [ ] The copied book shows up in the library (may need leaving and re-entering it).

Wi-Fi transfer:

- [ ] Open **Send books over Wi-Fi**: the QR code scans from a phone on the same Wi-Fi.
- [ ] Upload a small EPUB and a 100 MB PDF: both arrive intact and are listed.
- [ ] The Kindle stays awake while the screen is open; the page stops working after
      Done (`ssh$ iptables -S INPUT | grep 8080` shows the rule only while open).

## F. Updates

- [ ] **khome - Check Versions** with Wi-Fi on names the latest release.
- [ ] Updates in khome: "up to date", or offers the release with its notes.
- [ ] Install an update from khome: progress lines on screen, khome restarts as the new
      version, settings and books intact.
- [ ] Turn Wi-Fi off mid-download: a clear message; trying again carries on.
- [ ] KOReader's own "Update" entry is nowhere to be found.

## G. Terminal

- [ ] Opens; `ls`, `top`, `vi` usable; typing echoes quickly without heavy ghosting.
- [ ] Key row targets are comfortably tappable; arrows, Ctrl+C, Tab work.
- [ ] Text size 12 is legible; scrollback by swipe works; closing ends the shell.

## H. Small things

- [ ] The keyboard (any text box, e.g. Store → Add a website): type a sentence fast
      with two thumbs; no letter is lost or doubled. Each key goes black under the
      finger and comes back clean (no grey smear left on the key). Note how long a
      letter takes to show in the box.
- [ ] Hold "e": its other characters show; tap one and it replaces the "e". Hold
      Backspace: it deletes on and on, and stops the moment the finger lifts. Tap
      Shift: one capital. Hold Shift: capitals until Shift is tapped again.
- [ ] The same in the Terminal, with the key row above it.
- [ ] "khome / Starting..." shows over the boot picture before khome appears, and
      after a crash; it doesn't flash or linger.
- [ ] With Kindle Store books on the device: the Library's count line and
      Settings → Storage say how many, and the number is right. (Which file types
      Amazon uses on this model: check that none are missed or wrongly counted.)
- [ ] Store → a library → Back at its first page returns to the Store tab.
- [ ] Download a book from a library: it is saved in `documents`, and it is in the
      Library straight away (not only under Continue reading).
- [ ] The very first start shows khome's welcome, not KOReader's "Quickstart guide".
- [ ] In a book: a tap at the top, a tap at the bottom and a swipe down from the top
      each open khome's reading menu (not KOReader's). Contents opens at the chapter
      being read and goes to the one tapped; Bookmark this page and Bookmarks work;
      Text changes size, font, line spacing and margins, and the book follows;
      More opens KOReader's menus; Home leaves the book.
- [ ] The bottom of the page shows a thin line and "Page N of M · P%", fully visible
      (not cut off by the edge of the screen), and it updates as pages turn.
- [ ] The fonts listed under Text include the Kindle's own, and each one chosen shows.
- [ ] Hide a book: gone from Home and the Library, listed under Sort and filter →
      Hidden books, and back after "Show this book again". Still hidden after a restart.
- [ ] Settings → Reading → Dictionaries: a dictionary downloads, and holding a word
      in a book looks it up.
- [ ] Settings → Storage → Connect to Calibre finds Calibre on the same Wi-Fi.
- [ ] `ssh$ which ntpdate ntpd`: one of them exists (automatic time needs it).
- [ ] Set the clock wrong (`ssh$ date -s 2020-01-01`), turn Wi-Fi off and on: within a
      minute the status bar shows the right time. Settings → Display → **Set the time
      now** also works, and says so plainly when Wi-Fi is off.
- [ ] The logo on the welcome and About screens is crisp, not blurred or clipped.
- [ ] Settings → Sleep screen → Pictures from Reader Backdrop: the key is accepted
      (typed, and from a `readerbackdrop.key` file, which is then gone from the drive);
      the gallery lists pictures; note how long a screen of six takes to appear.
- [ ] Use a picture, put the Kindle to sleep: that picture shows. Add a second: they
      alternate. `ssh$ ls -l /var/local/khome/readerbackdrop.key` shows `-rw-------`.
- [ ] Send a PNG with Send books over Wi-Fi: it appears under My pictures, not in the Library.

## I. Uninstall

- [ ] **khome - Uninstall**, restart: the Kindle is stock. `ssh$ ls /etc/upstart/khome.conf`
      is gone. Books are untouched.
- [ ] Uninstall from Recovery does the same.

## P. PocketBook

Nothing here has been tried on a PocketBook. No root is needed for any of it. Keep a
computer nearby for the first try of P3: the ways out are a file named `KHOME_OFF` at
the top of the storage, deleting `system/bin/bookshelf.app`, and as a last resort the
PocketBook's own "reset settings" (books are kept).

**P1. As an app**

- [ ] Copy `applications` and `system` from `khome-pocketbook-…zip`. **khome** is in the
      apps, once. It starts; the welcome has a "Clock" step, not "Time zone".
- [ ] The keyboard checks of section H, here too (this touch screen reports fingers
      differently from a Kindle's).
- [ ] Touch lands where the finger is; the page buttons turn pages; Home shows khome's Home.
- [ ] Settings → About this PocketBook: the model is named properly ("PocketBook InkPad
      Lite"), serial number and firmware are filled in.
- [ ] Wi-Fi switch in Quick settings connects to a known network; the status bar follows.
- [ ] The clock is right (it is the PocketBook's own time and zone).
- [ ] Library finds books anywhere on the storage and on the SD card? (Note where it
      doesn't.) Nothing from `applications` or `system` is listed.
- [ ] Send books over Wi-Fi: the page opens from a phone, a book arrives. (Is there a
      firewall? Note the result.)
- [ ] Settings → Backup and restore: a backup is made and can be put back (needs the
      device's `tar` with gzip).
- [ ] Terminal: is it offered? If so, does a shell start? (Expected on most: not offered.)
- [ ] Restart khome, Restart the PocketBook, Power off each do what they say.
- [ ] Show the PocketBook's own screen: khome closes, the PocketBook's home is there.
- [ ] Plug in the cable, choose the computer connection: khome closes cleanly, the
      storage appears on the computer, and afterwards khome opens again from the apps.
- [ ] Sleep and wake with the power button and the cover: khome is still there, and the
      light is as it was.
- [ ] "Open with" from the PocketBook's own library offers khome and opens the book in it.
- [ ] Coming from khome 0.4.1 by Settings → Updates, and from 0.4.0 or older by
      copying (`applications/koreader` was khome's): the first
      start says it is moving, the settings, history and installed apps are all there
      afterwards, and `applications/koreader` is gone.
- [ ] With a KOReader of your own installed next to khome: both open from the apps,
      each with its own settings, and updating khome changes nothing of KOReader's.
- [ ] Put a file named `KHOME_SAFE` on the storage: khome starts without add-ons, once.

**P2. Updates**

- [ ] Settings → Updates → Check for updates now gives an answer within a minute.
- [ ] With an older build installed: Download, progress shows, "ready, restart?" appears,
      Restart installs it ("Updating khome…" on screen), and the new version is shown.
      Settings and books are untouched.
- [ ] `ssh$`/file manager: does the device have `sha256sum`? (`khome.log` says when the
      launcher had to rely on khome's own check.)

**P3. Starting with the PocketBook** (the risky one)

- [ ] Before turning it on: `system/bin/bookshelf.app` does not exist.
- [ ] Turn on Start khome when the PocketBook starts, restart. khome is the first
      screen. How long does the PocketBook's logo stay? Does its own home flash by?
- [ ] **The Home button** works, and **plugging in the cable shows the computer
      connection window**. (This proves the firmware started its services: the one
      thing a home screen must get right.)
- [ ] Choose the computer connection: what happens to khome, and what is on screen
      when the cable is unplugged again? (Expected: the PocketBook's own home, or khome.)
- [ ] Show the PocketBook's own screen: its home appears and stays until a restart;
      after a restart khome is first again.
- [ ] Restart khome (Settings) brings khome back, not the PocketBook's home.
- [ ] Sleep, wake, power off and on: all as before.
- [ ] `KHOME_OFF` on the storage, restart: the PocketBook's own home. Remove it: khome.
- [ ] Rename `applications/khome/luajit`, restart three times: the PocketBook's own
      home comes back by itself (and at once: khome's files are missing). Put it back.
- [ ] Hold power to force a restart three times without touching khome in between: the
      fourth start is the PocketBook's own home. Open khome from the apps, tap
      something, restart: khome is first again.
- [ ] Turn the switch off, restart: `system/bin/bookshelf.app` is gone, the PocketBook
      starts as it always did.
- [ ] After a firmware update: does the switch survive? (Note it.)

## Results

| Date | Model | Firmware | Build | Sections passed | Notes |
|---|---|---|---|---|---|
| | | | | | |
