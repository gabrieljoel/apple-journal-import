// journal-audit: check every entry in entries.json against Journal's store, read only.
// Usage: journal-audit entries.json [--store path] [--attachments dir] [--tz zone]
// Checks the date (to the second), title, text, place count, media count, that each file opens,
// that the entry is in a journal, not a draft, not deleted, and uploaded to iCloud. Exits 1 on any problem.
import AppKit
import Foundation
import SQLite3

let (pos, opts) = parseArgs()
guard let input = pos.first else { fail("Usage: journal-audit entries.json [--store path] [--attachments dir] [--tz zone]") }
let store = opts["store"] ?? defaultStore
let attachRoot = (opts["attachments"] ?? defaultAttachments) + "/"
let parse = dateParser(opts["tz"])

var db: OpaquePointer?
guard sqlite3_open_v2("file:\(store)?mode=ro", &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_URI, nil) == SQLITE_OK else { fail("Can't open \(store)") }
func query(_ sql: String, _ row: (OpaquePointer) -> Void) {
  var st: OpaquePointer?
  guard sqlite3_prepare_v2(db, sql, -1, &st, nil) == SQLITE_OK else { fail("Query failed (schema changed?): \(sql)") }
  while sqlite3_step(st) == SQLITE_ROW { row(st!) }
  sqlite3_finalize(st)
}
func text(_ s: OpaquePointer, _ i: Int32) -> String { sqlite3_column_text(s, i).map { String(cString: $0) } ?? "" }
func blob(_ s: OpaquePointer, _ i: Int32) -> Data? {
  guard let p = sqlite3_column_blob(s, i) else { return nil }
  return Data(bytes: p, count: Int(sqlite3_column_bytes(s, i)))
}
func plain(_ d: Data?) -> String {
  guard let d else { return "" }
  return (try? NSAttributedString(data: d, options: [.documentType: NSAttributedString.DocumentType.rtf], documentAttributes: nil))?.string ?? "<unreadable RTF>"
}
func norm(_ s: String) -> String {
  s.replacingOccurrences(of: "\u{FFFC}", with: "").replacingOccurrences(of: "\u{2028}", with: "\n")
    .replacingOccurrences(of: "\r\n", with: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
}

struct Row { var date: Double; var title: String; var text: String; var draft, uploaded, deleted, removed: Int32
  var inJournal = false; var places = 0; var media: [(String, String)] = [] }
var byId: [String: Row] = [:], byPk: [Int64: String] = [:]
query("select hex(ZID), Z_PK, ZENTRYDATE, ZTITLE, ZTEXT, ifnull(ZISDRAFT,0), ifnull(ZISUPLOADEDTOCLOUD,0), ifnull(ZRECENTLYDELETED,0) + (ZDELETEDONDATE is not null), ifnull(ZISFULLYREMOVED,0) from ZJOURNALENTRYMO") { s in
  let id = text(s, 0)
  byId[id] = Row(date: sqlite3_column_double(s, 2), title: plain(blob(s, 3)), text: plain(blob(s, 4)),
                 draft: sqlite3_column_int(s, 5), uploaded: sqlite3_column_int(s, 6), deleted: sqlite3_column_int(s, 7), removed: sqlite3_column_int(s, 8))
  byPk[sqlite3_column_int64(s, 1)] = id
}
// The entry-to-journal join table is named after the entity number (Z_5JOURNALS on JournalData_27).
var joinTable = "", joinColumn = ""
query("select name from sqlite_master where type='table' and name like 'Z\\_%JOURNALS' escape '\\'") { s in joinTable = text(s, 0) }
if joinTable.isEmpty { fail("No entry-journal join table found: the model has changed") }
query("pragma table_info(\(joinTable))") { s in let c = text(s, 1); if c.hasSuffix("ENTRIES") { joinColumn = c } }
query("select \(joinColumn) from \(joinTable)") { s in if let id = byPk[sqlite3_column_int64(s, 0)] { byId[id]?.inJournal = true } }
query("select a.ZENTRY, a.ZASSETTYPE, f.ZFILEPATH from ZJOURNALENTRYASSETMO a left join ZJOURNALENTRYASSETFILEATTACHMENTMO f on f.ZASSET = a.Z_PK where a.ZASSETTYPE != 'streakEvent'") { s in
  guard let id = byPk[sqlite3_column_int64(s, 0)] else { return }
  let type = text(s, 1)
  if type == "multiPinMap" { byId[id]?.places += 1 } else { byId[id]?.media.append((type, text(s, 2))) }
}

var problems: [String: [String]] = [:], perfect = 0, filesOK = 0
let items = readEntries(input)
for it in items {
  let idString = it["id"] as! String
  guard let uuid = parseUUID(idString) else { fail("Bad id \(idString)") }
  let hex = uuid.uuidString.replacingOccurrences(of: "-", with: "")
  guard let e = byId[hex] else { problems["missing from Journal", default: []].append(idString); continue }
  var good = true
  func check(_ ok: Bool, _ what: String) { if !ok { problems[what, default: []].append(idString); good = false } }
  check(e.deleted == 0 && e.removed == 0, "deleted or in Recently Deleted")
  check(e.draft == 0, "is a draft")
  check(e.uploaded == 1, "not uploaded to iCloud yet")
  check(e.inJournal, "not in a journal")
  if let d = it["date"] as? String, let want = parse.date(from: d) {
    check(abs(e.date - want.timeIntervalSinceReferenceDate) < 1, "date differs")
  } else { check(false, "no date in input") }
  check(norm(e.title) == norm(it["title"] as? String ?? ""), "title differs")
  check(norm(e.text) == norm(it["text"] as? String ?? ""), "text differs")
  check(e.places == (it["place"] != nil ? 1 : 0), "wrong place count")
  check(e.media.count == ((it["media"] as? [Any])?.count ?? 0), "wrong media count")
  for (type, path) in e.media {
    let full = attachRoot + path
    let size = (try? FileManager.default.attributesOfItem(atPath: full)[.size] as? Int) ?? 0
    let opens = size > 0 && (type == "video" || NSImage(contentsOfFile: full) != nil)
    if opens { filesOK += 1 } else { check(false, "media file missing or won't open") }
  }
  if good { perfect += 1 }
}
print("checked \(items.count), passed \(perfect), media files that open: \(filesOK)")
for (what, ids) in problems.sorted(by: { $0.key < $1.key }) {
  print("PROBLEM \(what): \(ids.count) (\(ids.prefix(3).joined(separator: ", "))\(ids.count > 3 ? ", ..." : ""))")
}
exit(problems.isEmpty ? 0 : 1)
