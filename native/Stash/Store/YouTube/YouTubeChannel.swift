import Foundation

/// Telling YouTube channel addresses apart, as the server's utils/youtubeChannel.ts did.
/// Nothing here talks to YouTube.
enum YouTubeChannel {
  /// What a typed or pasted value points at.
  enum Reference: Equatable {
    /// A `UC…` id, from /channel/UC… or a channel feed's ?channel_id=.
    case id(String)
    /// An @handle, typed on its own or from youtube.com/@handle.
    case handle(String)
    /// A legacy youtube.com/user/name address.
    case username(String)
    /// A video, whose channel YouTube has to be asked for.
    case video(String)
  }

  static func feedURL(_ id: String) -> String {
    "https://www.youtube.com/feeds/videos.xml?channel_id=\(id)"
  }

  static func pageURL(_ id: String) -> String {
    "https://www.youtube.com/channel/\(id)"
  }

  static func isChannelID(_ value: String) -> Bool {
    value.wholeMatch(of: #/UC[\w-]{22}/#) != nil
  }

  /// "@name" (3 to 30 letters, digits, dots, dashes or underscores), with or without the @.
  static func isHandle(_ value: String) -> Bool {
    value.wholeMatch(of: #/@?[\w.-]{3,30}/#) != nil
  }

  /// The reference in a typed value: an @handle on its own, or any YouTube address.
  /// Nil if it isn't YouTube, or is a /c/ address (which YouTube has no lookup for).
  static func reference(_ value: String) -> Reference? {
    let text = value.trimmingCharacters(in: .whitespacesAndNewlines)
    if text.hasPrefix("@"), isHandle(text) { return .handle(text) }
    let link = text.range(of: "^https?://", options: [.regularExpression, .caseInsensitive]) != nil ? text : "https://" + text
    guard let url = URL(string: link) else { return nil }
    if let id = channelID(url) { return .id(id) }
    if let video = YouTubeLink.videoID(url) { return .video(video) }
    guard let host = url.host()?.lowercased(), host == "youtube.com" || host.hasSuffix(".youtube.com") else { return nil }
    let parts = url.path().split(separator: "/").map { $0.removingPercentEncoding ?? String($0) }
    if let first = parts.first, first.hasPrefix("@"), isHandle(first) { return .handle(first) }
    if parts.count >= 2, parts[0] == "user" { return .username(parts[1]) }
    return nil
  }

  /// "UC…" from youtube.com/channel/UC… or a feed's ?channel_id=UC….
  static func channelID(_ url: URL) -> String? {
    guard let host = url.host()?.lowercased(), host == "youtube.com" || host.hasSuffix(".youtube.com") else { return nil }
    if let id = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?
      .first(where: { $0.name == "channel_id" })?.value, isChannelID(id) {
      return id
    }
    let parts = url.path().split(separator: "/")
    if parts.count >= 2, parts[0] == "channel", isChannelID(String(parts[1])) { return String(parts[1]) }
    return nil
  }
}

/// A channel found on YouTube, to follow.
struct ChannelMatch: Decodable, Identifiable, Hashable {
  let channelId: String
  let feedUrl: String
  let title: String
  let handle: String?
  let avatar: String?
  let subscribers: String?
  var id: String { channelId }
}
