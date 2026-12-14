import Foundation

/// A passage you highlighted, with the article it came from.
struct Highlight: Decodable, Identifiable, Hashable {
  let id: String
  let type: String
  let quote: String?
  let annotation: String?
  let color: String?
  let createdAt: Date
  let libraryItem: LibraryItem?

  var isNote: Bool { type == "NOTE" }
}

enum Highlights {
  struct Page {
    let highlights: [Highlight]
    let endCursor: String?
    let hasNextPage: Bool
  }

  /// Newest first. `query` matches words in the quote, the note or the article's title.
  @MainActor
  static func page(after cursor: String? = nil, first: Int = 50, query: String? = nil) async throws -> Page {
    var seen = Set<String>()
    let words = (query ?? "").split(whereSeparator: \.isWhitespace)
    let all = StashStore.shared.highlights()
      .filter { seen.insert($0.id).inserted && $0.item?.state != "DELETED" }
      .filter { highlight in
        let text = [highlight.quote ?? "", highlight.annotation ?? "", highlight.item?.title ?? ""].joined(separator: "\n")
        return words.allSatisfy { text.range(of: $0, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
      }
      .sorted { ($0.createdAt ?? .distantPast) > ($1.createdAt ?? .distantPast) }
    let start = min(all.count, max(0, Int(cursor ?? "0") ?? 0))
    let end = min(all.count, start + max(0, first))
    return Page(highlights: all[start..<end].map(\.highlight), endCursor: "\(end)", hasNextPage: end < all.count)
  }

  /// Up to `max` of your most recent highlights.
  @MainActor
  static func recent(_ max: Int) async throws -> [Highlight] {
    try await page(first: max).highlights
  }

  @MainActor
  static func delete(_ id: String) async throws {
    let store = StashStore.shared
    guard let highlight = store.highlight(id) else { return }
    highlight.item?.touch()
    store.context.delete(highlight)
    try store.save()
    LibraryChanges.shared.publish()
  }
}
