# Using khome

khome is the whole interface of your Kindle: a home screen, your library, free books,
apps and settings. This guide covers everything in it.

> khome is new: it has run on one Kindle so far, a Paperwhite 11th generation. Screens
> may still change.

> **On a PocketBook** khome looks and works the same, and says "PocketBook" where this
> guide says "Kindle". The few differences are listed in
> [khome on a PocketBook](#khome-on-a-pocketbook) at the end.

## The basics

- The **bar at the bottom** is always there: **Home · Library · Store · Apps · Settings**.
- The **bar at the top** shows the time, the light, Wi-Fi and the battery. Tap it for
  **Quick settings**: light, warmth, Wi-Fi, dark mode and Sleep.
- Every screen that opens on top of a tab has a **Back** button at its top left.
  Swiping in from the left edge goes back too.
- Long lists turn pages: swipe, or tap **Previous** and **Next**.
- The **keyboard** comes up wherever there is something to type. A key types as soon
  as you touch it. **Hold** a key for its other characters (é, ñ, more punctuation)
  and tap the one you want. **?123** shows digits and symbols. Tap **Shift** for one
  capital; hold it to keep capitals on. Hold **Backspace** to keep deleting.

## Home

- **Continue reading**: the book you were in, with how far you are. Tap it to carry on.
- **Recent**: books you opened lately.
- **New**: books you added and haven't opened yet.
- **Collections**: your own groups of books. Tap one to see what's in it.
- **Reading**: how long you read today and this week, and how many books you finished.

With no books yet, Home offers the two quickest ways to get some.

## Library

Every book on the Kindle.

- **Search** looks in titles, authors and file names.
- **Show as list / Show as covers** switches between the two views. Covers are big,
  with the title under each one; a bar under a cover shows how far you have read.
  The list fits more books on a page and shows the author too.
- **Sort and filter**: sort by recently read, title, author or date added; show all,
  unread, reading or finished; group by author, series or collection.
- **Tap** a book to open it. **Hold** a book for more: details, add to or remove from a
  collection, mark as finished or unread, delete.

Deleting asks first, and removes the book from the Kindle for good.

**Hiding a book** keeps it on the Kindle but takes it out of Home and the Library:
hold the book and choose **Hide this book**. To see hidden books, open **Sort and
filter → Hidden books**; hold one there and choose **Show this book again**.

The Library shows every book in your library folder, plus any book you have opened
from somewhere else on the Kindle.

## Reading

- Tap the right side of the page to go forward, the left side to go back. Swiping works too.
- The bottom of each page shows where you are: a line that fills as you read, and
  "Page 26 of 253 · 10%".
- Hold a word to look it up, or hold and drag to highlight some words.
- Tap the **top** (or the bottom) of the page for the book's menu:
  - **Home** closes the book and takes you back.
  - **Contents** lists the chapters, with the one you are in marked. Tap a chapter to
    go to it, or **Go to page** for a page number.
  - **Bookmarks** lists your bookmarks and highlights. Tap one to go there; hold one
    to remove it.
  - **Search** finds words in the book.
  - **Text** changes the text size, font, line spacing and margins. What you choose
    is used for this book and for books you open for the first time.
  - **Bookmark this page** marks the page you are on.
  - **More** opens KOReader's own menus, for everything else.
  - The top of the menu shows the time, light, Wi-Fi and battery; tap it for Quick
    settings.
- In a PDF or another book with fixed pages, **Page view** takes the place of
  **Text**.

## Store

The Store has **free libraries**: collections of books that cost nothing and have no
copy protection, such as Project Gutenberg. You need Wi-Fi.

Tap a library, browse or search it, and tap a book to download it. It is added to your
library.

Some libraries ask you to sign in; the Store says so under their name. There are
libraries in Polish, Spanish and French as well as English. Going back from a
library's first page returns to the Store.

### Your own websites

You can keep any website you get books from on the Store tab: a shop, a publisher, a
library. Tap **Add a website** and type its address, for example `example.org`. Once
you have added one, your websites are the first thing on the Store tab.

Tap a website to open it in the **Browser** app (install it under **Apps → Get apps**
if you don't have it). You look around the website yourself; when you tap a link to a
book file, the Browser offers to save it. Hold a website to change its name, see its
address or remove it.

Books sold with copy protection (DRM) can't be opened in khome, so look for shops that
sell books without it. If the address you add is a book catalog (an "OPDS" address),
it opens in the same catalog browser as the free libraries.

## Getting your own books onto the Kindle

**Over Wi-Fi (easiest from a phone):** open **Send books over Wi-Fi** (in the Store tab,
or Settings → Storage). Scan the code with your phone's camera, or type the address and
code into a web browser on a computer. Both must be on the same Wi-Fi as the Kindle.
Choose your books; they appear in the list on the Kindle as they arrive. Tap **Done**
when finished.

**With a cable:** plug the Kindle into a computer.

- On newer Kindles the computer sees the Kindle right away, and khome keeps running.
  Copy books into the `documents` folder.
- On older Kindles, khome asks whether to connect. It then steps aside while the
  computer uses the Kindle's storage. Copy books into `documents`, eject the Kindle on
  the computer, and khome comes back.

**From Calibre:** Settings → Storage → **Connect to Calibre** links to the Calibre
program on a computer over Wi-Fi.

Books khome can open: EPUB, PDF, MOBI, FB2, DjVu, CBZ, TXT, HTML, DOCX and more. It
cannot open books with copy protection (DRM).

### Books you bought from the Kindle Store

Those are copy-protected, and khome can't open them. They are not lost: they open in
the Kindle's own interface, as before. khome tells you how many there are (in the
Library's count line and under Settings → Storage), and Settings → Storage →
**Books from the Kindle Store** switches to the Kindle's own screen.

## Apps

Three buttons across the top open the tools that come with khome:

- **Terminal**: a command line. It has its own row of keys (Esc, Tab, Ctrl, Alt,
  arrows) above the keyboard, and a Menu for everything else. Swipe to look back.
- **Remote access (SSH)**: log in to the device from a computer on the same Wi-Fi.
  It takes an SSH key; there is no password. Connect the device to your computer,
  copy your public key file (the one ending in `.pub`) into its main folder, then tap
  "Add the key" on this screen. Turn on "Remote access", and the screen shows what to
  type on your computer (`ssh -p 2222 …`). Leave it off when you don't need it.
- **Debug mode** is for developers working on khome. With it on, a computer that has
  your SSH key can see and use the screen and run checks inside khome, and the device
  stays awake. Turn it off when you're done: it uses more battery. "Show the screen
  in a browser" (shown while Debug mode is on) starts a web page with the device's
  screen that takes clicks; open the address the screen shows on a computer on the
  same Wi-Fi. Anyone on that Wi-Fi who has the address can use the device, so turn it
  off when you're done.
- **Jobman**: a separate tool by KindleTweaks for looking after a jailbroken Kindle
  (remote access, battery health and more). khome closes while Jobman is open and
  returns when you leave it. If Jobman isn't installed, the button says so.
- **Add-ons**: turn extra features on or off. Changes apply when khome restarts.

Below them is every app the Kindle's app manager (KPM) offers, if your jailbreak has
it, each marked Not installed, Installed or Update ready. KOReader is marked Separate
from khome: khome leaves it alone.

- **Look for new apps** fetches the latest list. It needs Wi-Fi.
- **Update all** installs every waiting update.
- Tap an app to install, update, open or remove it.

## Settings

| Section | What's there |
|---|---|
| **Wi-Fi** | On/off, the current network, choosing a network. In the list, tap to join, hold to forget. |
| **Display** | Light, warmth, dark mode, the size of khome's menus, how often the screen clears fully, time zone, setting the time automatically, 12-hour clock. |
| **Reading** | Text size for books, whether khome starts in your last book, and downloading dictionaries (then hold a word in a book to look it up). |
| **Sleep screen** | What shows while the Kindle sleeps: your book's cover, your progress, the page you were on, or your own pictures. Also where you get pictures from Reader Backdrop. |
| **Storage** | Free space, number of books, and the ways to add books. |
| **Battery** | Charge left. |
| **About this Kindle** | Model, serial number, software versions, Wi-Fi address. Also **Show the welcome again**. |
| **Updates** | khome's version, checking for and installing updates, and blocking Amazon's own updates. |
| **Backup and restore** | Save your settings and reading history, or put a backup back. |
| **Apps and tools** | Terminal, Jobman, remote access (SSH), add-ons, starting khome at boot, Recovery, the activity log, and KOReader's own screens. |
| **Restart and power** | Sleep, restart khome, restart the Kindle, power off, or show the Kindle's own screen. |

### Sleep-screen pictures

khome can show your own pictures while the Kindle sleeps, a different one each time.

- **Pictures from Reader Backdrop** opens a free community gallery
  (readerbackdrop.com). Browse a screen at a time, tap a picture to see it large, then
  **Use this picture**. You need Wi-Fi and your own free key: make an account on their
  website, copy the API key from your profile's settings, and either type it on the
  Kindle or save it in a text file named `readerbackdrop.key`, copy that to the Kindle,
  and choose **Read the key from a file**. The key stays on your Kindle.
- **Send your own:** pictures (PNG or JPEG) sent with **Send books over Wi-Fi** become
  sleep-screen pictures. You can also copy them into the `screensavers` folder from a
  computer.
- **My pictures** shows what's installed. Tap one to remove it.

Pictures are large, so each screen of the gallery takes a few seconds to appear.

### The clock

khome sets the time from the internet whenever Wi-Fi connects. You choose the time
zone (Settings → Display); khome doesn't change it for summer or winter time, so move
it by an hour when the clocks change. **Set the time now** does it on the spot.

### Updates

khome looks for a new version once a day when Wi-Fi is on, and marks **Updates** with
"New" when there is one. Installing asks first. khome closes, updates and starts again;
your books and settings stay. If the download stops, trying again carries on where it
left off.

**Block Amazon's software updates** stops the Kindle from installing Amazon's own
updates, which can remove khome and the jailbreak. Turn it off again any time.

### Backups

A backup holds your settings and reading history, not your books. It is saved in the
`khome-backups` folder on the Kindle; copy that folder to a computer to keep it safe.

## The Kindle's own interface

It is still there. **Settings → Restart and power → Show the Kindle's own screen**
switches to it until the next restart. To come back sooner, open **khome** in the
Kindle's Library.

## If something goes wrong

Press the power button **five times quickly**. A simple menu called **Recovery** opens.
It can start khome again, start it without add-ons, connect to a computer, show the
Kindle's own screen, or uninstall khome. Recovery also opens by itself if khome fails
to start three times in a row.

More in `TROUBLESHOOTING.md`.

## khome on a PocketBook

khome is an app there, opened from the PocketBook's own apps (or the first screen, if
you turn on **Start khome when the PocketBook starts**; see `INSTALL.md`). What is
different from a Kindle:

- **The PocketBook's own screen** is always underneath. **Settings → Restart and power
  → Show the PocketBook's own screen** goes there; open khome from the apps to return.
- **Wi-Fi:** **Settings → Wi-Fi → Choose a network** lists the networks nearby. Tap one
  to join it (a new one asks for its password); tap a saved one to join it again or
  forget it. A network without a password is joined in the PocketBook's own Wi-Fi
  settings, which open when you tap it.
- **The clock and time zone** are the PocketBook's. khome only asks whether you want
  3:45 PM or 15:45.
- **Sleep, power-off and start-up pictures:** the **Sleep pictures** app (Apps tab)
  sets what the PocketBook shows while asleep, switched off and starting, from your
  own pictures (or a different one each time it sleeps). For the sleep picture, choose
  the theme **khome** once in the PocketBook's own settings (Personalize, Theme): it
  is your theme with your picture in it. "The PocketBook's own" puts each one back.
- **With a cable:** plug in and choose the computer connection when the PocketBook
  asks. khome closes while the computer uses the storage. Books can go in any folder.
- **Apps:** the PocketBook's own apps stay on its own screen. khome has no app manager
  there, no Jobman and no Recovery menu: the PocketBook's home screen does that job.
- **The terminal** is only there on a PocketBook whose system allows one. Most don't.
  On a PocketBook that has been opened up (rooted), **Settings → Apps and tools →
  Allow terminals** turns it on; turning it off puts the PocketBook's setting back.
- **Updates** are downloaded by khome itself (about 40 MB), checked, and installed
  when khome restarts. There is nothing about the maker's own updates: khome doesn't
  touch them.
- **If something goes wrong:** khome closes and the PocketBook's own screen comes
  back. Open khome again from the apps. To start it once without add-ons, put an empty
  file named `KHOME_SAFE` at the top of the storage.
