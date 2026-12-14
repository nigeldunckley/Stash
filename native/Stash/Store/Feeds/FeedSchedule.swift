import Foundation
#if os(iOS)
import BackgroundTasks
#endif

/// When feeds are fetched besides launch, foreground and pull to refresh.
enum FeedSchedule {
  /// The Mac fetches on a timer while the app runs.
  static let macInterval: TimeInterval = 15 * 60
  /// iOS background refresh: its identifier (listed in Info.plist) and how often to ask.
  static let refreshTask = "com.nigeldunckley.stash.feeds"
  static let backgroundInterval: TimeInterval = 30 * 60

  #if os(iOS)
  /// Asks iOS for the next background fetch. iOS decides when it actually runs.
  static func requestBackgroundRefresh() {
    let request = BGAppRefreshTaskRequest(identifier: refreshTask)
    request.earliestBeginDate = Date(timeIntervalSinceNow: backgroundInterval)
    do { try BGTaskScheduler.shared.submit(request) } catch { print("Stash feeds: background refresh not scheduled: \(error)") }
  }
  #endif
}
