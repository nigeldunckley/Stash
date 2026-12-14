import Foundation

// Deterministic ids: one id per video and per normalised address, whichever device saves it.
private struct Failure: Error, CustomStringConvertible { let description: String }
private func check(_ value: Bool, _ message: String) throws { if !value { throw Failure(description: message) } }

@main struct StableIDRegression {
  static func main() throws {
    let id = "M7lc1UVf-VE"
    let forms = [
      "https://www.youtube.com/watch?v=\(id)",
      "https://youtu.be/\(id)",
      "https://youtu.be/\(id)?t=42",
      "https://www.youtube.com/watch?v=\(id)&t=30",
      "https://www.youtube.com/watch?t=30s&v=\(id)&list=PL123",
      "https://m.youtube.com/watch?v=\(id)",
      "https://music.youtube.com/watch?v=\(id)&feature=share",
      "https://youtube.com/shorts/\(id)",
      "https://www.youtube.com/shorts/\(id)?feature=share",
      "https://www.youtube.com/embed/\(id)?start=10",
      "https://www.youtube.com/live/\(id)",
      "  https://www.youtube.com/watch?v=\(id)#comments  ",
    ]
    let expected = StableID.item(url: forms[0])
    for form in forms {
      try check(StableID.item(url: form) == expected, "\(form) should share the watch page's id")
    }

    try check(YouTubeLink.canonical("https://youtu.be/\(id)?t=42") == "https://www.youtube.com/watch?v=\(id)", "youtu.be canonical")
    try check(YouTubeLink.canonical("https://m.youtube.com/watch?v=\(id)&t=30") == "https://www.youtube.com/watch?v=\(id)", "m. canonical")
    try check(YouTubeLink.canonical("https://www.youtube.com/embed/\(id)") == "https://www.youtube.com/watch?v=\(id)", "embed canonical")
    try check(YouTubeLink.canonical("https://youtube.com/shorts/\(id)?feature=share") == "https://www.youtube.com/shorts/\(id)", "Shorts keep their address, as on the server")
    try check(YouTubeLink.canonical("https://example.com/a?b=1") == "https://example.com/a?b=1", "non-video unchanged")
    try check(StableID.item(url: "https://www.youtube.com/watch?v=aaaaaaaaaaa") != expected, "different videos differ")

    // Ordinary pages: tracking, case, www., trailing slash and fragment don't matter.
    let page = StableID.item(url: "https://example.com/post?a=1&b=2")
    for form in ["HTTPS://WWW.Example.com/post/?b=2&a=1&utm_source=x#top", "https://example.com:443/post?a=1&b=2"] {
      try check(StableID.item(url: form) == page, "\(form) should match the plain address")
    }
    try check(StableID.item(url: "https://example.com/Post?a=1&b=2") != page, "paths stay case-sensitive")
    try check(StableID.subscription(feedURL: "https://www.example.com/feed/") == StableID.subscription(feedURL: "https://example.com/feed"), "feed ids normalise")
    try check(expected.count == 64 && expected.allSatisfy(\.isHexDigit), "ids are SHA-256 hex")

    print("PASS: stable ids give one id per YouTube video (\(forms.count) link forms) and per normalised address")
  }
}
