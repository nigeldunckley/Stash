#if os(macOS)
import AppKit
import Foundation

/// Connects Stash to Chrome and other Chromium-based browsers (Helium, Chromium, Brave, Edge…).
/// Each browser finds Stash's helper (Contents/Helpers/StashChromeHost.app) through a small
/// manifest in its own NativeMessagingHosts folder. The app is sandboxed, so you choose each
/// browser's folder once; Stash keeps a security-scoped bookmark per folder and rewrites the
/// manifests at launch if the app has moved.
@MainActor
enum ChromeConnection {
  static let hostName = "com.nigeldunckley.stash"
  /// Fixed by the "key" in native/ChromeExtension/manifest.json, in every Chromium browser.
  static let extensionID = "agejkapccngncekihpcdhpcfkgkinooo"

  /// A browser Stash knows, and its folder inside ~/Library/Application Support.
  struct Browser: Identifiable, Hashable {
    let name: String
    let folder: String
    var id: String { folder }
  }

  static let browsers: [Browser] = [
    Browser(name: "Chrome", folder: "Google/Chrome"),
    Browser(name: "Chrome Beta", folder: "Google/Chrome Beta"),
    Browser(name: "Chrome Canary", folder: "Google/Chrome Canary"),
    Browser(name: "Helium", folder: "net.imput.helium"),
    Browser(name: "Ardia", folder: "com.ardia.browser/Chromium"),
    Browser(name: "Chromium", folder: "Chromium"),
    Browser(name: "Brave", folder: "BraveSoftware/Brave-Browser"),
    Browser(name: "Edge", folder: "Microsoft Edge"),
    Browser(name: "Vivaldi", folder: "Vivaldi"),
    Browser(name: "Arc", folder: "Arc/User Data"),
  ]

  /// A connected browser: the NativeMessagingHosts folder Stash writes its manifest into.
  struct Connection: Identifiable, Hashable {
    let name: String
    let path: String
    var id: String { path }
  }

  /// [NativeMessagingHosts path: security-scoped bookmark to that folder].
  private static let bookmarksKey = "browserNativeMessagingHosts"
  /// The single Chrome connection earlier builds kept (a bookmark to what you chose, plus the
  /// child folder name). Moved into `bookmarksKey` the first time it's read.
  private static let legacyKey = "chromeNativeMessagingHosts"

  static var helperURL: URL {
    Bundle.main.bundleURL.appending(path: "Contents/Helpers/StashChromeHost.app/Contents/MacOS/StashChromeHost")
  }

  /// ~/Library/Application Support, from the real home folder (not the sandbox's).
  static var applicationSupport: URL {
    let home = getpwuid(getuid()).flatMap { String(validatingCString: $0.pointee.pw_dir) } ?? NSHomeDirectory()
    return URL(filePath: home).appending(path: "Library/Application Support", directoryHint: .isDirectory)
  }

  static var isConnected: Bool { !bookmarks.isEmpty }

  /// Connected browsers, by name.
  static var connections: [Connection] {
    bookmarks.keys.map { Connection(name: name(forHosts: $0), path: $0) }.sorted { $0.name < $1.name }
  }

  /// Known browsers that aren't connected yet.
  static var unconnectedBrowsers: [Browser] {
    let connected = Set(bookmarks.keys)
    return browsers.filter { !connected.contains(hostsPath(for: $0)) }
  }

  static func manifest() throws -> Data {
    let object: [String: Any] = [
      "name": hostName,
      "description": "Saves pages from your browser to Stash",
      "path": helperURL.path,
      "type": "stdio",
      "allowed_origins": ["chrome-extension://\(extensionID)/"],
    ]
    return try JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
  }

  /// Asks for the browser's folder, then writes the manifest. `browser` nil means another
  /// Chromium-based browser, chosen from Application Support. Returns what to tell you.
  static func connect(_ browser: Browser?) -> String {
    let label = browser?.name ?? "your browser"
    let panel = NSOpenPanel()
    panel.message = "Choose \(label)'s folder (or its NativeMessagingHosts folder), so Stash can tell \(label) where its helper is."
    panel.prompt = "Connect"
    panel.canChooseDirectories = true
    panel.canChooseFiles = false
    panel.canCreateDirectories = true
    panel.showsHiddenFiles = false
    panel.directoryURL = browser.map { applicationSupport.appending(path: $0.folder, directoryHint: .isDirectory) } ?? applicationSupport
    guard panel.runModal() == .OK, let chosen = panel.url else { return "\(browser?.name ?? "The browser") isn't connected." }
    defer { chosen.stopAccessingSecurityScopedResource() }
    _ = chosen.startAccessingSecurityScopedResource()

    let hosts: URL
    if chosen.lastPathComponent == "NativeMessagingHosts" {
      hosts = chosen
    } else if isBrowserFolder(chosen) {
      hosts = chosen.appending(path: "NativeMessagingHosts", directoryHint: .isDirectory)
    } else {
      return "That isn't a browser's folder. Choose ~/Library/Application Support/\(browser?.folder ?? "<browser>")."
    }
    do {
      try FileManager.default.createDirectory(at: hosts, withIntermediateDirectories: true)
      try write(in: hosts)
      var all = bookmarks
      all[hosts.standardizedFileURL.path] = try hosts.bookmarkData(options: .withSecurityScope)
      bookmarks = all
      let name = name(forHosts: hosts.standardizedFileURL.path)
      return "\(name) is connected. Save from the Stash button in its toolbar."
    } catch {
      return "Stash couldn't write to that folder."
    }
  }

  /// At launch: keeps every manifest pointing at this copy of the app.
  static func refresh() {
    var all = bookmarks
    for (path, data) in all {
      var stale = false
      guard let hosts = try? URL(resolvingBookmarkData: data, options: .withSecurityScope, bookmarkDataIsStale: &stale),
            hosts.startAccessingSecurityScopedResource()
      else { continue }
      defer { hosts.stopAccessingSecurityScopedResource() }
      if stale, let fresh = try? hosts.bookmarkData(options: .withSecurityScope) { all[path] = fresh }
      let file = hosts.appending(path: "\(hostName).json")
      if let current = try? Data(contentsOf: file), let wanted = try? manifest(), current == wanted { continue }
      try? write(in: hosts)
    }
    bookmarks = all
  }

  static func disconnect(_ connection: Connection) {
    var all = bookmarks
    if let data = all[connection.path] {
      var stale = false
      if let hosts = try? URL(resolvingBookmarkData: data, options: .withSecurityScope, bookmarkDataIsStale: &stale),
         hosts.startAccessingSecurityScopedResource() {
        try? FileManager.default.removeItem(at: hosts.appending(path: "\(hostName).json"))
        hosts.stopAccessingSecurityScopedResource()
      }
    }
    all[connection.path] = nil
    bookmarks = all
  }

  // MARK: - Helpers

  static func hostsPath(for browser: Browser) -> String {
    applicationSupport.appending(path: browser.folder).appending(path: "NativeMessagingHosts").standardizedFileURL.path
  }

  /// The browser's name for a NativeMessagingHosts path, or its folder's name if Stash doesn't know it.
  static func name(forHosts path: String) -> String {
    if let browser = browsers.first(where: { hostsPath(for: $0) == path }) { return browser.name }
    return URL(filePath: path).deletingLastPathComponent().lastPathComponent
  }

  /// A Chromium user-data folder has a Default profile or a Local State file.
  private static func isBrowserFolder(_ url: URL) -> Bool {
    let manager = FileManager.default
    if manager.fileExists(atPath: url.appending(path: "Default").path) { return true }
    if manager.fileExists(atPath: url.appending(path: "Local State").path) { return true }
    let path = url.standardizedFileURL.path
    return browsers.contains { applicationSupport.appending(path: $0.folder).standardizedFileURL.path == path }
  }

  private static func write(in folder: URL) throws {
    try manifest().write(to: folder.appending(path: "\(hostName).json"), options: .atomic)
  }

  private static var bookmarks: [String: Data] {
    get {
      migrateLegacy()
      return UserDefaults.standard.dictionary(forKey: bookmarksKey) as? [String: Data] ?? [:]
    }
    set { UserDefaults.standard.set(newValue, forKey: bookmarksKey) }
  }

  /// Moves the one Chrome connection earlier builds kept into the per-browser list.
  private static func migrateLegacy() {
    let defaults = UserDefaults.standard
    guard let data = defaults.data(forKey: legacyKey) else { return }
    defer {
      defaults.removeObject(forKey: legacyKey)
      defaults.removeObject(forKey: legacyKey + ".child")
    }
    var stale = false
    guard let root = try? URL(resolvingBookmarkData: data, options: .withSecurityScope, bookmarkDataIsStale: &stale),
          root.startAccessingSecurityScopedResource()
    else { return }
    defer { root.stopAccessingSecurityScopedResource() }
    let child = defaults.string(forKey: legacyKey + ".child")
    let hosts = child.map { root.appending(path: $0, directoryHint: .isDirectory) } ?? root
    guard let bookmark = try? hosts.bookmarkData(options: .withSecurityScope) else { return }
    var all = defaults.dictionary(forKey: bookmarksKey) as? [String: Data] ?? [:]
    all[hosts.standardizedFileURL.path] = bookmark
    defaults.set(all, forKey: bookmarksKey)
  }
}
#endif
