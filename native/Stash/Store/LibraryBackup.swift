import Foundation
import SwiftData

/// The whole library as one file, for moving it between stores that iCloud keeps apart: Xcode
/// builds sync with CloudKit's Development database and TestFlight builds with Production.
///
/// Restoring adds records and lets `StoreMerge` fold them into any with the same id, so it
/// never removes anything, and restoring the same file twice changes nothing.
@MainActor
enum LibraryBackup {
  struct File: Codable {
    var version = 1
    var items: [Item]
    var subscriptions: [Subscription]
    var collections: [Collection]
    var settings: [Setting]
  }

  struct Item: Codable {
    var id, kind, folder, state, url, title, slug: String
    var originalURL, author, siteName, siteIcon, image, headerImage, summary: String?
    var subscriptionKey, collectionId, readingTrail, content: String?
    var wordsCount: Int?
    var isShort: Bool
    var savedAt, publishedAt, createdAt, readAt, seenAt, updatedAt, youtubeCheckedAt: Date?
    var progressPercent, progressTopPercent: Double
    var progressAnchorIndex: Int
    var youtubeMadeForKids, youtubeEmbeddable, youtubeAvailable: Bool?
    var highlights: [Highlight]
  }

  struct Highlight: Codable {
    var id, type: String
    var shortId, quote, prefix, suffix, patch, html, color, annotation: String?
    var createdAt, updatedAt: Date?
    var positionPercent: Double
    var anchorIndex: Int
  }

  struct Subscription: Codable {
    var id, name, type, status: String
    var url, icon, collectionId, siteURL: String?
    var hideShortVideos: Bool
    var createdAt, updatedAt: Date?
  }

  struct Collection: Codable {
    var id, name, color: String
    var sortOrder: Int
    var updatedAt: Date?
  }

  struct Setting: Codable {
    var key: String
    var data: Data?
    var updatedAt: Date?
  }

  static func export(from context: ModelContext) throws -> Data {
    let file = File(
      items: try context.fetch(FetchDescriptor<StoredItem>()).map(item),
      subscriptions: try context.fetch(FetchDescriptor<StoredSubscription>()).map {
        Subscription(id: $0.id, name: $0.name, type: $0.type, status: $0.status, url: $0.url, icon: $0.icon,
                     collectionId: $0.collectionId, siteURL: $0.siteURL, hideShortVideos: $0.hideShortVideos,
                     createdAt: $0.createdAt, updatedAt: $0.updatedAt)
      },
      collections: try context.fetch(FetchDescriptor<StoredCollection>()).map {
        Collection(id: $0.id, name: $0.name, color: $0.color, sortOrder: $0.sortOrder, updatedAt: $0.updatedAt)
      },
      settings: try context.fetch(FetchDescriptor<StoredSetting>()).map {
        Setting(key: $0.key, data: $0.data, updatedAt: $0.updatedAt)
      }
    )
    return try JSONEncoder().encode(file)
  }

  /// Returns how many articles and videos, and how many feeds, the file held.
  @discardableResult
  static func restore(_ data: Data, into context: ModelContext) throws -> (items: Int, feeds: Int) {
    let file = try JSONDecoder().decode(File.self, from: data)
    for saved in file.items { insert(saved, into: context) }
    for saved in file.subscriptions {
      let model = StoredSubscription(id: saved.id, name: saved.name, url: saved.url)
      model.type = saved.type
      model.status = saved.status
      model.icon = saved.icon
      model.collectionId = saved.collectionId
      model.siteURL = saved.siteURL
      model.hideShortVideos = saved.hideShortVideos
      model.createdAt = saved.createdAt
      model.updatedAt = saved.updatedAt
      context.insert(model)
    }
    for saved in file.collections {
      let model = StoredCollection(id: saved.id, name: saved.name, color: saved.color, sortOrder: saved.sortOrder)
      model.updatedAt = saved.updatedAt
      context.insert(model)
    }
    // A new install may already have written its own defaults, which are newer than the backup.
    // The backup's settings are the ones wanted, so they replace them.
    for saved in file.settings {
      let key = saved.key
      for old in try context.fetch(FetchDescriptor<StoredSetting>(predicate: #Predicate { $0.key == key })) {
        context.delete(old)
      }
      let model = StoredSetting(key: saved.key, data: saved.data)
      model.updatedAt = saved.updatedAt
      context.insert(model)
    }
    try context.save()
    StoreMerge.mergeDuplicates(in: context)
    try context.save()
    return (file.items.count, file.subscriptions.filter { $0.status == "ACTIVE" }.count)
  }

  private static func item(_ model: StoredItem) -> Item {
    Item(
      id: model.id, kind: model.kind, folder: model.folder, state: model.state, url: model.url, title: model.title,
      slug: model.slug, originalURL: model.originalURL, author: model.author, siteName: model.siteName,
      siteIcon: model.siteIcon, image: model.image, headerImage: model.headerImage, summary: model.summary,
      subscriptionKey: model.subscriptionKey, collectionId: model.collectionId, readingTrail: model.readingTrail,
      content: model.content, wordsCount: model.wordsCount, isShort: model.isShort, savedAt: model.savedAt,
      publishedAt: model.publishedAt, createdAt: model.createdAt, readAt: model.readAt, seenAt: model.seenAt,
      updatedAt: model.updatedAt, youtubeCheckedAt: model.youtubeCheckedAt, progressPercent: model.progressPercent,
      progressTopPercent: model.progressTopPercent, progressAnchorIndex: model.progressAnchorIndex,
      youtubeMadeForKids: model.youtubeMadeForKids, youtubeEmbeddable: model.youtubeEmbeddable,
      youtubeAvailable: model.youtubeAvailable,
      highlights: (model.highlights ?? []).map {
        Highlight(id: $0.id, type: $0.type, shortId: $0.shortId, quote: $0.quote, prefix: $0.prefix, suffix: $0.suffix,
                  patch: $0.patch, html: $0.html, color: $0.color, annotation: $0.annotation, createdAt: $0.createdAt,
                  updatedAt: $0.updatedAt, positionPercent: $0.positionPercent, anchorIndex: $0.anchorIndex)
      }
    )
  }

  private static func insert(_ saved: Item, into context: ModelContext) {
    let model = StoredItem(id: saved.id, url: saved.url)
    context.insert(model)
    model.kind = saved.kind
    model.folder = saved.folder
    model.state = saved.state
    model.title = saved.title
    model.slug = saved.slug
    model.originalURL = saved.originalURL
    model.author = saved.author
    model.siteName = saved.siteName
    model.siteIcon = saved.siteIcon
    model.image = saved.image
    model.headerImage = saved.headerImage
    model.summary = saved.summary
    model.subscriptionKey = saved.subscriptionKey
    model.collectionId = saved.collectionId
    model.readingTrail = saved.readingTrail
    model.content = saved.content
    model.wordsCount = saved.wordsCount
    model.isShort = saved.isShort
    model.savedAt = saved.savedAt
    model.publishedAt = saved.publishedAt
    model.createdAt = saved.createdAt
    model.readAt = saved.readAt
    model.seenAt = saved.seenAt
    model.updatedAt = saved.updatedAt
    model.youtubeCheckedAt = saved.youtubeCheckedAt
    model.progressPercent = saved.progressPercent
    model.progressTopPercent = saved.progressTopPercent
    model.progressAnchorIndex = saved.progressAnchorIndex
    model.youtubeMadeForKids = saved.youtubeMadeForKids
    model.youtubeEmbeddable = saved.youtubeEmbeddable
    model.youtubeAvailable = saved.youtubeAvailable
    for entry in saved.highlights {
      let highlight = StoredHighlight(id: entry.id)
      context.insert(highlight)
      highlight.type = entry.type
      highlight.shortId = entry.shortId
      highlight.quote = entry.quote
      highlight.prefix = entry.prefix
      highlight.suffix = entry.suffix
      highlight.patch = entry.patch
      highlight.html = entry.html
      highlight.color = entry.color
      highlight.annotation = entry.annotation
      highlight.createdAt = entry.createdAt
      highlight.updatedAt = entry.updatedAt
      highlight.positionPercent = entry.positionPercent
      highlight.anchorIndex = entry.anchorIndex
      highlight.item = model
    }
  }
}
