// journal-inspect: print the model this Mac ships, read only. Run it before anything else:
// if your model version or an entity's attributes differ from FORMAT.md, stop and compare.
import CoreData
import Foundation

func typeName(_ t: NSAttributeType) -> String {
  switch t {
  case .integer16AttributeType: return "int16"
  case .integer32AttributeType: return "int32"
  case .integer64AttributeType: return "int64"
  case .doubleAttributeType: return "double"
  case .floatAttributeType: return "float"
  case .stringAttributeType: return "string"
  case .booleanAttributeType: return "bool"
  case .dateAttributeType: return "date"
  case .binaryDataAttributeType: return "binary"
  case .UUIDAttributeType: return "uuid"
  case .transformableAttributeType: return "transformable"
  case .URIAttributeType: return "uri"
  default: return "type \(t.rawValue)"
  }
}

_ = dlopen(frameworkDir + "/JournalShared", RTLD_NOW)
guard let model = NSManagedObjectModel(contentsOf: modelURL) else { fail("Can't read \(modelURL.path)") }
print("model versions in moments.momd:")
for f in (try? FileManager.default.contentsOfDirectory(atPath: modelURL.path))?.sorted() ?? [] where f.hasSuffix(".mom") { print("  " + f) }
print("version identifiers:", model.versionIdentifiers.map { "\($0)" }.sorted().joined(separator: ", "))
for e in model.entities.sorted(by: { ($0.name ?? "") < ($1.name ?? "") }) {
  print("\n\(e.name ?? "?")")
  for (name, a) in e.attributesByName.sorted(by: { $0.key < $1.key }) {
    print("  \(name): \(typeName(a.attributeType))\(a.isOptional ? "" : " (required)")")
  }
  for (name, r) in e.relationshipsByName.sorted(by: { $0.key < $1.key }) {
    print("  \(name) -> \(r.destinationEntity?.name ?? "?")\(r.isToMany ? " (many)" : "")")
  }
}
