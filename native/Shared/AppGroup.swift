import Foundation

/// What the app and its extensions share: the App Group container, and the Darwin
/// notification that tells a running app a save is waiting.
enum AppGroup {
  static let identifier = "group.com.nigeldunckley.stash"
  /// Posted by an extension after it leaves a save; the app imports it straight away.
  static let pendingSaveNotification = "com.nigeldunckley.stash.pending-save"

  /// Library/Application Support inside the group container, created if needed.
  static var supportFolder: URL? {
    guard let container = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: identifier) else {
      return nil
    }
    let folder = container.appending(path: "Library/Application Support", directoryHint: .isDirectory)
    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    return folder
  }

  static func postPendingSave() {
    CFNotificationCenterPostNotification(
      CFNotificationCenterGetDarwinNotifyCenter(), CFNotificationName(pendingSaveNotification as CFString), nil, nil, true)
  }
}
