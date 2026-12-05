// journal-insert: add entries (date, title, text) to Apple Journal's store.
// Usage: journal-insert entries.json [--store path] [--tz America/New_York]
// Quit Journal and back up the store first (see run-batch.sh). Entries whose id is already there are skipped.
import CoreData
import Foundation

let (pos, opts) = parseArgs()
guard let input = pos.first else { fail("Usage: journal-insert entries.json [--store path] [--tz zone]") }
let ctx = openStore(opts["store"] ?? defaultStore)
let parse = dateParser(opts["tz"])

// Entries go in the first journal. JournalMO has no name column (the name is likely inside its
// mergeableAttributes CRDT), so this tool cannot pick a journal by name.
guard let journal = (try? ctx.fetch(NSFetchRequest<NSManagedObject>(entityName: "JournalMO")))?.first
else { fail("No journal in the store: make one entry in Journal first") }

var existing = Set<UUID>()
for o in (try? ctx.fetch(NSFetchRequest<NSManagedObject>(entityName: "JournalEntryMO"))) ?? [] {
  if let u = o.value(forKey: "id") as? UUID { existing.insert(u) }
}

var added = 0, skipped = 0
for it in readEntries(input) {
  guard let idString = it["id"] as? String, let id = parseUUID(idString) else { fail("Entry without a valid id: \(it)") }
  if existing.contains(id) { skipped += 1; continue }
  guard let dateString = it["date"] as? String, let date = parse.date(from: dateString) else { fail("Bad date in \(idString)") }
  let title = it["title"] as? String ?? "", text = it["text"] as? String ?? ""
  let e = NSEntityDescription.insertNewObject(forEntityName: "JournalEntryMO", into: ctx)
  e.setValue(id, forKey: "id")
  for k in ["entryDate", "createdDate", "momentDateForSorting"] { e.setValue(date, forKey: k) }
  e.setValue(Date(), forKey: "updatedDate")
  if !title.isEmpty { e.setValue(rtf(title, bold: true), forKey: "title") }
  e.setValue(rtf(text, bold: false), forKey: "text")
  e.setValue(min(text.count, Int(Int16.max)), forKey: "textLength")
  e.setValue("blankEntry", forKey: "entryType")
  e.setValue(false, forKey: "isDraft")
  e.setValue(true, forKey: "showTitle")
  // false = not yet in iCloud: Journal uploads it the next time it opens.
  for k in ["isUploadedToCloud", "isFullyRemoved", "isRemovedFromCloud"] { e.setValue(false, forKey: k) }
  e.setValue(0, forKey: "minimumSupportedAppVersion")
  e.setValue(0, forKey: "minimumSupportedAppVersionMode")
  e.mutableSetValue(forKey: "journals").add(journal)
  added += 1
}
do { try ctx.save(); print("added", added, "skipped", skipped) } catch { fail("Save failed, nothing written: \(error)") }
