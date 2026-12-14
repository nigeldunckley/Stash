import Foundation

/// A feed Stash suggests from what you read. The server builds these each night.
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

/// Feed suggestions were built each night on the server from what you read. They come back
/// once suggestions can be worked out on the device; until then Discover says so.
enum Discover {
  struct Suggestions {
    var suggestions: [FeedSuggestion]
    var enabled: Bool
    var builtAt: Date?
  }

  static let paused = StashError.paused("Feed suggestions")

  static func suggestions() async throws -> Suggestions { throw paused }

  /// How many new suggestions are waiting, for the sidebar's "11 new".
  static func newCount() async throws -> Int { 0 }

  static func dismissed() async throws -> [FeedSuggestion] { [] }

  static func follow(_ suggestion: FeedSuggestion) async throws { throw paused }
  static func tryForAWeek(_ suggestion: FeedSuggestion) async throws { throw paused }
  static func drop(_ suggestion: FeedSuggestion) async throws { throw paused }
  static func dismiss(_ suggestion: FeedSuggestion) async throws { throw paused }
  static func restore(_ suggestion: FeedSuggestion) async throws { throw paused }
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

  static func setEnabled(_ enabled: Bool) async throws { throw paused }
}
