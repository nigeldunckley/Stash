import Foundation

/// When an article counts as read, or a video as watched: most of the way through, since the
/// last stretch of a page is often footnotes, comments or credits that nobody reads.
enum ReadingProgress {
  static let finishedPercent = 90.0
  static var finished: Double { finishedPercent / 100 }
}

/// One library item as the search language sees it: plain values, no SwiftData, so the
/// parser and matcher can be tested on their own and later shared with extensions.
struct LibraryRecord: Hashable {
  var id: String
  /// "article" or "video".
  var kind: String = "article"
  /// "inbox" (Saved) or "following" (Feeds).
  var folder: String = "inbox"
  /// SUCCEEDED, PROCESSING, ARCHIVED or DELETED.
  var state: String = "SUCCEEDED"
  var title: String = ""
  var description: String? = nil
  var author: String? = nil
  var siteName: String? = nil
  var url: String? = nil
  /// The feed address (or newsletter name) the item came from.
  var subscriptionKey: String? = nil
  /// The Watch collection the item itself is filed under.
  var collectionId: String? = nil
  /// The Watch collection of the channel it came from.
  var subscriptionCollectionId: String? = nil
  var isShort: Bool = false
  var savedAt: Date? = nil
  var publishedAt: Date? = nil
  var readAt: Date? = nil
  var updatedAt: Date? = nil
  var createdAt: Date? = nil
  var seenAt: Date? = nil
  var progressPercent: Double = 0
}

/// The web app's search language, parsed and matched locally. It mirrors the meanings in
/// packages/api's `buildQueryString` and `createSearchQueryBuilder`:
///
/// - `in:inbox` / `in:following` (with `use:folders`) are that folder, not archived;
///   `in:archive` is archived; `in:trash` is deleted in the last 14 days; `in:all` is everything.
///   Deleted items only ever appear for `in:trash`. Items still being prepared are included.
/// - `is:read` is finished (90% or more, `ReadingProgress.finishedPercent`), `is:reading` 2% up
///   to finished, `is:unread` below 2%,
///   `is:seen` has been seen, `is:short` is a YouTube Short.
/// - `type:video`, `subscription:"key"`, `rss:` (same), `collection:id`, `includes:id,id`.
/// - `saved:`, `read:`, `published:`, `updated:` take `YYYY-MM-DD..YYYY-MM-DD`, with `*` for an
///   open end (the start defaults to 1970, the end to now), or today, yesterday, last12hrs, last24hrs.
/// - `sort:saved|published|read|updated` with `-asc` or `-desc` (the default). Descending puts
///   missing dates last, ascending first. With no sort, newest saved first.
/// - `-` before any term negates it. Anything else is free text, matched (every word) against
///   the title, description, author and site.
/// - Shorts from channels stay out of Feeds while Hide Shorts is on, unless the query asks for them.
struct LibraryQuery: Equatable {
  enum Folder: String { case inbox, following, archive, trash, all }
  enum ReadState: String { case read, reading, unread, seen, short }
  enum DateField: String { case saved, read, published, updated }
  enum SortField: String { case saved, published, read, updated }

  enum Condition: Equatable {
    case folder(String)
    case read(ReadState)
    case type(String)
    case subscription(String)
    case collection(String)
    case includes([String])
    /// A date range; nil ends are open. `relative` ranges (today, last24hrs) are worked out at match time.
    case date(DateField, start: Date?, end: Date?)
    case relativeDate(DateField, String)
    case text(String)
    /// A term the local library can never satisfy (an unknown `is:`).
    case never
  }

  struct Term: Equatable {
    var condition: Condition
    var negated = false
  }

  struct Sort: Equatable {
    var field: SortField
    var ascending: Bool
  }

  var terms: [Term] = []
  var sort: Sort?
  var usesFolders = false

  /// The raw text, kept so `in:trash` and Shorts checks match the server's string tests.
  private(set) var source = ""

  // MARK: Parsing

  static func parse(_ text: String) -> LibraryQuery {
    var query = LibraryQuery()
    query.source = text
    for token in tokens(text) {
      var head = token.head
      var negated = false
      if head.hasPrefix("-"), head.count > 1 || token.quoted != nil {
        negated = true
        head.removeFirst()
      }
      // A bare word or "quoted phrase" is free text.
      guard head.hasSuffix(":") || (token.quoted == nil && head.contains(":") && !head.hasPrefix(":")) else {
        let text = token.quoted ?? head
        if !text.isEmpty { query.terms.append(Term(condition: .text(text), negated: negated)) }
        continue
      }
      let colon = head.firstIndex(of: ":")!
      let field = head[..<colon].lowercased()
      let value = token.quoted ?? String(head[head.index(after: colon)...])
      guard !value.isEmpty else { continue }
      switch field {
      case "in":
        query.terms.append(Term(condition: .folder(value.lowercased()), negated: negated))
      case "is":
        let state = ReadState(rawValue: value.lowercased())
        query.terms.append(Term(condition: state.map(Condition.read) ?? .never, negated: negated))
      case "type":
        query.terms.append(Term(condition: .type(value.lowercased()), negated: negated))
      case "subscription", "rss":
        query.terms.append(Term(condition: .subscription(value), negated: negated))
      case "collection":
        query.terms.append(Term(condition: .collection(value.lowercased()), negated: negated))
      case "includes":
        let ids = value.split(separator: ",").map(String.init).filter { !$0.isEmpty }
        query.terms.append(Term(condition: .includes(ids), negated: negated))
      case "saved", "read", "published", "updated":
        let dateField = DateField(rawValue: field)!
        query.terms.append(Term(condition: dateCondition(dateField, value), negated: negated))
      case "sort":
        let parts = value.lowercased().split(separator: "-", maxSplits: 1).map(String.init)
        if let first = parts.first, let sortField = SortField(rawValue: first) {
          query.sort = Sort(field: sortField, ascending: parts.count > 1 && parts[1] == "asc")
        }
      case "use":
        if value.lowercased() == "folders" { query.usesFolders = true }
      case "mode", "event":
        continue
      default:
        // As on the server, an unknown field is searched for as text.
        query.terms.append(Term(condition: .text("\(field):\(value)"), negated: negated))
      }
    }
    return query
  }

  /// `head` is what came before any quotes (`-subscription:`, `-`, or a whole bare word);
  /// `quoted` is the unescaped text inside them.
  private struct Token { var head: String; var quoted: String? }

  /// Splits on spaces outside quotes. Inside quotes a backslash escapes the next character,
  /// matching `searchValue`.
  private static func tokens(_ text: String) -> [Token] {
    var result: [Token] = []
    var head = ""
    var quoted: String?
    var inQuotes = false
    var escaped = false
    func flush() {
      if !head.isEmpty || quoted != nil { result.append(Token(head: head, quoted: quoted)) }
      head = ""; quoted = nil
    }
    for character in text {
      if inQuotes {
        if escaped { quoted?.append(character); escaped = false }
        else if character == "\\" { escaped = true }
        else if character == "\"" { inQuotes = false }
        else { quoted?.append(character) }
        continue
      }
      if character == "\"" { inQuotes = true; quoted = quoted ?? ""; continue }
      if character.isWhitespace { flush(); continue }
      if quoted != nil { quoted?.append(character) } else { head.append(character) }
    }
    flush()
    return result
  }

  private static func dateCondition(_ field: DateField, _ value: String) -> Condition {
    switch value.lowercased() {
    case "today", "yesterday", "last12hrs", "last24hrs", "this week", "this month":
      return .relativeDate(field, value.lowercased())
    default:
      let parts = value.components(separatedBy: "..")
      let start = parts.first.flatMap { $0 == "*" || $0.isEmpty ? nil : day($0) }
      let end = parts.count > 1 ? (parts[1] == "*" || parts[1].isEmpty ? nil : day(parts[1])) : nil
      if parts.first.map({ $0 != "*" && !$0.isEmpty && day($0) == nil }) == true { return .never }
      return .date(field, start: start, end: end)
    }
  }

  /// `YYYY-MM-DD` as midnight UTC, as JavaScript's `new Date("2026-12-01")` reads it;
  /// a full ISO 8601 time is also accepted.
  static func day(_ text: String) -> Date? {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.timeZone = TimeZone(identifier: "UTC")
    formatter.dateFormat = "yyyy-MM-dd"
    if let date = formatter.date(from: text) { return date }
    return ISO8601DateFormatter().date(from: text)
  }

  // MARK: Matching

  func matches(_ record: LibraryRecord, now: Date = .now, hideShorts: Bool = true) -> Bool {
    let wantsTrash = source.contains("in:trash")
    if record.state == "DELETED" && !wantsTrash { return false }
    if hideShorts && record.isShort && record.folder == "following" && !source.contains("is:short") { return false }
    return terms.allSatisfy { term in
      guard let result = evaluate(term.condition, record, now: now) else { return true }
      return term.negated ? !result : result
    }
  }

  /// nil means the term doesn't filter (in:all).
  private func evaluate(_ condition: Condition, _ record: LibraryRecord, now: Date) -> Bool? {
    switch condition {
    case .folder(let value):
      switch value {
      case "all": return nil
      case "archive": return record.state == "ARCHIVED"
      case "trash":
        guard record.state == "DELETED" else { return false }
        guard let changed = record.updatedAt else { return true }
        return now.timeIntervalSince(changed) <= 14 * 86_400
      default:
        guard record.state != "ARCHIVED" else { return false }
        return usesFolders ? record.folder == value : true
      }
    case .read(let state):
      switch state {
      case .read: return record.progressPercent >= ReadingProgress.finishedPercent
      case .reading: return record.progressPercent >= 2 && record.progressPercent < ReadingProgress.finishedPercent
      case .unread: return record.progressPercent < 2
      case .seen: return record.seenAt != nil
      case .short: return record.isShort
      }
    case .type(let value):
      return record.kind.lowercased() == value
    case .subscription(let key):
      return record.subscriptionKey == key
    case .collection(let id):
      return record.collectionId?.lowercased() == id || record.subscriptionCollectionId?.lowercased() == id
    case .includes(let ids):
      return ids.contains(record.id)
    case .date(let field, let start, let end):
      guard let date = Self.date(field, record) else { return false }
      return date >= (start ?? Date(timeIntervalSince1970: 0)) && date <= (end ?? now)
    case .relativeDate(let field, let name):
      guard let date = Self.date(field, record) else { return false }
      let (start, end) = Self.relativeRange(name, now: now)
      return date >= start && date <= end
    case .text(let text):
      let haystack = [record.title, record.description ?? "", record.author ?? "", record.siteName ?? ""]
        .joined(separator: "\n")
      return text.split(whereSeparator: \.isWhitespace).allSatisfy {
        haystack.range(of: $0, options: [.caseInsensitive, .diacriticInsensitive]) != nil
      }
    case .never:
      return false
    }
  }

  private static func date(_ field: DateField, _ record: LibraryRecord) -> Date? {
    switch field {
    case .saved: return record.savedAt
    case .read: return record.readAt
    case .published: return record.publishedAt
    case .updated: return record.updatedAt
    }
  }

  private static func relativeRange(_ name: String, now: Date) -> (Date, Date) {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = .current
    calendar.firstWeekday = 2
    switch name {
    case "yesterday":
      let start = calendar.startOfDay(for: now.addingTimeInterval(-86_400))
      return (start, calendar.startOfDay(for: now).addingTimeInterval(-0.001))
    case "last12hrs": return (now.addingTimeInterval(-12 * 3600), now)
    case "last24hrs": return (now.addingTimeInterval(-24 * 3600), now)
    case "this week": return (calendar.dateInterval(of: .weekOfYear, for: now)?.start ?? now, now)
    case "this month": return (calendar.dateInterval(of: .month, for: now)?.start ?? now, now)
    default: return (calendar.startOfDay(for: now), now)
    }
  }

  // MARK: Sorting and pages

  func sorted(_ records: [LibraryRecord]) -> [LibraryRecord] {
    let sort = self.sort ?? Sort(field: .saved, ascending: false)
    func key(_ record: LibraryRecord) -> Date? {
      switch sort.field {
      case .saved: return record.savedAt
      case .published: return record.publishedAt
      case .read: return record.readAt
      case .updated: return record.updatedAt
      }
    }
    return records.sorted { a, b in
      let left = key(a), right = key(b)
      switch (left, right) {
      case let (l?, r?) where l != r: return sort.ascending ? l < r : l > r
      case (nil, _?): return sort.ascending
      case (_?, nil): return !sort.ascending
      default:
        // Ties: newest saved first, then by id, so pages never shuffle.
        if let sa = a.savedAt, let sb = b.savedAt, sa != sb { return sa > sb }
        return a.id < b.id
      }
    }
  }

  struct Page: Equatable {
    var records: [LibraryRecord]
    var hasNextPage: Bool
    var endCursor: String
    var totalCount: Int
  }

  /// Filters, sorts and slices. Cursors are offsets written as strings.
  func page(_ records: [LibraryRecord], after cursor: String?, first: Int, now: Date = .now, hideShorts: Bool = true) -> Page {
    let found = sorted(records.filter { matches($0, now: now, hideShorts: hideShorts) })
    let start = min(found.count, max(0, Int(cursor ?? "0") ?? 0))
    let end = min(found.count, start + max(0, first))
    return Page(records: Array(found[start..<end]), hasNextPage: end < found.count, endCursor: "\(end)", totalCount: found.count)
  }
}
