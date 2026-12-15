#if os(macOS)
import AppKit
import ServiceManagement

/// What keeps the Mac app fetching when its window is closed. Closing the last window doesn't
/// quit Stash, so the fetch timer lives here rather than in a window's view, and Settings can
/// open Stash at login (hidden) so feeds, new-video notifications and The Edition carry on with
/// no window open. It's one process, so there's nothing to keep in step with the synced
/// library. ⌘Q quits it.
final class MacAppDelegate: NSObject, NSApplicationDelegate {
  private var timer: Timer?

  func applicationDidFinishLaunching(_ notification: Notification) {
    let timer = Timer.scheduledTimer(withTimeInterval: FeedSchedule.macInterval, repeats: true) { _ in
      Task { @MainActor in await FeedFetcher.shared.refresh() }
    }
    // The system may batch this with other wake-ups when the window's closed.
    timer.tolerance = 60
    self.timer = timer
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
