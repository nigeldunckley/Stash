import Foundation

/// A Watch collection, such as Tech or Motorsport. Each one is a label that
/// channels (and single videos) are filed under.
struct WatchCollection: Identifiable, Hashable {
  let id: String
  let name: String
  let color: String
}

struct Chapter: Hashable {
  let start: Double
  let title: String
}

/// Watch's calls and helpers, matching the web app's lib/youtube.ts and lib/watch.
enum Watch {
  // MARK: Videos

  /// The YouTube id in a watch, short, embed or youtu.be link.
  static func videoID(_ item: LibraryItem) -> String? {
    URL(string: item.originalArticleUrl ?? item.url).flatMap(YouTubeLink.videoID)
  }

  static func isVideo(_ item: LibraryItem) -> Bool {
    item.pageType == "VIDEO" || videoID(item) != nil
  }

  /// The video job stores a video's length as a word count at 3.92 words a second.
  static func duration(_ item: LibraryItem) -> Double? {
    guard let words = item.wordsCount, words > 0 else { return nil }
    return (Double(words) / 3.92).rounded()
  }

  /// Where to start: where you left off, unless that was the very end.
  @MainActor static func startTime(_ item: LibraryItem) -> Double {
    let at = Double(positions[item.id] ?? item.readingProgressAnchorIndex ?? 0)
    if let length = duration(item), at > length - 15 { return 0 }
    return at
  }

  /// Positions reached this session, so reopening a video picks up there straight away.
  @MainActor static var positions: [String: Int] = [:]

  /// 754 -> "12:34", 3723 -> "1:02:03".
  static func timecode(_ seconds: Double) -> String {
    let whole = max(0, Int(seconds))
    let h = whole / 3600, m = (whole % 3600) / 60, s = whole % 60
    return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
  }

  /// Chapters from description lines starting with a timecode, using YouTube's rule:
  /// at least three, in order, starting at 0:00.
  static func chapters(_ description: String?) -> [Chapter] {
    guard let description else { return [] }
    let pattern = #/^\(?((?:\d{1,2}:)?\d{1,2}:\d{2})\)?\s*[-–—:|·.]?\s*(.+)$/#
    var chapters: [Chapter] = []
    for line in description.split(separator: "\n") {
      guard let match = line.trimmingCharacters(in: .whitespaces).wholeMatch(of: pattern) else { continue }
      let start = match.1.split(separator: ":").reduce(0.0) { $0 * 60 + (Double($1) ?? 0) }
      if let previous = chapters.last, start <= previous.start { continue }
      chapters.append(Chapter(start: start, title: String(match.2).trimmingCharacters(in: .whitespaces)))
    }
    return chapters.count >= 3 && chapters.first?.start == 0 ? chapters : []
  }

  // MARK: Library

  /// Videos you're part way through, most recent first.
  @MainActor
  static func continueWatching() async -> [LibraryItem] {
    (try? await Library.search("use:folders type:video is:reading sort:updated-desc", first: 6).items) ?? []
  }

  /// How many unseen videos each channel has, keyed by the channel's feed address.
  @MainActor
  static func unseenByChannel() async -> [String: Int] {
    let items = (try? await Library.search("in:following use:folders type:video -is:seen", first: 100).items) ?? []
    return items.reduce(into: [:]) { counts, item in
      if let channel = item.subscription { counts[channel, default: 0] += 1 }
    }
  }

  /// The channel behind a typed value: a channel or video link, an @handle or a youtube.com/user
  /// address. A /channel/UC… link (or a channel's feed link) is worked out on the device when
  /// there's no API key; everything else asks YouTube. Nil if it isn't a channel.
  static func lookupChannel(_ value: String) async throws -> ChannelMatch? {
    guard let reference = YouTubeChannel.reference(value) else { return nil }
    if case let .id(id) = reference, !YouTubeAPI.hasKey {
      return ChannelMatch(
        channelId: id, feedUrl: YouTubeChannel.feedURL(id), title: "YouTube channel \(id.suffix(6))",
        handle: nil, avatar: nil, subscribers: nil)
    }
    return try await YouTubeAPI.channel(reference)
  }

  /// "UC…" from youtube.com/channel/UC… or a feed's ?channel_id=UC….
  static func channelID(_ url: URL) -> String? { YouTubeChannel.channelID(url) }

  /// Channels on YouTube whose name matches, best first.
  static func searchChannels(_ query: String) async throws -> [ChannelMatch] {
    try await YouTubeAPI.searchChannels(query)
  }

  /// The channels a typed value could mean: the one behind a link or @handle, or a search for a
  /// name. When there are none, or YouTube can't be asked, the error says so in plain words.
  static func channels(for input: AddInput) async throws -> [ChannelMatch] {
    do {
      switch input {
      case .empty: return []
      case .video(let value), .channel(let value), .page(let value):
        guard let channel = try await lookupChannel(value) else {
          throw StashError.server("No YouTube channel at that address. Try the channel's @handle.")
        }
        return [channel]
      case .words(let value):
        let channels = try await searchChannels(value)
        guard !channels.isEmpty else { throw StashError.server("No channels called “\(value)”.") }
        return channels
      }
    } catch let error where error is YouTubeFailure || error is StashError {
      throw error
    } catch {
      throw StashError.server("Couldn't reach YouTube. Try again in a moment.")
    }
  }

  /// Follows every channel you subscribe to on YouTube that isn't followed already. Following
  /// here never changes YouTube. Answers how many were added.
  @MainActor
  static func importSubscriptions(token: String) async throws -> Int {
    let subscriptions = try await YouTubeAPI.subscriptions(token: token)
    return try Feeds.followAll(subscriptions.compactMap { (subscription) -> Feeds.FeedToFollow? in
      guard let id = subscription.snippet.resourceId.channelId, YouTubeChannel.isChannelID(id) else { return nil }
      return Feeds.FeedToFollow(
        youTubeChannel: id, title: subscription.snippet.title,
        icon: YouTubeResources.thumbnail(subscription.snippet.thumbnails))
    })
  }

  /// Follows a channel's feed. Following the same feed twice (or on two devices) makes one
  /// subscription, because its id comes from the feed address.
  @MainActor
  static func follow(_ channel: ChannelMatch) async throws {
    let store = StashStore.shared
    let id = StableID.subscription(feedURL: channel.feedUrl)
    if let existing = store.subscription(id) {
      existing.status = "ACTIVE"
      existing.updatedAt = .now
    } else {
      let subscription = StoredSubscription(id: id, name: channel.title, url: channel.feedUrl)
      subscription.icon = channel.avatar
      store.context.insert(subscription)
    }
    try store.save()
    LibraryChanges.shared.publish()
    // Bring in its videos straight away, not at the next scheduled run.
    Task { await FeedFetcher.shared.refresh(only: [id]) }
  }

  /// Changes a channel's collection (an empty id takes it out of one) or whether it brings in Shorts.
  @MainActor
  static func updateChannel(_ id: String, collectionId: String? = nil, hideShortVideos: Bool? = nil) async throws {
    let store = StashStore.shared
    guard let subscription = store.subscription(id) else { throw StashError.server("Couldn't find that channel.") }
    if let collectionId { subscription.collectionId = collectionId.isEmpty ? nil : collectionId }
    if let hideShortVideos { subscription.hideShortVideos = hideShortVideos }
    subscription.updatedAt = .now
    try store.save()
    LibraryChanges.shared.publish()
  }

  /// Stops following. Videos you haven't looked at go; saved, started or archived ones stay.
  @MainActor
  static func unfollow(_ channel: Subscription) async throws {
    try Feeds.unfollow(channel.id)
  }

  /// Remembers how far in you got: seconds in the anchor index, share watched as progress.
  @MainActor
  static func savePosition(_ id: String, seconds: Double, duration: Double) async throws {
    guard keepsHistory(id) else { return }
    let percent = duration > 0 ? seconds / duration * 100 : 0
    try await Library.setProgress(id, percent: min(100, max(0, percent.rounded())), anchor: max(0, Int(seconds)))
  }

  @MainActor
  static func markWatched(_ id: String, _ watched: Bool = true) async throws {
    guard keepsHistory(id) else { return }
    try await Library.setProgress(id, percent: watched ? 100 : 0, anchor: 0)
  }

  /// No watch history for a video made for kids. Checked against the store at each write, so a
  /// video found to be made for kids while it plays stops being tracked straight away.
  @MainActor
  static func keepsHistory(_ id: String) -> Bool {
    StashStore.shared.item(id)?.youtubeMadeForKids != true
  }

  /// Watch's settings kept in sync: the order of Saved videos, Hide Shorts.
  @MainActor
  private static func watchFields() -> [String: Any] {
    StashStore.shared.setting("watch") as? [String: Any] ?? [:]
  }

  /// The pinned order of Saved videos.
  @MainActor
  static func savedOrder() async -> [String] {
    watchFields()["order"] as? [String] ?? []
  }

  /// Pins Saved videos to this order, synced with your other devices. Videos saved later
  /// join the end.
  @MainActor
  static func setSavedOrder(_ ids: [String]) async throws {
    _ = try await Personalization.update("watch") { current in
      var watch = current as? [String: Any] ?? [:]
      watch["order"] = ids
      return watch
    }
  }

  /// Your collections, in their order.
  @MainActor
  static func collections() async throws -> [WatchCollection] {
    var seen = Set<String>()
    return StashStore.shared.collections().filter { seen.insert($0.id).inserted }.map(\.watchCollection)
  }
}
