import Foundation

/// Fills in saved links on this device: articles through ArticleExtractor, YouTube videos
/// through YouTube's public oEmbed (title, channel and thumbnail; no API key). Runs one or two
/// at a time, on launch, on coming back to the app and right after a save, and brings in saves
/// the Share and Safari extensions left in the App Group container.
@MainActor
final class ArticleQueue {
  static let shared = ArticleQueue()
  static let concurrency = 2

  /// Items being filled in now.
  private(set) var working: Set<String> = []
  private var waiters: [String: [CheckedContinuation<Void, Never>]] = [:]
  private var draining = false
  private var listening = false

  /// Brings in extension saves, then fills in everything still waiting.
  func run() {
    importPending()
    drain()
  }

  /// Fills in one item now (or waits for it if it's already under way), e.g. when you open it.
  func process(_ id: String) async {
    if working.contains(id) {
      await withCheckedContinuation { waiters[id, default: []].append($0) }
      return
    }
    await fill(id)
  }

  /// Try again on an article that couldn't be downloaded.
  func retry(_ id: String) async {
    guard let item = StashStore.shared.item(id) else { return }
    if ArticleStates.retry(item) { try? StashStore.shared.save() }
    await process(id)
  }

  /// Listens for extensions saying a save is waiting, so a running app brings it in at once.
  func listenForExtensions() {
    guard !listening else { return }
    listening = true
    if !StashStore.inMemory {
      let share = { ShareCollections.write(StashStore.shared.collections().map { .init(id: $0.id, name: $0.name, color: $0.color) }) }
      share()
      LibraryChanges.shared.afterPublish = share
    }
    let center = CFNotificationCenterGetDarwinNotifyCenter()
    CFNotificationCenterAddObserver(center, nil, { _, _, _, _, _ in
      Task { @MainActor in ArticleQueue.shared.run() }
    }, AppGroup.pendingSaveNotification as CFString, nil, .deliverImmediately)
  }

  // MARK: Extension saves

  /// Turns each waiting extension save into a library item, as saving in the app does.
  func importPending() {
    guard !StashStore.inMemory else { return }
    let saves = PendingSaves.all()
    guard !saves.isEmpty else { return }
    for save in saves {
      do {
        let id = try Library.store(url: save.url, title: save.title)
        if let html = PendingSaves.html(for: save) { PageCache.write(html, for: id) }
        if let collection = save.collectionId, StashStore.shared.collection(collection) != nil,
           let item = StashStore.shared.item(id), item.kind == "video" {
          item.collectionId = collection
          item.touch()
          try StashStore.shared.save()
        }
        if let note = save.note, let item = StashStore.shared.item(id) {
          let highlight = StoredHighlight(id: UUID().uuidString.lowercased())
          highlight.type = "NOTE"
          highlight.annotation = note
          highlight.item = item
          StashStore.shared.context.insert(highlight)
          try StashStore.shared.save()
        }
        PendingSaves.remove(save)
      } catch {
        print("Stash articles: couldn't bring in a saved link: \(error)")
        if error is LinkValidation.ValidationError { PendingSaves.remove(save) }
      }
    }
    LibraryChanges.shared.publish()
  }

  // MARK: Filling in

  private func drain() {
    guard !draining, !StashStore.inMemory else { return }
    draining = true
    Task {
      defer { draining = false }
      while true {
        let waiting = StashStore.shared.items()
          .filter { $0.state == "PROCESSING" && !working.contains($0.id) }
          .sorted { ($0.savedAt ?? .distantPast) > ($1.savedAt ?? .distantPast) }
        guard !waiting.isEmpty else { return }
        await withTaskGroup(of: Void.self) { group in
          for item in waiting.prefix(Self.concurrency) {
            let id = item.id
            group.addTask { await self.process(id) }
          }
        }
      }
    }
  }

  private func fill(_ id: String) async {
    guard let item = StashStore.shared.item(id), item.state == "PROCESSING" else { return }
    working.insert(id)
    defer {
      working.remove(id)
      waiters.removeValue(forKey: id)?.forEach { $0.resume() }
      LibraryChanges.shared.publish()
    }
    let address = item.originalURL ?? item.url
    guard let url = URL(string: address) else { return mark(id, failed: "Not a web address") }
    if item.kind == "video" || YouTubeLink.isVideo(address) {
      let details = await YouTubeOEmbed.details(for: url)
      guard let item = StashStore.shared.item(id) else { return }
      ArticleStates.fillVideo(item, with: details)
      try? StashStore.shared.save()
      Task { await YouTubeVideoChecks.run() }
      return
    }
    do {
      let result = try await ArticleExtractor.extract(url: url, html: PageCache.read(for: id))
      guard let item = StashStore.shared.item(id), item.state == "PROCESSING" else { return }
      ArticleStates.fill(item, with: result)
      try StashStore.shared.save()
      PageCache.remove(for: id)
    } catch {
      print("Stash articles: couldn't fill in \(address): \(error.localizedDescription)")
      mark(id, failed: error.localizedDescription)
    }
  }

  private func mark(_ id: String, failed reason: String) {
    guard let item = StashStore.shared.item(id) else { return }
    ArticleStates.fail(item)
    try? StashStore.shared.save()
  }
}

/// Page HTML a browser handed over, kept on this device until the article is read from it.
enum PageCache {
  private static var folder: URL? {
    let root = AppGroup.supportFolder ?? FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
    guard let folder = root?.appending(path: "PageCache", directoryHint: .isDirectory) else { return nil }
    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    return folder
  }

  static func write(_ html: String, for id: String) {
    guard let folder else { return }
    try? Data(html.utf8).write(to: folder.appending(path: "\(id).html"), options: .atomic)
  }

  static func read(for id: String) -> String? {
    guard let folder, let data = try? Data(contentsOf: folder.appending(path: "\(id).html")) else { return nil }
    return String(decoding: data, as: UTF8.self)
  }

  static func remove(for id: String) {
    guard let folder else { return }
    try? FileManager.default.removeItem(at: folder.appending(path: "\(id).html"))
  }
}

/// A video's title, channel and thumbnail from YouTube's public oEmbed endpoint.
enum YouTubeOEmbed {
  static func details(for url: URL) async -> VideoDetails? {
    var parts = URLComponents(string: "https://www.youtube.com/oembed")!
    parts.queryItems = [.init(name: "url", value: url.absoluteString), .init(name: "format", value: "json")]
    guard let endpoint = parts.url,
          let (data, response) = try? await URLSession.shared.data(from: endpoint),
          (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
    return try? JSONDecoder().decode(VideoDetails.self, from: data)
  }
}
