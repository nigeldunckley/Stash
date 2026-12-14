import Foundation

/// What the web reader asks the app to do, answered from the local store in the shapes the
/// web app's GraphQL used to return.
enum ReaderBridge {
  /// Returns what the reader expects back for each action.
  @MainActor
  static func perform(_ action: String, input: [String: Any]) async throws -> Any {
    let store = StashStore.shared
    switch action {
    case "createHighlight":
      let highlight = try makeHighlight(input, store: store)
      try store.save()
      return highlight.readerJSON

    case "mergeHighlight":
      // The new highlight covers the ones it overlaps, which go.
      let overlapping = input["overlapHighlightIdList"] as? [String] ?? []
      for id in overlapping {
        if let old = store.highlight(id) { store.context.delete(old) }
      }
      let highlight = try makeHighlight(input, store: store)
      try store.save()
      return highlight.readerJSON

    case "updateHighlight":
      guard let id = input["highlightId"] as? String ?? input["id"] as? String,
            let highlight = store.highlight(id) else {
        throw StashError.server("Couldn't find that highlight.")
      }
      if input.keys.contains("annotation") { highlight.annotation = input["annotation"] as? String }
      if let color = input["color"] as? String { highlight.color = color }
      if let html = input["html"] as? String { highlight.html = html }
      if let quote = input["quote"] as? String { highlight.quote = quote }
      highlight.updatedAt = .now
      highlight.item?.touch()
      try store.save()
      return id

    case "deleteHighlight":
      guard let id = input["highlightId"] as? String else { return false }
      if let highlight = store.highlight(id) {
        highlight.item?.touch()
        store.context.delete(highlight)
        try store.save()
      }
      return true

    case "articleReadingProgress":
      guard let id = input["id"] as? String, let item = store.item(id) else {
        throw StashError.server("Couldn't save your reading progress.")
      }
      let percent = number(input["readingProgressPercent"]) ?? item.progressPercent
      let top = number(input["readingProgressTopPercent"])
      let anchor = number(input["readingProgressAnchorIndex"]).map { Int($0) }
      applyProgress(item, percent: percent, top: top, anchor: anchor, force: input["force"] as? Bool == true)
      try store.save()
      return true

    // The reading trail: the parts of the article you've actually read, kept with it so the
    // Mac and iPhone add up. These never show an error; the reader tries again.
    case "readingTrail":
      guard let id = input["id"] as? String, let trail = store.item(id)?.readingTrail else { return NSNull() }
      return trail

    case "saveReadingTrail":
      guard let id = input["id"] as? String, let trail = input["trail"] as? String,
            let item = store.item(id) else { return false }
      item.readingTrail = trail
      item.touch()
      // Quiet: a failed save answers false and the reader tries again later.
      do { try store.save() } catch { return false }
      return true

    default:
      throw Unsupported()
    }
  }

  /// The server's rule: progress only moves forward, except back to 0 (Mark unread), unless forced.
  @MainActor
  static func applyProgress(_ item: StoredItem, percent: Double, top: Double?, anchor: Int?, force: Bool) {
    if force {
      item.progressPercent = percent
      if let top { item.progressTopPercent = top }
      if let anchor { item.progressAnchorIndex = anchor }
    } else {
      if percent == 0 || percent > item.progressPercent { item.progressPercent = percent }
      if let top, top == 0 || top > item.progressTopPercent { item.progressTopPercent = top }
      if let anchor, anchor == 0 || anchor > item.progressAnchorIndex { item.progressAnchorIndex = anchor }
    }
    item.readAt = .now
    item.touch()
  }

  @MainActor
  private static func makeHighlight(_ input: [String: Any], store: StashStore) throws -> StoredHighlight {
    guard let id = input["id"] as? String, let articleID = input["articleId"] as? String,
          let item = store.item(articleID) else {
      throw StashError.server("Couldn't save this highlight.")
    }
    let highlight = store.highlight(id) ?? {
      let made = StoredHighlight(id: id)
      store.context.insert(made)
      return made
    }()
    highlight.type = input["type"] as? String ?? "HIGHLIGHT"
    highlight.shortId = input["shortId"] as? String
    highlight.quote = input["quote"] as? String
    highlight.prefix = input["prefix"] as? String
    highlight.suffix = input["suffix"] as? String
    highlight.patch = input["patch"] as? String
    highlight.html = input["html"] as? String
    highlight.color = input["color"] as? String
    highlight.annotation = input["annotation"] as? String
    highlight.positionPercent = number(input["highlightPositionPercent"]) ?? 0
    highlight.anchorIndex = number(input["highlightPositionAnchorIndex"]).map { Int($0) } ?? 0
    highlight.updatedAt = .now
    highlight.item = item
    item.touch()
    return highlight
  }

  private static func number(_ value: Any?) -> Double? {
    if let value = value as? Double, value.isFinite { return value }
    if let value = value as? Int { return Double(value) }
    if let value = value as? NSNumber { return value.doubleValue }
    return nil
  }

  /// An action this version of the app doesn't know, answered with an error so the reader
  /// isn't left waiting.
  struct Unsupported: Error {}

  /// Actions that save quietly in the background: no error banner, and nothing for the lists
  /// to refresh.
  static func isQuiet(_ action: String) -> Bool {
    action == "readingTrail" || action == "saveReadingTrail"
  }
}
