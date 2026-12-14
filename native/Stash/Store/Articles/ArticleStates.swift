import Foundation

/// An article pulled out of a web page.
struct ExtractedArticle: Sendable {
  var title: String?
  var author: String?
  var siteName: String?
  var summary: String?
  var image: URL?
  var icon: URL?
  var publishedAt: Date?
  /// Readability's cleaned HTML.
  var html: String
  var wordsCount: Int
  /// Where the page ended up after redirects.
  var finalURL: URL
}

enum ExtractionResult: Sendable {
  case article(ExtractedArticle)
  /// The address is a PDF: it opens in the system's viewer for now.
  case pdf(URL)
}

enum ExtractionError: LocalizedError {
  case timedOut
  case notAnArticle
  case loadFailed(String)

  var errorDescription: String? {
    switch self {
    case .timedOut: "The page took too long to load."
    case .notAnArticle: "Stash couldn't find an article on that page."
    case let .loadFailed(reason): "The page didn't load: \(reason)"
    }
  }
}

/// A video's details from YouTube's oEmbed.
struct VideoDetails: Decodable, Equatable, Sendable {
  let title: String
  let author_name: String?
  let thumbnail_url: String?
  var channel: String? { author_name }
  var thumbnail: String? { thumbnail_url }
}

/// How a saved item moves through filling in: PROCESSING until it's filled in (SUCCEEDED) or
/// can't be (FAILED), and back to PROCESSING on Try again. Filling in only adds what's missing:
/// a title you've kept, where it's filed, whether you've read or archived it, all stay.
/// No WebKit here, so the standalone tests cover it.
enum ArticleStates {
  static func fill(_ item: StoredItem, with result: ExtractionResult) {
    guard item.state == "PROCESSING" else { return }
    let host = URL(string: item.url)?.host()?.replacingOccurrences(of: "www.", with: "")
    switch result {
    case let .pdf(url):
      item.kind = "pdf"
      if item.title.isEmpty || item.title == host {
        let name = url.deletingPathExtension().lastPathComponent.replacingOccurrences(of: "-", with: " ").replacingOccurrences(of: "_", with: " ")
        if !name.isEmpty { item.title = name }
      }
    case let .article(article):
      if let title = article.title, item.title.isEmpty || item.title == host { item.title = title }
      if item.author == nil { item.author = article.author }
      if item.siteName == nil || item.siteName == host { item.siteName = article.siteName ?? host }
      if item.siteIcon == nil { item.siteIcon = article.icon?.absoluteString }
      if item.image == nil { item.image = article.image?.absoluteString }
      if item.summary == nil { item.summary = article.summary.map { String($0.prefix(600)) } }
      if item.publishedAt == nil { item.publishedAt = article.publishedAt }
      item.content = article.html
      item.wordsCount = article.wordsCount
    }
    item.state = "SUCCEEDED"
    item.touch()
  }

  static func fillVideo(_ item: StoredItem, with details: VideoDetails?) {
    item.kind = "video"
    if let details {
      if item.title.isEmpty || item.title == "YouTube video" { item.title = details.title }
      if item.author == nil { item.author = details.channel }
      if item.siteName == nil || item.siteName == "youtube.com" || item.siteName == "youtu.be" { item.siteName = details.channel ?? "YouTube" }
      if item.image == nil { item.image = details.thumbnail }
    }
    if item.state == "PROCESSING" { item.state = "SUCCEEDED" }
    item.touch()
  }

  static func fail(_ item: StoredItem) {
    guard item.state == "PROCESSING" else { return }
    item.state = "FAILED"
    item.touch()
  }

  /// Answers whether the item goes back to waiting.
  @discardableResult
  static func retry(_ item: StoredItem) -> Bool {
    guard item.state == "FAILED" else { return false }
    item.state = "PROCESSING"
    item.touch()
    return true
  }

  /// A link saved again: back to the top of Saved, out of Archive or Trash, and fetched if
  /// it never had its text (a feed post without it).
  static func resave(_ item: StoredItem, at now: Date = .now) {
    if item.state == "ARCHIVED" || item.state == "DELETED" { item.state = "SUCCEEDED" }
    if item.state == "SUCCEEDED", item.kind == "article", item.content == nil { item.state = "PROCESSING" }
    item.folder = "inbox"
    item.savedAt = now
    item.touch()
  }

  /// A new saved link, waiting to be filled in.
  static func newItem(id: String, address: String, title: String?, isVideo: Bool) -> StoredItem {
    let item = StoredItem(id: id, url: address)
    let host = URL(string: address)?.host()?.replacingOccurrences(of: "www.", with: "") ?? address
    item.originalURL = address
    item.folder = "inbox"
    item.title = title?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty ?? (isVideo ? "YouTube video" : host)
    item.siteName = host
    item.kind = isVideo ? "video" : "article"
    item.state = "PROCESSING"
    return item
  }
}
