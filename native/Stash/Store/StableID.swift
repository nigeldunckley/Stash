import CryptoKit
import Foundation

/// Ids that every device works out the same way, so saving the same link (or following the
/// same feed) on the Mac and the iPhone writes the same record rather than two.
enum StableID {
  /// An item's id: SHA-256 of its normalised address, in hex. Every link to one YouTube video
  /// (youtu.be, m.youtube.com, embed, Shorts, with or without a timestamp) gives the same id.
  static func item(url: String) -> String {
    if let link = URL(string: url.trimmingCharacters(in: .whitespacesAndNewlines)),
       let video = YouTubeLink.videoID(link) {
      return hash("item:https://www.youtube.com/watch?v=" + video)
    }
    return hash("item:" + normalise(url))
  }

  /// A subscription's id: SHA-256 of its normalised feed address.
  static func subscription(feedURL: String) -> String { hash("feed:" + normalise(feedURL)) }

  /// A highlight's id is made by the reader (a UUID), so it needs nothing here.

  static func hash(_ text: String) -> String {
    SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
  }

  /// The same clean-up the server's `cleanUrl` and `normalize-url` do: lower-case scheme and
  /// host, no "www.", no default port, no fragment, no utm_ tracking (nor Twitter's s and t),
  /// query items sorted, and no trailing slash. Something that isn't a web address is
  /// returned trimmed.
  static func normalise(_ text: String) -> String {
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard var parts = URLComponents(string: trimmed), let scheme = parts.scheme?.lowercased(),
          ["http", "https"].contains(scheme), var host = parts.host?.lowercased(), !host.isEmpty else {
      return trimmed
    }
    if host.hasPrefix("www.") { host.removeFirst(4) }
    parts.scheme = scheme
    parts.host = host
    if (scheme == "https" && parts.port == 443) || (scheme == "http" && parts.port == 80) { parts.port = nil }
    parts.fragment = nil
    let isTweet = host == "twitter.com" || host == "x.com"
    let kept = (parts.queryItems ?? []).filter { item in
      let name = item.name.lowercased()
      if name.hasPrefix("utm_") { return false }
      if isTweet && (name == "s" || name == "t") { return false }
      return true
    }
    parts.queryItems = kept.isEmpty ? nil : kept.sorted { ($0.name, $0.value ?? "") < ($1.name, $1.value ?? "") }
    var path = parts.percentEncodedPath
    while path.count > 1 && path.hasSuffix("/") { path.removeLast() }
    if path == "/" { path = "" }
    parts.percentEncodedPath = path
    return parts.string ?? trimmed
  }
}
