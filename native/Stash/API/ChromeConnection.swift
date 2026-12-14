#if os(macOS)
import AppKit
import Foundation

/// Connects Stash to Chrome. Chrome finds Stash's helper (Contents/Helpers/StashChromeHost.app)
/// through a small manifest in its NativeMessagingHosts folder. The app is sandboxed, so you
/// choose that folder once; Stash keeps a security-scoped bookmark to it and rewrites the
/// manifest at launch if the app has moved.
@MainActor
enum ChromeConnection {
  static let hostName = "com.nigeldunckley.stash"
  /// Fixed by the "key" in native/ChromeExtension/manifest.json.
  static let extensionID = "agejkapccngncekihpcdhpcfkgkinooo"
  private static let bookmarkKey = "chromeNativeMessagingHosts"

  static var helperURL: URL {
    Bundle.main.bundleURL.appending(path: "Contents/Helpers/StashChromeHost.app/Contents/MacOS/StashChromeHost")
  }

  static var isConnected: Bool { UserDefaults.standard.data(forKey: bookmarkKey) != nil }

  /// ~/Library/Application Support/Google/Chrome, from the real home folder (not the sandbox's).
  static var chromeFolder: URL {
    let home = getpwuid(getuid()).flatMap { String(validatingCString: $0.pointee.pw_dir) } ?? NSHomeDirectory()
    return URL(filePath: home).appending(path: "Library/Application Support/Google/Chrome", directoryHint: .isDirectory)
  }

  static func manifest() throws -> Data {
    let object: [String: Any] = [
      "name": hostName,
      "description": "Saves pages from Chrome to Stash",
      "path": helperURL.path,
      "type": "stdio",
      "allowed_origins": ["chrome-extension://\(extensionID)/"],
    ]
    return try JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
  }

  /// Asks for Chrome's folder (once), then writes the manifest. Returns what to tell you.
  static func connect() -> String {
    let panel = NSOpenPanel()
    panel.message = "Choose Chrome's NativeMessagingHosts folder (or the Chrome folder), so Stash can tell Chrome where its helper is."
    panel.prompt = "Connect"
    panel.canChooseDirectories = true
    panel.canChooseFiles = false
    panel.canCreateDirectories = true
    panel.showsHiddenFiles = false
    let hosts = chromeFolder.appending(path: "NativeMessagingHosts", directoryHint: .isDirectory)
    panel.directoryURL = FileManager.default.fileExists(atPath: hosts.path) ? hosts : chromeFolder
    guard panel.runModal() == .OK, let chosen = panel.url else { return "Chrome isn't connected." }
    var folder = chosen
    if chosen.lastPathComponent != "NativeMessagingHosts" {
      guard FileManager.default.fileExists(atPath: chosen.appending(path: "Default").path) || chosen.lastPathComponent == "Chrome" else {
        return "That isn't Chrome's folder. Choose ~/Library/Application Support/Google/Chrome/NativeMessagingHosts."
      }
      folder = chosen.appending(path: "NativeMessagingHosts", directoryHint: .isDirectory)
    }
    do {
      try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
      try write(in: folder)
      // The bookmark is to what you chose, so Stash can reach the folder inside it next time.
      UserDefaults.standard.set(try chosen.bookmarkData(options: .withSecurityScope), forKey: bookmarkKey)
      UserDefaults.standard.set(folder == chosen ? nil : "NativeMessagingHosts", forKey: bookmarkKey + ".child")
      return "Chrome is connected. Save from the Stash button in Chrome's toolbar."
    } catch {
      return "Stash couldn't write to that folder."
    }
  }

  /// At launch: keeps the manifest pointing at this copy of the app.
  static func refresh() {
    guard let folder = resolvedFolder() else { return }
    defer { folder.root.stopAccessingSecurityScopedResource() }
    let file = folder.hosts.appending(path: "\(hostName).json")
    if let current = try? Data(contentsOf: file), let wanted = try? manifest(), current == wanted { return }
    try? write(in: folder.hosts)
  }

  static func disconnect() {
    if let folder = resolvedFolder() {
      try? FileManager.default.removeItem(at: folder.hosts.appending(path: "\(hostName).json"))
      folder.root.stopAccessingSecurityScopedResource()
    }
    UserDefaults.standard.removeObject(forKey: bookmarkKey)
    UserDefaults.standard.removeObject(forKey: bookmarkKey + ".child")
  }

  private static func write(in folder: URL) throws {
    try manifest().write(to: folder.appending(path: "\(hostName).json"), options: .atomic)
  }

  private static func resolvedFolder() -> (root: URL, hosts: URL)? {
    guard let data = UserDefaults.standard.data(forKey: bookmarkKey) else { return nil }
    var stale = false
    guard let root = try? URL(resolvingBookmarkData: data, options: .withSecurityScope, bookmarkDataIsStale: &stale),
          root.startAccessingSecurityScopedResource()
    else { return nil }
    if stale, let fresh = try? root.bookmarkData(options: .withSecurityScope) {
      UserDefaults.standard.set(fresh, forKey: bookmarkKey)
    }
    let child = UserDefaults.standard.string(forKey: bookmarkKey + ".child")
    return (root, child.map { root.appending(path: $0, directoryHint: .isDirectory) } ?? root)
  }
}
#endif
