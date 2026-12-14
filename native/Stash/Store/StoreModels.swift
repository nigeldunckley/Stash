import Foundation
import SwiftData

// The library on this device, synced to your other devices through CloudKit's private database.
//
// CloudKit's rules shape these types: every attribute is optional or has a default, every
// relationship is optional with an inverse, and nothing is marked unique. Uniqueness comes
// from deterministic ids instead (see `StableID`): two devices that save the same link write
// the same id, and `StoreMerge` folds the copies together after CloudKit brings them in.

/// An article or video, in Saved ("inbox") or Feeds ("following").
@Model
final class StoredItem {
  var id: String = ""
  /// "article" or "video".
  var kind: String = "article"
  /// "inbox" or "following".
  var folder: String = "inbox"
  /// SUCCEEDED, PROCESSING, ARCHIVED or DELETED.
  var state: String = "SUCCEEDED"
  var url: String = ""
  var originalURL: String?
  var title: String = ""
  var slug: String = ""
  var author: String?
  var siteName: String?
  var siteIcon: String?
  var image: String?
  var headerImage: String?
  var summary: String?
  /// The feed address (or newsletter name) it came from; matches `Subscription.searchKey`.
  var subscriptionKey: String?
  /// The Watch collection a single video is filed under.
  var collectionId: String?
  var wordsCount: Int?
  var isShort: Bool = false
  var savedAt: Date?
  var publishedAt: Date?
  var createdAt: Date?
  var readAt: Date?
  var seenAt: Date?
  var updatedAt: Date?
  var progressPercent: Double = 0
  var progressTopPercent: Double = 0
  var progressAnchorIndex: Int = 0
  /// The reader's trail of read passages, as the JSON string it sends.
  var readingTrail: String?
  /// What YouTube's API says about a video (nil until `YouTubeVideoChecks` has asked): made
  /// for kids (no watch history kept), playable in an embed, and still there.
  var youtubeMadeForKids: Bool?
  var youtubeEmbeddable: Bool?
  var youtubeAvailable: Bool?
  var youtubeCheckedAt: Date?
  /// The article's readable HTML. Kept outside the database file, so lists stay quick.
  @Attribute(.externalStorage) var content: String?
  @Relationship(deleteRule: .cascade, inverse: \StoredHighlight.item)
  var highlights: [StoredHighlight]? = []

  init(id: String, url: String) {
    self.id = id
    self.url = url
    self.slug = id
    let now = Date.now
    createdAt = now
    savedAt = now
    updatedAt = now
  }
}

/// A highlight or note, with every field the reader's highlight JSON uses.
@Model
final class StoredHighlight {
  var id: String = ""
  /// HIGHLIGHT, NOTE or REDACTION.
  var type: String = "HIGHLIGHT"
  var shortId: String?
  var quote: String?
  var prefix: String?
  var suffix: String?
  var patch: String?
  var html: String?
  var color: String?
  var annotation: String?
  var createdAt: Date?
  var updatedAt: Date?
  var positionPercent: Double = 0
  var anchorIndex: Int = 0
  var item: StoredItem?

  init(id: String) {
    self.id = id
    createdAt = .now
    updatedAt = .now
  }
}

/// A feed or YouTube channel you follow.
@Model
final class StoredSubscription {
  var id: String = ""
  var name: String = ""
  /// "RSS" for feeds and channels, "NEWSLETTER" for email.
  var type: String = "RSS"
  var url: String?
  var icon: String?
  var collectionId: String?
  var hideShortVideos: Bool = false
  var lastFetchedAt: Date?
  var etag: String?
  var lastModified: String?
  /// The website the feed belongs to.
  var siteURL: String?
  /// Fetches that failed in a row; the next try waits longer each time.
  var failureCount: Int = 0
  /// When a failing feed may be tried again.
  var nextAttemptAt: Date?
  /// Why the last fetch failed, for Settings.
  var lastError: String?
  /// ACTIVE, or UNSUBSCRIBED once unfollowed (kept so other devices see the change).
  var status: String = "ACTIVE"
  var createdAt: Date?
  var updatedAt: Date?

  init(id: String, name: String, url: String?) {
    self.id = id
    self.name = name
    self.url = url
    createdAt = .now
    updatedAt = .now
  }
}

/// A Watch collection, such as Tech or Motorsport.
@Model
final class StoredCollection {
  var id: String = ""
  var name: String = ""
  var color: String = "#8B8D98"
  var sortOrder: Int = 0
  var updatedAt: Date?

  init(id: String, name: String, color: String, sortOrder: Int) {
    self.id = id
    self.name = name
    self.color = color
    self.sortOrder = sortOrder
    updatedAt = .now
  }
}

/// A JSON value kept under a key: what the server kept as personalization ("watch", "edition").
@Model
final class StoredSetting {
  var key: String = ""
  var data: Data?
  var updatedAt: Date?

  init(key: String, data: Data?) {
    self.key = key
    self.data = data
    updatedAt = .now
  }
}

enum StoreSchema {
  static let models: [any PersistentModel.Type] = [
    StoredItem.self, StoredHighlight.self, StoredSubscription.self, StoredCollection.self, StoredSetting.self,
  ]
}

extension StoredItem {
  /// Marks the item changed, so CloudKit's newest copy wins and `sort:updated` sees it.
  func touch() { updatedAt = .now }
}
