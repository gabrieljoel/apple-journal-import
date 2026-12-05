// Shared by every tool: open Apple Journal's store through Apple's own Core Data model,
// read the input file, and build the RTF Journal expects for titles and text.
import AppKit
import CoreData
import Foundation

let frameworkDir = "/System/Library/PrivateFrameworks/JournalShared.framework"
let modelURL = URL(fileURLWithPath: frameworkDir + "/Versions/A/Resources/moments.momd")
let defaultLibrary = NSHomeDirectory() + "/Library/Group Containers/group.com.apple.moments/Library"
let defaultStore = defaultLibrary + "/moments.sqlite"
let defaultAttachments = defaultLibrary + "/Attachments"

func fail(_ message: String) -> Never {
  FileHandle.standardError.write((message + "\n").data(using: .utf8)!)
  exit(1)
}

/// Opens the store with Apple's model, with persistent history on, so Journal sees the writes
/// as another process's change and syncs them to iCloud the next time it opens.
func openStore(_ path: String) -> NSManagedObjectContext {
  // Load the framework first so the model's classes and value transformers resolve.
  guard dlopen(frameworkDir + "/JournalShared", RTLD_NOW) != nil else { fail("Can't load JournalShared.framework") }
  guard let model = NSManagedObjectModel(contentsOf: modelURL) else { fail("Can't read \(modelURL.path)") }
  let psc = NSPersistentStoreCoordinator(managedObjectModel: model)
  let options: [String: Any] = [
    NSPersistentHistoryTrackingKey: true,
    NSPersistentStoreRemoteChangeNotificationPostOptionKey: true,
    // Never migrate Journal's store: if the model on this Mac doesn't match the store, stop.
    NSMigratePersistentStoresAutomaticallyOption: false,
    NSInferMappingModelAutomaticallyOption: false,
  ]
  do {
    try psc.addPersistentStore(ofType: NSSQLiteStoreType, configurationName: nil, at: URL(fileURLWithPath: path), options: options)
  } catch { fail("Can't open the store (does this Mac's model match it?): \(error)") }
  let ctx = NSManagedObjectContext(concurrencyType: .mainQueueConcurrencyType)
  ctx.persistentStoreCoordinator = psc
  ctx.transactionAuthor = "com.apple.journal"
  return ctx
}

/// Accepts a UUID with or without dashes, so source IDs like Day One's 32-hex ones work as they are.
func parseUUID(_ s: String) -> UUID? {
  let hex = s.replacingOccurrences(of: "-", with: "")
  guard hex.count == 32 else { return nil }
  let c = Array(hex)
  return UUID(uuidString: "\(String(c[0..<8]))-\(String(c[8..<12]))-\(String(c[12..<16]))-\(String(c[16..<20]))-\(String(c[20..<32]))")
}

func rtf(_ s: String, bold: Bool) -> Data {
  let font = bold ? NSFont.boldSystemFont(ofSize: 13) : NSFont(name: "Helvetica", size: 12)!
  let a = NSAttributedString(string: s, attributes: [.font: font, .foregroundColor: NSColor.labelColor])
  return try! a.data(from: NSRange(location: 0, length: a.length), documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf])
}

func readEntries(_ path: String) -> [[String: Any]] {
  guard let data = FileManager.default.contents(atPath: path),
        let items = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]]
  else { fail("Can't read a JSON array of entries from \(path)") }
  return items
}

/// Entry dates in the input are local wall-clock times ("yyyy-MM-dd HH:mm:ss") in this zone.
func dateParser(_ zone: String?) -> DateFormatter {
  let f = DateFormatter()
  f.locale = Locale(identifier: "en_US_POSIX")
  f.dateFormat = "yyyy-MM-dd HH:mm:ss"
  if let zone {
    guard let tz = TimeZone(identifier: zone) else { fail("Unknown time zone \(zone)") }
    f.timeZone = tz
  } else { f.timeZone = .current }
  return f
}

/// Reads `--name value` options; everything else is a positional argument.
func parseArgs() -> (positional: [String], options: [String: String]) {
  var pos: [String] = [], opts: [String: String] = [:]
  var it = CommandLine.arguments.dropFirst().makeIterator()
  while let a = it.next() {
    if a.hasPrefix("--") { opts[String(a.dropFirst(2))] = it.next() ?? "" } else { pos.append(a) }
  }
  return (pos, opts)
}

func fetchEntry(_ ctx: NSManagedObjectContext, _ id: UUID) -> NSManagedObject? {
  let fr = NSFetchRequest<NSManagedObject>(entityName: "JournalEntryMO")
  fr.predicate = NSPredicate(format: "id == %@", id as CVarArg)
  return try? ctx.fetch(fr).first
}
