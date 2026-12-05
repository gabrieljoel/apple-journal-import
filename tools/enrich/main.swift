// journal-enrich: add a place and photo/video files to entries journal-insert already added.
// Usage: journal-enrich entries.json [--store path] [--attachments dir] [--only id1,id2]
// Entries that already have assets are skipped, and finished ids go in entries.json.done, so a re-run resumes.
import CoreData
import Foundation
import MapKit

let (pos, opts) = parseArgs()
guard let input = pos.first else { fail("Usage: journal-enrich entries.json [--store path] [--attachments dir] [--only ids]") }
let ctx = openStore(opts["store"] ?? defaultStore)
let attachRoot = opts["attachments"] ?? defaultAttachments
let only = opts["only"].map { Set($0.split(separator: ",").map { String($0) }) }
let doneLog = input + ".done"
var done = Set((try? String(contentsOfFile: doneLog, encoding: .utf8))?.split(separator: "\n").map(String.init) ?? [])

func json(_ o: Any) -> Data { try! JSONSerialization.data(withJSONObject: o) }

func newAsset(_ entry: NSManagedObject, type: String, source: String, slim: Bool, metadata: Data) -> NSManagedObject {
  let x = NSEntityDescription.insertNewObject(forEntityName: "JournalEntryAssetMO", into: ctx)
  let now = Date()
  x.setValue(UUID(), forKey: "id")
  x.setValue(type, forKey: "assetType")
  x.setValue(source, forKey: "source")
  x.setValue(now, forKey: "createdDate")
  x.setValue(now, forKey: "updatedDate")
  for k in ["isBeingEdited", "isHidden", "isRemovedFromCloud", "isUndoablyDeleted", "refreshAssetMetadata", "isUploadedToCloud"] {
    x.setValue(false, forKey: k)
  }
  x.setValue(slim, forKey: "isSlim")
  x.setValue(0, forKey: "minimumSupportedAppVersion")
  // Plain JSON. On disk Core Data prefixes it with a 0x01 byte (its inline-storage marker);
  // never copy that byte in yourself, or it ends up doubled.
  x.willChangeValue(forKey: "assetMetaData")
  x.setPrimitiveValue(metadata, forKey: "assetMetaData")
  x.didChangeValue(forKey: "assetMetaData")
  x.setValue(entry, forKey: "entry")
  return x
}

func placeAsset(_ entry: NSManagedObject, _ p: [String: Any]) -> NSManagedObject {
  guard let lat = p["lat"] as? Double, let lon = p["lon"] as? Double else { fail("place needs lat and lon") }
  let coord = CLLocationCoordinate2D(latitude: lat, longitude: lon)
  var addr: [String: Any] = [:]
  for (from, to) in [("street", "Street"), ("city", "City"), ("area", "State"), ("country", "Country")] {
    if let s = p[from] as? String, !s.isEmpty { addr[to] = s }
  }
  let name = p["name"] as? String ?? "", city = p["city"] as? String ?? ""
  let item = MKMapItem(placemark: MKPlacemark(coordinate: coord, addressDictionary: addr))
  item.name = name
  let itemData = try! NSKeyedArchiver.archivedData(withRootObject: item, requiringSecureCoding: true)
  let visit: [String: Any] = [
    "placeName": name.isEmpty ? city : name, "city": city,
    "latitude": lat, "longitude": lon, "horizontalAccuracy": 0, "confidenceLevel": 0,
    "isWork": false, "assetSource": "locationPicker",
    "createdDate": Date().timeIntervalSinceReferenceDate,
    "mapItemData": itemData.base64EncodedString(),
  ]
  return newAsset(entry, type: "multiPinMap", source: "locationPicker", slim: true, metadata: json(["visitsData": [visit]]))
}

func mediaAsset(_ entry: NSManagedObject, entryId: UUID, _ m: [String: Any]) -> NSManagedObject {
  guard let src = m["file"] as? String, FileManager.default.fileExists(atPath: src) else { fail("media file missing: \(m)") }
  let kind = m["kind"] as? String ?? "photo"  // "photo" or "video"
  let w = m["w"] as? Int ?? 0, h = m["h"] as? Int ?? 0
  let captured = m["date"] as? Double ?? Date().timeIntervalSinceReferenceDate  // seconds since 2001-01-01
  let empty = "{{0, 0}, {0, 0}}"
  let a = newAsset(entry, type: kind, source: "external", slim: false, metadata: json([
    "date": captured, "size": [w, h], "displayAtFullAspectRatio": false,
    "squareCropRect": empty, "landscapeCropRect": empty, "portraitCropRect": empty,
  ]))
  let assetId = a.value(forKey: "id") as! UUID, fileId = UUID()
  let ext = (src as NSString).pathExtension.lowercased()
  let rel = "\(entryId.uuidString)/\(assetId.uuidString)/\(fileId.uuidString).\(ext)"
  let dest = URL(fileURLWithPath: attachRoot + "/" + rel)
  try! FileManager.default.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
  try? FileManager.default.removeItem(at: dest)
  try! FileManager.default.copyItem(at: URL(fileURLWithPath: src), to: dest)
  let f = NSEntityDescription.insertNewObject(forEntityName: "JournalEntryAssetFileAttachmentMO", into: ctx)
  f.setValue(fileId, forKey: "id")
  f.setValue(0, forKey: "index")
  f.setValue(kind == "video" ? "video" : "image", forKey: "name")
  f.setValue(true, forKey: "needsProcessing")
  f.setValue(false, forKey: "isUploadedToCloud")
  f.setValue(false, forKey: "isRemovedFromCloud")
  f.setValue(rel, forKey: "filePath")
  f.setValue(a, forKey: "asset")
  return a
}

var enriched = 0, assets = 0
for it in readEntries(input) {
  guard let idString = it["id"] as? String, let id = parseUUID(idString) else { fail("Entry without a valid id") }
  if done.contains(idString) || (only != nil && !only!.contains(idString)) { continue }
  let place = it["place"] as? [String: Any], media = it["media"] as? [[String: Any]] ?? []
  if place == nil && media.isEmpty { continue }
  guard let entry = fetchEntry(ctx, id) else { print("not in Journal yet, run journal-insert first:", idString); continue }
  if ((entry.value(forKey: "assets") as? Set<NSManagedObject>)?.count ?? 0) > 0 { print("already has assets, skipped:", idString); continue }
  // The entry lists its assets in order, as a JSON array alternating asset UUID and position.
  var ordering: [Any] = []
  if let place { ordering += [(placeAsset(entry, place).value(forKey: "id") as! UUID).uuidString, ordering.count / 2]; assets += 1 }
  for m in media { ordering += [(mediaAsset(entry, entryId: id, m).value(forKey: "id") as! UUID).uuidString, ordering.count / 2]; assets += 1 }
  entry.setValue(json(ordering), forKey: "assetOrdering")
  entry.setValue(Date(), forKey: "updatedDate")
  entry.setValue(false, forKey: "isUploadedToCloud")
  enriched += 1
  done.insert(idString)
}
do {
  try ctx.save()
  try done.sorted().joined(separator: "\n").write(toFile: doneLog, atomically: true, encoding: .utf8)
  print("enriched", enriched, "assets", assets)
} catch { fail("Save failed, nothing written: \(error)") }
