import Foundation
import SwiftData

/// Fetches the feeds you follow on this device and files new posts and videos into the
/// library. One run at a time across the app; up to six feeds at once within a run.
@MainActor
final class FeedFetcher {
  static let shared = FeedFetcher()

  /// Runs on launch and on coming back to the app wait this long after the last run.
  static let staleAfter: TimeInterval = 2 * 60
  static let concurrency = 6
  nonisolated static let userAgent: String = {
    let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
    #if os(macOS)
    let platform = "macOS"
    #else
    let platform = "iOS"
    #endif
    return "Stash/\(version) (\(platform); feed reader)"
  }()

  /// Videos this run found, announced when it finishes (if notifications are on).
  private var foundVideos: [NotificationContent.NewVideo] = []

  private(set) var lastRun: Date?
  private(set) var isRunning = false
  private var current: Task<Summary, Never>?

  struct Summary: Sendable {
    var fetched = 0
    var notModified = 0
    var failed = 0
    var newItems = 0
  }

  /// Fetches if the last run was more than two minutes ago.
  func refreshIfStale() async {
    if let lastRun, Date.now.timeIntervalSince(lastRun) < Self.staleAfter { return }
    await refresh()
  }

  /// Fetches every feed that's due (failing feeds wait out their back-off). With `only`, just
  /// those feeds, whether or not they're backing off: used straight after following one.
  @discardableResult
  func refresh(only ids: Set<String>? = nil) async -> Summary {
    guard !StashStore.inMemory else { return Summary() }
    // One run at a time: wait for one in progress, then run again only for specific feeds,
    // since the run just finished already covered everything else.
    if ids == nil, let current { return await current.value }
    while let current { _ = await current.value }
    let task = Task { await self.run(only: ids) }
    current = task
    isRunning = true
    let summary = await task.value
    current = nil
    isRunning = false
    lastRun = .now
    // Videos waiting for YouTube's made-for-kids, embeddable and length checks, when there's a key.
    Task { await YouTubeVideoChecks.run() }
    LibraryChanges.shared.publish()
    let videos = foundVideos
    foundVideos = []
    if !videos.isEmpty { await Notifier.shared.announce(videos) }
    return summary
  }

  private func run(only ids: Set<String>?) async -> Summary {
    let store = StashStore.shared
    let now = Date.now
    let due = store.subscriptions().filter { subscription in
      guard subscription.type == "RSS", subscription.status == "ACTIVE", subscription.url?.isEmpty == false else { return false }
      if let ids { return ids.contains(subscription.id) }
      return (subscription.nextAttemptAt ?? .distantPast) <= now
    }
    let requests = due.compactMap { subscription -> FeedRequest? in
      guard let text = subscription.url, let url = URL(string: text) else { return nil }
      return FeedRequest(id: subscription.id, url: url, etag: subscription.etag, lastModified: subscription.lastModified)
    }
    var summary = Summary()
    await withTaskGroup(of: (FeedRequest, FeedResponse).self) { group in
      var pending = requests[...]
      func addNext() {
        guard let request = pending.popFirst() else { return }
        group.addTask { (request, await FeedNetwork.fetch(request)) }
      }
      for _ in 0..<Self.concurrency { addNext() }
      for await (request, response) in group {
        apply(response, to: request, summary: &summary)
        addNext()
      }
    }
    do { try store.save() } catch { print("Stash feeds: couldn't save: \(error)") }
    print("Stash feeds: \(requests.count) checked, \(summary.fetched) changed, \(summary.notModified) unchanged (304), \(summary.failed) failed, \(summary.newItems) new items")
    return summary
  }

  // MARK: Applying a response

  private func apply(_ response: FeedResponse, to request: FeedRequest, summary: inout Summary) {
    guard let subscription = StashStore.shared.subscription(request.id) else { return }
    #if DEBUG
    switch response {
    case .notModified: print("Stash feeds:   \(subscription.name): 304 not modified")
    case .feed where request.etag != nil || request.lastModified != nil:
      print("Stash feeds:   \(subscription.name): changed since \(request.etag ?? "-") / \(request.lastModified ?? "-")")
    case let .failed(message): print("Stash feeds:   \(subscription.name): failed, \(message)")
    case let .feed(feed, _, _, moved): print("Stash feeds:   \(subscription.name): \(feed.entries.count) entries\(moved.map { ", moved to \($0)" } ?? "")")
    }
    #endif
    let now = Date.now
    switch response {
    case .notModified:
      summary.notModified += 1
      succeeded(subscription, at: now)
    case let .failed(message):
      summary.failed += 1
      subscription.failureCount += 1
      subscription.lastError = message
      // 15 minutes, doubling each time, up to a day.
      let wait = min(15 * 60 * pow(2, Double(subscription.failureCount - 1)), 24 * 60 * 60)
      subscription.nextAttemptAt = now.addingTimeInterval(wait)
      subscription.updatedAt = now
    case let .feed(feed, etag, lastModified, movedTo):
      summary.fetched += 1
      if let movedTo { move(subscription, to: movedTo.absoluteString) }
      subscription.etag = etag
      subscription.lastModified = lastModified
      fillDetails(subscription, from: feed)
      summary.newItems += ingest(feed, for: subscription)
      succeeded(subscription, at: now)
    }
  }

  private func succeeded(_ subscription: StoredSubscription, at now: Date) {
    subscription.failureCount = 0
    subscription.nextAttemptAt = nil
    subscription.lastError = nil
    subscription.lastFetchedAt = now
    subscription.updatedAt = now
  }

  /// A feed that moved for good: its new address, with its posts following it.
  private func move(_ subscription: StoredSubscription, to address: String) {
    guard let old = subscription.url, old != address else { return }
    subscription.url = address
    for item in StashStore.shared.items() where item.subscriptionKey == old {
      item.subscriptionKey = address
      item.touch()
    }
  }

  private func fillDetails(_ subscription: StoredSubscription, from feed: ParsedFeed) {
    if let title = feed.title, subscription.name.isEmpty || subscription.name == subscription.url || subscription.name.hasPrefix("YouTube channel ") {
      subscription.name = title
    }
    if subscription.siteURL == nil { subscription.siteURL = feed.siteURL?.absoluteString }
    if subscription.icon == nil {
      subscription.icon = feed.iconURL?.absoluteString
        ?? feed.siteURL.flatMap { URL(string: "/favicon.ico", relativeTo: $0)?.absoluteString }
    }
  }

  /// Files a feed's entries. New ones go to Following; ones already in the library only have
  /// missing details filled in, so what you've done with them (seen, read, saved, archived)
  /// stays as it is. Answers how many were new.
  func ingest(_ feed: ParsedFeed, for subscription: StoredSubscription) -> Int {
    let store = StashStore.shared
    guard let key = subscription.url else { return 0 }
    let siteName = subscription.name.isEmpty ? feed.title : subscription.name
    var added = 0
    var seen: Set<String> = []
    let fetchedBefore = subscription.lastFetchedAt != nil
    for entry in feed.entries {
      guard let link = entry.link else { continue }
      if subscription.hideShortVideos && entry.isShort { continue }
      // Videos come from YouTube channel feeds. A blog post that links to a video stays a
      // post (in Feeds, not Watch), though it shares the video's id.
      let isVideo = entry.videoID != nil
      let address = isVideo ? YouTubeLink.canonical(link.absoluteString) : link.absoluteString
      let id = StableID.item(url: address)
      guard seen.insert(id).inserted else { continue }
      let summary = FeedParser.plainText(entry.summary).map { String($0.prefix(600)) }
      let published = entry.published ?? entry.updated
      let item: StoredItem
      if let existing = store.item(id) {
        item = existing
        var changed = false
        func fill<T>(_ path: ReferenceWritableKeyPath<StoredItem, T?>, _ value: T?) {
          if item[keyPath: path] == nil, let value { item[keyPath: path] = value; changed = true }
        }
        fill(\.subscriptionKey, key)
        fill(\.author, entry.author)
        fill(\.siteName, siteName)
        fill(\.siteIcon, subscription.icon)
        fill(\.image, entry.imageURL?.absoluteString)
        fill(\.summary, summary)
        fill(\.publishedAt, published)
        fill(\.content, entry.contentHTML)
        // A link saved before its page was fetched gets the feed's title and content.
        if item.state == "PROCESSING", let content = entry.contentHTML, !content.isEmpty {
          item.content = item.content ?? content
          if let title = entry.title { item.title = title }
          item.state = "SUCCEEDED"
          changed = true
        }
        // A post filed as a video by an earlier build goes back to Feeds.
        if !isVideo, item.kind == "video", item.subscriptionKey == key, item.folder == "following" {
          item.kind = "article"
          changed = true
        }
        if changed { item.touch() }
        continue
      }
      item = StoredItem(id: id, url: address)
      item.originalURL = link.absoluteString
      item.folder = "following"
      item.kind = isVideo ? "video" : "article"
      item.state = "SUCCEEDED"
      item.title = entry.title ?? link.host()?.replacingOccurrences(of: "www.", with: "") ?? address
      item.author = entry.author
      item.siteName = siteName
      item.siteIcon = subscription.icon
      item.image = entry.imageURL?.absoluteString
      item.summary = summary
      item.subscriptionKey = key
      item.publishedAt = published ?? .now
      item.isShort = entry.isShort
      item.content = entry.contentHTML
      if let content = entry.contentHTML {
        item.wordsCount = FeedParser.plainText(content)?.split(separator: " ").count
      }
      store.context.insert(item)
      added += 1
      if isVideo, NotificationContent.shouldAnnounce(published: published, isShort: entry.isShort, channelWasFetchedBefore: fetchedBefore) {
        foundVideos.append(.init(title: item.title, channel: siteName ?? "YouTube", id: id, image: item.image))
      }
    }
    return added
  }
}

// MARK: Network

struct FeedRequest: Sendable {
  let id: String
  let url: URL
  let etag: String?
  let lastModified: String?
}

enum FeedResponse: @unchecked Sendable {
  case notModified
  /// The parsed feed, its validators, and its new address if it moved permanently.
  case feed(ParsedFeed, etag: String?, lastModified: String?, movedTo: URL?)
  case failed(String)
}

/// The network side: a conditional GET with its own session, so the system's HTTP cache never
/// answers in the server's place, and so redirects can be seen.
enum FeedNetwork {
  static let session: URLSession = {
    let configuration = URLSessionConfiguration.ephemeral
    configuration.urlCache = nil
    configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
    configuration.timeoutIntervalForRequest = 20
    configuration.timeoutIntervalForResource = 60
    configuration.httpMaximumConnectionsPerHost = 2
    configuration.waitsForConnectivity = false
    return URLSession(configuration: configuration)
  }()

  static let maxBytes = 10 * 1024 * 1024

  static func fetch(_ request: FeedRequest) async -> FeedResponse {
    var urlRequest = URLRequest(url: request.url)
    urlRequest.setValue(FeedFetcher.userAgent, forHTTPHeaderField: "User-Agent")
    urlRequest.setValue("application/rss+xml, application/atom+xml, application/feed+json, application/json;q=0.9, application/xml;q=0.8, text/xml;q=0.8, */*;q=0.5", forHTTPHeaderField: "Accept")
    if let etag = request.etag { urlRequest.setValue(etag, forHTTPHeaderField: "If-None-Match") }
    if let modified = request.lastModified { urlRequest.setValue(modified, forHTTPHeaderField: "If-Modified-Since") }
    let redirects = RedirectTracker()
    do {
      let (data, response) = try await session.data(for: urlRequest, delegate: redirects)
      guard let http = response as? HTTPURLResponse else { return .failed("No HTTP response") }
      if http.statusCode == 304 { return .notModified }
      guard (200..<300).contains(http.statusCode) else { return .failed("HTTP \(http.statusCode)") }
      guard data.count <= maxBytes else { return .failed("Feed too large") }
      let finalURL = http.url ?? request.url
      do {
        let feed = try FeedParser.parse(data, url: finalURL)
        return .feed(
          feed, etag: http.value(forHTTPHeaderField: "ETag"),
          lastModified: http.value(forHTTPHeaderField: "Last-Modified"),
          movedTo: redirects.permanentTarget)
      } catch {
        return .failed("Not a feed")
      }
    } catch {
      return .failed(error.localizedDescription)
    }
  }

  /// Downloads a page or feed for following: the body, the final address and its type.
  static func download(_ url: URL) async throws -> (Data, URL, String?) {
    var request = URLRequest(url: url)
    request.setValue(FeedFetcher.userAgent, forHTTPHeaderField: "User-Agent")
    let (data, response) = try await session.data(for: request)
    guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
      throw StashError.server("That address didn't load.")
    }
    guard data.count <= maxBytes else { throw StashError.server("That page is too large.") }
    return (data, http.url ?? url, http.value(forHTTPHeaderField: "Content-Type"))
  }
}

/// Notes where a request was redirected, and whether every hop was permanent (301 or 308):
/// only then does the feed's stored address change.
private final class RedirectTracker: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
  private let lock = NSLock()
  private var target: URL?
  private var allPermanent = true

  var permanentTarget: URL? {
    lock.lock(); defer { lock.unlock() }
    return allPermanent ? target : nil
  }

  func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest) async -> URLRequest? {
    lock.withLock {
      if ![301, 308].contains(response.statusCode) { allPermanent = false }
      target = request.url
    }
    return request
  }

}
