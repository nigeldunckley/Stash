import Foundation

/// What the app and its extensions share: the App Group container, and the Darwin
/// notification that tells a running app a save is waiting.
enum AppGroup {
  #if os(macOS)
  /// On the Mac the group is prefixed with the team ID. macOS 15 and later only let an app
  /// into a "group." container its provisioning profile names, and Xcode signs the helper and
  /// extensions with the team's wildcard profile, which names none. A team-prefixed group needs
  /// no profile. Keep in step with the macOS entitlements files.
  static let identifier = "9SULDXJVCW.com.nigeldunckley.stash"
  /// Where the Mac app kept its library and saves before; only the app itself can still read it.
  static let legacyIdentifier = "group.com.nigeldunckley.stash"
  #else
  static let identifier = "group.com.nigeldunckley.stash"
  #endif
  /// Posted by an extension after it leaves a save; the app imports it straight away.
  static let pendingSaveNotification = "com.nigeldunckley.stash.pending-save"

  /// Library/Application Support inside the group container, created if needed.
  static var supportFolder: URL? {
    guard let folder = supportFolder(for: identifier) else { return nil }
    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    #if os(macOS)
    moveFromLegacyContainer(into: folder)
    #endif
    return folder
  }

  static func supportFolder(for group: String) -> URL? {
    FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group)?
      .appending(path: "Library/Application Support", directoryHint: .isDirectory)
  }

  static func postPendingSave() {
    CFNotificationCenterPostNotification(
      CFNotificationCenterGetDarwinNotifyCenter(), CFNotificationName(pendingSaveNotification as CFString), nil, nil, true)
  }

  #if os(macOS)
  /// Marks a Mac group folder whose contents have been brought over from the old one.
  static let movedMarker = ".copied-from-group.com.nigeldunckley.stash"
  /// Whether the old folder's library is still the one to open, because copying it failed.
  nonisolated(unsafe) private(set) static var legacyStoreStillInUse = false
  nonisolated(unsafe) private static var checkedLegacy = false

  /// Once, in the app itself: copies the old group folder's contents (the library and its
  /// journal files, waiting saves) into the new one. The old folder is left as it is, as a
  /// backup. Runs before the library is opened, since StashStore asks for this folder first.
  private static func moveFromLegacyContainer(into folder: URL) {
    guard !checkedLegacy else { return }
    checkedLegacy = true
    guard Bundle.main.bundleIdentifier == "com.nigeldunckley.stash",
          let old = supportFolder(for: legacyIdentifier) else { return }
    if !copyMissing(from: old, to: folder) { legacyStoreStillInUse = true }
  }

  /// Copies what `old` holds and `new` lacks into `new`, one level into folders both have (so
  /// saves waiting in both are kept), then marks `new`. A library already in `new` is never
  /// replaced. If the library can't be copied whole, its copied parts are removed, nothing is
  /// marked, and false is returned so the app keeps using the old one. Returns true otherwise.
  @discardableResult
  static func copyMissing(from old: URL, to new: URL, store: String = "Stash.store") -> Bool {
    let manager = FileManager.default
    let marker = new.appending(path: movedMarker)
    guard !manager.fileExists(atPath: marker.path) else { return true }
    guard let items = try? manager.contentsOfDirectory(at: old, includingPropertiesForKeys: nil) else { return true }
    let storeParts = Set([store, store + "-wal", store + "-shm", "." + (store as NSString).deletingPathExtension + "_SUPPORT"])
    let hasStore = manager.fileExists(atPath: new.appending(path: store).path)
    var copiedStore: [URL] = []
    for item in items {
      let name = item.lastPathComponent
      let target = new.appending(path: name)
      if storeParts.contains(name) {
        guard !hasStore else { continue }
        do {
          try manager.copyItem(at: item, to: target)
          copiedStore.append(target)
        } catch {
          print("Stash: couldn't copy \(name) to the new group folder: \(error)")
          for part in copiedStore { try? manager.removeItem(at: part) }
          return false
        }
        continue
      }
      var isFolder: ObjCBool = false
      if manager.fileExists(atPath: target.path, isDirectory: &isFolder) {
        guard isFolder.boolValue, let children = try? manager.contentsOfDirectory(at: item, includingPropertiesForKeys: nil) else { continue }
        for child in children where !manager.fileExists(atPath: target.appending(path: child.lastPathComponent).path) {
          try? manager.copyItem(at: child, to: target.appending(path: child.lastPathComponent))
        }
      } else {
        try? manager.copyItem(at: item, to: target)
      }
    }
    manager.createFile(atPath: marker.path, contents: Data())
    return true
  }
  #endif
}
