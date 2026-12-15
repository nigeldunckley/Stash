import Foundation

// The local search language, checked against every query the app's screens send.
private struct Failure: Error, CustomStringConvertible { let description: String }
private func check(_ value: Bool, _ message: String) throws { if !value { throw Failure(description: message) } }

private let now = LibraryQuery.day("2026-12-14")!.addingTimeInterval(12 * 3600)
private func ago(_ days: Double) -> Date { now.addingTimeInterval(-days * 86_400) }

private func record(
  _ id: String, kind: String = "article", folder: String = "inbox", state: String = "SUCCEEDED",
  title: String = "Untitled", subscription: String? = nil, collection: String? = nil,
  channelCollection: String? = nil, short: Bool = false, saved: Double? = 1, published: Double? = 1,
  read: Double? = nil, updated: Double? = 1, seen: Bool = false, progress: Double = 0,
  author: String? = nil, site: String? = nil, description: String? = nil
) -> LibraryRecord {
  LibraryRecord(
    id: id, kind: kind, folder: folder, state: state, title: title, description: description,
    author: author, siteName: site, url: "https://example.com/\(id)", subscriptionKey: subscription,
    collectionId: collection, subscriptionCollectionId: channelCollection, isShort: short,
    savedAt: saved.map(ago), publishedAt: published.map(ago), readAt: read.map(ago),
    updatedAt: updated.map(ago), createdAt: saved.map(ago), seenAt: seen ? ago(0.5) : nil,
    progressPercent: progress
  )
}

private let library: [LibraryRecord] = [
  record("saved-new", title: "A walk along the coast", saved: 1, author: "Ann Writer", site: "Coastal"),
  record("saved-old", title: "The bookshop on the corner", saved: 20),
  record("saved-reading", title: "How the album was recorded", saved: 3, read: 0.2, progress: 35),
  record("saved-done", title: "Finished piece", saved: 4, read: 0.1, progress: 100),
  record("saved-processing", state: "PROCESSING", title: "example.com", saved: 0.1),
  record("archived", state: "ARCHIVED", title: "Old news", saved: 30),
  record("deleted", state: "DELETED", title: "Gone", saved: 2, updated: 1),
  record("deleted-long-ago", state: "DELETED", title: "Long gone", saved: 40, updated: 30),
  record("feed-unseen", folder: "following", title: "Feed post", subscription: "https://example.com/feed", saved: 1, published: 1),
  record("feed-seen", folder: "following", title: "Seen post", subscription: "https://example.com/feed", saved: 2, published: 3, seen: true),
  record("feed-other", folder: "following", title: "Other \"quoted\" feed", subscription: "Name \"with\" quotes", saved: 9, published: 9),
  record("video-saved", kind: "video", title: "Saved video", saved: 5),
  record("video-reading", kind: "video", folder: "following", title: "Half watched", subscription: "https://youtube.com/feeds/chan",
         channelCollection: "11111111-1111-1111-1111-111111111111", saved: 2, published: 2, updated: 0.3, seen: true, progress: 40),
  record("video-unseen", kind: "video", folder: "following", title: "New video", subscription: "https://youtube.com/feeds/chan",
         channelCollection: "11111111-1111-1111-1111-111111111111", saved: 1, published: 0.5),
  record("video-single", kind: "video", folder: "following", title: "Filed single", subscription: "https://youtube.com/feeds/other",
         collection: "11111111-1111-1111-1111-111111111111", saved: 1, published: 0.7),
  record("short", kind: "video", folder: "following", title: "A short", subscription: "https://youtube.com/feeds/chan", short: true, saved: 0.2, published: 0.2),
]

private func ids(_ query: String, first: Int = 100, after: String? = nil) -> [String] {
  LibraryQuery.parse(query).page(library, after: after, first: first, now: now).records.map(\.id)
}

private func expect(_ query: String, _ expected: [String], first: Int = 100) throws {
  let found = ids(query, first: first)
  try check(found == expected, "\(query)\n  expected \(expected)\n  found    \(found)")
}

private func expectSet(_ query: String, _ expected: Set<String>) throws {
  let found = ids(query)
  try check(Set(found) == expected && found.count == expected.count, "\(query)\n  expected \(expected.sorted())\n  found    \(found.sorted())")
}

@main struct LibraryQueryRegression {
  static func main() throws {
    // Saved (SavedView): All, Unread, In progress, Archive, Trash, and search.
    try expect("in:inbox use:folders -type:video", ["saved-processing", "saved-new", "saved-reading", "saved-done", "saved-old"])
    try expect("in:inbox use:folders -type:video is:unread", ["saved-processing", "saved-new", "saved-old"])
    try expect("in:inbox use:folders -type:video is:reading", ["saved-reading"])
    try expect("in:archive use:folders -type:video", ["archived"])
    try expect("in:trash use:folders", ["deleted"])
    try expect("in:trash use:folders gone", ["deleted"])
    try expect("in:inbox use:folders -type:video coast", ["saved-new"])
    try expect("in:inbox use:folders -type:video ann coastal", ["saved-new"])
    try expect("in:inbox use:folders -type:video \"the corner\"", ["saved-old"])
    try expect("in:inbox use:folders -type:video -bookshop", ["saved-processing", "saved-new", "saved-reading", "saved-done"])

    // Finished means 90% of the way through: read, no longer in progress.
    let nearly = record("nearly", progress: 92), started = record("started", progress: 89)
    try check(LibraryQuery.parse("is:read").matches(nearly, now: now), "92% should count as read")
    try check(!LibraryQuery.parse("is:reading").matches(nearly, now: now), "92% shouldn't be in progress")
    try check(LibraryQuery.parse("is:reading").matches(started, now: now), "89% should be in progress")
    try check(!LibraryQuery.parse("is:read").matches(started, now: now), "89% shouldn't count as read")

    // Home and the reader's up next.
    try expect("in:inbox use:folders is:reading -type:video sort:read-desc", ["saved-reading"])
    try expect("in:inbox use:folders -type:video is:reading sort:read-desc", ["saved-reading"])
    try expect("in:inbox use:folders is:unread -type:video sort:saved-desc", ["saved-processing", "saved-new", "saved-old"])
    try expect("in:inbox use:folders -type:video is:unread sort:saved-desc", ["saved-processing", "saved-new", "saved-old"])
    try expect("in:following use:folders -type:video -is:seen sort:published-desc", ["feed-unseen", "feed-other"])
    try expect("in:following use:folders type:video -is:seen sort:published-desc", ["video-unseen", "video-single"])
    try expect("use:folders type:video is:reading sort:updated-desc", ["video-reading"])
    try expect("use:folders coast", ["saved-new"])
    try expect("includes:saved-old", ["saved-old"])
    try expect("includes:saved-old,feed-seen,deleted", ["feed-seen", "saved-old"])
    try expect("in:inbox use:folders sort:saved-desc", ["saved-processing", "saved-new", "saved-reading", "saved-done", "video-saved", "saved-old"])

    // Feeds, with and without a source, and Mark all seen.
    try expect("in:following use:folders -type:video -is:seen sort:published-desc", ["feed-unseen", "feed-other"])
    try expect("in:following use:folders -type:video sort:published-desc", ["feed-unseen", "feed-seen", "feed-other"])
    try expect("in:following use:folders -type:video subscription:\(searchValue("https://example.com/feed")) sort:published-desc", ["feed-unseen", "feed-seen"])
    try expect("in:following use:folders -type:video subscription:\(searchValue("Name \"with\" quotes")) -is:seen sort:published-desc", ["feed-other"])
    try expect("in:following use:folders -type:video -is:seen", ["feed-unseen", "feed-other"])
    try expect("in:following use:folders includes:feed-unseen,video-unseen,saved-new", ["feed-unseen", "video-unseen"])

    // Watch: Saved (oldest first), Latest by channel and collection, counts.
    try expect("in:inbox use:folders type:video sort:saved-asc", ["video-saved"])
    try expect("in:following use:folders type:video -is:seen sort:published-desc", ["video-unseen", "video-single"])
    try expect("in:following use:folders type:video sort:published-desc", ["video-unseen", "video-single", "video-reading"])
    try expect("in:following use:folders type:video subscription:\(searchValue("https://youtube.com/feeds/chan")) -is:seen sort:published-desc", ["video-unseen"])
    try expect("in:following use:folders type:video collection:11111111-1111-1111-1111-111111111111 -is:seen sort:published-desc", ["video-unseen", "video-single"])
    try expect("in:following use:folders type:video collection:11111111-1111-1111-1111-111111111111 sort:published-desc", ["video-unseen", "video-single", "video-reading"])
    try expectSet("in:following use:folders type:video -is:seen", ["video-unseen", "video-single"])
    try expect("in:following use:folders type:video is:short", ["short"])
    try check(LibraryQuery.parse("in:following use:folders type:video").page(library, after: nil, first: 100, now: now, hideShorts: false).records.contains { $0.id == "short" }, "Shorts show when Hide Shorts is off")

    // The Edition's date ranges.
    try expect("in:following use:folders -type:video saved:2026-12-12..* sort:saved-desc", ["feed-unseen", "feed-seen"])
    try expect("in:inbox use:folders is:unread -type:video saved:*..2026-11-30 sort:saved-desc", ["saved-old"])
    try expect("in:all saved:2026-11-10..* sort:saved-desc", ["saved-processing", "feed-unseen", "saved-new", "video-single", "video-unseen", "feed-seen", "video-reading", "saved-reading", "saved-done", "video-saved", "feed-other", "saved-old", "archived"])
    try expect("in:all read:2026-12-10..* sort:read-desc", ["saved-done", "saved-reading"])
    try expect("published:2026-12-13..2026-12-14 in:following use:folders -type:video", ["feed-unseen"])
    try expect("saved:today in:inbox use:folders -type:video", ["saved-processing"])

    // Sort directions and missing dates.
    try expect("in:inbox use:folders -type:video sort:saved-asc", ["saved-old", "saved-done", "saved-reading", "saved-new", "saved-processing"])
    try expect("in:inbox use:folders -type:video sort:read-desc", ["saved-done", "saved-reading", "saved-processing", "saved-new", "saved-old"])
    try expect("in:inbox use:folders -type:video sort:read-asc", ["saved-processing", "saved-new", "saved-old", "saved-reading", "saved-done"])

    // Pages: offset cursors and totals.
    let query = LibraryQuery.parse("in:inbox use:folders -type:video")
    let first = query.page(library, after: nil, first: 2, now: now)
    try check(first.records.map(\.id) == ["saved-processing", "saved-new"] && first.hasNextPage && first.endCursor == "2" && first.totalCount == 5, "first page")
    let second = query.page(library, after: first.endCursor, first: 2, now: now)
    try check(second.records.map(\.id) == ["saved-reading", "saved-done"] && second.hasNextPage && second.endCursor == "4", "second page")
    let last = query.page(library, after: second.endCursor, first: 2, now: now)
    try check(last.records.map(\.id) == ["saved-old"] && !last.hasNextPage && last.totalCount == 5, "last page")
    let past = query.page(library, after: "99", first: 2, now: now)
    try check(past.records.isEmpty && !past.hasNextPage, "past the end")
    try check(query.page(library, after: nil, first: 1, now: now).totalCount == 5, "total with first: 1 (sidebar counts)")

    // Parsing details.
    let parsed = LibraryQuery.parse("in:following use:folders -is:seen subscription:\"a \\\"b\\\" c\" sort:published-asc")
    try check(parsed.usesFolders, "use:folders")
    try check(parsed.sort == .init(field: .published, ascending: true), "sort")
    try check(parsed.terms.contains(.init(condition: .read(.seen), negated: true)), "-is:seen")
    try check(parsed.terms.contains(.init(condition: .subscription("a \"b\" c"))), "escaped subscription")
    try check(LibraryQuery.parse("in:inbox is:bogus").page(library, after: nil, first: 10, now: now).totalCount == 0, "unknown is: matches nothing")
    try check(ids("").contains("archived") && !ids("").contains("deleted"), "empty query: everything but deleted")
    try check(ids("in:inbox").contains("video-unseen") && ids("in:inbox").contains("feed-unseen"), "in:inbox without use:folders ignores the folder")

    print("PASS: LibraryQuery covers every query the screens send (\(library.count) records)")
  }
}
