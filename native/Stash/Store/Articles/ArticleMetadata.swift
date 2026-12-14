import Foundation

/// What a page says about itself in its head: Open Graph and Twitter tags, the usual meta
/// names, its icon, and schema.org JSON-LD (dates, author, headline). Pure parsing, so it
/// runs in the standalone tests; extraction combines it with Readability's result.
struct ArticleMetadata: Equatable, Sendable {
  var title: String?
  var author: String?
  var siteName: String?
  var summary: String?
  var image: URL?
  var icon: URL?
  var publishedAt: Date?
  var canonicalURL: URL?

  static func parse(_ html: String, url: URL) -> ArticleMetadata {
    let head = head(of: html)
    var meta: [String: String] = [:]
    for tag in tags("meta", in: head) {
      guard let key = (tag["property"] ?? tag["name"] ?? tag["itemprop"])?.lowercased(),
            let value = tag["content"]?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty,
            meta[key] == nil else { continue }
      meta[key] = decode(value)
    }
    let links = tags("link", in: head)
    let ld = jsonLD(in: html)

    var result = ArticleMetadata()
    result.title = first(meta["og:title"], meta["twitter:title"], ld.string("headline"), ld.string("name"), titleTag(head))
    result.author = first(ld.author, meta["author"], meta["article:author"].flatMap { $0.hasPrefix("http") ? nil : $0 }, meta["parsely-author"], meta["sailthru.author"], meta["dc.creator"])
    result.siteName = first(meta["og:site_name"], meta["application-name"], ld.publisher)
    result.summary = first(meta["og:description"], meta["twitter:description"], meta["description"], ld.string("description"))
    result.image = resolve(first(meta["og:image:secure_url"], meta["og:image"], meta["og:image:url"], meta["twitter:image"], meta["twitter:image:src"], ld.image), url)
    result.publishedAt = [
      meta["article:published_time"], ld.string("datePublished"), meta["og:article:published_time"],
      meta["datepublished"], meta["date"], meta["pubdate"], meta["publish-date"], meta["sailthru.date"],
      meta["dc.date"], meta["dc.date.issued"], meta["parsely-pub-date"], ld.string("dateCreated"),
    ].lazy.compactMap { FeedDates.parse($0) }.first
    let rels = links.map { ($0, ($0["rel"] ?? "").lowercased().split(separator: " ").map(String.init)) }
    result.icon = (rels.first { $0.1.contains("apple-touch-icon") } ?? rels.first { $0.1.contains("icon") })
      .flatMap { resolve($0.0["href"], url) }
    if result.icon == nil { result.icon = URL(string: "/favicon.ico", relativeTo: url)?.absoluteURL }
    if let canonical = links.first(where: { ($0["rel"] ?? "").lowercased() == "canonical" }) {
      result.canonicalURL = resolve(canonical["href"], url)
    }
    return result
  }

  // MARK: JSON-LD

  /// The first schema.org article-like object in the page's JSON-LD (looking inside @graph).
  struct LD {
    var object: [String: Any] = [:]

    func string(_ key: String) -> String? {
      if let value = object[key] as? String { return decode(value).trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty }
      return nil
    }

    var author: String? {
      names(object["author"]).first
    }

    var publisher: String? {
      names(object["publisher"]).first
    }

    var image: String? {
      if let text = object["image"] as? String { return text }
      if let one = object["image"] as? [String: Any] { return one["url"] as? String }
      if let list = object["image"] as? [Any] {
        return list.lazy.compactMap { ($0 as? String) ?? (($0 as? [String: Any])?["url"] as? String) }.first
      }
      return nil
    }

    private func names(_ value: Any?) -> [String] {
      if let text = value as? String { return [text] }
      if let one = value as? [String: Any], let name = one["name"] as? String { return [name] }
      if let list = value as? [Any] { return list.flatMap { names($0) } }
      return []
    }
  }

  static let articleTypes: Set<String> = [
    "article", "newsarticle", "blogposting", "reportagenewsarticle", "analysisnewsarticle", "opinionnewsarticle",
    "techarticle", "scholarlyarticle", "socialmediaposting", "webpage", "report", "liveblogposting", "review",
  ]

  static func jsonLD(in html: String) -> LD {
    guard let regex = try? NSRegularExpression(
      pattern: #"<script[^>]*type\s*=\s*["']?application/ld\+json["']?[^>]*>(.*?)</script>"#,
      options: [.caseInsensitive, .dotMatchesLineSeparators]) else { return LD() }
    let text = html as NSString
    var fallback: [String: Any]?
    for match in regex.matches(in: html, range: NSRange(location: 0, length: text.length)) {
      let body = text.substring(with: match.range(at: 1)).trimmingCharacters(in: .whitespacesAndNewlines)
        .replacingOccurrences(of: "<!--", with: "").replacingOccurrences(of: "-->", with: "")
      guard let json = try? JSONSerialization.jsonObject(with: Data(body.utf8)) else { continue }
      for object in flatten(json) {
        let types = ((object["@type"] as? String).map { [$0] } ?? (object["@type"] as? [String]) ?? []).map { $0.lowercased() }
        if types.contains(where: { articleTypes.contains($0) && $0 != "webpage" }) { return LD(object: object) }
        if types.contains("webpage"), fallback == nil { fallback = object }
      }
    }
    return LD(object: fallback ?? [:])
  }

  private static func flatten(_ json: Any) -> [[String: Any]] {
    if let list = json as? [Any] { return list.flatMap(flatten) }
    guard let object = json as? [String: Any] else { return [] }
    if let graph = object["@graph"] { return flatten(graph) + [object] }
    return [object]
  }

  // MARK: HTML helpers

  static func head(of html: String) -> String {
    if let end = html.range(of: "</head>", options: .caseInsensitive) { return String(html[..<end.lowerBound]) }
    return String(html.prefix(300_000))
  }

  static func tags(_ name: String, in html: String) -> [[String: String]] {
    guard let tag = try? NSRegularExpression(pattern: "<\(name)\\b([^>]*)>", options: [.caseInsensitive]),
          let attribute = try? NSRegularExpression(pattern: #"([a-zA-Z_:.-]+)\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s>]+))"#) else { return [] }
    let text = html as NSString
    return tag.matches(in: html, range: NSRange(location: 0, length: text.length)).map { match in
      let inner = text.substring(with: match.range(at: 1)) as NSString
      var result: [String: String] = [:]
      for found in attribute.matches(in: inner as String, range: NSRange(location: 0, length: inner.length)) {
        let key = inner.substring(with: found.range(at: 1)).lowercased()
        let value = (2...4).lazy.compactMap { found.range(at: $0).location == NSNotFound ? nil : inner.substring(with: found.range(at: $0)) }.first ?? ""
        if result[key] == nil { result[key] = value }
      }
      return result
    }
  }

  private static func titleTag(_ head: String) -> String? {
    guard let range = head.range(of: #"<title[^>]*>(.*?)</title>"#, options: [.regularExpression, .caseInsensitive]) else { return nil }
    return FeedParser.plainText(String(head[range]))
  }

  static func decode(_ text: String) -> String {
    FeedParser.plainText(text.replacingOccurrences(of: "<", with: "&lt;")) ?? text
  }

  private static func resolve(_ text: String?, _ base: URL) -> URL? { FeedParser.resolve(text.map(decode), base) }

  private static func first(_ values: String?...) -> String? {
    values.lazy.compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }.first { !$0.isEmpty }
  }
}

extension String {
  var nilIfEmpty: String? { isEmpty ? nil : self }
}
