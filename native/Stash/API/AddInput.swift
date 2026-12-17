import Foundation

/// What a typed, pasted or dropped value is, so adding it can offer the right thing.
enum AddInput: Equatable {
  /// Nothing yet, or an address that's only just been started.
  case empty
  /// A YouTube video, by its full address.
  case video(String)
  /// A YouTube channel: a link to it, or its @handle.
  case channel(String)
  /// Any other web address.
  case page(String)
  /// Not a link, so a name to search for.
  case words(String)

  init(_ text: String) {
    let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
    if value.count < 2 {
      self = .empty
    } else if Self.isLink(value) {
      let full = Self.url(value)?.absoluteString ?? value
      if Self.isVideoLink(value) {
        self = .video(full)
      } else {
        // A playlist or a /c/ address isn't something YouTube can look a channel up by.
        self = YouTubeChannel.reference(value) == nil ? .page(full) : .channel(value)
      }
    } else if Self.looksLikeYouTube(value) {
      self = .channel(value)
    } else if value.range(of: "^https?:", options: [.regularExpression, .caseInsensitive]) != nil {
      self = .empty
    } else {
      self = .words(value)
    }
  }

  static func url(_ value: String) -> URL? {
    URL(string: value.range(of: "^https?://", options: [.regularExpression, .caseInsensitive]) != nil ? value : "https://\(value)")
  }

  static func isLink(_ value: String) -> Bool {
    guard !value.contains(" "), value.contains("."), let host = url(value)?.host() else { return false }
    return host.contains(".")
  }

  /// An @handle on its own, or any address on YouTube.
  static func looksLikeYouTube(_ value: String) -> Bool {
    if value.range(of: #"^@[\w.-]{3,}$"#, options: .regularExpression) != nil { return true }
    guard let host = url(value)?.host()?.lowercased() else { return false }
    return host == "youtube.com" || host.hasSuffix(".youtube.com") || host == "youtu.be"
  }

  static func isVideoLink(_ value: String) -> Bool {
    url(value).flatMap(YouTubeLink.videoID) != nil
  }
}
