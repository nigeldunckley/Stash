#if os(macOS)
import AppKit
import ServiceManagement

/// What keeps the Mac app fetching when its window is closed. Closing the last window doesn't
/// quit Stash, so the fetch timer lives here rather than in a window's view, and Settings can
/// open Stash at login (hidden) so feeds, new-video notifications and The Edition carry on with
/// no window open. It's one process, so there's nothing to keep in step with the synced
/// library. ⌘Q quits it.
final class MacAppDelegate: NSObject, NSApplicationDelegate {
  private var scheduler: NSBackgroundActivityScheduler?
  private var activation: NSObjectProtocol?

  func applicationDidFinishLaunching(_ notification: Notification) {
    // A plain timer is put to sleep by App Nap once Stash is in the background or its window
    // is covered, so feeds could go hours without a check. The background activity scheduler
    // is the system's way to run periodic work that App Nap still lets through.
    let scheduler = NSBackgroundActivityScheduler(identifier: "com.nigeldunckley.stash.feeds")
    scheduler.interval = FeedSchedule.macInterval
    scheduler.tolerance = 2 * 60
    scheduler.repeats = true
    scheduler.qualityOfService = .utility
    scheduler.schedule { completion in
      Task { @MainActor in
        await FeedFetcher.shared.refresh()
        completion(.finished)
      }
    }
    self.scheduler = scheduler
    // Coming back to Stash from another app checks too, if the last check was a while ago.
    activation = NotificationCenter.default.addObserver(
      forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main
    ) { _ in
      Task { @MainActor in await FeedFetcher.shared.refreshIfStale() }
    }
    if Self.launchedAsLoginItem {
      // Opened by the login item: start in the background, with no window in the way.
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { NSApp.hide(nil) }
    }
  }

  /// Whether macOS opened Stash because it's a login item.
  private static var launchedAsLoginItem: Bool {
    let event = NSAppleEventManager.shared().currentAppleEvent
    return event?.eventID == AEEventID(kAEOpenApplication)
      && event?.paramDescriptor(forKeyword: AEKeyword(keyAEPropData))?.enumCodeValue == OSType(keyAELaunchedAsLogInItem)
  }
}

/// Stash as a login item.
enum LoginItem {
  static var isOn: Bool { SMAppService.mainApp.status == .enabled }

  /// Turns it on or off. Answers a line to show when it needs your approval or didn't work.
  static func set(_ on: Bool) -> String? {
    do {
      if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
      if on, SMAppService.mainApp.status == .requiresApproval {
        SMAppService.openSystemSettingsLoginItems()
        return "Allow Stash in System Settings › General › Login Items."
      }
      return nil
    } catch {
      return "Couldn't change it: \(error.localizedDescription)"
    }
  }
}
#endif
