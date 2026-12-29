# Lexeme for KOReader

`lexeme.koplugin` replaces KOReader's interface with a Kindle-style one and
sends words and reading data to Lexeme.

## Working on a Kindle

The scripts reach the Kindle over SSH. Set `KINDLE_HOST` to an SSH host
(an entry in `~/.ssh/config` with key login as root); the default is `kindle`.

- `pnpm run deploy` (`scripts/deploy.sh`) copies the plugin beside the one in
  use, checks that all of it arrived and compiles, puts it in place, and has
  KOReader restart itself, which it only listens for in dev mode. Wait about 25
  seconds after a restart before tapping; earlier touches are dropped. The
  version it replaced stays as `plugins/lexeme.old`: to go back, move
  `lexeme.koplugin` away, name that one `lexeme.koplugin`, and restart.
- `scripts/speed-check.sh "<a finished book's file name>" > before.txt`, in dev
  mode, times opening the book, page turns, look-ups, Home, the Library and
  waking, always in the same way, with the most memory KOReader took. Run it
  before and after installing a change, then
  `scripts/speed-check.sh compare before.txt after.txt`. It takes about five
  minutes and refuses a book that isn't marked as read.
- `scripts/dev-mode.sh on` before testing on a Kindle someone reads on: it
  snapshots what reading leaves behind (statistics, look-ups, highlights,
  positions, history, the sync outbox) and pauses syncing, with "Dev Mode" shown by
  the clock. It also turns the frontlight off and keeps the Kindle from
  sleeping, since nobody is reading the screen and a sleeping Kindle drops off
  SSH. When you're done, go back to the Home screen, then
  `scripts/dev-mode.sh off` restores the snapshot, the brightness and sleep,
  and resumes syncing; `status` says which is on. To test what talks to
  Lexeme (syncing, studying), run a dev stack and turn dev mode on with
  `LEXEME_SERVER=http://<this machine>:<port> LEXEME_TOKEN=lx_…`: the Kindle
  uses that server, with syncing on, until `off`. On a Kindle that runs
  KOReader with Amazon's framework stopped, add `FRAMEWORK_STOP=1` to both
  `on` and `off`, or KOReader comes back on top of the framework.
- To keep the Kindle from going to sleep on its own, for long unattended runs,
  create `/mnt/us/lexeme-dev/stay-awake` on it; the power button still puts it
  to sleep. Delete the file to let it sleep on its own again. Dev mode does
  this too.
- `python3 scripts/kindle.py shot out.png` saves a framebuffer screenshot.
- `python3 scripts/kindle.py tap X Y` / `hold X Y` / `swipe X1 Y1 X2 Y2`
  inject touches. Coordinates are framebuffer pixels (1272 × 1696 on a
  Paperwhite 12, 1236 × 1648 on a Paperwhite 5).

### Text rendering

Amazon's reader draws text with the Kindle's own FreeType
(`/usr/lib/libfreetype.so.6`), which hands glyphs to Monotype's iType
rasterizer. `deploy.sh` copies that library into KOReader, so book text comes
out pixel for pixel as on Amazon's reader. iType pads glyph rows, which stock
crengine doesn't handle, and reports glyph widths differently from FreeType's
own drivers, which breaks MuPDF's layout of dictionary entries. Some Kindles'
FreeType (a Paperwhite 5 on 5.19.2, FreeType 2.9) is also older than
KOReader's. It lacks `FT_Error_String`, which crengine calls when logging an
error, and `FT_Get_Transform`, which HarfBuzz calls when sizing glyphs of a
transformed font, so neither would load at all. `patches/` fixes these, and
also speeds crengine up (see Opening long books below).
`scripts/build-engine.sh` builds crengine, MuPDF and HarfBuzz for the KOReader
version on the Kindle with Docker (it needs to run `linux/amd64` images; on
Apple silicon use a Rosetta VM, e.g. `colima start --vm-type vz --vz-rosetta`).
`deploy.sh` installs them and the FreeType only when that build matches the
Kindle's KOReader and was built from `patches/` as they are now (otherwise it
says so and the Kindle keeps the engine it has), and HarfBuzz only on a Kindle
whose FreeType lacks `FT_Get_Transform`. A KOReader update replaces them; build
again for the new version.

### The stylesheet

`lexeme.koplugin/kindle.css` holds KOReader's `html5.css` (the rules books use)
and `epub.css` in one file, with the Kindle's own rules last. crengine follows
only one `@import`, so a stylesheet importing `epub.css` loses the `html5.css`
that `epub.css` imports, and with it each EPUB file starting on a new page,
italics for `<i>`, bold for `<b>` and headings, `align` attributes and more.
Leaving out the rest of `html5.css` (form controls, frames, colours) keeps it
quick to parse, which crengine does at every opening. `python3
scripts/kindle_css.py <KOReader's data folder>` builds it; run it again when
KOReader's stylesheets change. A book read from crengine's cache keeps its
styles, so no stylesheet is set while it loads, saving a parse.

### Verb forms in the dictionary

The dictionary sheet says which conjugation a French word is, in French
grammar's terms ("oblique is a form of obliquer: présent de l'indicatif et du
subjonctif (je, il/elle); impératif (tu)"), from `lexeme_forms.sqlite3` in
`koreader/settings/`. `scripts/french_forms.py` builds it from kaikki.org's
French Wiktionary data (about 60 MB to download, 7.8 MB built); without it the
sheet just leaves the line out.

### Bluetooth

On a Kindle with Bluetooth, Settings > Wi-Fi and Bluetooth and Quick Actions
turn it on and off, and connect devices already paired in the Kindle's own
Settings, through Amazon's Bluetooth service (`com.lab126.btfd`, the same
`BTenable "1:6"`/`"0:6"`, `Connect` and `Disconnect` its Settings uses).
Pairing stays in Amazon's Settings.

### Dictionaries

KOReader looks words up with sdcv, which needs a dictionary's `.idx` and
`.syn` sorted with only A–Z folded to lowercase. xxyzz's Wiktionary
dictionaries sort "É" beside "é", so sdcv misses words like "école" or
"égout" and shows unrelated fuzzy matches instead.
`scripts/sort_stardict.py <dictionary.ifo> <out dir>` re-sorts both files;
copy them over the dictionary's and delete its `.oft` caches.

### Turkish

With a Turkish dictionary there, a word read in Turkish (its sentence's
language, or else the book's) is looked up by the words it can be a form of:
"gidiyordu" finds *gitmek*, "burnunu" *burun*, "Ankara'da" *Ankara*. A Turkish
verb has some 900 forms. Listed in the `.syn`, they'd be 2.9 million lines
that sdcv reads at every look-up in any language, so `lexeme/turkish.lua`
takes the endings off instead, as Turkish spelling checkers do: a beginning of
the word is a possible stem when the rest can be read as Turkish endings in
their order, with the right vowels and consonants. Its candidates go to sdcv
in one look-up, by their exact spelling, since sdcv lowercases "I" to "i". The
sheet shows the word's own entry and the likeliest word it can be a form of,
or the two likeliest. When nothing is found, KOReader's own search is next.

`scripts/turkish_dictionary.py` builds the dictionary from kaikki.org's Turkish
Wiktionary data (about 440 MB to download, 4.5 MB built): the headwords with
their meanings in English, and in the `.syn` only what the endings can't
reach, with spellings without capitals and circumflexes. The text is
Wiktionary's, under CC BY-SA 4.0 and the GFDL, as the `.ifo` says.

### Kindle locations

A place in a book is in the last location starting at or before it, where
Amazon's location map has them start: so many visible characters into the
text (see `lexeme/locations.lua`).

- A book whose conversion marked each of the Kindle's locations in its text
  (`<span id="lexeme_loc_N"/>`, or where a file or an element with an id
  starts, listed by spine item in `META-INF/lexeme-locations.txt`) takes its
  locations from those marks, found by a binary search in reading order,
  without laying anything out. The conversion also leaves
  `lexeme_kindle_locations.txt` beside the book's settings: the location
  count, the marks it moved back to the start of their word (a long press
  takes an element for a word's edge) and by how many characters, and in a
  long book that marks every few locations only, where the others start. A
  place's location then takes counting a few characters at most, and comes out
  as Amazon's map has it on every page but those that start with a picture,
  which get the picture's own location.
- A book converted from Amazon's copy in `Downloads/Items01` takes them from
  that copy's location map, read once and kept beside the book's settings.
- Any other book gets Amazon's rule of one location per 150 bytes of HTML.

Measuring where a place is in those two takes reading the text before it, so a
book keeps its size and a few places with the measure up to them in its
settings, and a measure starts from the nearest. Reopening a long book, or
jumping in it, doesn't read it from the start again.

Amazon's map gives a paragraph's position past a block set inside it (a boxed
line in a diary, say) as one position, though the block's text is read where it
stands: `kfx.lua` counts that text, which Woolf's diaries have 121 of.

The locations of the pages read are kept beside a book's settings, in
`lexeme_page_locations.tsv` (a line per page: the layout's page count, the
page, its first location and the next page's), added to as pages are located
and read when syncing sends them. In the settings they grew with every page
read, and KOReader rewrites those whole at every save.

Syncing gives the books not open their location counts and highlights' and
pages' locations, each book measured in a child process, never on the
screen's thread. A converted book's count comes from its marks file without
opening it; a book with marks is loaded but not laid out, a book over 8 MB
waits until it's next opened, and none is closed in the child, which would
write its layout to crengine's cache.

### Saving on a full disk

KOReader writes settings, highlights and positions over the old file without
checking that the new one arrived. With the storage full, the first save left an
empty file beside a good backup, and the next, a minute later, put the empty one
over the backup. `lexeme/safe_save.lua` replaces the two functions that do it:
a save goes to `<file>.new`, every step is checked, and only a whole file takes
the old one's place, as Android's AtomicFile does it. `.old` is made as KOReader
makes it, but only from a whole file. When a save fails the old file stays, the
reader is told that storage is full, and what's in memory is saved once there's
room. It costs a rename and at most a stat a save. Home says when less than
100 MB is left (`lexeme/storage.lua`).

### When a screen fails

KOReader quits on an error in a screen's drawing or tap. `View:paintTo` and `View:handleEvent` catch it
(`lexeme/fault.lua`): the error goes to KOReader's `crash.log` with its traceback, the screen closes with a
short message, and one that fails again within a minute closes without its `on_close`, which could open it
again. Home stays, with a plain page that leads to the other tab or out of KOReader. What draws over the page
is registered through `Fault.guarded`. An error in something scheduled (`UIManager:nextTick`, `scheduleIn`)
isn't caught.

### Opening long books

crengine's cache of laid-out books is read through `/mnt/base-us`, the FAT
partition under Amazon's FUSE layer at `/mnt/us`, where long books' caches
load a second sooner; Lexeme keeps 1 GB of them. The spinner shown while a
book opens turns at four frames a second from frames drawn beforehand, and
stays still for book files over 8 MB, whose layout needs the memory.

A book with a layout cache opens without the loading screen: the cover says
"Opening" until the book shows. The engine's start-up and the two garbage
collections KOReader runs before every opening are done while Home sits idle.

crengine styles each element as it loads a book, so Lexeme sets its stylesheet
and margins before loading, reading the book's own stylesheets from the EPUB:
set afterwards, they made crengine style the whole book again.
`patches/crengine-css-class-index.patch` indexes a stylesheet's selectors by
the class they require, so each element is checked only against the selectors
it can match. Books converted from KFX carry a thousand class selectors, and
checking them all against every element took half of a long book's loading.
`crengine-css-shared-states.patch` shares the style states elements inherit
instead of copying them; `crengine-faster-loading*.patch` unzips and checksums
the book on other threads and parses it faster. `crengine-text-layout*.patch`
lays paragraphs out in fewer passes, and `crengine-text-shaping.patch` keeps
what HarfBuzz returns for each word, so with best kerning a word is shaped
once rather than every time it appears. Pages come out pixel for pixel as
KOReader's own engine draws them (checked on five books and two made-up ones
covering other scripts and MathML, with and without HarfBuzz). Virginia
Woolf's complete works (23.6 million characters) first opened in 103 seconds
with best kerning and now in 47. The loading patch also fixes a crengine bug
that could draw MathML limits off to the side, depending on what memory held.

With `base-cre-update-cache.patch`, crengine writes a book's layout cache in
short slices while it is being read (`lexeme/cachesave.lua`), so the first
close of a long book no longer waits for it: Woolf's took 5.7 seconds and now
takes 0.4.

### Links, footnotes and Back to location

Lexeme follows links and notes as Amazon's reader does (measured off it, see
`lexeme/notes.lua` and `lexeme/backstack.lua`):

- A note the book marks as a footnote or an endnote (`epub:type`, as Amazon's
  KFX conversion writes them) opens in a sheet at the bottom of the page. The
  note in it is drawn by crengine as it stands in the book, so it looks the
  same as there. "Go to footnotes" goes to it and points at it.
- Any other link is followed, and a "Back to loc 323 / Stay here" bar takes the
  line under the page's place until one of them is tapped.
- A jump from the table of contents, the slider, Go to, a search result, a note
  or the page grid keeps the toolbar open with a "Back to loc 2,147" button, and
  a dot on the slider for each place it can go back to. Which places it keeps
  follows Amazon's rules, written out in `backstack.lua`.
- A search result in a book opens with a bar in the same place: "Back to
  results", the result before and the one after, and an X
  (`lexeme/search_bar.lua`). The results are kept until the book closes.
- A long press on a note's number doesn't select it.

In a book that shows its printed edition's page numbers, Go To, the contents
list, the page overview, search results and the notebook use the same numbers
(`Progress.printed`). A number the book hasn't goes to the page before it, and
one whose pages are all numbered i, ii... is asked for by its screen pages.

KOReader's in-page footnotes (on by default) are left out of the stylesheet:
the Kindle keeps notes where the book has them, at the text's size. That
changed the stylesheet, so each book is laid out once more the first time it
opens.

### Sizes on a Paperwhite 5

Amazon's reader draws the same pixel sizes on a Paperwhite 5 as on a
Paperwhite 12 (both 300 dpi) and pins things to the screen's edges, while
`D.s` scales everything to the narrower screen. The toolbar, the Go To panel,
the footnote sheet, the link bar, the status line and the line under the page
use `D.px`, `D.right` and `D.bottom` instead, and match Amazon's on a
Paperwhite 5 to a pixel or two. Amazon's keyboard is its own case: on a
Paperwhite 5 it has measurements of its own, kept in `keyboard.lua`. Pressed
buttons show from the moment a finger touches them and stay about a quarter of
a second after it lifts, as on the Kindle.

### Vocabulary Builder

Lexeme keeps every word looked up while reading in
`koreader/settings/lexeme_vocabulary.sqlite3`, with the sentence it was read
in, the book and its language. The language comes from the dictionary that
had the word, the sentence around it, then the book's metadata. The first time
Vocabulary Builder opens, it brings in Amazon's own list
(`system/vocabulary/vocab.db`, which Amazon trims to 2,000 words; a full copy
saved as `koreader/settings/lexeme_amazon_vocab.db` is read too) and
KOReader's lookup history. It's on the reader's and Home's ⋮ menus, and
Settings > Reading options turns the recording off. While a Lexeme account is
connected, a word's card adds it to Lexeme and Study in Lexeme opens the
Lexeme tab; without one, words are marked Mastered and studied on Amazon's
flashcards. Either way the list stays on the Kindle: what reaches Lexeme is
KOReader's lookup history, as before.

### Reading the same book on a phone

Lexeme keeps the place read last in each book (`lexeme/positions.lua`), from
this Kindle, another one, or Readest on a phone. Each sync sends this Kindle's
places and fetches the others'; opening a book fetches them too. When another
device read the book last, the Kindle asks once whether to go there: as the
book opens, or after waking with it open. A book finished elsewhere is marked
as read here.

- A place counts from when its page was turned to, not from when the book was
  opened or closed (`lexeme_read_at` in the book's settings), so opening a book
  and closing it again never replaces what was read on the phone.
- Books are matched by KOReader's checksum of the file, so both devices need
  the same file, which Lexeme's catalog gives Readest.
- Only the place is shared: reading time, highlights and look-ups made in
  Readest don't reach Lexeme.

### Beyond the Kindle's own reader

A few things Amazon's reader doesn't do:

- **Recent books** on the reader's ⋮ menu lists the last five other books from
  KOReader's history (`lexeme/recent.lua`) and opens one in place of the book
  open, as Home would.
- **Translate page** on the same menu sends the page's text to KOReader's
  translation service, a paragraph at a time in pieces short enough for its
  address, and shows the result on a screen of its own
  (`lexeme/page_translation.lua`); its ⋮ changes the language.
- **Export notes** on the notebook's ⋮, and **Export all notes** on Home's,
  write highlights and notes with KOReader's exporter (`lexeme/export.lua`) as
  Markdown, a web page or Amazon's My Clippings format, into `Exported Notes`
  at the top of the Kindle's storage. A book's file is named after it, every
  book's is `All books`; each export replaces the last once it is
  written. "All notes" are the
  books opened in KOReader and Amazon's `My Clippings.txt`, whose highlights
  get the plain highlight style KOReader's templates need.
- **Undo** stays up for a few seconds after a highlight, note or bookmark is
  removed, on the page, in the notebook or on the note card
  (`lexeme/annotations.lua`). What was removed comes back with its note,
  colour, dates and place.
- **Brightness and warmth** follow a finger slid up or down along the left and
  right edges of the page, as on a Kobo (`lexeme/edge_light.lua`), once
  Settings > Screen and brightness turns it on (off by default). Only a slide
  that starts in the outer tenth of the screen and goes mostly up or down
  counts, below the top eighth (where a swipe down opens Quick Actions).
- **Language** in the library's Filters lists the languages the books are in,
  from coverbrowser's metadata, read in one query (asking book by book reads
  every cover too: seconds instead of 0.2 s).
- **Daily reading goal** (Settings > Home and library, 15 minutes by default) is
  what Home's calendar and the streak screen measure a day by. With a Lexeme
  account the goal set there counts, and the row isn't shown.
- **Mark words you're learning** (Settings > Reading options, off by default)
  draws a dotted line under Vocabulary Builder's Learning words in the book's
  language (`lexeme/vocab_marks.lua`). A page's text is checked against them
  first and only a page that has one is walked word by word; what was found is
  kept per page, and the next page's words are found a second after a page is
  shown. Measured on a French book with 1,551 Learning words (115–150 marks a
  page): about 90 ms to find a page's words, done ahead of the page turn, and
  16–23 ms to draw them on it. Page view only.

### Amazon reading history

Settings > Integrations > Amazon > Import reading history reads `Kindle.zip`
from Amazon's "Request your data" export, copied to the Kindle's top folder
(`lexeme/amazon_history.lua`). Its sessions, from every device on the account,
go into KOReader's `statistics.sqlite3` as page visits: Amazon keeps no pages,
so each book's sessions are spread over its pages in order. A book with a
converted copy goes on the copy; any other is kept under `kindle:` and its
Amazon id. It asks first, since it changes reading time and streaks and replaces
the last import. The stats count it like any reading,
and the next sync sends everything again, so it reaches Lexeme too. Importing
again replaces the last import (`lexeme_amazon_book` and `lexeme_amazon_page`
record what it wrote). `scripts/import-amazon-history.sh Kindle.zip` does the
same over SSH, with KOReader stopped. Dev mode's `off` undoes an import made
while it's on.

### Rules that keep the Kindle alive

- Touches must look like a finger: tracking id 0, a growing
  `ABS_MT_TOUCH_MAJOR`, a few frames of drift over about 0.15 s.
  `kindle.py` builds them that way and plays them on the device with
  `scripts/touch.lua`, because sending frames one by one over SSH stretches a
  tap into a long press. Amazon's reader segfaults on one-frame touches; don't
  send raw events any other way.
- Give Amazon's reader time between taps (4–6 s, longer at big font sizes).
  Tapping its Aa sliders while it is still laying the book out crashes it.
- Never `stop kppmainapp`. It counts as a crash, leaves crash reports in the
  library and shows "Application Error". If Amazon's UI hangs or goes blank,
  reboot (`ssh $KINDLE_HOST reboot`). After a crash, delete the
  `/mnt/us/documents/<date>.txt|.tgz|.sdr` reports and
  `/mnt/us/.hidden/filtered_core/*.core`.
- The Kindle's `/tmp` is RAM. Filling it takes the whole UI down. Keep
  scratch files under `/mnt/us` (`kindle.py` uses `/mnt/us/lexeme-dev`).
- Amazon's stock UI ignores injected swipes; use its scroll arrows instead.
- Amazon's reading settings live in
  `/var/local/kpp/<account>ksdk-presets.db` (the active preset's
  `FONT_SIZE`, `LINE_SPACING_V2`, `FONT_BOLDNESS`, … rows). The reader reads
  them only at startup. Put the user's settings back when you're done.

### Leaving KOReader

KOReader takes over the screen. To get back to Amazon's UI, use
Exit KOReader from the Home ⋮ menu, or kill `reader.lua` over SSH.

### Stopping Amazon's interface

Settings > Device options > Stop Amazon's interface (off by default) opens
KOReader with Amazon's Home and reader stopped, as `koreader.sh
--framework_stop` does (`lexeme/amazon_interface.lua`). On a Paperwhite 12 it
raised the memory available from 512 MB to 755 MB. Exiting KOReader then takes
about a minute, as Amazon's interface starts again.

- The setting is the file `koreader/settings/lexeme_stop_amazon_interface`, and
  turning it on adds a few lines to `koreader.sh` that look for it, so it holds
  from the library, KPM and KUAL alike. Without the file they do nothing. If
  you remove Lexeme with the setting on, delete the file.
- KOReader can't change modes in a restart in place. To turn it on,
  `relaunch.sh` waits for KOReader to close and the Kindle's services to have
  been up for ten seconds, then opens it again (18 seconds in all). Turning it
  off only offers to exit: Amazon's interface has to start from nothing first.
