import Foundation

/// The library, read from and written to the local store (`StashStore`), which iCloud keeps
/// in step across devices. The signatures match the old server calls, so screens didn't change.
enum Library {
  struct Page {
    let items: [LibraryItem]
    let pageInfo: PageInfo
  }

  /// One page of items. `query` uses the web app's search language (see `LibraryQuery`).
  @MainActor
  static func search(_ query: String, after cursor: String? = nil, first: Int = 30) async throws -> Page {
    let store = StashStore.shared
    var byID: [String: StoredItem] = [:]
    for item in store.items() where byID[item.id] == nil { byID[item.id] = item }
    let channelCollections = Dictionary(
      store.subscriptions().compactMap { sub in sub.collectionId.map { (sub.searchKey, $0) } },
      uniquingKeysWith: { first, _ in first })
    let records = byID.values.map { $0.record(channelCollections: channelCollections) }
    let page = LibraryQuery.parse(query).page(records, after: cursor, first: first, hideShorts: hidesShorts())
    return Page(
      items: page.records.compactMap { byID[$0.id]?.libraryItem },
      pageInfo: PageInfo(hasNextPage: page.hasNextPage, endCursor: page.endCursor, totalCount: page.totalCount)
    )
  }

  /// Settings › Watch › Hide Shorts, on unless turned off.
  @MainActor
  static func hidesShorts() -> Bool {
    (StashStore.shared.setting("watch") as? [String: Any])?["hideShorts"] as? Bool != false
  }

  /// The feeds and channels you follow, by name.
  @MainActor
  static func subscriptions() async throws -> [Subscription] {
    var seen = Set<String>()
    return StashStore.shared.subscriptions()
      .filter { $0.status == "ACTIVE" && seen.insert($0.id).inserted }
      .map(\.subscription)
      .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
  }

  static func viewer() async throws -> Viewer { .local }

  /// The article with its HTML and highlights, in the shape the reader expects.
  @MainActor
  static func article(username: String, slug: String) async throws -> ArticleContent {
    let store = StashStore.shared
    guard let item = store.item(slug) ?? store.items().first(where: { $0.slug == slug }) else {
      throw StashError.server("Couldn't find this article in your library.")
    }
    let highlights = (item.highlights ?? [])
      .sorted { ($0.createdAt ?? .distantPast) < ($1.createdAt ?? .distantPast) }
      .map(\.readerJSON)
    let json: [String: Any] = [
      "id": item.id, "linkId": item.id, "title": item.title, "url": item.url, "slug": item.slug.isEmpty ? item.id : item.slug,
      "author": item.author ?? NSNull(), "image": item.image ?? NSNull(), "headerImage": item.headerImage ?? NSNull(),
      "savedAt": StashAPI.jsonDate(item.savedAt ?? item.createdAt ?? .now),
      "createdAt": StashAPI.jsonDate(item.createdAt ?? .now),
      "publishedAt": StashAPI.jsonDate(item.publishedAt), "contentReader": "WEB",
      "originalArticleUrl": item.originalURL ?? item.url,
      "readingProgressPercent": item.progressPercent, "readingProgressTopPercent": item.progressTopPercent,
      "readingProgressAnchorIndex": item.progressAnchorIndex, "folder": item.folder,
      "description": item.summary ?? NSNull(), "state": item.state, "siteName": item.siteName ?? NSNull(),
      "siteIcon": item.siteIcon ?? NSNull(), "wordsCount": item.wordsCount ?? NSNull(), "directionality": "LTR",
      "highlights": highlights, "labels": [Any](),
    ]
    return ArticleContent(html: articleHTML(item), json: json)
  }

  /// The stored HTML, or a short note while the article hasn't been fetched yet.
  @MainActor
  private static func articleHTML(_ item: StoredItem) -> String {
    if let content = item.content, !content.isEmpty { return content }
    let link = (item.originalURL ?? item.url)
      .replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "\"", with: "&quot;")
      .replacingOccurrences(of: "<", with: "&lt;")
    return """
      <p>This article hasn't been downloaded yet. Fetching articles on this device is coming back soon.</p>
      <p><a href="\(link)">Open the original</a></p>
      """
  }

  // MARK: Actions

  /// Moves a feed item into Saved ("inbox"), or back to Feeds ("following").
  @MainActor
  static func move(_ id: String, to folder: String) async throws {
    try change(id) { item in
      item.folder = folder
      if folder == "inbox" { item.savedAt = .now }
    }
  }

  @MainActor
  static func setArchived(_ id: String, _ archived: Bool) async throws {
    try change(id) { $0.state = archived ? "ARCHIVED" : "SUCCEEDED" }
  }

  /// Moves an item to Trash; it stays there for 14 days.
  @MainActor
  static func delete(_ id: String) async throws {
    try change(id) { $0.state = "DELETED" }
  }

  /// Brings back a deleted item, as Undo does.
  @MainActor
  static func restore(_ id: String) async throws {
    try change(id) { $0.state = "SUCCEEDED" }
  }

  /// Marks every item matching `query` seen, as opening them in Feeds does.
  @MainActor
  static func markSeen(query: String, expectedCount: Int? = nil) async throws {
    let page = try await search(query, first: Int.max / 2)
    let ids = Set(page.items.filter { $0.seenAt == nil }.map(\.id))
    guard !ids.isEmpty else { return }
    let now = Date.now
    for item in StashStore.shared.items() where ids.contains(item.id) {
      item.seenAt = now
      item.touch()
    }
    try StashStore.shared.save()
    LibraryChanges.shared.publish()
  }

  @MainActor
  static func markSeen(_ ids: [String]) async throws {
    guard !ids.isEmpty else { return }
    try await markSeen(query: "in:following use:folders includes:\(ids.joined(separator: ","))", expectedCount: ids.count)
  }

  /// Sets how far through an item you are; 100 marks it read (or a video watched).
  @MainActor
  static func setProgress(_ id: String, percent: Double, anchor: Int = 0) async throws {
    try change(id) { item in
      item.progressPercent = percent
      item.progressTopPercent = percent
      item.progressAnchorIndex = anchor
      item.readAt = .now
    }
  }

  /// Saves a link to Saved. Until fetching on the device arrives, the item holds only the
  /// address, with the site as its title, and shows as being prepared. Returns the address.
  @MainActor
  @discardableResult
  static func save(url: String) async throws -> String {
    // A video is kept under its one canonical address, whichever link it was saved from.
    let address = YouTubeLink.canonical(try LinkValidation.url(url).absoluteString)
    let store = StashStore.shared
    let id = StableID.item(url: address)
    if let existing = store.item(id) {
      if existing.state == "ARCHIVED" || existing.state == "DELETED" { existing.state = "SUCCEEDED" }
      existing.folder = "inbox"
      existing.savedAt = .now
      existing.touch()
    } else {
      let item = StoredItem(id: id, url: address)
      let host = URL(string: address)?.host()?.replacingOccurrences(of: "www.", with: "") ?? address
      item.originalURL = address
      item.folder = "inbox"
      item.title = host
      item.siteName = host
      if YouTubeLink.isVideo(address) {
        // A video plays from its link, so it's ready straight away.
        item.kind = "video"
        item.state = "SUCCEEDED"
        item.title = "YouTube video"
      } else {
        item.state = "PROCESSING"
      }
      store.context.insert(item)
    }
    try store.save()
    LibraryChanges.shared.publish()
    return address
  }

  /// Changes one item, marks it updated, saves, and refreshes open lists.
  @MainActor
  private static func change(_ id: String, _ apply: (StoredItem) -> Void) throws {
    guard let item = StashStore.shared.item(id) else {
      throw StashError.server("Couldn't find this item in your library.")
    }
    apply(item)
    item.touch()
    try StashStore.shared.save()
    LibraryChanges.shared.publish()
  }
}
