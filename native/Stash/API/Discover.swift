import Foundation

/// A feed Stash suggests from what you read.
struct FeedSuggestion: Decodable, Identifiable, Hashable {
  let id: String
  let siteUrl: String
  let feedUrl: String?
  /// "rss", or "youtube" for a channel.
  let kind: String
  let title: String
  let description: String?
  let icon: String?
  let author: String?
  let postsPerWeek: Double?
  let lastPostAt: Date?
  let score: Double
  let reasons: [Reason]
  let latest: [Post]
  let status: String
  let subscriptionId: String?
  let trialEndsAt: Date?

  struct Reason: Decodable, Hashable {
    /// link, blogroll, save, writer, neighbour, similar or starter.
    let kind: String
    let guide: String
    let guideName: String
    let count: Int
    let title: String?
  }

  struct Post: Decodable, Hashable {
    let title: String
    let url: String
    let image: String?
    let summary: String?
    let publishedAt: Date?
    let minutes: Double?
  }

  var isChannel: Bool { kind == "youtube" }
  var isStarter: Bool { reasons.first?.kind == "starter" }
  var iconURL: URL? { icon.flatMap(URL.init(string:)) }
  var host: String { URL(string: siteUrl)?.host()?.replacingOccurrences(of: "www.", with: "") ?? siteUrl }

  /// Why it's here, in a few words.
  var why: String {
    guard let reason = reasons.first else { return "From what you read" }
    let times = reason.count == 1 ? "once" : reason.count == 2 ? "twice" : "\(reason.count)×"
    switch reason.kind {
    case "link": return "Linked \(times) by \(reason.guideName)"
    case "blogroll": return "In \(reason.guideName)’s blogroll"
    case "save": return reason.count > 1 ? "You saved \(reason.count) articles from this feed" : "You saved an article from this feed"
    case "writer": return "Articles by \(reason.guideName), whose work you have read"
    case "neighbour": return "Links to the same places as \(reason.guideName)"
    case "similar": return "Similar to \(reason.guideName)"
    case "starter": return reason.title.map { "A starting point · \($0)" } ?? "A starting point"
    default: return "From what you read"
    }
  }

  /// How often it posts.
  var cadence: String? {
    guard let perWeek = postsPerWeek, perWeek > 0 else { return nil }
    if perWeek >= 1 { return "≈ \(Int(perWeek.rounded())) / week" }
    let perMonth = perWeek * 4.3
    if perMonth >= 1 { return "≈ \(Int(perMonth.rounded())) / month" }
    return "Now and then"
  }

  var matchPercent: Int { Int((min(1, score / 0.8) * 100).rounded()) }

  var trialDaysLeft: Int? {
    guard let trialEndsAt else { return nil }
    return max(0, Int((trialEndsAt.timeIntervalSinceNow / 86_400).rounded(.up)))
  }
}

/// Feed suggestions, worked out on this device from the articles you keep: sites you've saved or
/// read from more than once and don't follow, each with its feed found through the site. What
/// you do with them (try, follow, turn down) is remembered in one setting that syncs.
enum Discover {
  struct Suggestions {
    var suggestions: [FeedSuggestion]
    var enabled: Bool
    var builtAt: Date?
  }

  private static let key = "discover"
  /// How many sites to look up a feed for each time Discover opens.
  private static let lookupsPerVisit = 4

  // MARK: Reading

  @MainActor
  static func suggestions() async throws -> Suggestions {
    var state = load()
    guard state.enabled else { return Suggestions(suggestions: [], enabled: false, builtAt: nil) }
    refreshCandidates(&state)
    let hosts = lookups(in: state)
    var outcomes: [(String, Lookup)] = []
    for host in hosts { outcomes.append((host, await resolve(state.records[host]))) }
    // Looking up feeds takes a while, and you may have followed or dismissed something meanwhile:
    // put the results into what's stored now, not into the copy read before.
    state = load()
    for (host, outcome) in outcomes {
      guard var record = state.records[host], record.status == "NEW" else { continue }
      switch outcome {
      case .failed: record.failedAt = .now
      case .followedAlready: state.records[host] = nil; continue
      case let .found(found):
        record.feedURL = found.feedURL; record.title = found.title; record.icon = found.icon
        record.resolvedAt = found.resolvedAt; record.postsPerWeek = found.postsPerWeek
        record.lastPostAt = found.lastPostAt; record.latest = found.latest
      }
      state.records[host] = record
    }
    state.builtAt = .now
    try save(state)
    return Suggestions(suggestions: shown(state), enabled: true, builtAt: state.builtAt)
  }

  /// How many new suggestions are waiting, for the sidebar's "11 new". Uses what's been found
  /// already; it doesn't go to the network.
  @MainActor
  static func newCount() async throws -> Int {
    var state = load()
    guard state.enabled else { return 0 }
    refreshCandidates(&state)
    return state.records.values.filter { $0.status == "NEW" && $0.feedURL != nil }.count
  }

  @MainActor
  static func dismissed() async throws -> [FeedSuggestion] {
    load().records.values.filter { $0.status == "DISMISSED" && $0.feedURL != nil }.map(suggestion)
  }

  @MainActor
  static func setEnabled(_ enabled: Bool) async throws {
    var state = load()
    state.enabled = enabled
    try save(state)
  }

  // MARK: Acting

  @MainActor
  static func follow(_ suggestion: FeedSuggestion) async throws {
    try await act(suggestion) { record in
      try add(record)
      record.status = "FOLLOWING"
      record.trialEndsAt = nil
    }
  }

  @MainActor
  static func tryForAWeek(_ suggestion: FeedSuggestion) async throws {
    try await act(suggestion) { record in
      try add(record)
      record.status = "TRIAL"
      record.trialEndsAt = Date.now.addingTimeInterval(SuggestionRanking.trialLength)
    }
  }

  @MainActor
  static func drop(_ suggestion: FeedSuggestion) async throws {
    try await act(suggestion) { record in
      if let feed = record.feedURL { try Feeds.unfollow(StableID.subscription(feedURL: feed)) }
      record.status = "DISMISSED"
      record.trialEndsAt = nil
    }
  }

  @MainActor
  static func dismiss(_ suggestion: FeedSuggestion) async throws {
    try await act(suggestion) { $0.status = "DISMISSED" }
  }

  @MainActor
  static func restore(_ suggestion: FeedSuggestion) async throws {
    try await act(suggestion) { $0.status = "NEW" }
  }

  @MainActor
  private static func act(_ suggestion: FeedSuggestion, _ change: (inout SuggestionRecord) throws -> Void) async throws {
    var state = load()
    guard var record = state.records[suggestion.id] else { return }
    try change(&record)
    state.records[suggestion.id] = record
    try save(state)
  }

  @MainActor
  private static func add(_ record: SuggestionRecord) throws {
    guard let feed = record.feedURL else { throw StashError.server("Stash hasn't found this site's feed.") }
    _ = try Feeds.followAll([Feeds.FeedToFollow(title: record.title ?? record.host, feedURL: feed, siteURL: record.siteURL, icon: record.icon)])
  }

  // MARK: Working out suggestions

  /// Brings the remembered sites in line with the library: counts updated, sites you now follow
  /// or no longer keep articles from dropped, new ones added.
  @MainActor
  private static func refreshCandidates(_ state: inout SuggestionState) {
    let store = StashStore.shared
    let subscriptions = store.subscriptions().filter { $0.status == "ACTIVE" }
    var followed: Set<String> = []
    for subscription in subscriptions {
      for address in [subscription.siteURL, subscription.url] {
        if let address, let host = SuggestionRanking.host(address) { followed.insert(host) }
      }
    }
    // Articles you chose to keep (saved, archived) or opened from a feed, not unread feed posts.
    let articles = store.items()
      .filter { $0.kind != "video" && $0.state != "DELETED" && ($0.folder != "following" || $0.readAt != nil) }
      .map { $0.originalURL ?? $0.url }
    let turnedDown = Set(state.records.values.filter { $0.status != "NEW" }.map(\.host))
    let found = SuggestionRanking.candidates(articles: articles, followed: followed, excluded: turnedDown)
    var current: Set<String> = []
    for candidate in found {
      current.insert(candidate.host)
      if var record = state.records[candidate.host] {
        record.count = candidate.count
        state.records[candidate.host] = record
      } else {
        state.records[candidate.host] = SuggestionRecord(host: candidate.host, siteURL: candidate.siteURL, count: candidate.count, sample: candidate.sample)
      }
    }
    // A new suggestion that's gone stale (followed another way, or fewer articles) is forgotten.
    for (host, record) in state.records where record.status == "NEW" && !current.contains(host) {
      state.records[host] = nil
    }
    // A followed site you've since stopped following is no longer being tried.
    for (host, record) in state.records where record.status == "TRIAL" || record.status == "FOLLOWING" {
      if let feed = record.feedURL, store.subscription(StableID.subscription(feedURL: feed))?.status != "ACTIVE" {
        state.records[host]?.status = "DISMISSED"
      }
    }
  }

  private static func lookups(in state: SuggestionState) -> [String] {
    state.records.values
      .filter { $0.status == "NEW" && $0.needsFeed() }
      .sorted { $0.count != $1.count ? $0.count > $1.count : $0.host < $1.host }
      .prefix(lookupsPerVisit).map(\.host)
  }

  private enum Lookup {
    case found(SuggestionRecord)
    case failed
    case followedAlready
  }

  /// Finds a site's feed from one of its articles, then from its front page.
  @MainActor
  private static func resolve(_ start: SuggestionRecord?) async -> Lookup {
    guard var record = start else { return .failed }
    var found: Feeds.Found?
    for address in [record.sample, record.siteURL] {
      guard let url = URL(string: address) else { continue }
      if let result = try? await Feeds.find(url) { found = result; break }
    }
    guard let found else { return .failed }
    // A feed that turns out to be one you follow already isn't a suggestion.
    if StashStore.shared.subscription(StableID.subscription(feedURL: found.feedURL.absoluteString))?.status == "ACTIVE" {
      return .followedAlready
    }
    let entries = found.feed.entries
    record.feedURL = found.feedURL.absoluteString
    record.title = found.feed.title ?? record.host
    record.icon = found.icon?.absoluteString
    record.resolvedAt = .now
    let dates = entries.compactMap { $0.published ?? $0.updated }
    record.postsPerWeek = SuggestionRanking.postsPerWeek(dates)
    record.lastPostAt = dates.max()
    record.latest = entries.prefix(3).compactMap { entry in
      guard let link = entry.link, let title = entry.title, !title.isEmpty else { return nil }
      return SuggestionRecord.Post(
        title: title, url: link.absoluteString, image: entry.imageURL?.absoluteString,
        summary: FeedParser.plainText(entry.summary).map { String($0.prefix(240)) }, publishedAt: entry.published ?? entry.updated)
    }
    return .found(record)
  }

  /// What Discover shows: the new ones, the ones being tried and the ones followed from here.
  private static func shown(_ state: SuggestionState) -> [FeedSuggestion] {
    state.records.values
      .filter { $0.status != "DISMISSED" && $0.feedURL != nil }
      .map(suggestion)
      .sorted { $0.score > $1.score }
  }

  private static func suggestion(_ record: SuggestionRecord) -> FeedSuggestion {
    FeedSuggestion(
      id: record.host, siteUrl: record.siteURL, feedUrl: record.feedURL, kind: "rss", title: record.title ?? record.host,
      description: record.about, icon: record.icon, author: nil, postsPerWeek: record.postsPerWeek, lastPostAt: record.lastPostAt,
      score: SuggestionRanking.score(count: record.count),
      reasons: [.init(kind: "save", guide: record.host, guideName: record.host, count: record.count, title: nil)],
      latest: record.latest.map { .init(title: $0.title, url: $0.url, image: $0.image, summary: $0.summary, publishedAt: $0.publishedAt, minutes: nil) },
      status: record.status, subscriptionId: record.feedURL.map { StableID.subscription(feedURL: $0) }, trialEndsAt: record.trialEndsAt)
  }

  // MARK: Storage

  private static let encoder: JSONEncoder = {
    let encoder = JSONEncoder()
    encoder.dateEncodingStrategy = .iso8601
    return encoder
  }()

  private static let decoder: JSONDecoder = {
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .iso8601
    return decoder
  }()

  @MainActor
  private static func load() -> SuggestionState {
    guard let object = StashStore.shared.setting(key),
          let data = try? JSONSerialization.data(withJSONObject: object),
          let state = try? decoder.decode(SuggestionState.self, from: data) else { return SuggestionState() }
    return state
  }

  @MainActor
  private static func save(_ state: SuggestionState) throws {
    let object = try JSONSerialization.jsonObject(with: encoder.encode(state))
    try StashStore.shared.setSetting(key, object)
  }
}

extension Discover {
  /// "Someone new" in The Edition: the strongest suggestions with a story to show, one of them a
  /// writer you keep finishing when there is one. Channels and starting points stay on Discover.
  static func someoneNew(_ suggestions: [FeedSuggestion], count: Int = 2) -> [FeedSuggestion] {
    let ranked = suggestions
      .filter { $0.status == "NEW" && $0.feedUrl != nil && !($0.latest.first?.title.isEmpty ?? true)
        && !$0.isChannel && !$0.isStarter && $0.score >= 0.45 }
      .sorted { $0.score > $1.score }
    var picks = Array(ranked.prefix(count))
    if let writer = ranked.first(where: { $0.reasons.first?.kind == "writer" }),
       !picks.contains(writer), picks.count == count {
      picks[count - 1] = writer
    }
    return picks
  }

  /// Trials whose week is up and haven't been answered yet, oldest first.
  static func verdictsDue(_ suggestions: [FeedSuggestion], now: Date = .now) -> [FeedSuggestion] {
    suggestions
      .filter { suggestion in
        guard suggestion.status == "TRIAL", let end = suggestion.trialEndsAt else { return false }
        let ended = now.timeIntervalSince(end)
        return ended >= -43_200 && ended < 7 * 86_400
      }
      .sorted { ($0.trialEndsAt ?? .now) < ($1.trialEndsAt ?? .now) }
  }
}
