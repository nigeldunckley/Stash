import Foundation

@main
enum DiscoverRegression {
  static func check(_ condition: Bool, _ message: String) {
    if !condition { print("FAIL: \(message)"); exit(1) }
  }

  static func main() throws {
    check(SuggestionRanking.host("https://www.Example.com/a") == "example.com", "host drops www and case")
    check(SuggestionRanking.isSkipped("m.youtube.com") && !SuggestionRanking.isSkipped("notyoutube.com"), "skipped hosts match whole labels")

    let articles = [
      "https://blog.one/a", "https://blog.one/b", "https://www.blog.one/c",
      "https://two.example/a", "https://two.example/b",
      "https://once.example/a",
      "https://followed.example/a", "https://followed.example/b",
      "https://no.example/a", "https://no.example/b",
      "https://youtube.com/watch?v=1", "https://youtube.com/watch?v=2",
    ]
    let found = SuggestionRanking.candidates(articles: articles, followed: ["followed.example"], excluded: ["no.example"])
    check(found.map(\.host) == ["blog.one", "two.example"], "candidates: \(found.map(\.host))")
    check(found[0].count == 3 && found[0].sample == "https://blog.one/a" && found[0].siteURL == "https://blog.one/", "candidate details")

    check(abs(SuggestionRanking.score(count: 2) - 0.45) < 0.0001, "two articles score 0.45")
    check(SuggestionRanking.score(count: 9) == 0.8, "score tops out at 0.8")

    let day: TimeInterval = 86_400
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    let weekly = SuggestionRanking.postsPerWeek([now, now - 7 * day, now - 14 * day])
    check(weekly != nil && abs(weekly! - 1) < 0.0001, "weekly cadence \(String(describing: weekly))")
    check(SuggestionRanking.postsPerWeek([now]) == nil, "one post has no cadence")

    var record = SuggestionRecord(host: "blog.one", siteURL: "https://blog.one/", count: 3)
    check(record.needsFeed(now: now), "a new site needs its feed found")
    record.failedAt = now - 2 * day
    check(!record.needsFeed(now: now), "a recent failure waits")
    check(record.needsFeed(now: now + 6 * day), "an old failure is tried again")
    record.feedURL = "https://blog.one/feed"
    check(!record.needsFeed(now: now + 30 * day), "a found feed is kept")

    var state = SuggestionState(enabled: true)
    state.records["blog.one"] = record
    let encoder = JSONEncoder()
    encoder.dateEncodingStrategy = .iso8601
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .iso8601
    let again = try decoder.decode(SuggestionState.self, from: encoder.encode(state))
    check(again == state, "state survives encoding")
    print("PASS discover")
  }
}
