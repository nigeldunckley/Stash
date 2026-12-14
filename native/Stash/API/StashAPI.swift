import Foundation

/// Fixed addresses. The app no longer talks to a Stash server: the library is kept on the
/// device and synced through iCloud (see `StashStore`).
enum StashConfig {
  /// The origin the reader and YouTube player pages are loaded with. The app fetches nothing
  /// from it; YouTube's embed needs a real https origin before it will play.
  static let server = URL(string: "https://stash.nigeldunckley.com")!
}

enum StashError: LocalizedError {
  case server(String)
  /// Something that needed the old server and returns in a later version of the app.
  case paused(String)

  var errorDescription: String? {
    switch self {
    case .server(let message): return message
    case .paused(let feature): return "\(feature) is coming back soon."
    }
  }

  var isPaused: Bool {
    if case .paused = self { return true }
    return false
  }
}

/// JSON helpers shared by the store and the reader bridge.
enum StashAPI {
  static func parseDate(_ string: String) -> Date? {
    let precise = ISO8601DateFormatter()
    precise.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    if let date = precise.date(from: string) { return date }
    let plain = ISO8601DateFormatter()
    return plain.date(from: string)
  }

  /// A date as the reader's JSON writes it, or null.
  static func jsonDate(_ date: Date?) -> Any {
    guard let date else { return NSNull() }
    let formatter = ISO8601DateFormatter()
    formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    return formatter.string(from: date)
  }

  /// Invalid JSON values raise an Objective-C exception that Swift's catch cannot handle.
  /// Validate first so malformed reader messages fail as ordinary, recoverable errors.
  static func encodeRequestBody(_ body: [String: Any]) throws -> Data {
    guard JSONSerialization.isValidJSONObject(body) else {
      throw StashError.server("Stash couldn't prepare this request.")
    }
    return try JSONSerialization.data(withJSONObject: body)
  }
}
