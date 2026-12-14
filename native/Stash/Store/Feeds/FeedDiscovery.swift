import Foundation

/// Finding a site's feed from its page: the page's alternate links for RSS, Atom and JSON
/// Feed, then the usual paths. Pure parsing here; FeedFetcher does the network part.
enum FeedDiscovery {
  static let feedTypes = ["application/rss+xml", "application/atom+xml", "application/feed+json", "application/json", "application/rdf+xml", "text/xml", "application/xml"]

  /// Feed links in the page's head, in page order, leaving out comment feeds.
  static func candidates(in html: String, page: URL) -> [URL] {
    var found: [URL] = []
    for tag in linkTags(in: head(of: html)) {
      let rel = (tag["rel"] ?? "").lowercased().split(separator: " ").map(String.init)
      let type = (tag["type"] ?? "").lowercased().split(separator: ";").first.map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
      guard rel.contains("alternate"), feedTypes.contains(type),
            let url = FeedParser.resolve(tag["href"], page) else { continue }
      let title = (tag["title"] ?? "").lowercased()
      let path = url.path().lowercased()
      if title.contains("comment") || path.contains("/comments/") { continue }
      if !found.contains(url) { found.append(url) }
    }
    return found
  }

  /// The site's icon: a touch icon or icon link, else /favicon.ico.
  static func icon(in html: String, page: URL) -> URL? {
    let tags = linkTags(in: head(of: html))
    for wanted in ["apple-touch-icon", "icon", "shortcut icon"] {
      if let tag = tags.first(where: { ($0["rel"] ?? "").lowercased().split(separator: " ").joined(separator: " ") == wanted || ($0["rel"] ?? "").lowercased().split(separator: " ").contains(Substring(wanted)) }),
         let url = FeedParser.resolve(tag["href"], page) {
        return url
      }
    }
    return URL(string: "/favicon.ico", relativeTo: page)?.absoluteURL
  }

  /// Usual feed addresses: under the page's own folder first, then at the root.
  static func commonPaths(for page: URL) -> [URL] {
    let suffixes = ["feed", "rss", "atom.xml", "index.xml", "feed.xml", "rss.xml", "feed.json"]
    var folders: [String] = []
    var path = page.path()
    if !path.hasSuffix("/") { path = (path as NSString).deletingLastPathComponent + "/" }
    if path != "/" { folders.append(path) }
    folders.append("/")
    var urls: [URL] = []
    // The first two from each folder first, so /blog/feed comes before /feed, then the rest.
    for suffix in suffixes {
      for folder in folders {
        if let url = URL(string: folder + suffix, relativeTo: page)?.absoluteURL, !urls.contains(url) { urls.append(url) }
      }
    }
    return urls
  }

  /// Whether a response body looks like a feed rather than a web page.
  static func looksLikeFeed(_ data: Data) -> Bool {
    let start = String(decoding: data.prefix(1024), as: UTF8.self).lowercased()
      .trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "\u{FEFF}")))
    if start.hasPrefix("{") { return start.contains("jsonfeed.org") || start.contains("\"items\"") }
    if start.contains("<html") || start.hasPrefix("<!doctype html") { return false }
    return start.contains("<rss") || start.contains("<feed") || start.contains("<rdf:rdf")
  }

  private static func head(of html: String) -> String {
    guard let end = html.range(of: "</head>", options: .caseInsensitive) ?? html.range(of: "<body", options: .caseInsensitive) else {
      return String(html.prefix(200_000))
    }
    return String(html[..<end.lowerBound])
  }

  /// The attributes of every <link> tag, with lower-case names.
  static func linkTags(in html: String) -> [[String: String]] {
    guard let tag = try? NSRegularExpression(pattern: #"<link\b([^>]*)>"#, options: [.caseInsensitive]),
          let attribute = try? NSRegularExpression(pattern: #"([a-zA-Z:-]+)\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s>]+))"#) else { return [] }
    let text = html as NSString
    return tag.matches(in: html, range: NSRange(location: 0, length: text.length)).map { match in
      let inner = text.substring(with: match.range(at: 1))
      let innerText = inner as NSString
      var result: [String: String] = [:]
      for found in attribute.matches(in: inner, range: NSRange(location: 0, length: innerText.length)) {
        let name = innerText.substring(with: found.range(at: 1)).lowercased()
        let value = (2...4).lazy.compactMap { found.range(at: $0).location == NSNotFound ? nil : innerText.substring(with: found.range(at: $0)) }.first ?? ""
        result[name] = decode(value)
      }
      return result
    }
  }

  private static func decode(_ value: String) -> String {
    value.replacingOccurrences(of: "&amp;", with: "&").replacingOccurrences(of: "&quot;", with: "\"")
      .replacingOccurrences(of: "&#39;", with: "'")
  }
}
