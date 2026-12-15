import Foundation
import SwiftData

/// Asks YouTube's API about videos in the library that haven't been checked: whether each is
/// made for kids, can be played in an embed and still exists, plus its length and whether it's
/// a Short. The server's video job did the same. Runs after every feed run, after a video is
/// saved and when the key is saved, only when there's an API key. One unit per 50 videos.
@MainActor
enum YouTubeVideoChecks {
  private static var running = false
  /// After a failed run (offline, quota used up), runs wait until this time.
  private static var retryAfter: Date?
  /// Up to 250 videos (5 units) a run; the rest wait for the next one.
  static let perRun = 250

  /// Checks what's waiting. Costs nothing when nothing is, so it runs after every feed run:
  /// that also drains a large import and rechecks streams once they've finished.
  /// `force` skips the wait after a failure, e.g. when a new key has just been saved.
  static func run(force: Bool = false) async {
    guard YouTubeAPI.hasKey, !running, !StashStore.inMemory else { return }
    if !force, let retryAfter, retryAfter > .now { return }
    running = true
    defer { running = false }
    let store = StashStore.shared
    let waiting = store.items()
      .filter { $0.kind == "video" && $0.youtubeCheckedAt == nil && $0.state != "DELETED" && $0.state != "PROCESSING" }
      .sorted { ($0.publishedAt ?? $0.createdAt ?? .distantPast) > ($1.publishedAt ?? $1.createdAt ?? .distantPast) }
    var byVideo: [String: [String]] = [:]
    for item in waiting {
      guard let video = URL(string: item.originalURL ?? item.url).flatMap(YouTubeLink.videoID) else { continue }
      if byVideo[video] == nil, byVideo.count >= perRun { break }
      byVideo[video, default: []].append(item.id)
    }
    guard !byVideo.isEmpty else { return }
    let videos: [YouTubeResources.Video]
    do {
      videos = try await YouTubeAPI.videos(Array(byVideo.keys))
    } catch {
      // The quota comes back at midnight Pacific time; anything else is worth another go sooner.
      retryAfter = Date.now.addingTimeInterval((error as? YouTubeFailure) == .quota ? 3 * 60 * 60 : 30 * 60)
      print("Stash YouTube: couldn't check videos: \(error.localizedDescription)")
      return
    }
    retryAfter = nil
    let found = Dictionary(videos.map { ($0.id, $0) }) { a, _ in a }
    let now = Date.now
    for (videoID, ids) in byVideo {
      for id in ids {
        guard let item = store.item(id) else { continue }
        apply(found[videoID], to: item, at: now)
      }
    }
    do { try store.save() } catch { print("Stash YouTube: couldn't save video checks: \(error)") }
    LibraryChanges.shared.publish()
    print("Stash YouTube: checked \(byVideo.count) videos, \(byVideo.count - found.count) unavailable")
  }

  /// Fills in what YouTube said. A video YouTube doesn't return is private or gone.
  static func apply(_ video: YouTubeResources.Video?, to item: StoredItem, at now: Date) {
    guard let video else {
      item.youtubeAvailable = false
      item.youtubeCheckedAt = now
      item.touch()
      return
    }
    // Live and upcoming streams have no length yet: ask again once they've finished.
    if ["live", "upcoming"].contains(video.snippet.liveBroadcastContent ?? "") { return }
    item.youtubeAvailable = video.status?.privacyStatus != "private"
    item.youtubeEmbeddable = video.status?.embeddable == true
    let forKids = video.status?.madeForKids ?? true
    item.youtubeMadeForKids = forKids
    // No watch history for videos made for kids, as YouTube's terms ask: progress, when it was
    // watched and whether it was seen all go. `Watch.keepsHistory` stops new writes.
    if forKids {
      item.progressPercent = 0
      item.progressTopPercent = 0
      item.progressAnchorIndex = 0
      item.readAt = nil
      item.seenAt = nil
      item.readingTrail = nil
    }
    if item.wordsCount == nil || item.wordsCount == 0 {
      item.wordsCount = YouTubeResources.wordsCount(seconds: YouTubeResources.seconds(video.contentDetails?.duration))
    }
    if !item.isShort, YouTubeResources.isShort(video) { item.isShort = true }
    if item.author == nil { item.author = video.snippet.channelTitle }
    item.youtubeCheckedAt = now
    item.touch()
  }
}
