# khome changelog

What changed for someone using khome. One section per release; the release workflow
copies a version's section into its release notes.

## 0.5.0 (2026-12-04)

- **khome lives in its own folder.** Everything of khome's is now in `khome` on a
  Kindle and in `applications/khome` on a PocketBook, and nothing in a release is named
  like KOReader's files. KOReader can be installed on the same device: the two share
  no files and no settings, and khome's updates refuse to write anywhere else.
- **Your settings move with it.** At its first start this version moves your
  settings, reading history, fonts and apps out of the old `koreader` folder into
  khome's own and removes the old folder.
- **Update from 0.4.1.** 0.4.1 installs this version from Settings → Updates like any
  other. 0.4.0 and older can't (they say the download isn't a khome package and
  change nothing): copy the download to the device by hand once, as in the install
  guide, and start khome.
- **PocketBook:** "Open with" in the PocketBook's own library now lists khome under
  its own name.
- **Apps:** a KOReader package in the Kindle's app manager is marked "Separate from
  khome" instead of "Part of khome".

## 0.4.1 (2026-12-04)

- **A new on-screen keyboard.** khome has its own keyboard now, in every text box and
  in the Terminal. A key types the moment your finger lands on it, so a touch that
  slides a little, or a second thumb landing before the first has lifted, is no
  longer lost; and it no longer stops to flash each key. Hold a key for its other
  characters (accents, more punctuation) and tap the one you want. Hold Backspace or
  an arrow to repeat it. Tap Shift for one capital, hold it to keep capitals on.
  The layouts and languages are the same as before.
- **Install this version before any later one.** The next version moves khome into a
  folder of its own, so that KOReader can be installed next to it. Versions up to
  0.4.0 can't install that one from Settings → Updates (they say the download isn't a
  khome package and change nothing); this one can. Nothing moves yet in 0.4.1.

## 0.4.0 (2026-12-03)

- **Store: add any website.** A new **Websites** section on the Store tab keeps the
  websites you get books from: a shop, a publisher, a library. Tap **Add a website**
  and type its address; tap a website to open it in the Browser app (install it under
  Apps, Get apps; it needs Browser 1.2.0 or newer), where you look around and save
  books yourself. Hold a website to rename or remove it. Your websites move to the top
  of the Store once you have any. An address that is a book catalog opens in the
  catalog browser, like the free libraries. Books sold with copy protection (DRM)
  still can't be opened in khome.
- **Apps:** Jobman no longer shows twice on a Kindle that has it installed through the
  app manager. The one tile opens it as before; hold it for the package's page.
- **Debug mode: show the screen in a browser.** A new switch on the Debug mode screen
  starts a web page on the device that shows its screen and takes clicks (click to
  tap, right-click to hold, drag to swipe). The screen shows the address to open on a
  computer on the same Wi-Fi; it changes each time the page is turned on. Turn it off
  when you're done.
- **Remote access:** logging in from the kitty terminal (`kitten ssh`) no longer fails
  with "mktemp: Read-only file system" on a PocketBook. Where the device's home folder
  for the login can't be written, a login now gets a private one that lasts until the
  device restarts.

## 0.3.0 (2026-12-01)

- **Remote access (SSH)** in Settings, Apps and tools, on a Kindle and a PocketBook:
  log in from a computer on the same Wi-Fi with an SSH key (there is no password).
  Copy your public key file (`.pub`) to the device's main folder and add it from that
  screen; it can be turned on only while you use it, or each time khome starts. It
  uses port 2222 and the server KOReader ships, so KOReader's own SSH settings agree.
- **Apps** is now a page of app tiles, like a phone's home screen: rounded squares with
  an icon and the name under it. Installed apps open with a tap (hold for details);
  "Get apps" holds looking for, updating and installing apps.
- **Wi-Fi on a PocketBook:** khome has its own list of networks (Settings, Wi-Fi,
  Choose a network): join one with its password, join a saved one, forget one. Wi-Fi
  no longer drops after a few minutes when the PocketBook connected by itself, khome's
  status now follows the connection, it reconnects after sleep, and "Wi-Fi off" turns
  Wi-Fi off.
- **Terminals on a rooted PocketBook:** "Allow terminals" (Settings, Apps and tools,
  only shown on a PocketBook that has been opened up) makes the Terminal and SSH
  logins work. Off unless you turn it on. The Terminal no longer shows where it can't
  open.

- **Sleep, power-off and start-up pictures on a PocketBook** (the Sleep pictures app):
  choose one of your pictures (or a different one each time it sleeps) for while it
  sleeps, and for while it's switched off or starting; "The PocketBook's own" puts its
  pictures back. The sleep picture lives in a theme, so khome makes one called
  "khome" (a copy of yours with the picture swapped): choose it once in the
  PocketBook's settings, Personalize, Theme.
- **Apps and an app store.** Everything on the Apps tab is now an app: Terminal,
  Remote access, Buttons, Sleep pictures, Debug mode, Jobman (Kindle) and Add-ons are
  built in (their rows left Settings), and **Get apps** installs more from
  repositories: khome's own (`tahuffman1s/khome-apps`) is always there, and you can
  add others as `owner/name` after a warning. Downloads are checked against the
  sha256 their repository publishes; hold an installed app's tile to see where it came
  from or remove it. Making apps and repositories: see the khome-apps README.
- **Buttons** (a new app on the Apps tab): choose what each button does for a press,
  double press, triple press and hold, at home and in a book: next or previous page,
  Home, the reading menu, Quick settings, the frontlight, a screen refresh, sleep or
  nothing. Buttons from a keyboard or page-turner remote can be added. On a PocketBook
  the power button's double press stays the PocketBook's own unless it is set to
  "Application menu" there.
- **Debug mode** (Settings, Apps and tools; off unless you turn it on): for developers.
  A computer with your SSH key can see the screen in a browser and use it with the
  mouse, take screenshots and run checks inside khome (`tools/khome-tests/device.sh`).
  Remote access comes on with it, and the device doesn't go to sleep while it's on.

## 0.2.0 (2026-11-29)

**khome for PocketBook.** New, and **not yet run on a real PocketBook**: it is built on
the KOReader that runs there and tested off the device, nothing more. Nothing of the
PocketBook's own software is changed, and its own home screen is always the way back.
Read "On a PocketBook" in `docs/khome/INSTALL.md` before trying it.

- khome installs on a PocketBook like any app (copy two folders; no jailbreak) and
  opens from the PocketBook's apps: the same Home, Library, Store, Settings and reading
  menu, saying "PocketBook" where it said "Kindle".
- **Start khome when the PocketBook starts** (Settings, Apps and tools; off unless you
  turn it on) makes khome the first screen. If khome can't be used three times in a
  row, the PocketBook's own home screen comes back by itself; a file named `KHOME_OFF`
  on the storage, or turning the switch off, does the same.
- Updates on a PocketBook are downloaded and checked by khome itself and installed
  when it restarts. Releases now include `khome-pocketbook` and `khome-pocketbookhf`.
- On a PocketBook, what only a Kindle has is left out: Recovery, the app manager,
  Jobman, blocking the maker's updates, the time zone and the sleep screen (the
  PocketBook keeps its own), and the terminal where the device doesn't allow one.
- About this device now names PocketBooks properly ("PocketBook InkPad Lite").

Also in this version, for Kindles too:

- The first start asks whether you want the time as 3:45 PM or 15:45, on the same step
  as the time zone. (The choice was already in Settings, Display, as "12-hour clock".)
- Every time khome shows now follows that choice: "The time now" during the first
  start, the message after "Set the time now", and the list of backups always used the
  24-hour form before. Changing it also updates the clock inside an open book at once.

## 0.1.1 (2026-11-29)

khome has now run on one real Kindle, a Paperwhite 11th generation; both changes below
come from using it there. Other models are still untested, and the checklist in
`docs/khome/DEVICE_TEST.md` has not been worked through: the caution under 0.1.0 holds.

- The sleep screen no longer has a "Sleeping" box over it.
- Fixed: when choosing a sleep-screen picture from Reader Backdrop, "Use this picture"
  stayed greyed out even though the picture was showing.

## 0.1.0 (2026-11-29)

First version. **Nothing in it has run on a real Kindle yet.** It has only been tested
off the device and in an emulator. Try it on a Kindle you can afford to fiddle with,
read `docs/khome/DEVICE_TEST.md` first, and know the way out: a file named `KHOME_OFF`
on the Kindle's drive, or deleting the `khome` folder, makes it start the normal way.

- A home screen (continue reading, recent, new, collections, reading time), a library
  (covers or list, sort, filter, groups, search), and a bar at the bottom for Home,
  Library, Store, Apps and Settings.
- Hide a book from Home and the Library without deleting it, and bring it back later.
- Big covers in the Library, each with its whole title under it and a bar showing how
  far you have read.
- A menu of khome's own inside a book: Home, Contents, Bookmarks, Search, Text (size,
  font, line spacing, margins) and Bookmark this page, with KOReader's menus one tap
  away under More. The bottom of the page says "Page 26 of 253 · 10%".
- A welcome the first time: language, Wi-Fi, time zone, text size and a short tour.
- Store with free libraries of books, in English, Polish, Spanish and French. Nothing is sold.
- Books bought from the Kindle Store can't be opened in khome; khome says how many
  there are and where to find them, instead of leaving them out without a word.
- Download a dictionary, or connect to Calibre, from Settings.
- "Starting..." shows while khome loads.
- The clock sets itself from the internet whenever Wi-Fi connects.
- A logo.
- Sleep-screen pictures: browse the Reader Backdrop gallery and add pictures with a
  tap (needs your own free key), send your own pictures over Wi-Fi, and manage them
  under Settings, Sleep screen.
- Settings in plain language, with a one-line explanation for every setting.
- Apps: terminal, Jobman, add-ons, and apps from the Kindle's app manager.
- Back up and restore your settings; block Amazon's own software updates.
- khome starts in place of the Kindle's own interface, without it ever appearing.
- Recovery opens by itself when khome can't start three times in a row. It can also be
  opened by pressing the power button five times quickly, from Settings, or by putting a
  file named `KHOME_RECOVERY` on the Kindle's drive. From there: start khome, start it
  without add-ons, connect to a computer, show the Kindle's own screen, uninstall,
  open Jobman, or restart.
- Connect to a computer over USB without the Kindle's interface.
- Send books to the Kindle over Wi-Fi by scanning a code with a phone.
- Restart and Power off from inside khome.
- Terminal with an on-screen keyboard, a row of extra keys, and scrollback.
- Updates are khome releases, checked by checksum and resumed if the download stops.
  KOReader's own updater is switched off so it can't replace khome.
- Install and Uninstall from the Kindle's Library; Uninstall leaves the Kindle exactly
  as it was and keeps your books.
