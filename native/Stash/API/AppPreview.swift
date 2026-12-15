#if DEBUG
import Foundation
import SwiftData

/// Sample library for native UI checks, in an in-memory store that is never saved or synced.
/// Build with DEBUG + STASH_PREVIEW, or launch a Debug build with --preview.
enum AppPreview {
  static let enabled: Bool = {
    #if STASH_PREVIEW
    return true
    #else
    return ProcessInfo.processInfo.arguments.contains("--preview")
    #endif
  }()

  static let musicCollection = "8f5b8a5e-0c1d-4a3e-9a51-1f6c3b2e7a10"
  static let parksCollection = "2d7c4b19-6e3f-4f0a-8b2d-5c9e1a7f3b42"

  private static let paragraphs = [
    "We took the train to the coast on Saturday. It was quiet when we arrived, and the cafe by the station had just opened.",
    "The path followed the water for a mile before turning inland. We stopped at a bench to look at the map, then carried on towards the harbour.",
    "A few boats were coming in. Two people were unloading boxes on the quay, and someone was washing the windows of the sailing club.",
    "We bought lunch from the bakery and found a place to sit out of the wind. There was no reason to hurry back.",
  ]

  /// Fills the preview store: nine items across Saved, Feeds and Watch, two subscriptions,
  /// two collections and Watch's settings.
  @MainActor
  static func seed(_ context: ModelContext) {
    let titles = ["A walk along the coast", "How the album was recorded", "The last night at the cinema", "A new route through the city", "The bookshop on the corner", "Making room for a small garden", "A visit to the park", "Behind the scenes at the studio", "An afternoon on the railway"]
    let articleFeed = "https://example.com/feed"
    let videoFeed = "https://www.youtube.com/feeds/videos.xml?channel_id=UCpreviewpreviewpreview"
    let content = (0..<5).map { _ in paragraphs.map { "<p>\($0)</p>" }.joined() }.joined()
    for (index, title) in titles.enumerated() {
      let video = index >= 6
      let url = video ? "https://www.youtube.com/watch?v=M7lc1UVf-VE" + (index == 6 ? "" : "&t=\(index)") : "https://example.com/preview-\(index)"
      let item = StoredItem(id: "preview-\(index)", url: url)
      let stamp = Date.now.addingTimeInterval(Double(-index * 3600))
      item.title = title
      item.kind = video ? "video" : "article"
      item.folder = [0, 1, 2, 6, 7].contains(index) ? "inbox" : "following"
      item.originalURL = url
      item.author = "Preview library"
      item.siteName = "Preview library"
      item.subscriptionKey = video ? videoFeed : articleFeed
      item.createdAt = stamp
      item.savedAt = stamp
      item.publishedAt = stamp
      item.updatedAt = stamp
      item.wordsCount = video ? 5645 : 1880
      item.progressPercent = [0, 6].contains(index) ? 35 : 0
      item.progressAnchorIndex = index == 6 ? 420 : 0
      // Videos carry chapters, so the player's scrubber shows its chapter gaps.
      item.summary = video ? "A short walk round the park.\n\n0:00 Arriving\n2:40 The lake\n7:15 The bandstand\n12:30 The café\n18:05 Heading home" : ""
      if !video { item.content = content }
      context.insert(item)
    }
    let feed = StoredSubscription(id: "feed", name: "Preview articles", url: articleFeed)
    let channel = StoredSubscription(id: "channel", name: "Preview videos", url: videoFeed)
    channel.collectionId = musicCollection
    context.insert(feed)
    context.insert(channel)
    context.insert(StoredCollection(id: musicCollection, name: "Music", color: "#FF4F00", sortOrder: 0))
    context.insert(StoredCollection(id: parksCollection, name: "Theme Parks", color: "#3B82F6", sortOrder: 1))
    let watch = try? JSONSerialization.data(withJSONObject: ["order": [String](), "hideShorts": true])
    context.insert(StoredSetting(key: "watch", data: watch))
  }
}
#endif
