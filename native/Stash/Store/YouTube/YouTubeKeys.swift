import Foundation
import Security

/// Your YouTube Data API key and Google OAuth client id, kept in the Keychain and synced to
/// your other devices by iCloud Keychain, so they're entered once. They're yours: Stash ships
/// with neither.
enum YouTubeKeys {
  private static let service = "com.nigeldunckley.stash.youtube"

  static var apiKey: String? {
    get { read("apiKey") }
    set { write("apiKey", newValue) }
  }

  /// An "iOS" OAuth client id from Google Cloud, used to sign in for importing subscriptions.
  static var clientID: String? {
    get { read("clientID") }
    set { write("clientID", newValue) }
  }

  private static func query(_ account: String) -> [String: Any] {
    [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: service,
      kSecAttrAccount as String: account,
      kSecAttrSynchronizable as String: kCFBooleanTrue!,
      kSecUseDataProtectionKeychain as String: true,
    ]
  }

  private static func read(_ account: String) -> String? {
    var request = query(account)
    request[kSecReturnData as String] = true
    request[kSecMatchLimit as String] = kSecMatchLimitOne
    var result: AnyObject?
    guard SecItemCopyMatching(request as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
    let text = String(decoding: data, as: UTF8.self)
    return text.isEmpty ? nil : text
  }

  private static func write(_ account: String, _ value: String?) {
    let value = value?.trimmingCharacters(in: .whitespacesAndNewlines)
    SecItemDelete(query(account) as CFDictionary)
    guard let value, !value.isEmpty else { return }
    var item = query(account)
    item[kSecValueData as String] = Data(value.utf8)
    item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
    let status = SecItemAdd(item as CFDictionary, nil)
    if status != errSecSuccess { print("Stash YouTube: couldn't keep \(account) in the Keychain (\(status))") }
  }
}
