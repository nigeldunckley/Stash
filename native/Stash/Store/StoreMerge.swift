import Foundation
import SwiftData

/// CloudKit can't enforce unique ids, so two devices that saved the same link (or followed the
/// same feed) before syncing each bring their own copy. This folds copies with the same id into
/// one: the most recently changed copy wins, reading progress keeps the furthest point, and
/// highlights from every copy are kept.
@MainActor
enum StoreMerge {
  @discardableResult
  static func mergeDuplicates(in context: ModelContext) -> Bool {
    var changed = false
    changed = mergeItems(context) || changed
    changed = keepNewest(StoredHighlight.self, context, key: \.id, updated: \.updatedAt) || changed
    changed = keepNewest(StoredSubscription.self, context, key: \.id, updated: \.updatedAt) || changed
    changed = keepNewest(StoredCollection.self, context, key: \.id, updated: \.updatedAt) || changed
    changed = keepNewest(StoredSetting.self, context, key: \.key, updated: \.updatedAt) || changed
    if changed { try? context.save() }
    return changed
  }

  private static func mergeItems(_ context: ModelContext) -> Bool {
    let all = (try? context.fetch(FetchDescriptor<StoredItem>())) ?? []
    var changed = false
    for (_, copies) in Dictionary(grouping: all, by: \.id) where copies.count > 1 {
      let sorted = copies.sorted { ($0.updatedAt ?? .distantPast) > ($1.updatedAt ?? .distantPast) }
      let keeper = sorted[0]
      for other in sorted.dropFirst() {
        merge(other, into: keeper)
        context.delete(other)
      }
      changed = true
    }
    return changed
  }

  static func merge(_ other: StoredItem, into keeper: StoredItem) {
    if other.progressPercent > keeper.progressPercent {
      keeper.progressPercent = other.progressPercent
      keeper.progressTopPercent = other.progressTopPercent
      keeper.progressAnchorIndex = other.progressAnchorIndex
    }
    keeper.readAt = latest(keeper.readAt, other.readAt)
    keeper.seenAt = earliest(keeper.seenAt, other.seenAt)
    keeper.savedAt = earliest(keeper.savedAt, other.savedAt)
    keeper.createdAt = earliest(keeper.createdAt, other.createdAt)
    if keeper.title.isEmpty { keeper.title = other.title }
    if (keeper.content ?? "").isEmpty { keeper.content = other.content }
    if (keeper.readingTrail ?? "").isEmpty { keeper.readingTrail = other.readingTrail }
    keeper.originalURL = keeper.originalURL ?? other.originalURL
    keeper.author = keeper.author ?? other.author
    keeper.siteName = keeper.siteName ?? other.siteName
    keeper.siteIcon = keeper.siteIcon ?? other.siteIcon
    keeper.image = keeper.image ?? other.image
    keeper.headerImage = keeper.headerImage ?? other.headerImage
    keeper.summary = keeper.summary ?? other.summary
    keeper.subscriptionKey = keeper.subscriptionKey ?? other.subscriptionKey
    keeper.collectionId = keeper.collectionId ?? other.collectionId
    keeper.wordsCount = keeper.wordsCount ?? other.wordsCount
    keeper.publishedAt = keeper.publishedAt ?? other.publishedAt
    // The union of highlights. A highlight on both copies is one highlight; the newer edit stays.
    var kept = Dictionary((keeper.highlights ?? []).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
    for highlight in other.highlights ?? [] {
      if let existing = kept[highlight.id] {
        if (highlight.updatedAt ?? .distantPast) > (existing.updatedAt ?? .distantPast) {
          existing.annotation = highlight.annotation
          existing.color = highlight.color
          existing.updatedAt = highlight.updatedAt
        }
      } else {
        highlight.item = keeper
        kept[highlight.id] = highlight
      }
    }
  }

  private static func keepNewest<Model: PersistentModel>(
    _ type: Model.Type, _ context: ModelContext, key: KeyPath<Model, String>, updated: KeyPath<Model, Date?>
  ) -> Bool {
    let all = (try? context.fetch(FetchDescriptor<Model>())) ?? []
    var changed = false
    for (_, copies) in Dictionary(grouping: all, by: { $0[keyPath: key] }) where copies.count > 1 {
      let sorted = copies.sorted { ($0[keyPath: updated] ?? .distantPast) > ($1[keyPath: updated] ?? .distantPast) }
      for other in sorted.dropFirst() { context.delete(other) }
      changed = true
    }
    return changed
  }

  private static func latest(_ a: Date?, _ b: Date?) -> Date? {
    switch (a, b) {
    case let (a?, b?): return max(a, b)
    default: return a ?? b
    }
  }

  private static func earliest(_ a: Date?, _ b: Date?) -> Date? {
    switch (a, b) {
    case let (a?, b?): return min(a, b)
    default: return a ?? b
    }
  }
}
