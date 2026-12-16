import Foundation
import SwiftData

/// A backup restores into an empty store with everything intact, and restoring twice adds nothing.
@main
enum LibraryBackupRegression {
  @MainActor
  static func main() throws {
    func store() throws -> ModelContext {
      let schema = Schema(StoreSchema.models)
      let config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
      return ModelContext(try ModelContainer(for: schema, configurations: config))
    }
    let old = try store()
    let item = StoredItem(id: "a", url: "https://example.com/a")
    old.insert(item)
    item.title = "A"
    item.content = "<p>Body</p>"
    item.progressPercent = 40
    let highlight = StoredHighlight(id: "h")
    old.insert(highlight)
    highlight.quote = "Body"
    highlight.item = item
    old.insert(StoredSubscription(id: "s", name: "Feed", url: "https://example.com/feed"))
    old.insert(StoredCollection(id: "c", name: "Tech", color: "#000000", sortOrder: 0))
    old.insert(StoredSetting(key: "watch", data: Data("old".utf8)))
    try old.save()
    let data = try LibraryBackup.export(from: old)

    let new = try store()
    new.insert(StoredSetting(key: "watch", data: Data("default".utf8)))
    try new.save()
    for _ in 0..<2 { try LibraryBackup.restore(data, into: new) }

    let items = try new.fetch(FetchDescriptor<StoredItem>())
    precondition(items.count == 1 && items[0].title == "A" && items[0].content == "<p>Body</p>" && items[0].progressPercent == 40)
    precondition(items[0].highlights?.count == 1 && items[0].highlights?[0].quote == "Body")
    precondition((try? new.fetch(FetchDescriptor<StoredHighlight>()).count) == 1)
    precondition((try? new.fetch(FetchDescriptor<StoredSubscription>()).count) == 1)
    precondition((try? new.fetch(FetchDescriptor<StoredCollection>()).count) == 1)
    let settings = try new.fetch(FetchDescriptor<StoredSetting>())
    precondition(settings.count == 1 && settings[0].data == Data("old".utf8))
    print("PASS: library backup restores everything and restoring twice adds nothing")
  }
}
