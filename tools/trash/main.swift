// journal-trash: move entries to Recently Deleted, the way Journal's own delete does.
// Usage: journal-trash id1,id2 [--store path]   (quit Journal first)
import CoreData
import Foundation

let (pos, opts) = parseArgs()
guard let list = pos.first else { fail("Usage: journal-trash id1,id2 [--store path]") }
let ctx = openStore(opts["store"] ?? defaultStore)
for s in list.split(separator: ",") {
  guard let id = parseUUID(String(s)), let e = fetchEntry(ctx, id) else { print("not found:", s); continue }
  e.setValue(Date(), forKey: "deletedOnDate")
  e.setValue(Date(), forKey: "updatedDate")
  e.setValue(false, forKey: "isUploadedToCloud")  // so Journal syncs the delete
  print("moved to Recently Deleted:", s)
}
do { try ctx.save() } catch { fail("Save failed, nothing written: \(error)") }
