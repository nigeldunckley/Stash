import Foundation

/// YouTube Data API v3 with your own key, as the server's services/youtube/client.ts used it.
/// Google gives each project 10,000 units a day: a search costs 100, everything else here 1.
enum YouTubeAPI {
  private static let base = URL(string: "https://www.googleapis.com/youtube/v3/")!

  static var hasKey: Bool { YouTubeKeys.apiKey != nil }

  /// One GET. With a token it's asked as you (for your subscriptions), otherwise with the key.
  static func get<Item: Decodable>(
    _ resource: String, _ parameters: [String: String], token: String? = nil, as _: Item.Type = Item.self
  ) async throws -> YouTubeResources.List<Item> {
    var parts = URLComponents(url: base.appending(path: resource), resolvingAgainstBaseURL: false)!
    var items = parameters.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
    if token == nil {
      guard let key = YouTubeKeys.apiKey else { throw YouTubeFailure.noKey }
      items.append(URLQueryItem(name: "key", value: key))
    }
    parts.queryItems = items
    var request = URLRequest(url: parts.url!, timeoutInterval: 20)
    if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
    // An iOS-restricted key checks the app's bundle id in this header.
    request.setValue(Bundle.main.bundleIdentifier, forHTTPHeaderField: "X-Ios-Bundle-Identifier")
    let (data, response) = try await URLSession.shared.data(for: request)
    let status = (response as? HTTPURLResponse)?.statusCode ?? 0
    guard status == 200 else { throw YouTubeResources.failure(status: status, body: data) }
    return try JSONDecoder().decode(YouTubeResources.List<Item>.self, from: data)
  }

  // MARK: Channels

  /// The channel a reference points at: an id, @handle, legacy user name or one of its videos.
  static func channel(_ reference: YouTubeChannel.Reference) async throws -> ChannelMatch? {
    let parameters: [String: String]
    switch reference {
    case let .id(id): parameters = ["id": id]
    case let .handle(handle): parameters = ["forHandle": handle.hasPrefix("@") ? handle : "@" + handle]
    case let .username(name): parameters = ["forUsername": name]
    case let .video(id):
      guard let video = try await videos([id]).first else { return nil }
      parameters = ["id": video.snippet.channelId]
    }
    return try await channels(parameters).first
  }

  static func channels(_ parameters: [String: String]) async throws -> [ChannelMatch] {
    let list = try await get("channels", parameters.merging(["part": "snippet,statistics"]) { a, _ in a }, as: YouTubeResources.Channel.self)
    return (list.items ?? []).map(YouTubeResources.match)
  }

  /// Channels whose name matches, best first. Costs 101 units.
  static func searchChannels(_ query: String, limit: Int = 6) async throws -> [ChannelMatch] {
    let found = try await get(
      "search", ["part": "snippet", "type": "channel", "q": query, "maxResults": String(limit)],
      as: YouTubeResources.SearchResult.self)
    let ids = (found.items ?? []).compactMap(\.id.channelId)
    guard !ids.isEmpty else { return [] }
    let matches = try await channels(["id": ids.joined(separator: ",")])
    let byID = Dictionary(matches.map { ($0.channelId, $0) }) { a, _ in a }
    return ids.compactMap { byID[$0] }
  }

  // MARK: Videos

  /// Details for up to 50 videos at a time. Videos YouTube doesn't return are private or gone.
  static func videos(_ ids: [String]) async throws -> [YouTubeResources.Video] {
    var all: [YouTubeResources.Video] = []
    for start in stride(from: 0, to: ids.count, by: 50) {
      let batch = ids[start..<min(start + 50, ids.count)]
      let list = try await get(
        "videos", ["part": "snippet,contentDetails,status,player", "id": batch.joined(separator: ","), "maxHeight": "720"],
        as: YouTubeResources.Video.self)
      all += list.items ?? []
    }
    return all
  }

  // MARK: Your subscriptions

  /// Every channel you subscribe to on YouTube, asked as you. One unit per 50 channels.
  static func subscriptions(token: String) async throws -> [YouTubeResources.Subscription] {
    var all: [YouTubeResources.Subscription] = []
    var page: String?
    repeat {
      var parameters = ["part": "snippet", "mine": "true", "maxResults": "50", "order": "alphabetical"]
      if let page { parameters["pageToken"] = page }
      let list = try await get("subscriptions", parameters, token: token, as: YouTubeResources.Subscription.self)
      all += list.items ?? []
      page = list.nextPageToken
    } while page != nil && all.count < 5000
    return all
  }
}
