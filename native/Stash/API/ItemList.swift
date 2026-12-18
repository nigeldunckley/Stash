import Foundation
import Observation

/// One scrolling list of items (Feeds or Saved), loaded a page at a time.
@MainActor
@Observable
final class ItemList {
  private(set) var items: [LibraryItem] = []
  private(set) var total: Int?
  private(set) var isLoading = false
  private(set) var error: String?
  private var cursor: String?
  private var hasMore = true
  private var loadedQuery: String?
  private var requestedQuery: String?
  private var generation = 0
  private var needsRefresh = false
  @ObservationIgnored private let search: (String, String?, Int) async throws -> Library.Page

  init(search: @escaping (String, String?, Int) async throws -> Library.Page = {
    try await Library.search($0, after: $1, first: $2)
  }) {
    self.search = search
    LibraryChanges.shared.track(self)
  }

  /// Items you've just saved, archived or deleted, so they leave the list straight away.
  private var removed: Set<String> = []
  /// Where those items were, so Undo can put them back in place.
  private var departed: [String: Int] = [:]
  /// Items marked seen while this list is open.
  private(set) var seen: Set<String> = []
  /// Items opened from this list. They keep their place while the list is open, even once
  /// they no longer match it (a post read in Unseen, an article started in Unread), so opening
  /// something never makes it vanish. Only archiving, deleting or saving takes it away.
  private(set) var opened: Set<String> = []
  /// When items that turned up while the list was open arrived, for the Wire's typing-in.
  private(set) var arrivals: [String: Date] = [:]

  /// Rows ask for this as they're drawn, so it's free when nothing has been taken away.
  var visibleItems: [LibraryItem] { removed.isEmpty ? items : items.filter { !removed.contains($0.id) } }

  func load(_ query: String) async {
    guard query != loadedQuery || items.isEmpty else { return }
    await reload(query)
  }

  func reload(_ query: String, preservingItems: Bool = false) async {
    if let previous = requestedQuery, previous != query {
      items = []
      total = nil
      removed = []
      seen = []
      opened = []
      keptOnly = []
      cursor = nil
      error = nil
    }
    requestedQuery = query
    generation += 1
    let request = generation
    let previousCount = preservingItems && loadedQuery == query ? items.count : 0
    isLoading = true
    needsRefresh = false
    defer {
      if request == generation {
        isLoading = false
        if needsRefresh { invalidate() }
      }
    }
    do {
      var page = try await search(query, nil, 30)
      var refreshed = page.items
      while refreshed.count < previousCount, page.pageInfo.hasNextPage, let cursor = page.pageInfo.endCursor {
        let next = try await search(query, cursor, 30)
        let known = Set(refreshed.map(\.id))
        refreshed += next.items.filter { !known.contains($0.id) }
        guard next.pageInfo.endCursor != cursor else { break }
        page = next
      }
      let (withOpened, kept) = await keepingOpened(refreshed, query: query)
      guard request == generation, !Task.isCancelled else { return }
      loadedQuery = query
      items = withOpened
      keptOnly = kept
      total = page.pageInfo.totalCount
      cursor = page.pageInfo.endCursor
      hasMore = page.pageInfo.hasNextPage
      removed.formIntersection(LibraryChanges.shared.pendingRemovals)
      if let count = total { total = max(0, count - refreshed.filter { removed.contains($0.id) }.count) }
      seen = []
      waiting = []
      error = nil
    } catch {
      guard request == generation, !Task.isCancelled else { return }
      self.error = error.localizedDescription
    }
  }

  func invalidate() {
    if isLoading { needsRefresh = true; return }
    guard let query = requestedQuery ?? loadedQuery else { return }
    Task {
      guard query == requestedQuery else { return }
      if isLoading { needsRefresh = true; return }
      await reload(query, preservingItems: true)
    }
  }

  /// Loads the next page when the last rows come on screen.
  func loadMore(after item: LibraryItem) async {
    guard hasMore, !isLoading, let query = loadedQuery,
          let index = items.firstIndex(of: item), index >= items.count - 5 else { return }
    isLoading = true
    let request = generation
    defer {
      if request == generation {
        isLoading = false
        if needsRefresh { invalidate() }
      }
    }
    do {
      let page = try await search(query, cursor, 30)
      guard request == generation, !Task.isCancelled else { return }
      let known = Set(items.map(\.id))
      items += page.items.filter { !known.contains($0.id) }
      cursor = page.pageInfo.endCursor
      hasMore = page.pageInfo.hasNextPage
      total = page.pageInfo.totalCount
      adjustPendingCount()
      error = nil
    } catch {
      guard request == generation, !Task.isCancelled else { return }
      self.error = "Couldn't load more. Try again."
    }
  }

  /// Checks for newer items and adds them to the top, keeping everything already loaded.
  func pullNew(_ query: String) async {
    guard query == loadedQuery, !isLoading else { return }
    let request = generation
    guard let page = try? await search(query, nil, 30), request == generation,
          query == requestedQuery, !Task.isCancelled else { return }
    let known = Set(items.map(\.id))
    let fresh = page.items.filter { !known.contains($0.id) }
    for item in fresh { arrivals[item.id] = .now }
    items = fresh + items
    waiting.removeAll { known.contains($0.id) || fresh.contains($0) }
    total = page.pageInfo.totalCount
    adjustPendingCount()
  }

  /// New items found while you were looking, held back until you ask for them so the list
  /// doesn't shift under you. Shown as "N new" at the top of the list.
  private(set) var waiting: [LibraryItem] = []

  /// Looks for newer items. An empty list takes them straight away; otherwise they wait
  /// behind the "N new" button.
  func checkNew(_ query: String) async {
    guard query == loadedQuery, !isLoading else { return }
    if visibleItems.isEmpty { return await pullNew(query) }
    let request = generation
    guard let page = try? await search(query, nil, 30), request == generation,
          query == requestedQuery, !Task.isCancelled else { return }
    let known = Set(items.map(\.id)).union(waiting.map(\.id))
    let fresh = page.items.filter { !known.contains($0.id) && !removed.contains($0.id) }
    guard !fresh.isEmpty else { return }
    waiting = fresh + waiting
  }

  /// Puts the waiting items at the top of the list, and says how many were actually new.
  @discardableResult
  func showWaiting() -> Int {
    guard !waiting.isEmpty else { return 0 }
    let known = Set(items.map(\.id))
    let fresh = waiting.filter { !known.contains($0.id) }
    for item in fresh { arrivals[item.id] = .now }
    items = fresh + items
    if let count = total { total = count + fresh.count }
    waiting = []
    return fresh.count
  }

  private func adjustPendingCount() {
    let pending = removed.intersection(LibraryChanges.shared.pendingRemovals)
    if let count = total { total = max(0, count - items.filter { pending.contains($0.id) }.count) }
  }

  func remove(_ item: LibraryItem) {
    if opened.remove(item.id) != nil { departedOpened.insert(item.id) }
    if let index = items.firstIndex(where: { $0.id == item.id }) { departed[item.id] = index }
    if removed.insert(item.id).inserted, let count = total { total = max(0, count - 1) }
  }

  /// Puts an item back (Undo). A reload since it left may have dropped it from the list
  /// altogether, so it goes back where it was rather than waiting for the server to return it.
  func restore(_ item: LibraryItem) {
    let wasHidden = removed.remove(item.id) != nil
    if let index = departed[item.id], !items.contains(where: { $0.id == item.id }) {
      items.insert(item, at: min(index, items.count))
      if let count = total { total = count + 1 }
    } else if wasHidden, let count = total {
      total = count + 1
    }
    departed[item.id] = nil
    if departedOpened.remove(item.id) != nil { opened.insert(item.id) }
  }
  func markSeen(_ item: LibraryItem) { seen.insert(item.id) }

  /// Notes that an item was opened from this list, so it stays put (see `opened`).
  func keep(_ item: LibraryItem) {
    if items.contains(where: { $0.id == item.id }) { opened.insert(item.id) }
  }

  /// Lets opened items go, so the next reload shows the list as it is.
  func forgetOpened() {
    guard !opened.isEmpty else { return }
    opened = []
    invalidate()
  }

  /// An opened item that no longer matches the list: it's still here, but dealt with.
  func isKept(_ item: LibraryItem) -> Bool { keptOnly.contains(item.id) }
  private(set) var keptOnly: Set<String> = []
  /// Opened items taken away by an action, so Undo can keep them again.
  private var departedOpened: Set<String> = []

  /// Puts opened items that a reload left out back where they were, as they are now. Anything
  /// archived or deleted since stays out. Answers the list and which items are only kept.
  private func keepingOpened(_ refreshed: [LibraryItem], query: String) async -> ([LibraryItem], Set<String>) {
    guard query == loadedQuery else { return (refreshed, []) }
    let found = Set(refreshed.map(\.id))
    let missing = items.filter { opened.contains($0.id) && !found.contains($0.id) && !removed.contains($0.id) }
    guard !missing.isEmpty else { return (refreshed, []) }
    let ids = missing.map(\.id).joined(separator: ",")
    guard let current = try? await search("includes:\(ids) -in:archive", nil, missing.count) else {
      return (refreshed, [])
    }
    let fresh = Dictionary(current.items.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    return (Self.merge(refreshed, keeping: items, fresh: fresh), Set(fresh.keys))
  }

  /// `refreshed` with each item of `fresh` put back after the row it followed in `previous`.
  static func merge(_ refreshed: [LibraryItem], keeping previous: [LibraryItem], fresh: [String: LibraryItem]) -> [LibraryItem] {
    var result = refreshed
    for (index, old) in previous.enumerated() {
      guard let kept = fresh[old.id], !result.contains(where: { $0.id == kept.id }) else { continue }
      // The nearest row above it that's still in the list; failing that, the top.
      let anchor = previous[..<index].reversed().first { above in result.contains { $0.id == above.id } }
      let position = anchor.flatMap { above in result.firstIndex { $0.id == above.id } }.map { $0 + 1 } ?? 0
      result.insert(kept, at: position)
    }
    return result
  }
  func isUnseen(_ item: LibraryItem) -> Bool { item.seenAt == nil && !seen.contains(item.id) }
}
