import Foundation

// The parts of YouTube Data API v3 answers Stash reads, and the rules the server applied to them
// (services/youtube/client.ts). Nothing here talks to YouTube, so the tests can check it.

enum YouTubeResources {
  struct List<Item: Decodable>: Decodable {
    var items: [Item]?
    var nextPageToken: String?
  }

  struct Thumbnail: Decodable { var url: String? }

  struct Channel: Decodable {
    struct Snippet: Decodable {
      var title: String
      var customUrl: String?
      var thumbnails: [String: Thumbnail]?
    }
    struct Statistics: Decodable {
      var subscriberCount: String?
      var hiddenSubscriberCount: Bool?
    }
    var id: String
    var snippet: Snippet
    var statistics: Statistics?
  }

  /// search.list answers ids only; channels.list fills in the rest.
  struct SearchResult: Decodable {
    struct ID: Decodable { var channelId: String? }
    var id: ID
  }

  struct Video: Decodable {
    struct Snippet: Decodable {
      var title: String
      var channelId: String
      var channelTitle: String?
      var description: String?
      var liveBroadcastContent: String?
    }
    struct ContentDetails: Decodable { var duration: String? }
    struct Status: Decodable {
      var embeddable: Bool?
      var madeForKids: Bool?
      var privacyStatus: String?
    }
    struct Player: Decodable {
      var embedWidth: Dimension?
      var embedHeight: Dimension?
    }
    var id: String
    var snippet: Snippet
    var contentDetails: ContentDetails?
    var status: Status?
    var player: Player?
  }

  /// The player's embed size, which YouTube sends as a number or a string.
  struct Dimension: Decodable {
    var value: Double
    init(from decoder: Decoder) throws {
      let container = try decoder.singleValueContainer()
      if let number = try? container.decode(Double.self) { value = number; return }
      value = Double(try container.decode(String.self)) ?? 0
    }
  }

  struct Subscription: Decodable {
    struct Snippet: Decodable {
      struct Resource: Decodable { var channelId: String? }
      var title: String
      var resourceId: Resource
      var thumbnails: [String: Thumbnail]?
    }
    var snippet: Snippet
  }

  struct ErrorBody: Decodable {
    struct Detail: Decodable {
      struct Reason: Decodable { var reason: String? }
      var code: Int?
      var message: String?
      var errors: [Reason]?
      var status: String?
    }
    var error: Detail
  }

  // MARK: Rules

  static func thumbnail(_ images: [String: Thumbnail]?) -> String? {
    images?["high"]?.url ?? images?["medium"]?.url ?? images?["default"]?.url
  }

  /// ISO 8601 durations as YouTube writes them: "PT1H2M3S" -> 3723, "P1DT2S" -> 86402.
  static func seconds(_ duration: String?) -> Double {
    guard let duration, let match = duration.wholeMatch(of: #/P(?:(\d+)D)?(?:T(?:(\d+)H)?(?:(\d+)M)?(?:(\d+(?:\.\d+)?)S)?)?/#) else { return 0 }
    let days = Double(match.1 ?? "0") ?? 0, hours = Double(match.2 ?? "0") ?? 0
    let minutes = Double(match.3 ?? "0") ?? 0, secs = Double(match.4 ?? "0") ?? 0
    return days * 86400 + hours * 3600 + minutes * 60 + secs
  }

  /// YouTube's API has no Shorts flag. A Short is at most three minutes long and vertical or
  /// square, or tagged #shorts when YouTube doesn't know its shape.
  static func isShort(_ video: Video) -> Bool {
    let length = seconds(video.contentDetails?.duration)
    guard length > 0, length <= 180 else { return false }
    if let width = video.player?.embedWidth?.value, let height = video.player?.embedHeight?.value, width > 0, height > 0 {
      return height >= width
    }
    let text = "\(video.snippet.title) \(video.snippet.description ?? "")"
    return text.range(of: #"#shorts\b"#, options: [.regularExpression, .caseInsensitive]) != nil
  }

  /// "1234567" -> "1.2M subscribers"; nil when the channel hides its count.
  static func subscribers(_ statistics: Channel.Statistics?) -> String? {
    guard let statistics, statistics.hiddenSubscriberCount != true,
          let text = statistics.subscriberCount, let count = Double(text) else { return nil }
    func short(_ value: Double, _ suffix: String) -> String {
      let rounded = value >= 100 ? String(format: "%.0f", value) : String(format: "%.1f", value)
      return (rounded.hasSuffix(".0") ? String(rounded.dropLast(2)) : rounded) + suffix
    }
    let number: String
    switch count {
    case 1_000_000_000...: number = short(count / 1_000_000_000, "B")
    case 1_000_000...: number = short(count / 1_000_000, "M")
    case 1_000...: number = short(count / 1_000, "K")
    default: number = String(Int(count))
    }
    return "\(number) \(count == 1 ? "subscriber" : "subscribers")"
  }

  /// The words the video job stored for a video's length: 3.92 a second.
  static func wordsCount(seconds: Double) -> Int? {
    seconds > 0 ? Int((seconds * 3.92).rounded()) : nil
  }

  /// A channel as the Watch add box shows it.
  static func match(_ channel: Channel) -> ChannelMatch {
    ChannelMatch(
      channelId: channel.id, feedUrl: YouTubeChannel.feedURL(channel.id), title: channel.snippet.title,
      handle: channel.snippet.customUrl, avatar: thumbnail(channel.snippet.thumbnails),
      subscribers: subscribers(channel.statistics))
  }

  /// What went wrong, from an error answer's body.
  static func failure(status: Int, body: Data) -> YouTubeFailure {
    let detail = (try? JSONDecoder().decode(ErrorBody.self, from: body))?.error
    let reasons = Set((detail?.errors ?? []).compactMap(\.reason))
    if !reasons.isDisjoint(with: ["quotaExceeded", "dailyLimitExceeded", "rateLimitExceeded", "userRateLimitExceeded"]) {
      return .quota
    }
    if reasons.contains("keyInvalid") || detail?.message?.contains("API key not valid") == true { return .badKey }
    if reasons.contains("accessNotConfigured") || detail?.status == "PERMISSION_DENIED" && detail?.message?.contains("has not been used") == true {
      return .notEnabled
    }
    if status == 401 { return .signedOut }
    return .other(status, detail?.message)
  }
}

enum YouTubeFailure: LocalizedError, Equatable {
  /// No API key in Settings › YouTube.
  case noKey
  case badKey
  /// The key's project doesn't have YouTube Data API v3 turned on.
  case notEnabled
  /// The day's 10,000 units are used up. They come back at midnight Pacific time.
  case quota
  case signedOut
  case other(Int, String?)

  var errorDescription: String? {
    switch self {
    case .noKey: return "Add a YouTube API key in Settings › YouTube to find channels by name or @handle."
    case .badKey: return "YouTube didn't accept the API key in Settings › YouTube. Check it and save it again."
    case .notEnabled: return "Turn on YouTube Data API v3 for your API key's project in Google Cloud, then try again."
    case .quota: return "Today's YouTube allowance is used up. It resets at midnight Pacific time; new videos still arrive from channel feeds."
    case .signedOut: return "Google signed you out. Try importing again."
    case let .other(status, message): return message.map { "YouTube said: \($0)" } ?? "YouTube answered with an error (\(status))."
    }
  }
}
