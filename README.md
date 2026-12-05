<p align="center">
  <img src="docs/hero.svg" width="880" alt="apple-journal-import: Apple Journal has no import, so this writes straight into its Core Data store and Journal syncs it to iCloud. 728 entries moved, 707 with their place, 62 photo and video files, 728 of 728 passed the audit.">
</p>

<p align="center">
  <a href="#use"><b>Use it</b></a> ·
  <a href="#how-it-works"><b>How it works</b></a> ·
  <a href="FORMAT.md"><b>The format</b></a> ·
  <a href="#how-it-was-made"><b>How it was made</b></a> ·
  <a href="https://gabezen.com/blog/import-day-one-to-apple-journal/"><b>The write-up</b></a>
</p>

Apple Journal has no import. These tools write entries, places and photos straight into Journal's Core Data store on a Mac, through Apple's own data model, and Journal syncs them to iCloud by itself.

I used them once, to move my journal off Day One: 728 entries from June 2023 on, with 707 places and 62 photo and video files. An audit of every entry against the source passed 728 of 728. That's the whole test history, on one Mac running macOS 27.2 with Journal's model `JournalData_27`.

> **This writes into a private, undocumented database.** Apple can change the format in any update. Quit Journal and back up the store before every run, try one entry first, and check your iPhone before you delete anything from the old app. If Journal's "Create Entry" action shows up in Shortcuts on your device, [use that instead](#the-safer-route-first); it runs on parts Apple supports.

## Why

I was paying for Day One and wanted to save the money. Journal is free, but it imports nothing.

The documented route is a Shortcut that calls Journal's "Create Entry" action once per entry, which can set a past date. On my Mac it never got started. A generated `.shortcut` file was refused ("contains features not supported on this device"). Building it by hand, the first "Create Entry" that came up was Day One's own action with the same name, and Journal's never appeared in the action list, even after re-registering the app.

<p align="center"><img src="docs/routes.svg" width="880" alt="Three routes in, one worked. Shortcuts: stopped. GUI scripting: wrong window. Core Data: worked."></p>

GUI scripting came next, and on the first run Journal never came to the front, so the keystrokes went into another terminal window. After that every keystroke checked that Journal was frontmost first, and the check stopped several runs. Typing 728 entries through the UI was never going to be a good idea.

## How it works

Then I looked at the disk. Journal keeps everything in a Core Data store, and Apple ships the model readable inside `JournalShared.framework`. Two entries typed by hand, compared before and after, showed the rest: RTF for the title and text, a CRDT for multi-device edits, flags for iCloud sync. One test entry written through Apple's model showed up in Journal, which rewrote its RTF and uploaded it to iCloud on its own. Everything here builds on that.

<p align="center"><img src="docs/store.svg" width="880" alt="Inside moments.sqlite: JournalMO, JournalEntryMO, JournalEntryAssetMO and JournalEntryAssetFileAttachmentMO, with the fields that trip you up: RTF title and text, the CRDT, the 0x01 byte before asset JSON, the file path, and the upload flag."></p>

The full attribute lists, the photo and place JSON and how deleting works are in [FORMAT.md](FORMAT.md).

## How it was made

[Claude Code](https://claude.com/claude-code) wrote and ran this code in one session of about an hour and a half, while I watched, approved and pushed back. The database route, from "yes, reverse engineer it" to the audit passing, took about 40 minutes of that. I didn't read the model or write the Swift by hand. I did decide when to stop trying the supported routes, and I read the audit. Three things went wrong on the way and are fixed here:

- **The keystrokes in the wrong window**, above. Gone with GUI scripting.
- **A doubled `0x01` byte.** Asset JSON copied from a database dump kept Core Data's inline-storage marker, so it was stored twice. Writing plain JSON through Core Data fixes it ([FORMAT.md](FORMAT.md#assets-journalentryassetmo)).
- **An entry the first filter dropped.** An entry with 2 photos and no text was skipped as empty. The audit caught it, which is why `journal-audit` checks every entry one by one instead of counting.

The code in this repo is a cleaned-up version of what ran: arguments instead of hardcoded paths, one input file for every tool, and English messages. The cleaned version was tested on a copy of the store, never on the live one.

## What's here

| Tool | What it does |
|---|---|
| `journal-inspect` | Prints the model your Mac ships: versions, entities, attributes. Read only. Run it first |
| `journal-insert` | Adds entries: date, title, text. Skips any `id` already in the store |
| `journal-enrich` | Adds a place and photo or video files to entries already inserted. Resumable |
| `journal-audit` | Checks every input entry against the store: date to the second, title, text, place and media counts, that each file opens, iCloud upload and trash state. Read only |
| `journal-trash` | Moves entries to Recently Deleted, the way Journal's own delete does |
| `run-batch.sh` | Quits Journal, backs up the store, inserts and enriches one batch, reopens Journal and waits for the upload |
| `tools/crdt-dump.py` | Prints a Journal CRDT blob as a protobuf tree, read only |
| [FORMAT.md](FORMAT.md) | The storage format: tables, attributes, asset JSON, file paths, sync and delete |

## Use

You need a Mac with Journal set up and syncing, Xcode's command line tools, and Full Disk Access for your terminal (System Settings, Privacy & Security). Take Full Disk Access back when you're done.

```sh
make                     # builds bin/journal-*
bin/journal-inspect      # stop if the model isn't JournalData_27 and the attributes differ from FORMAT.md
```

<p align="center"><img src="docs/batch.svg" width="880" alt="One batch, the safe way: quit Journal, back up, journal-insert, journal-enrich, open Journal, wait for zero pending uploads; then journal-audit checks every entry."></p>

1. **Make one entry in Journal by hand** if it's empty, so there's a journal to add to.
2. **Write `entries.json`** from your old app (format below).
3. **Try one entry.** Put it in its own file, run `./run-batch.sh one.json --tz <your zone>`, and look at it in Journal on the Mac and the iPhone.
4. **Go in batches of about 100**, one `run-batch.sh` each. Each run backs up the store to `backups/` first and waits for the upload before the next.
5. **Audit**: `bin/journal-audit entries.json --tz <your zone>`. It exits 1 and lists the ids for any problem.
6. **Check your iPhone**, oldest entries first, before you cancel or delete anything in the old app.

To undo a bad batch, quit Journal and copy the backup over the store, or move the entries to Recently Deleted with `journal-trash`. Restoring a backup after Journal has uploaded the batch is untested: iCloud may put the entries back.

### `entries.json`

An array of entries. Only `id`, `date` and `text` are required.

```json
[
  {
    "id": "0F1E2D3C4B5A69788796A5B4C3D2E1F0",
    "date": "2024-01-15 09:30:00",
    "title": "An entry with a place and a photo",
    "text": "The text, with line breaks.\n☀️ Clear · 25°C",
    "place": { "name": "A café", "city": "Madrid", "area": "Madrid", "country": "Spain", "lat": 40.4168, "lon": -3.7038 },
    "media": [{ "file": "/path/to/photo.jpg", "kind": "photo", "w": 4032, "h": 3024, "date": 726997800.0 }]
  }
]
```

| Field | Meaning |
|---|---|
| `id` | A UUID, with or without dashes. Day One's 32-hex entry IDs work as they are, so re-runs skip what's in |
| `date` | Local time, `yyyy-MM-dd HH:mm:ss`, in the zone you pass with `--tz` (default: the Mac's) |
| `title`, `text` | Plain text. Journal has no weather field, so I put weather in as the last line of text |
| `place` | Optional. `lat` and `lon` are required; `name`, `city`, `area`, `country`, `street` are optional |
| `media` | Optional. `file` is a path on disk, `kind` is `photo` or `video`, `w` and `h` in pixels, `date` is the capture time in seconds since 2001-01-01 UTC |

### From Day One

The conversion from Day One isn't in this repo; mine was throwaway code for my data. What I'd use:

- **Day One's JSON export** (File > Export > JSON, with media) gives entries and their media files. Every plan can export.
- **Day One's MCP server** (Day One Labs, on the Mac) gave text, dates, places and weather, but only an md5 for each photo. Mine returned nothing until each journal was enabled under MCP Access Control.
- **Photos**: most of mine were in Apple Photos. I matched originals by capture time (within 2 seconds) and pixel size, broke ties by comparing a 32x32 grayscale version against Day One's thumbnail, and used Day One's 500 px thumbnails for the 24 that were nowhere else.

## What doesn't carry over

- **PDF attachments.** Journal has none.
- **Weather.** No field; a line of text instead.
- **The CRDT.** Imported entries leave `mergeableAttributes` empty. They show, open and sync. Editing one on another device afterwards is untested.
- **Journal choice.** Entries go to the first journal in the store.

## The safer route first

If Journal's "Create Entry" action shows up in Shortcuts on your device, Felix Wong's [Day One to Apple Journal with Shortcuts](https://felixwong.com/2026/08/how-i-imported-day-one-into-apple-journal/) uses only supported parts. James Troutman [moved 4,925 entries](https://namelyjt.com/2026/11/09/journaling/) on Macs that way, a hundred at a time, quitting Journal between batches. Both added photos by hand, and Shortcuts' location field won't take a variable, so places don't carry. Day One's forum has a thread on its "Create Entry" action [clashing with Journal's](https://forums.dayoneapp.com/forums/topic/unknown-actions-for-day-one-shortcuts-on-macos/).

## More

The long version, with what each route cost and a checklist for moving off Day One: [Import Day One to Apple Journal](https://gabezen.com/blog/import-day-one-to-apple-journal/).

## License

MIT license. Not affiliated with Apple or Day One.
