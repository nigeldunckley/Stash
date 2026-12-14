import Foundation

/// Settings that follow you between devices (Watch's order and Hide Shorts, The Edition's
/// issues), each a JSON value under a key, kept in the local store and synced through iCloud.
enum Personalization {
  @MainActor
  static func fields() async throws -> [String: Any] {
    StashStore.shared.allSettings()
  }

  /// Changes one entry, leaving everything else kept there as it is.
  @MainActor
  @discardableResult
  static func update(_ key: String, _ change: (Any?) -> Any) async throws -> [String: Any] {
    let store = StashStore.shared
    try store.setSetting(key, change(store.setting(key)))
    return store.allSettings()
  }
}
