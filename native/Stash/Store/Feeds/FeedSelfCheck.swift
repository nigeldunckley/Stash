#if DEBUG
import Foundation

/// A check of the feed engine against real feeds, for Debug builds only. Run the app with
/// STASH_FEED_CHECK_FOLLOW (addresses separated by spaces) and optionally
/// STASH_FEED_CHECK_UNFOLLOW: it follows each, fetches everything twice and prints what
/// happened, then unfollows the second list.
@MainActor
enum FeedSelfCheck {
  static func runIfAsked() async {
    let environment = ProcessInfo.processInfo.environment
    guard let follow = environment["STASH_FEED_CHECK_FOLLOW"] else { return }
    for address in follow.split(separator: " ").map(String.init) {
      do { print("Feed check: following \(try await Feeds.follow(address)) from \(address)") }
      catch { print("Feed check: couldn't follow \(address): \(error.localizedDescription)") }
    }
    report("after following")
    let second = await FeedFetcher.shared.refresh()
    print("Feed check: second run \(second)")
    report("after the second run")
    // What the screens ask for: Feeds' unseen posts, and Watch's videos.
    let feeds = try? await Library.search("in:following use:folders -type:video -is:seen sort:published-desc", first: 500)
    let watch = try? await Library.search("in:following use:folders type:video", first: 500)
    print("Feed check: Feeds shows \(feeds?.pageInfo.totalCount ?? -1) unseen posts, Watch shows \(watch?.pageInfo.totalCount ?? -1) videos")
    for address in (environment["STASH_FEED_CHECK_UNFOLLOW"] ?? "").split(separator: " ").map(String.init) {
      guard let subscription = StashStore.shared.subscriptions().first(where: { $0.url == address || $0.siteURL == address }) else { continue }
      // Mark all seen, scoped to this feed as the Feeds screen does it, then check its unseen count.
      let scope = "in:following use:folders -type:video subscription:\"\(subscription.searchKey)\""
      let before = (try? await Library.search("\(scope) -is:seen", first: 500))?.pageInfo.totalCount ?? -1
      try? await Library.markSeen(query: "\(scope) -is:seen")
      let after = (try? await Library.search("\(scope) -is:seen", first: 500))?.pageInfo.totalCount ?? -1
      print("Feed check: mark all seen on \(subscription.name): \(before) unseen before, \(after) after")
      let key = subscription.url
      do { try Feeds.unfollow(subscription.id); print("Feed check: unfollowed \(subscription.name)") }
      catch { print("Feed check: couldn't unfollow \(address): \(error)") }
      // Seen posts stay after unfollowing; the check clears its own away so none are left over.
      let left = StashStore.shared.items().filter { $0.subscriptionKey == key && $0.folder == "following" }
      print("Feed check: \(left.count) seen posts stayed after unfollowing; removing them")
      left.forEach { StashStore.shared.context.delete($0) }
      try? StashStore.shared.save()
    }
    report("at the end")
  }

  private static func report(_ moment: String) {
    let store = StashStore.shared
    let items = store.items()
    print("Feed check: \(moment): \(items.count) items, \(Set(items.map(\.id)).count) distinct ids")
    for subscription in store.subscriptions() {
      let mine = items.filter { $0.subscriptionKey == subscription.url }
      print("Feed check:   \(subscription.name) [\(subscription.url ?? "")] status=\(subscription.status) items=\(mine.count) videos=\(mine.filter { $0.kind == "video" }.count) withContent=\(mine.filter { $0.content != nil }.count) unseen=\(mine.filter { $0.seenAt == nil }.count) etag=\(subscription.etag != nil) lastModified=\(subscription.lastModified != nil) failures=\(subscription.failureCount) error=\(subscription.lastError ?? "-")")
    }
  }
}
#endif
