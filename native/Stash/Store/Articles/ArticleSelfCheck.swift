#if DEBUG
import Foundation

/// A check of saving and filling in against real pages, for Debug builds only. Run the app with
/// STASH_SAVE_CHECK (addresses separated by spaces): it saves each, fills it in and prints what
/// it stored. STASH_SAVE_CHECK_REPORT (addresses) prints stored items without saving.
@MainActor
enum ArticleSelfCheck {
  static func runIfAsked() async {
    let environment = ProcessInfo.processInfo.environment
    for address in (environment["STASH_SAVE_CHECK"] ?? "").split(separator: " ").map(String.init) {
      do {
        let started = Date.now
        _ = try await Library.save(url: address)
        let id = StableID.item(url: YouTubeLink.canonical(try LinkValidation.url(address).absoluteString))
        await ArticleQueue.shared.process(id)
        report(id, seconds: Date.now.timeIntervalSince(started))
      } catch {
        print("Save check: couldn't save \(address): \(error.localizedDescription)")
      }
    }
    // Leaves a save as an extension would (with HTML when given as address|file), so the
    // app's side of extension saves can be checked without Safari.
    for entry in (environment["STASH_PENDING_CHECK"] ?? "").split(separator: " ").map(String.init) {
      let parts = entry.split(separator: "|", maxSplits: 1).map(String.init)
      // "sample" stands for a page a browser handed over, which the address alone wouldn't give.
      let html = parts.count > 1 ? (parts[1] == "sample" ? sampleHTML : try? String(contentsOfFile: parts[1], encoding: .utf8)) : nil
      do {
        let save = try PendingSaves.add(url: parts[0], html: html, note: "Saved by the pending-save check")
        print("Save check: left a pending save for \(save.url) (HTML: \(save.hasHTML))")
        AppGroup.postPendingSave()
        try await Task.sleep(for: .seconds(1))
        let id = StableID.item(url: save.url)
        await ArticleQueue.shared.process(id)
        report(id, seconds: nil)
      } catch {
        print("Save check: pending save failed: \(error)")
      }
    }
    for address in (environment["STASH_TRASH_CHECK"] ?? "").split(separator: " ").map(String.init) {
      guard let url = try? LinkValidation.url(address) else { continue }
      let id = StableID.item(url: YouTubeLink.canonical(url.absoluteString))
      do { try await Library.delete(id); print("Save check: moved \(address) to Trash") }
      catch { print("Save check: couldn't trash \(address): \(error.localizedDescription)") }
    }
    for address in (environment["STASH_SAVE_CHECK_REPORT"] ?? "").split(separator: " ").map(String.init) {
      guard let url = try? LinkValidation.url(address) else { continue }
      report(StableID.item(url: YouTubeLink.canonical(url.absoluteString)), seconds: nil)
    }
  }

  private static let sampleHTML = """
    <html><head><title>Handed-over page</title><meta name="author" content="Browser Copy"></head>
    <body><article><h1>Handed-over page</h1>\((1...40).map { "<p>This paragraph came with the save, as Safari passes a page it has already loaded, so Stash reads this copy and doesn't load the address. Paragraph \($0).</p>" }.joined())</article></body></html>
    """

  private static func report(_ id: String, seconds: TimeInterval?) {
    guard let item = StashStore.shared.item(id) else { return print("Save check: \(id) not found") }
    let time = seconds.map { String(format: " in %.1fs", $0) } ?? ""
    print("Save check: [\(item.state)\(time)] \(item.kind) \"\(item.title)\" folder=\(item.folder) by=\(item.author ?? "-") site=\(item.siteName ?? "-") words=\(item.wordsCount ?? 0) image=\(item.image != nil) icon=\(item.siteIcon != nil) published=\(item.publishedAt.map { "\($0)" } ?? "-") content=\(item.content?.count ?? 0) progress=\(item.progressPercent) anchor=\(item.progressAnchorIndex) url=\(item.url)")
  }
}
#endif
