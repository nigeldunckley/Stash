import Foundation

/// A feed, whatever format it came in.
struct ParsedFeed: Equatable, Sendable {
  var title: String?
  /// The website the feed belongs to.
  var siteURL: URL?
  var iconURL: URL?
  var entries: [ParsedEntry] = []
}

struct ParsedEntry: Equatable, Sendable {
  var guid: String?
  var link: URL?
  var title: String?
  /// The summary as the feed gave it (often HTML).
  var summary: String?
  /// Full content, when the feed carries it (content:encoded, Atom content, content_html).
  var contentHTML: String?
  var author: String?
  var published: Date?
  var updated: Date?
  var imageURL: URL?
  /// From a YouTube channel feed's yt:videoId.
  var videoID: String?

  /// A YouTube Short: its link is a /shorts/ address.
  var isShort: Bool { link?.path().hasPrefix("/shorts/") == true }
}

enum FeedError: Error, Equatable {
  case notAFeed
}

/// RSS 2.0 (and RSS 1.0/RDF), Atom and JSON Feed, including the parts YouTube's channel feeds
/// use. Relative links are resolved against the entry's link or the feed's address.
enum FeedParser {
  static func parse(_ data: Data, url: URL) throws -> ParsedFeed {
    let start = data.prefix(256).drop { [0x20, 0x09, 0x0A, 0x0D, 0xEF, 0xBB, 0xBF].contains($0) }
    if start.first == UInt8(ascii: "{") { return try parseJSON(data, url: url) }
    let delegate = XMLFeedReader(base: url)
    let parser = XMLParser(data: data)
    parser.shouldProcessNamespaces = false
    parser.shouldResolveExternalEntities = false
    parser.delegate = delegate
    let parsed = parser.parse()
    guard delegate.kind != nil else { throw FeedError.notAFeed }
    // A feed that breaks partway through still gives the entries before the break.
    if !parsed && delegate.feed.entries.isEmpty { throw FeedError.notAFeed }
    return delegate.finished()
  }

  // MARK: JSON Feed

  private struct JSONFeed: Decodable {
    let version: String?
    let title: String?
    let home_page_url: String?
    let feed_url: String?
    let icon: String?
    let favicon: String?
    let author: Author?
    let authors: [Author]?
    let items: [Item]?
    struct Author: Decodable { let name: String? }
    struct Item: Decodable {
      let id: String?
      let url: String?
      let external_url: String?
      let title: String?
      let content_html: String?
      let content_text: String?
      let summary: String?
      let image: String?
      let banner_image: String?
      let date_published: String?
      let date_modified: String?
      let author: Author?
      let authors: [Author]?

      enum CodingKeys: String, CodingKey {
        case id, url, external_url, title, content_html, content_text, summary, image, banner_image
        case date_published, date_modified, author, authors
      }

      init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        // Some feeds write numeric ids.
        if let text = try? container.decode(String.self, forKey: .id) { id = text }
        else if let number = try? container.decode(Int.self, forKey: .id) { id = String(number) }
        else { id = nil }
        url = try? container.decode(String.self, forKey: .url)
        external_url = try? container.decode(String.self, forKey: .external_url)
        title = try? container.decode(String.self, forKey: .title)
        content_html = try? container.decode(String.self, forKey: .content_html)
        content_text = try? container.decode(String.self, forKey: .content_text)
        summary = try? container.decode(String.self, forKey: .summary)
        image = try? container.decode(String.self, forKey: .image)
        banner_image = try? container.decode(String.self, forKey: .banner_image)
        date_published = try? container.decode(String.self, forKey: .date_published)
        date_modified = try? container.decode(String.self, forKey: .date_modified)
        author = try? container.decode(Author.self, forKey: .author)
        authors = try? container.decode([Author].self, forKey: .authors)
      }
    }
  }

  private static func parseJSON(_ data: Data, url: URL) throws -> ParsedFeed {
    guard let json = try? JSONDecoder().decode(JSONFeed.self, from: data),
          json.version?.contains("jsonfeed.org") == true || json.items != nil else { throw FeedError.notAFeed }
    var feed = ParsedFeed(
      title: clean(json.title), siteURL: resolve(json.home_page_url, url),
      iconURL: resolve(json.icon ?? json.favicon, url))
    let feedAuthor = json.authors?.first?.name ?? json.author?.name
    for item in json.items ?? [] {
      let link = resolve(item.url ?? item.external_url ?? (item.id?.hasPrefix("http") == true ? item.id : nil), url)
      let base = link ?? url
      let content = item.content_html ?? item.content_text.map { text in
        text.split(separator: "\n", omittingEmptySubsequences: true).map { "<p>\(escape(String($0)))</p>" }.joined()
      }
      var entry = ParsedEntry(
        guid: item.id, link: link, title: clean(item.title), summary: item.summary,
        contentHTML: content.map { absolutise($0, base: base) },
        author: item.authors?.first?.name ?? item.author?.name ?? feedAuthor,
        published: FeedDates.parse(item.date_published), updated: FeedDates.parse(item.date_modified),
        imageURL: resolve(item.image ?? item.banner_image, base))
      if entry.imageURL == nil { entry.imageURL = firstImage(in: content, base: base) }
      feed.entries.append(entry)
    }
    return feed
  }

  // MARK: Helpers

  static func resolve(_ text: String?, _ base: URL) -> URL? {
    guard let text = text?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
    let encoded = text.addingPercentEncoding(withAllowedCharacters: .urlFragmentAllowed.union(["%", "#"])) ?? text
    guard let url = URL(string: text, relativeTo: base) ?? URL(string: encoded, relativeTo: base) else { return nil }
    let absolute = url.absoluteURL
    guard let scheme = absolute.scheme?.lowercased(), ["http", "https"].contains(scheme) else { return nil }
    return absolute
  }

  /// Makes src and href attributes in an HTML fragment absolute, so images and links in
  /// stored articles still work when the reader shows them.
  static func absolutise(_ html: String, base: URL) -> String {
    let pattern = #"(\s(?:src|href|poster)\s*=\s*)(["'])([^"']*)\2"#
    guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return html }
    let text = html as NSString
    var result = ""
    var last = 0
    for match in regex.matches(in: html, range: NSRange(location: 0, length: text.length)) {
      let value = text.substring(with: match.range(at: 3))
      let lower = value.lowercased()
      let keep = value.isEmpty || value.hasPrefix("#") || lower.hasPrefix("data:") || lower.hasPrefix("mailto:")
        || lower.hasPrefix("tel:") || lower.hasPrefix("javascript:") || lower.contains("://")
      result += text.substring(with: NSRange(location: last, length: match.range.location - last))
      let resolved = keep ? value : (URL(string: value, relativeTo: base)?.absoluteString ?? value)
      result += text.substring(with: match.range(at: 1)) + text.substring(with: match.range(at: 2))
        + resolved + text.substring(with: match.range(at: 2))
      last = match.range.location + match.range.length
    }
    result += text.substring(from: last)
    return result
  }

  static func firstImage(in html: String?, base: URL) -> URL? {
    guard let html,
          let match = html.range(of: #"<img\b[^>]*\bsrc\s*=\s*["']([^"']+)["']"#, options: [.regularExpression, .caseInsensitive]) else {
      return nil
    }
    let tag = String(html[match])
    guard let quote = tag.range(of: #"src\s*=\s*["']"#, options: [.regularExpression, .caseInsensitive]) else { return nil }
    let rest = tag[quote.upperBound...]
    let value = rest.prefix { $0 != "\"" && $0 != "'" }
    return resolve(String(value), base)
  }

  /// Text with any tags removed and whitespace tidied: for titles and summaries.
  static func plainText(_ html: String?) -> String? {
    guard let html else { return nil }
    var text = html.replacingOccurrences(of: #"<(script|style)\b[^>]*>.*?</\1>"#, with: " ", options: [.regularExpression, .caseInsensitive])
    text = text.replacingOccurrences(of: #"<[^>]+>"#, with: " ", options: .regularExpression)
    for (entity, value) in [("&nbsp;", " "), ("&amp;", "&"), ("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&#39;", "'"), ("&#8217;", "’"), ("&#8216;", "‘"), ("&#8220;", "“"), ("&#8221;", "”"), ("&#8211;", "–"), ("&#8212;", "—"), ("&hellip;", "…"), ("&#8230;", "…"), ("&rsquo;", "’"), ("&lsquo;", "‘"), ("&ldquo;", "“"), ("&rdquo;", "”"), ("&mdash;", "—"), ("&ndash;", "–")] {
      text = text.replacingOccurrences(of: entity, with: value)
    }
    text = text.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
      .trimmingCharacters(in: .whitespacesAndNewlines)
    return text.isEmpty ? nil : text
  }

  static func clean(_ title: String?) -> String? { plainText(title) }

  static func escape(_ text: String) -> String {
    text.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
      .replacingOccurrences(of: ">", with: "&gt;")
  }
}

/// Reads RSS and Atom with XMLParser. Element names are kept as written (with their prefix),
/// which is how feeds use them in practice: content:encoded, media:thumbnail, yt:videoId.
private final class XMLFeedReader: NSObject, XMLParserDelegate {
  enum Kind { case rss, atom }
  let base: URL
  private(set) var kind: Kind?
  var feed = ParsedFeed()
  private var entry: ParsedEntry?
  private var path: [String] = []
  private var text = ""
  /// Atom xhtml content arrives as elements; they're written back out as HTML here.
  private var capture: (name: String, depth: Int, html: String)?
  private var entryLinks: [(rel: String, href: String, type: String?)] = []
  private var entryContent: String?
  private var entryDescription: String?
  private var entryMediaDescription: String?
  private var inAuthor = false
  private var authorName: String?

  init(base: URL) { self.base = base }

  func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String] = [:]) {
    if var capture {
      capture.depth += 1
      let attrs = attributes.map { " \($0.key)=\"\(FeedParser.escape($0.value).replacingOccurrences(of: "\"", with: "&quot;"))\"" }.joined()
      capture.html += "<\(localName(name))\(attrs)>"
      self.capture = capture
      return
    }
    let element = name.lowercased()
    if path.isEmpty {
      switch element {
      case "rss", "rdf:rdf": kind = .rss
      case "feed": kind = .atom
      default: parser.abortParsing(); return
      }
    }
    path.append(element)
    text = ""
    switch element {
    case "item", "entry":
      entry = ParsedEntry()
      entryLinks = []; entryContent = nil; entryDescription = nil; entryMediaDescription = nil
    case "author":
      inAuthor = true; authorName = nil
    case "link" where kind == .atom:
      if let href = attributes["href"] {
        let link = (rel: attributes["rel"]?.lowercased() ?? "alternate", href: href, type: attributes["type"]?.lowercased())
        if entry != nil { entryLinks.append(link) }
        else if link.rel == "alternate", feed.siteURL == nil { feed.siteURL = FeedParser.resolve(href, base) }
      }
    case "content" where kind == .atom && entry != nil:
      if attributes["type"]?.lowercased() == "xhtml" { capture = (name: element, depth: 0, html: "") }
    case "media:thumbnail":
      setImage(attributes["url"])
    case "media:content":
      let type = attributes["type"]?.lowercased() ?? ""
      if attributes["medium"]?.lowercased() == "image" || type.hasPrefix("image/") { setImage(attributes["url"]) }
    case "enclosure":
      if attributes["type"]?.lowercased().hasPrefix("image/") == true { setImage(attributes["url"]) }
    case "itunes:image":
      if entry == nil, feed.iconURL == nil { feed.iconURL = FeedParser.resolve(attributes["href"], base) }
    default:
      break
    }
  }

  func parser(_ parser: XMLParser, foundCharacters string: String) {
    if capture != nil { capture!.html += FeedParser.escape(string); return }
    text += string
  }

  func parser(_ parser: XMLParser, foundCDATA data: Data) {
    let string = String(decoding: data, as: UTF8.self)
    if capture != nil { capture!.html += string; return }
    text += string
  }

  func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
    if var capture {
      if capture.depth == 0 {
        // The closing </content> of an xhtml block: keep what's inside the wrapping div.
        entryContent = capture.html
        self.capture = nil
        path.removeLast()
        text = ""
        return
      }
      capture.depth -= 1
      capture.html += "</\(localName(name))>"
      self.capture = capture
      return
    }
    let element = name.lowercased()
    let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
    let parent = path.dropLast().last
    defer {
      path.removeLast()
      text = ""
    }
    if entry != nil {
      switch element {
      case "item", "entry":
        finishEntry()
      case "title" where parent == "item" || parent == "entry":
        entry?.title = FeedParser.clean(value)
      case "link" where kind == .rss && !value.isEmpty:
        entry?.link = FeedParser.resolve(value, base)
      case "guid", "id":
        if parent == "item" || parent == "entry" { entry?.guid = value }
      case "description" where parent == "item":
        entryDescription = value
      case "summary" where kind == .atom:
        entryDescription = value
      case "content:encoded":
        entryContent = value
      case "content" where kind == .atom:
        if !value.isEmpty { entryContent = value }
      case "media:description":
        entryMediaDescription = value
      case "pubdate", "dc:date", "published", "issued":
        if entry?.published == nil { entry?.published = FeedDates.parse(value) }
      case "updated", "modified", "atom:updated":
        entry?.updated = FeedDates.parse(value)
      case "yt:videoid":
        entry?.videoID = value
      case "name" where inAuthor:
        authorName = value
      case "author":
        inAuthor = false
        let name = authorName ?? (value.isEmpty ? nil : value)
        // RSS authors are often "email (Name)".
        if let name, let open = name.firstIndex(of: "("), name.hasSuffix(")") {
          entry?.author = String(name[name.index(after: open)..<name.index(before: name.endIndex)])
        } else if entry?.author == nil {
          entry?.author = name
        }
      case "dc:creator":
        if entry?.author == nil, !value.isEmpty { entry?.author = value }
      default:
        break
      }
      return
    }
    // Feed level.
    switch element {
    case "title" where parent == "channel" || parent == "feed":
      feed.title = FeedParser.clean(value)
    case "link" where kind == .rss && parent == "channel":
      if feed.siteURL == nil { feed.siteURL = FeedParser.resolve(value, base) }
    case "url" where parent == "image":
      if feed.iconURL == nil { feed.iconURL = FeedParser.resolve(value, base) }
    case "icon", "logo":
      if parent == "feed", feed.iconURL == nil { feed.iconURL = FeedParser.resolve(value, base) }
    case "author":
      inAuthor = false
    default:
      break
    }
  }

  private func setImage(_ text: String?) {
    guard entry != nil, entry?.imageURL == nil else { return }
    let linkBase = entry?.link ?? base
    entry?.imageURL = FeedParser.resolve(text, linkBase)
  }

  private func finishEntry() {
    guard var entry else { return }
    if kind == .atom {
      let pick = entryLinks.first { $0.rel == "alternate" && ($0.type == nil || $0.type == "text/html") }
        ?? entryLinks.first { $0.rel == "alternate" }
      entry.link = pick.flatMap { FeedParser.resolve($0.href, base) }
      if entry.imageURL == nil, let enclosure = entryLinks.first(where: { $0.rel == "enclosure" && $0.type?.hasPrefix("image/") == true }) {
        entry.imageURL = FeedParser.resolve(enclosure.href, base)
      }
    }
    if entry.link == nil, let guid = entry.guid, guid.hasPrefix("http") { entry.link = FeedParser.resolve(guid, base) }
    if let id = entry.videoID, entry.link == nil { entry.link = URL(string: "https://www.youtube.com/watch?v=\(id)") }
    let linkBase = entry.link ?? base
    entry.summary = entryDescription ?? entryMediaDescription
    entry.contentHTML = entryContent.map { FeedParser.absolutise($0, base: linkBase) }
    if entry.imageURL == nil {
      entry.imageURL = FeedParser.firstImage(in: entry.contentHTML ?? entryDescription, base: linkBase)
    }
    feed.entries.append(entry)
    self.entry = nil
  }

  private func localName(_ name: String) -> String {
    name.split(separator: ":").last.map(String.init) ?? name
  }

  func finished() -> ParsedFeed { feed }
}
