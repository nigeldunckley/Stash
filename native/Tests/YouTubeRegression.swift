import Foundation

// YouTube channel references and Google Takeout subscription lists, with small inline samples.
private struct Failure: Error, CustomStringConvertible { let description: String }
private func check(_ value: Bool, _ message: String) throws { if !value { throw Failure(description: message) } }

@main struct YouTubeRegression {
  static func main() throws {
    try references()
    try inputs()
    try takeout()
    try resources()
    try failures()
    try signIn()
    print("PASS: YouTube channel references, Takeout subscriptions, API answers and Google sign-in")
  }

  static func references() throws {
    let id = "UCBJycsmduvYEL83R_U4JriQ"
    try check(YouTubeChannel.reference("youtube.com/channel/\(id)") == .id(id), "channel link")
    try check(YouTubeChannel.reference("https://www.youtube.com/feeds/videos.xml?channel_id=\(id)") == .id(id), "feed link")
    try check(YouTubeChannel.reference("@mkbhd") == .handle("@mkbhd"), "bare handle")
    try check(YouTubeChannel.reference("https://m.youtube.com/@mkbhd/videos") == .handle("@mkbhd"), "handle link")
    try check(YouTubeChannel.reference("youtube.com/user/marquesbrownlee") == .username("marquesbrownlee"), "legacy user link")
    try check(YouTubeChannel.reference("https://youtu.be/dQw4w9WgXcQ?t=3") == .video("dQw4w9WgXcQ"), "video link")
    try check(YouTubeChannel.reference("youtube.com/c/Something") == nil, "/c/ links have no lookup")
    try check(YouTubeChannel.reference("https://example.com/@mkbhd") == nil, "not YouTube")
    try check(YouTubeChannel.reference("@ab") == nil, "handles are at least three characters")
    try check(YouTubeChannel.feedURL(id) == "https://www.youtube.com/feeds/videos.xml?channel_id=\(id)", "feed address")
  }

  static func inputs() throws {
    try check(AddInput(" https://youtu.be/dQw4w9WgXcQ?t=3 ") == .video("https://youtu.be/dQw4w9WgXcQ?t=3"), "video link")
    try check(AddInput("youtube.com/shorts/abcdefghijk") == .video("https://youtube.com/shorts/abcdefghijk"), "Short without https")
    try check(AddInput("@mkbhd") == .channel("@mkbhd"), "handle")
    try check(AddInput("youtube.com/@mkbhd/videos") == .channel("youtube.com/@mkbhd/videos"), "channel link")
    try check(AddInput("example.com/story") == .page("https://example.com/story"), "web link")
    try check(AddInput("https://www.youtube.com/playlist?list=PL1") == .page("https://www.youtube.com/playlist?list=PL1"), "a playlist is a page")
    try check(AddInput("veritasium") == .words("veritasium"), "a name")
    try check(AddInput("node.js talks") == .words("node.js talks"), "words with a dot")
    try check(AddInput("https://") == .empty && AddInput("https://exa") == .empty && AddInput(" a ") == .empty, "not ready yet")
  }

  static func takeout() throws {
    let csv = "\u{FEFF}Channel Id,Channel Url,Channel Title\r\n"
      + "UCBJycsmduvYEL83R_U4JriQ,http://www.youtube.com/channel/UCBJycsmduvYEL83R_U4JriQ,Marques Brownlee\r\n"
      + "UCXuqSBlHAE6Xw-yeJA0Tunw,http://www.youtube.com/channel/UCXuqSBlHAE6Xw-yeJA0Tunw,\"Linus Tech Tips, \"\"LTT\"\"\"\r\n"
      + "UCBJycsmduvYEL83R_U4JriQ,http://www.youtube.com/channel/UCBJycsmduvYEL83R_U4JriQ,Marques Brownlee\r\n"
      + "\r\n"
      + "UCsBjURrPoezykLs9EqgamOA,http://www.youtube.com/channel/UCsBjURrPoezykLs9EqgamOA,\r\n"
    let channels = try YouTubeTakeout.parse(Data(csv.utf8))
    try check(channels.count == 3, "three channels, duplicates dropped: \(channels)")
    try check(channels[0] == .init(id: "UCBJycsmduvYEL83R_U4JriQ", title: "Marques Brownlee"), "first row")
    try check(channels[1].title == "Linus Tech Tips, \"LTT\"", "quoted title: \(channels[1].title)")
    try check(channels[2].title == "YouTube channel qgamOA", "missing title")
    // German Takeout headers.
    let german = "Kanal-ID,Kanal-URL,Kanaltitel\nUCBJycsmduvYEL83R_U4JriQ,http://www.youtube.com/channel/UCBJycsmduvYEL83R_U4JriQ,MKBHD\n"
    try check(try YouTubeTakeout.parse(Data(german.utf8)).count == 1, "translated header")
    try check((try? YouTubeTakeout.parse(Data("a,b\n1,2\n".utf8))) == nil, "not a subscriptions list")
  }

  static func resources() throws {
    try check(YouTubeResources.seconds("PT1H2M3S") == 3723, "hours, minutes, seconds")
    try check(YouTubeResources.seconds("PT59S") == 59 && YouTubeResources.seconds("PT4M") == 240, "seconds or minutes alone")
    try check(YouTubeResources.seconds("P1DT2S") == 86402, "days")
    try check(YouTubeResources.seconds("P0D") == 0 && YouTubeResources.seconds(nil) == 0 && YouTubeResources.seconds("soon") == 0, "no length")
    try check(YouTubeResources.wordsCount(seconds: 100) == 392 && YouTubeResources.wordsCount(seconds: 0) == nil, "3.92 words a second")

    func stats(_ count: String?, hidden: Bool? = nil) -> YouTubeResources.Channel.Statistics {
      .init(subscriberCount: count, hiddenSubscriberCount: hidden)
    }
    try check(YouTubeResources.subscribers(stats("19800000")) == "19.8M subscribers", "millions: \(String(describing: YouTubeResources.subscribers(stats("19800000"))))")
    try check(YouTubeResources.subscribers(stats("1000")) == "1K subscribers", "thousands")
    try check(YouTubeResources.subscribers(stats("123456")) == "123K subscribers", "hundreds of thousands")
    try check(YouTubeResources.subscribers(stats("1")) == "1 subscriber", "one")
    try check(YouTubeResources.subscribers(stats("500", hidden: true)) == nil, "hidden count")

    let json = """
    {"items":[
      {"id":"short1","snippet":{"title":"Quick one","channelId":"UCBJycsmduvYEL83R_U4JriQ"},
       "contentDetails":{"duration":"PT45S"},"status":{"embeddable":true,"madeForKids":false},
       "player":{"embedWidth":"405","embedHeight":720}},
      {"id":"long1","snippet":{"title":"Long one #shorts","channelId":"UCBJycsmduvYEL83R_U4JriQ"},
       "contentDetails":{"duration":"PT12M"},"status":{"embeddable":false,"madeForKids":true}},
      {"id":"tagged","snippet":{"title":"Tagged","description":"Watch this #Shorts","channelId":"UCBJycsmduvYEL83R_U4JriQ"},
       "contentDetails":{"duration":"PT1M"}},
      {"id":"wide","snippet":{"title":"Wide #shorts","channelId":"UCBJycsmduvYEL83R_U4JriQ"},
       "contentDetails":{"duration":"PT1M"},"player":{"embedWidth":1280,"embedHeight":720}}
    ]}
    """
    let videos = try JSONDecoder().decode(YouTubeResources.List<YouTubeResources.Video>.self, from: Data(json.utf8)).items ?? []
    try check(videos.map(YouTubeResources.isShort) == [true, false, true, false], "Shorts: \(videos.map(YouTubeResources.isShort))")
    try check(videos[1].status?.embeddable == false && videos[1].status?.madeForKids == true, "status")

    let channel = try JSONDecoder().decode(YouTubeResources.Channel.self, from: Data("""
    {"id":"UCBJycsmduvYEL83R_U4JriQ","snippet":{"title":"Marques Brownlee","customUrl":"@mkbhd",
     "thumbnails":{"default":{"url":"https://yt3.example/88"},"high":{"url":"https://yt3.example/800"}}},
     "statistics":{"subscriberCount":"19800000","hiddenSubscriberCount":false}}
    """.utf8))
    let match = YouTubeResources.match(channel)
    try check(match.feedUrl == YouTubeChannel.feedURL("UCBJycsmduvYEL83R_U4JriQ") && match.handle == "@mkbhd", "match")
    try check(match.avatar == "https://yt3.example/800" && match.subscribers == "19.8M subscribers", "avatar and count")
  }

  static func failures() throws {
    func failure(_ status: Int, _ body: String) -> YouTubeFailure { YouTubeResources.failure(status: status, body: Data(body.utf8)) }
    try check(failure(403, #"{"error":{"code":403,"message":"quota","errors":[{"reason":"quotaExceeded"}]}}"#) == .quota, "quota")
    try check(failure(400, #"{"error":{"code":400,"message":"API key not valid. Please pass a valid API key.","errors":[{"reason":"badRequest"}],"status":"INVALID_ARGUMENT"}}"#) == .badKey, "bad key")
    try check(failure(403, #"{"error":{"code":403,"message":"YouTube Data API v3 has not been used in project 1 before or it is disabled.","errors":[{"reason":"accessNotConfigured"}],"status":"PERMISSION_DENIED"}}"#) == .notEnabled, "API off")
    try check(failure(401, "{}") == .signedOut, "signed out")
    try check(failure(500, "oops") == .other(500, nil), "other")
  }

  static func signIn() throws {
    let id = "1234-abc9.apps.googleusercontent.com"
    try check(GoogleSignIn.callbackScheme(for: id) == "com.googleusercontent.apps.1234-abc9", "reversed client id")
    try check(GoogleSignIn.callbackScheme(for: "1234.example.com") == nil, "not a Google client id")
    let request = try GoogleSignIn.request(clientID: id)
    let query = URLComponents(url: request.url, resolvingAgainstBaseURL: false)?.queryItems ?? []
    func value(_ name: String) -> String? { query.first { $0.name == name }?.value }
    try check(value("redirect_uri") == "com.googleusercontent.apps.1234-abc9:/oauth2redirect", "redirect")
    try check(value("code_challenge_method") == "S256" && value("code_challenge")?.count == 43, "PKCE challenge")
    try check(value("scope") == "https://www.googleapis.com/auth/youtube.readonly", "read-only scope")
    let back = URL(string: "com.googleusercontent.apps.1234-abc9:/oauth2redirect?state=\(request.state)&code=4/abc")!
    try check(try GoogleSignIn.code(from: back, for: request) == "4/abc", "code")
    let forged = URL(string: "com.googleusercontent.apps.1234-abc9:/oauth2redirect?state=other&code=4/abc")!
    try check((try? GoogleSignIn.code(from: forged, for: request)) == nil, "state must match")
  }
}

