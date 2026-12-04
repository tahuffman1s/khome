# Install khome

khome replaces the Kindle's own interface with a reading system that has a home
screen, library, store, apps and settings. You need a Kindle that is **already
jailbroken**. This guide does not cover jailbreaking.

It takes about five minutes. Your books stay where they are, and Uninstall puts the
Kindle back exactly as it was.

**Have a PocketBook instead?** khome runs there too, without any jailbreak: see
[On a PocketBook](#on-a-pocketbook) at the end.

> **Early days.** khome has run on one Kindle so far, a Paperwhite 11th generation.
> Other models are untested: read `DEVICE_TEST.md` first, and "Good to know" below
> for the ways back to the Kindle's own interface. Pictures will be added later.

## 1. Check your Kindle

- It is jailbroken, and extra items you add to the Library (or KUAL) work.
- It has at least 250 MB free.
- Its battery is above 30%.

One kind of Kindle can't start khome at boot: those whose system is locked
("rootless"). The installer checks and tells you; nothing is changed if so.

## 2. Download

Get **one** file from the latest release, the one that matches your Kindle:

| Your Kindle | File |
|---|---|
| Kindle software 5.16.3 or newer (most Kindles from 2018 on, once updated) | `khome-kindlehf-…zip` |
| Paperwhite 2 or newer, Voyage, Oasis, Basic 2014 or newer, on software older than 5.16.3 | `khome-kindlepw2-…zip` |
| Kindle Touch, Paperwhite 1 | `khome-kindle-…zip` |

Not sure? Pick `kindlehf`. If it is the wrong one, the installer notices and fetches
the right one over Wi-Fi.

## 3. Copy it to the Kindle

Unzip the file. Inside are three folders: `khome`, `documents` and `extensions`. Copy
all three to the Kindle, merging with the folders already there.

- **Windows:** plug the Kindle in. It appears as a drive or a device named Kindle.
  Drag the three folders onto it and choose "merge" if asked.
- **Mac:** newer Kindles need a transfer app such as OpenMTP. Older ones appear as a
  drive in Finder. Drag the three folders across.
- **Linux:** the Kindle appears in your file manager. Copy the three folders across.

Eject the Kindle and unplug it.

## 4. Install

On the Kindle, open the Library and tap **khome - Install**.

It checks the Kindle, checks khome's files, and adds khome to the Kindle's startup.
You see six numbered steps. If one fails, it says what to do, and nothing is left
half-done: fix the cause and tap **khome - Install** again.

The Kindle then restarts into khome.

## 5. First start

khome walks you through language, Wi-Fi, time zone and reading size, then shows a
short tour. After that you are on khome's home screen.

## Good to know

- **Getting books on:** plug into a computer, or use **Send books over Wi-Fi** and scan
  the code with your phone.
- **The Kindle's own interface** is still there. khome can show it until the next
  restart (**Exit to the Kindle UI**), and **khome** in the Library switches back.
- **If khome can't start**, a menu called Recovery opens by itself. Pressing the power
  button five times quickly also opens it. See `TROUBLESHOOTING.md`.
- **Updates** are in khome's settings. They are checked before anything is replaced.
- **KOReader** can be on the same Kindle. Everything of khome's is in the `khome`
  folder; a `koreader` folder of your own is never touched.
- **Coming from khome 0.4.1:** update from Settings as usual. At its first start khome
  moves your settings, reading history, fonts and apps out of the old `koreader`
  folder into its own and removes the old folder.
- **Coming from khome 0.4.0 or older:** that version can't fetch this one by itself
  (Updates says the download isn't a khome package). Copy the new download to the
  Kindle as in step 3, once, and restart; the same move happens. Later updates work
  from Settings again.
- **Uninstall:** tap **khome - Uninstall** in the Library and restart.

## Older jailbreaks (KUAL)

If your Kindle uses KUAL instead of Library items, the same actions are in KUAL's
menu under **khome**.

## On a PocketBook

khome is an ordinary app on a PocketBook. Nothing has to be unlocked, nothing of the
PocketBook's own software is changed, and its own home screen is always one step
away.

> **Untested.** khome has not run on a real PocketBook yet. It is built from the same
> KOReader that runs on PocketBooks, and its PocketBook parts are tested off the device,
> but the list in `DEVICE_TEST.md` (section P) has not been worked through on one.

1. **Download** one file from the latest release:

   | Your PocketBook | File |
   |---|---|
   | Almost all of them (InkPad Lite, InkPad 3 and 4, Era, Verse, Touch Lux, Touch HD, Color…) | `khome-pocketbook-…zip` |
   | InkPad One, Verta | `khome-pocketbookhf-…zip` |

2. **Copy it over.** Plug the PocketBook into a computer and choose the computer
   connection when it asks. Unzip the file: inside are two folders, `applications` and
   `system`. Copy both to the PocketBook, merging with the folders already there.
   Eject and unplug.
3. **Open khome.** It is in the PocketBook's apps, under the ones you added yourself.
   The first start walks you through language, Wi-Fi, the clock and reading size.

KOReader can be on the same PocketBook. Everything of khome's is in
`applications/khome` and `applications/khome.app`; KOReader's folder, its entry in the
apps and its settings are never touched, and the two share nothing.

**Coming from khome 0.4.1:** update from Settings as usual. **From 0.4.0 or older:**
that version can't fetch this one by itself; copy the new download over as in step 2,
once, and open khome. Either way, at its first start it moves your settings, reading
history, fonts and apps out of `applications/koreader` (where khome used to live)
into its own folder and removes the old one. Later updates work from Settings again. If you had KOReader before khome, its entry in the apps
(`applications/koreader.app`) has nothing left to open after the move: delete it, or
install KOReader again to have both.

### Starting khome with the PocketBook

By default the PocketBook starts with its own home screen and khome is an app you
open. To make khome the first screen instead, turn on **Settings → Apps and tools →
Start khome when the PocketBook starts**, then restart the PocketBook.

Ways back, from gentlest to most thorough. None of them loses a book.

- Turn the same switch off, or use **Settings → Restart and power → Show the
  PocketBook's own screen** (until the next restart).
- If khome can't be used three times in a row, the PocketBook's own home screen comes
  back by itself. Opening khome from the apps and using it arms it again.
- From a computer: put an empty file named `KHOME_OFF` at the top of the PocketBook's
  storage, or delete `system/bin/bookshelf.app`.
- The PocketBook's own "reset settings" removes it as well.

### Removing khome from a PocketBook

Turn off **Start khome when the PocketBook starts** if it is on. Then, from a
computer, delete `applications/khome.app`, the `applications/khome` folder and
`system/bin/khome.app`. Your books are untouched.
