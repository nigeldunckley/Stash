import Foundation

/// Following and unfollowing feeds, and OPML import and export. Fetching is FeedFetcher's.
enum Feeds {
  /// Follows a feed from its own address or from a website's: a site's feed is found through
  /// its page's alternate links, then the usual paths. Answers the feed's name.
  @MainActor
  @discardableResult
  static func follow(_ input: String) async throws -> String {
    let url = try LinkValidation.url(input)
    // A YouTube channel link follows the channel's own feed.
    if let channel = YouTubeChannel.channelID(url) {
      let feed = YouTubeChannel.feedURL(channel)
      return try await add(feedURL: feed, name: "YouTube channel \(channel.suffix(6))", siteURL: url.absoluteString, icon: nil)
    }
    return try await follow(find(url))
  }

  /// Follows a feed that's already been found. Answers its name.
  @MainActor
  @discardableResult
  static func follow(_ found: Found) async throws -> String {
    try await add(
      feedURL: found.feedURL.absoluteString, name: found.name,
      siteURL: (found.feed.siteURL ?? found.page)?.absoluteString, icon: found.icon?.absoluteString)
  }

  struct Found {
    var feedURL: URL
    var feed: ParsedFeed
    var page: URL?
    var icon: URL?
    var name: String { feed.title ?? feedURL.host() ?? feedURL.absoluteString }
  }

  /// Whether a feed or channel is followed already.
  @MainActor
  static func isFollowing(_ feedURL: String) -> Bool {
    let id = StableID.subscription(feedURL: feedURL)
    return StashStore.shared.subscriptions().contains { $0.status == "ACTIVE" && ($0.id == id || $0.url == feedURL) }
  }

  /// Finds the feed for an address, which may be the feed itself or a page that names it.
  static func find(_ url: URL) async throws -> Found {
    let (data, finalURL, _) = try await FeedNetwork.download(url)
    if FeedDiscovery.looksLikeFeed(data), let feed = try? FeedParser.parse(data, url: finalURL) {
      return Found(feedURL: url, feed: feed, page: nil, icon: feed.iconURL)
    }
    let html = String(decoding: data, as: UTF8.self)
    let icon = FeedDiscovery.icon(in: html, page: finalURL)
    let candidates = FeedDiscovery.candidates(in: html, page: finalURL) + FeedDiscovery.commonPaths(for: finalURL)
    var tried: Set<URL> = []
    for candidate in candidates where tried.insert(candidate).inserted {
      guard let (body, address, _) = try? await FeedNetwork.download(candidate),
            FeedDiscovery.looksLikeFeed(body),
            let feed = try? FeedParser.parse(body, url: address) else { continue }
      return Found(feedURL: candidate, feed: feed, page: finalURL, icon: feed.iconURL ?? icon)
    }
    throw StashError.server("Couldn't find a feed at that address.")
  }

  /// Adds (or brings back) a subscription under its stable id, then fetches it straight away.
  @MainActor
  private static func add(feedURL: String, name: String, siteURL: String?, icon: String?) async throws -> String {
    let store = StashStore.shared
    let id = StableID.subscription(feedURL: feedURL)
    let subscription: StoredSubscription
    if let existing = store.subscription(id) {
      subscription = existing
      existing.status = "ACTIVE"
      existing.nextAttemptAt = nil
      existing.updatedAt = .now
    } else {
      subscription = StoredSubscription(id: id, name: name, url: feedURL)
      subscription.siteURL = siteURL
      subscription.icon = icon
      store.context.insert(subscription)
    }
    try store.save()
    LibraryChanges.shared.publish()
    await FeedFetcher.shared.refresh(only: [id])
    return subscription.name
  }

  /// Stops following a feed or channel. Its posts you haven't looked at go too; anything you
  /// saved, archived, highlighted or started reading stays.
  @MainActor
  static func unfollow(_ id: String) throws {
    let store = StashStore.shared
    guard let subscription = store.subscription(id) else { return }
    if let key = subscription.url {
      for item in store.items() where item.subscriptionKey == key && removable(item) {
        store.context.delete(item)
      }
    }
    store.context.delete(subscription)
    try store.save()
    LibraryChanges.shared.publish()
  }

  /// The website a feed or channel belongs to, or the front page of wherever its feed lives.
  @MainActor
  static func website(of subscription: Subscription) -> URL? {
    let feed = subscription.url.flatMap(URL.init(string:))
    if let channel = feed.flatMap(YouTubeChannel.channelID) { return URL(string: YouTubeChannel.pageURL(channel)) }
    if let site = StashStore.shared.subscription(subscription.id)?.siteURL.flatMap(URL.init(string:)),
       ["http", "https"].contains(site.scheme?.lowercased() ?? ""), site.host() != nil {
      return site
    }
    guard let feed, ["http", "https"].contains(feed.scheme?.lowercased() ?? ""), let host = feed.host() else { return nil }
    return URL(string: "https://\(host)")
  }

  /// A post unfollowing takes away: still in Following, never seen, opened, archived or
  /// highlighted.
  static func removable(_ item: StoredItem) -> Bool {
    item.folder == "following" && item.state == "SUCCEEDED" && item.seenAt == nil && item.readAt == nil
      && item.progressPercent < 2 && (item.highlights ?? []).isEmpty
  }

  // MARK: OPML

  /// Follows every feed in an OPML file that isn't followed already. Answers how many were added.
  @MainActor
  static func importOPML(_ data: Data) async throws -> Int {
    let outlines: [OPML.Outline]
    do { outlines = try OPML.parse(data) } catch { throw StashError.server("That file isn't an OPML subscription list.") }
    return try followAll(outlines.map { FeedToFollow(title: $0.title, feedURL: $0.feedURL, siteURL: $0.siteURL) })
  }

  /// Follows every channel in a Google Takeout subscriptions.csv that isn't followed already.
  /// Answers how many were added.
  @MainActor
  static func importYouTubeTakeout(_ data: Data) async throws -> Int {
    let channels: [YouTubeTakeout.Channel]
    do { channels = try YouTubeTakeout.parse(data) } catch {
      throw StashError.server("That file isn't a YouTube subscriptions list. In Google Takeout it's YouTube and YouTube Music › subscriptions › subscriptions.csv.")
    }
    return try followAll(channels.map { FeedToFollow(youTubeChannel: $0.id, title: $0.title) })
  }

  /// Follows each feed not followed already (a stopped one starts again), then fetches the new
  /// ones straight away. Answers how many were added.
  @MainActor
  static func followAll(_ feeds: [FeedToFollow]) throws -> Int {
    let store = StashStore.shared
    let followed = Set(store.subscriptions().filter { $0.status == "ACTIVE" }.compactMap(\.url).map { StableID.subscription(feedURL: $0) })
    var added: Set<String> = []
    for feed in feeds {
      guard let url = try? LinkValidation.url(feed.feedURL) else { continue }
      let id = StableID.subscription(feedURL: url.absoluteString)
      guard !followed.contains(id), !added.contains(id) else { continue }
      if let existing = store.subscription(id) {
        existing.status = "ACTIVE"
        existing.nextAttemptAt = nil
        existing.updatedAt = .now
      } else {
        let subscription = StoredSubscription(id: id, name: feed.title, url: url.absoluteString)
        subscription.siteURL = feed.siteURL
        subscription.icon = feed.icon
        store.context.insert(subscription)
      }
      added.insert(id)
    }
    try store.save()
    LibraryChanges.shared.publish()
    if !added.isEmpty { Task { await FeedFetcher.shared.refresh(only: added) } }
    return added.count
  }

  struct FeedToFollow {
    var title: String
    var feedURL: String
    var siteURL: String?
    var icon: String?
  }

  /// Every followed feed and channel as OPML, grouped by collection.
  @MainActor
  static func exportOPML() -> String {
    let store = StashStore.shared
    let collections = Dictionary(store.collections().map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a })
    let outlines = store.subscriptions()
      .filter { $0.status == "ACTIVE" && $0.type == "RSS" && $0.url != nil }
      .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
      .map { OPML.Outline(title: $0.name, feedURL: $0.url!, siteURL: $0.siteURL, folder: $0.collectionId.flatMap { collections[$0] }) }
    return OPML.write(outlines, title: "Stash subscriptions")
  }
}

extension Feeds.FeedToFollow {
  init(youTubeChannel id: String, title: String, icon: String? = nil) {
    self.init(title: title, feedURL: YouTubeChannel.feedURL(id), siteURL: YouTubeChannel.pageURL(id), icon: icon)
  }
}
