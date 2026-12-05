# Apple Journal's storage format on macOS

Apple doesn't document any of this. It's what the store looked like on macOS 27.2 with model `JournalData_27`, read from Apple's own model file, the store's schema, and two entries typed into Journal by hand and compared before and after. Run `bin/journal-inspect` on your Mac and compare before you trust a name here.

## Where things live

| What | Path |
|---|---|
| Store (SQLite, Core Data) | `~/Library/Group Containers/group.com.apple.moments/Library/moments.sqlite`, plus `-wal` and `-shm` |
| Attachments | `~/Library/Group Containers/group.com.apple.moments/Library/Attachments/` |
| Model | `/System/Library/PrivateFrameworks/JournalShared.framework/Versions/A/Resources/moments.momd` |

The `.momd` holds `JournalData_22.mom`, `JournalData_23.mom`, `JournalData_27.mom` and `moments.mom`; the current version was `JournalData_27`. Reading the Group Container needs Full Disk Access for your terminal.

Load the framework with `dlopen` before opening the model with `NSManagedObjectModel(contentsOf:)`, so the model's classes and value transformers resolve.

## Entities

| Entity | Table | What it is |
|---|---|---|
| `JournalMO` | `ZJOURNALMO` | A journal. No name column: its name is likely in `mergeableAttributes` |
| `JournalEntryMO` | `ZJOURNALENTRYMO` | An entry. Many-to-many with journals through `journals` (join table `Z_5JOURNALS`) |
| `JournalEntryAssetMO` | `ZJOURNALENTRYASSETMO` | Anything attached to an entry: a photo, a video, a map |
| `JournalEntryAssetFileAttachmentMO` | `ZJOURNALENTRYASSETFILEATTACHMENTMO` | Points an asset at its file under `Attachments/` |

The store also has `AppStorageMO`, `SyncDataMO` and `JournalEntryAssetAttachmentMO`, which the import didn't touch. Read the tables with SQLite if you like. Write only through Core Data.

## An entry (`JournalEntryMO`)

What the import sets:

| Attribute | Type | Value |
|---|---|---|
| `id` | uuid | Any UUID. Reusing the source's ID makes re-runs skip what's there |
| `entryDate`, `createdDate`, `momentDateForSorting` | date | The entry's date |
| `updatedDate` | date | Now |
| `title`, `text` | binary | RTF from an `NSAttributedString`. Journal rewrites it in its own form the first time it opens the entry |
| `textLength` | int16 | The text's length, capped at 32767 |
| `entryType` | string | `"blankEntry"` |
| `isDraft`, `isFullyRemoved`, `isRemovedFromCloud` | bool | `false` |
| `isUploadedToCloud` | bool | `false`, which makes Journal upload it |
| `showTitle` | bool | `true` |
| `minimumSupportedAppVersion`, `minimumSupportedAppVersionMode` | int16 | `0` |
| `mergeableAttributes` | transformable | Left empty (see below) |
| `assetOrdering` | binary | JSON, see Assets |
| `journals` | relationship | The journal it belongs to |

Other attributes the model has and the import leaves alone: `bundleDate`, `bundleEndDate`, `bundleId`, `dateSource`, `entryDataUpdateDate`, `flagged`, `isTip`, `prompt`, `recentlyDeleted`, `recentlyDeletedEntryDate`, `recordSystemFields`, `reflectionIcon`, `reflectionPrompt`, `reflectionType`, `showPhotoMemoryBanner`, `deletedOnDate`.

### The CRDT

`mergeableAttributes` holds a CRDT, the structure that merges edits made on several devices. The blob is the ASCII bytes `crdt`, a 4-byte little-endian version (7 on this Mac), then protobuf with an ID per character. `tools/crdt-dump.py` prints its tree without a schema. Entries imported with it empty showed in Journal, opened and synced to iCloud. Editing one on another device after the import is untested.

## Assets (`JournalEntryAssetMO`)

| Attribute | Value |
|---|---|
| `id` | A new UUID |
| `assetType` | `photo`, `video` or `multiPinMap` (a place). Journal's own `streakEvent` assets live here too |
| `source` | `external` for a file, `locationPicker` for a place |
| `isSlim` | `true` for a place, `false` for a file |
| `assetMetaData` | JSON (below) |
| `isBeingEdited`, `isHidden`, `isRemovedFromCloud`, `isUndoablyDeleted`, `refreshAssetMetadata`, `isUploadedToCloud` | `false` |
| `minimumSupportedAppVersion` | `0` |
| `createdDate`, `updatedDate` | Now |
| `entry` | The entry |

**The `0x01` byte.** In SQLite, `ZASSETMETADATA` starts with `0x01` followed by `{`. That byte is Core Data's marker for binary data stored inline. Hand Core Data plain JSON and it adds the byte. Copy the bytes from a database dump and you get it twice, which is the bug this import hit once.

### A photo or video

```json
{"date": 726997800, "size": [4032, 3024], "displayAtFullAspectRatio": false,
 "squareCropRect": "{{0, 0}, {0, 0}}", "landscapeCropRect": "{{0, 0}, {0, 0}}", "portraitCropRect": "{{0, 0}, {0, 0}}"}
```

`date` is the capture time in seconds since 2001-01-01 UTC (Apple's reference date), `size` is width and height in pixels. The import left the crop rects empty.

The file gets a `JournalEntryAssetFileAttachmentMO`:

| Attribute | Value |
|---|---|
| `id` | A new UUID |
| `filePath` | `<entry id>/<asset id>/<file id>.<ext>`, relative to `Attachments/` |
| `name` | `image` or `video` |
| `index` | `0` |
| `needsProcessing` | `true` |
| `isUploadedToCloud`, `isRemovedFromCloud` | `false` |
| `asset` | The asset |

### A place

A `multiPinMap` asset whose JSON holds one visit:

```json
{"visitsData": [{
  "placeName": "A café", "city": "Madrid",
  "latitude": 40.4168, "longitude": -3.7038, "horizontalAccuracy": 0, "confidenceLevel": 0,
  "isWork": false, "assetSource": "locationPicker", "createdDate": 786585600,
  "mapItemData": "<base64 NSKeyedArchiver archive of an MKMapItem>"
}]}
```

`mapItemData` is an `MKMapItem` built from the coordinates and an address dictionary (`Street`, `City`, `State`, `Country`), with `name` set, archived with secure coding.

### Order

The entry lists its assets in `assetOrdering`: a JSON array that alternates each asset's UUID string and its position.

```json
["4C311BA0-8D08-4543-8226-2C7BDA0730C6", 0, "02B0A5D5-8D68-45E4-88F3-C62E8EBD0288", 1]
```

## Sync

Open the store with `NSPersistentHistoryTrackingKey` and `NSPersistentStoreRemoteChangeNotificationPostOptionKey` on, with Journal quit, and leave `isUploadedToCloud` false. When Journal next opens it uploads the record, sets the flag to true and fills `recordSystemFields` with CloudKit's data. To see what's still waiting:

```sql
SELECT count(*) FROM ZJOURNALENTRYMO WHERE ZISDRAFT = 0 AND ZISUPLOADEDTOCLOUD = 0;
```

## Deleting

Journal's own delete sets `deletedOnDate`. Set it with `updatedDate`, put `isUploadedToCloud` back to false, and the entry goes to Recently Deleted.

## Not in the model

There's no weather field and no PDF attachment type, as of `JournalData_27`.
