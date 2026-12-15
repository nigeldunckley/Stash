import Foundation

/// Working out which sites to suggest: the ones you save or read from several times without
/// following. Pure, so it is tested on its own; `Discover` does the library and network parts.
enum SuggestionRanking {
  /// Sites that are everywhere and aren't something to follow as a feed.
  static let skipped: Set<String> = [
    "youtube.com", "youtu.be", "twitter.com", "x.com", "reddit.com", "github.com", "facebook.com",
    "instagram.com", "linkedin.com", "google.com", "wikipedia.org", "news.ycombinator.com", "t.co",
    "apple.com", "amazon.com", "archive.org", "docs.google.com", "drive.google.com",
  ]

  /// How many saved or read articles a site needs before it's suggested.
  static let minimumArticles = 2

  struct Candidate: Equatable {
    var host: String
    var siteURL: String
    /// An article from the site, where its feed is looked for first.
    var sample: String
    var count: Int
  }

  /// A web address's host without "www.", lower-cased.
  static func host(_ address: String) -> String? {
    guard let host = URL(string: address)?.host(), !host.isEmpty else { return nil }
    let lower = host.lowercased()
    return lower.hasPrefix("www.") ? String(lower.dropFirst(4)) : lower
  }

  static func isSkipped(_ host: String) -> Bool {
    skipped.contains { host == $0 || host.hasSuffix("." + $0) }
  }

  /// Sites you've kept articles from (`articles` are their addresses, one per article) that you
  /// don't follow and haven't turned down, the most-kept first.
  static func candidates(articles: [String], followed: Set<String>, excluded: Set<String>) -> [Candidate] {
    var counts: [String: (count: Int, sample: String)] = [:]
    for address in articles {
      guard let host = host(address), !isSkipped(host), !followed.contains(host), !excluded.contains(host) else { continue }
      let seen = counts[host]
      counts[host] = ((seen?.count ?? 0) + 1, seen?.sample ?? address)
    }
    return counts
      .filter { $0.value.count >= minimumArticles }
      .map { Candidate(host: $0.key, siteURL: "https://\($0.key)/", sample: $0.value.sample, count: $0.value.count) }
      .sorted { $0.count != $1.count ? $0.count > $1.count : $0.host < $1.host }
  }

  /// 0.45 for a site you've kept twice, up to 0.8 for five or more.
  static func score(count: Int) -> Double {
    min(0.8, 0.15 + 0.15 * Double(count))
  }

  /// How often a feed posts, from its recent posts' dates.
  static func postsPerWeek(_ dates: [Date]) -> Double? {
    guard dates.count >= 2, let first = dates.min(), let last = dates.max() else { return nil }
    let weeks = max(last.timeIntervalSince(first) / (7 * 86_400), 1.0 / 7)
    return Double(dates.count - 1) / weeks
  }

  static let trialLength: TimeInterval = 7 * 86_400
}

/// What's remembered about one suggested site: what was found, and what you did with it.
struct SuggestionRecord: Codable, Equatable {
  var host: String
  var siteURL: String
  var count: Int
  /// An article from the site, where its feed is looked for first.
  var sample = ""
  /// "NEW", "TRIAL", "FOLLOWING" or "DISMISSED".
  var status = "NEW"
  var feedURL: String?
  var title: String?
  var about: String?
  var icon: String?
  var postsPerWeek: Double?
  var lastPostAt: Date?
  var latest: [Post] = []
  var trialEndsAt: Date?
  var resolvedAt: Date?
  var failedAt: Date?

  struct Post: Codable, Equatable {
    var title: String
    var url: String
    var image: String?
    var summary: String?
    var publishedAt: Date?
  }

  /// Whether to look for this site's feed (again): never tried, or a failure over a week old.
  func needsFeed(now: Date = .now) -> Bool {
    guard feedURL == nil else { return false }
    guard let failedAt else { return true }
    return now.timeIntervalSince(failedAt) > 7 * 86_400
  }
}

/// Everything Discover keeps, as one setting.
struct SuggestionState: Codable, Equatable {
  var enabled = false
  var builtAt: Date?
  var records: [String: SuggestionRecord] = [:]
}
