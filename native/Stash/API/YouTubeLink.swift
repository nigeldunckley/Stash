import Foundation

/// YouTube video links in any of their forms: watch, youtu.be, Shorts, embed and live,
/// on www., m. or music. hosts.
enum YouTubeLink {
  static func videoID(_ url: URL) -> String? {
    guard let host = url.host()?.lowercased() else { return nil }
    if host == "youtu.be" || host == "www.youtu.be" {
      let id = String(url.path().dropFirst().prefix(11))
      return id.isEmpty ? nil : id
    }
    guard host == "youtube.com" || host.hasSuffix(".youtube.com") else { return nil }
    if let v = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "v" })?.value,
       !v.isEmpty {
      return String(v.prefix(11))
    }
    let parts = url.path().split(separator: "/")
    if parts.count >= 2, ["shorts", "embed", "live", "v"].contains(String(parts[0])) {
      return String(parts[1].prefix(11))
    }
    return nil
  }

  static func isVideo(_ text: String) -> Bool {
    URL(string: text).flatMap(videoID) != nil
  }

  /// One address per video, as the server's `canonicalYouTubeUrl` gives it: the watch page
  /// with no timestamp or other parameters, or `/shorts/ID` for a Short. Anything that isn't a
  /// video comes back unchanged.
  static func canonical(_ text: String) -> String {
    guard let url = URL(string: text), let id = videoID(url) else { return text }
    let isShort = url.path().split(separator: "/").first == "shorts"
    return isShort ? "https://www.youtube.com/shorts/\(id)" : "https://www.youtube.com/watch?v=\(id)"
  }
}
