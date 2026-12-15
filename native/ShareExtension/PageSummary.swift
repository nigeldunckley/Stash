import Foundation

/// What the Share sheet's card shows about a link: its title, site, picture and length,
/// read from the page's Open Graph tags (or YouTube's oEmbed for a video).
struct PageSummary: Equatable, Sendable {
  var title: String?
  var site: String?
  var image: URL?
  /// Minutes to read, for an article.
  var minutes: Int?

  static func load(url: URL, title: String?, html: String?) async -> PageSummary {
    if let id = YouTubeLink.videoID(url) {
      return await video(id: id, url: url, title: title)
    }
    var page = html.flatMap { $0.isEmpty ? nil : $0 }
    if page == nil { page = await fetch(url) }
    var summary = page.map { parse($0, base: url) } ?? PageSummary()
    if summary.title == nil { summary.title = title }
    if summary.site == nil { summary.site = host(url) }
    return summary
  }

  static func host(_ url: URL) -> String? {
    guard let host = url.host() else { return nil }
    return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
  }

  private static func video(id: String, url: URL, title: String?) async -> PageSummary {
    var summary = PageSummary(title: title, site: "YouTube", image: URL(string: "https://i.ytimg.com/vi/\(id)/hqdefault.jpg"))
    var parts = URLComponents(string: "https://www.youtube.com/oembed")!
    parts.queryItems = [.init(name: "url", value: "https://www.youtube.com/watch?v=\(id)"), .init(name: "format", value: "json")]
    struct OEmbed: Decodable { var title: String?; var author_name: String? }
    if let address = parts.url,
       let (data, _) = try? await session.data(from: address),
       let embed = try? JSONDecoder().decode(OEmbed.self, from: data) {
      summary.title = embed.title ?? summary.title
      summary.site = embed.author_name ?? summary.site
    }
    return summary
  }

  private static let session: URLSession = {
    let configuration = URLSessionConfiguration.ephemeral
    configuration.timeoutIntervalForRequest = 8
    configuration.httpAdditionalHeaders = ["Accept": "text/html"]
    return URLSession(configuration: configuration)
  }()

  private static func fetch(_ url: URL) async -> String? {
    guard let (data, response) = try? await session.data(from: url),
          (response as? HTTPURLResponse)?.statusCode ?? 200 < 400,
          data.count < 6 * 1024 * 1024 else { return nil }
    return String(decoding: data, as: UTF8.self)
  }

  /// Reads the meta tags and estimates the length from the article (or the body's) text.
  static func parse(_ html: String, base: URL) -> PageSummary {
    var meta: [String: String] = [:]
    for tag in matches(#"<meta\b[^>]*>"#, in: html) {
      guard let key = attribute("property", in: tag) ?? attribute("name", in: tag),
            let content = attribute("content", in: tag), !content.isEmpty else { continue }
      let name = key.lowercased()
      if meta[name] == nil { meta[name] = decode(content) }
    }
    let documentTitle = matches(#"<title[^>]*>[\s\S]*?</title>"#, in: html).first.map {
      decode($0.replacingOccurrences(of: #"<[^>]+>"#, with: "", options: .regularExpression))
    }
    let image = (meta["og:image"] ?? meta["og:image:url"] ?? meta["twitter:image"]).flatMap { URL(string: $0, relativeTo: base)?.absoluteURL }
    return PageSummary(
      title: clean(meta["og:title"] ?? meta["twitter:title"] ?? documentTitle),
      site: clean(meta["og:site_name"]),
      image: image?.scheme?.hasPrefix("http") == true ? image : nil,
      minutes: minutes(html))
  }

  static func minutes(_ html: String) -> Int? {
    let body = matches(#"<article\b[\s\S]*?</article>"#, in: html).max(by: { $0.count < $1.count })
      ?? matches(#"<body\b[\s\S]*</body>"#, in: html).first ?? html
    let text = body
      .replacingOccurrences(of: #"<(script|style|noscript|svg|nav|footer|header|aside)\b[\s\S]*?</\1>"#, with: " ", options: [.regularExpression, .caseInsensitive])
      .replacingOccurrences(of: #"<[^>]+>"#, with: " ", options: .regularExpression)
    let words = text.split(whereSeparator: { $0.isWhitespace }).count
    guard words > 80 else { return nil }
    return max(1, Int((Double(words) / 230).rounded()))
  }

  private static func clean(_ text: String?) -> String? {
    let trimmed = text?.trimmingCharacters(in: .whitespacesAndNewlines)
    return trimmed?.isEmpty == false ? trimmed : nil
  }

  private static func matches(_ pattern: String, in text: String) -> [String] {
    guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return [] }
    let range = NSRange(text.startIndex..., in: text)
    return regex.matches(in: text, range: range).compactMap { Range($0.range, in: text).map { String(text[$0]) } }
  }

  private static func attribute(_ name: String, in tag: String) -> String? {
    let pattern = #"\b"# + name + #"\s*=\s*("([^"]*)"|'([^']*)'|([^\s>]+))"#
    guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
          let match = regex.firstMatch(in: tag, range: NSRange(tag.startIndex..., in: tag)) else { return nil }
    for group in 2...4 {
      if let range = Range(match.range(at: group), in: tag) { return String(tag[range]) }
    }
    return nil
  }

  private static func decode(_ text: String) -> String {
    var result = text
    for (entity, character) in [("&amp;", "&"), ("&quot;", "\""), ("&#39;", "'"), ("&#x27;", "'"), ("&apos;", "'"),
                                ("&lt;", "<"), ("&gt;", ">"), ("&nbsp;", " "), ("&#8217;", "’"), ("&#8216;", "‘"),
                                ("&#8220;", "“"), ("&#8221;", "”"), ("&#8211;", "–"), ("&#8212;", "—"), ("&rsquo;", "’"),
                                ("&lsquo;", "‘"), ("&ldquo;", "“"), ("&rdquo;", "”"), ("&ndash;", "–"), ("&mdash;", "—")] {
      result = result.replacingOccurrences(of: entity, with: character)
    }
    return result
  }
}
