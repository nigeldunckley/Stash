import CoreData
import Foundation
import SwiftData

/// Where the library lives: a SwiftData store in the App Group container (so extensions can
/// share it later), mirrored to the CloudKit private database so every device has the same
/// library. No server is involved.
@MainActor
final class StashStore {
  static let appGroup = AppGroup.identifier
  static let cloudContainer = "iCloud.com.nigeldunckley.stash"

  /// Set before first use: an in-memory store (for the preview), seeded by `seed`.
  static var inMemory = false
  static var seed: ((ModelContext) -> Void)?
  /// Called after CloudKit brings in changes from another device (and duplicates are merged).
  static var onRemoteChange: (() -> Void)?

  static let shared = StashStore()

  let container: ModelContainer
  /// Whether the store is mirrored to iCloud; false if CloudKit couldn't be set up
  /// (an unsigned build, or no iCloud account), in which case it is kept on this device only.
  let syncsWithICloud: Bool
  /// Why iCloud isn't in use, for Settings.
  let syncProblem: String?
  /// The store file in use (nil in memory).
  private(set) var storeURL: URL?

  var context: ModelContext { container.mainContext }

  private var remoteObserver: NSObjectProtocol?

  /// The store in the App Group container, shared with the extensions to come; nil if the
  /// container can't be reached (an unsigned build).
  private static func groupStoreURL() -> URL? {
    // AppGroup.supportFolder also brings the Mac's library over from the old group folder.
    guard var folder = AppGroup.supportFolder else { return nil }
    #if os(macOS)
    if AppGroup.legacyStoreStillInUse, let old = AppGroup.supportFolder(for: AppGroup.legacyIdentifier) {
      folder = old
    }
    #endif
    do {
      try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    } catch {
      print("Stash store: App Group folder unavailable: \(error)")
      return nil
    }
    return folder.appending(path: "Stash.store")
  }

  /// A library kept in the app's own folder (while the App Group wasn't available) moves into
  /// the group container once, before either is opened. Nothing moves if the group already
  /// has a library; the old files then stay where they are.
  private static func moveIntoGroup(_ group: URL) {
    let manager = FileManager.default
    let local = localStoreURL()
    guard local != group, manager.fileExists(atPath: local.path),
          !manager.fileExists(atPath: group.path) else { return }
    let folder = local.deletingLastPathComponent()
    let name = local.lastPathComponent
    // The database, its journal files, and the folder SwiftData keeps external storage in.
    let parts = [name, name + "-wal", name + "-shm", "." + local.deletingPathExtension().lastPathComponent + "_SUPPORT"]
    var moved: [(URL, URL)] = []
    for part in parts {
      let from = folder.appending(path: part)
      guard manager.fileExists(atPath: from.path) else { continue }
      let to = group.deletingLastPathComponent().appending(path: part)
      do {
        try manager.moveItem(at: from, to: to)
        moved.append((from, to))
      } catch {
        // Put back anything already moved, so the library stays whole in one place.
        print("Stash store: couldn't move \(part) into the App Group: \(error)")
        for (from, to) in moved.reversed() { try? manager.moveItem(at: to, to: from) }
        return
      }
    }
    print("Stash store: moved the library into the App Group container")
  }

  /// The app's own Application Support folder, used when the App Group isn't available.
  private static func localStoreURL() -> URL {
    let base = (try? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true))
      ?? URL(fileURLWithPath: NSTemporaryDirectory())
    let folder = base.appending(path: Bundle.main.bundleIdentifier ?? "com.nigeldunckley.stash", directoryHint: .isDirectory)
    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    return folder.appending(path: "Stash.store")
  }
  private var pendingMerge: Task<Void, Never>?

  private init() {
    let schema = Schema(StoreSchema.models)
    if Self.inMemory {
      let configuration = ModelConfiguration("Preview", schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
      // An in-memory store can't fail to open short of the schema itself being wrong.
      container = try! ModelContainer(for: schema, configurations: configuration)
      syncsWithICloud = false
      syncProblem = "The preview keeps its library in memory."
      Self.seed?(container.mainContext)
      try? container.mainContext.save()
      return
    }
    // Explicit file addresses throughout: SwiftData's default is a shared "default.store"
    // in Application Support, which other unsandboxed Mac apps also use.
    // The App Group copy first, so extensions can share it; if macOS won't let the app write
    // there, the app's own folder, still synced with iCloud. Only if CloudKit itself can't
    // start does the library stay on this device.
    let group = Self.groupStoreURL()
    if let group { Self.moveIntoGroup(group) }
    let places = [group, Self.localStoreURL()].compactMap { $0 }
    var opened: ModelContainer?
    var failure: Error?
    for url in places where opened == nil {
      do {
        opened = try ModelContainer(for: schema, configurations: ModelConfiguration(
          "Stash", schema: schema, url: url, cloudKitDatabase: .private(Self.cloudContainer)))
        storeURL = url
      } catch {
        print("Stash store: couldn't open \(url.path) with iCloud: \(error)")
        failure = error
      }
    }
    if let opened {
      container = opened
      syncsWithICloud = true
      syncProblem = nil
    } else {
      for url in places where opened == nil {
        opened = try? ModelContainer(for: schema, configurations: ModelConfiguration(
          "Stash", schema: schema, url: url, cloudKitDatabase: .none))
        if opened != nil { storeURL = url }
      }
      guard let opened else { fatalError("Stash couldn't open its library: \(String(describing: failure))") }
      container = opened
      syncsWithICloud = false
      syncProblem = "iCloud sync couldn't start, so the library is kept on this device. (\(failure?.localizedDescription ?? "Unknown error"))"
    }
    container.mainContext.autosaveEnabled = true
    observeRemoteChanges()
    // Copies made on two devices before they synced are merged on launch, too.
    StoreMerge.mergeDuplicates(in: container.mainContext)
  }

  /// CloudKit imports arrive on a background context and post this notification. Merge any
  /// duplicates they brought (same id from two devices), then tell open lists to refresh.
  private func observeRemoteChanges() {
    remoteObserver = NotificationCenter.default.addObserver(
      forName: .NSPersistentStoreRemoteChange, object: nil, queue: .main
    ) { [weak self] _ in
      MainActor.assumeIsolated { self?.scheduleMerge() }
    }
  }

  /// Imports come in bursts; merge once they settle.
  private func scheduleMerge() {
    pendingMerge?.cancel()
    pendingMerge = Task { [weak self] in
      try? await Task.sleep(for: .milliseconds(600))
      guard !Task.isCancelled, let self else { return }
      StoreMerge.mergeDuplicates(in: self.context)
      Self.onRemoteChange?()
    }
  }

  /// Saves pending changes. If that fails the changes are rolled back, so what's shown never
  /// claims something was kept that wasn't, and the error goes to the caller to report.
  func save() throws {
    do {
      try context.save()
    } catch {
      context.rollback()
      print("Stash store: save failed: \(error)")
      throw StashError.server("Stash couldn't save that change. Try again.")
    }
  }

  // MARK: Lookups

  func item(_ id: String) -> StoredItem? {
    var descriptor = FetchDescriptor<StoredItem>(predicate: #Predicate { $0.id == id })
    descriptor.fetchLimit = 1
    return try? context.fetch(descriptor).first
  }

  func items() -> [StoredItem] {
    (try? context.fetch(FetchDescriptor<StoredItem>())) ?? []
  }

  /// Posts and videos from what you follow that haven't been seen, archived and deleted ones included.
  func unseenItems() -> [StoredItem] {
    let unseen = #Predicate<StoredItem> { $0.folder == "following" && $0.seenAt == nil }
    return (try? context.fetch(FetchDescriptor(predicate: unseen))) ?? []
  }

  func highlight(_ id: String) -> StoredHighlight? {
    var descriptor = FetchDescriptor<StoredHighlight>(predicate: #Predicate { $0.id == id })
    descriptor.fetchLimit = 1
    return try? context.fetch(descriptor).first
  }

  func highlights() -> [StoredHighlight] {
    (try? context.fetch(FetchDescriptor<StoredHighlight>())) ?? []
  }

  func subscription(_ id: String) -> StoredSubscription? {
    var descriptor = FetchDescriptor<StoredSubscription>(predicate: #Predicate { $0.id == id })
    descriptor.fetchLimit = 1
    return try? context.fetch(descriptor).first
  }

  func subscriptions() -> [StoredSubscription] {
    (try? context.fetch(FetchDescriptor<StoredSubscription>())) ?? []
  }

  func collections() -> [StoredCollection] {
    let descriptor = FetchDescriptor<StoredCollection>(sortBy: [SortDescriptor(\.sortOrder), SortDescriptor(\.name)])
    return (try? context.fetch(descriptor)) ?? []
  }

  func collection(_ id: String) -> StoredCollection? {
    var descriptor = FetchDescriptor<StoredCollection>(predicate: #Predicate { $0.id == id })
    descriptor.fetchLimit = 1
    return try? context.fetch(descriptor).first
  }

  // MARK: Settings

  /// A stored JSON value (a dictionary, array, string, number or bool), or nil.
  func setting(_ key: String) -> Any? {
    guard let data = settingRecord(key)?.data else { return nil }
    return try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
  }

  func setSetting(_ key: String, _ value: Any?) throws {
    var data: Data?
    if let value {
      guard JSONSerialization.isValidJSONObject([value]) else {
        throw StashError.server("Stash couldn't save that setting.")
      }
      data = try JSONSerialization.data(withJSONObject: value, options: [.fragmentsAllowed])
    }
    if let record = settingRecord(key) {
      record.data = data
      record.updatedAt = .now
    } else {
      context.insert(StoredSetting(key: key, data: data))
    }
    try save()
  }

  /// Every setting, keyed, as the server's personalization `fields` were.
  func allSettings() -> [String: Any] {
    let records = (try? context.fetch(FetchDescriptor<StoredSetting>())) ?? []
    var fields: [String: Any] = [:]
    for record in records.sorted(by: { ($0.updatedAt ?? .distantPast) < ($1.updatedAt ?? .distantPast) }) {
      if let data = record.data, let value = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) {
        fields[record.key] = value
      }
    }
    return fields
  }

  private func settingRecord(_ key: String) -> StoredSetting? {
    var descriptor = FetchDescriptor<StoredSetting>(
      predicate: #Predicate { $0.key == key }, sortBy: [SortDescriptor(\.updatedAt, order: .reverse)])
    descriptor.fetchLimit = 1
    return try? context.fetch(descriptor).first
  }
}
