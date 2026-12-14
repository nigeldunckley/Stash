import Foundation
import SwiftData

// Saving and filling in without WebKit: page metadata (meta tags, JSON-LD dates), the item
// states a saved link moves through, and the extensions' pending saves.
private struct Failure: Error, CustomStringConvertible { let description: String }
private func check(_ value: Bool, _ message: String) throws { if !value { throw Failure(description: message) } }
private func date(_ iso: String) -> Date { ISO8601DateFormatter().date(from: iso)! }

@main struct ArticleRegression {
  @MainActor static func main() throws {
    try metadata()
    try jsonLD()
    try states()
    try pendingSaves()
    print("PASS: page metadata and JSON-LD dates, saved-item states (fill, fail, retry, video, PDF) and extension saves")
  }

  static func metadata() throws {
    let html = """
    <!doctype html><html><head>
    <title>Fallback &amp; title | Site</title>
    <meta property="og:title" content="The Real Title &#8217;s here">
    <meta name="description" content="Plain description">
    <meta property="og:description" content="Open Graph description">
    <meta property="og:site_name" content="Example Times">
    <meta property="og:image" content="/images/lead.jpg">
    <meta name="author" content="Jane Writer">
    <meta property="article:published_time" content="2024-02-03T04:05:06+00:00">
    <link rel="apple-touch-icon" href="/touch.png">
    <link rel="icon" href="/fav.ico">
    <link rel="canonical" href="https://example.com/story">
    </head><body><meta property="og:title" content="Ignored in body"></body></html>
    """
    let meta = ArticleMetadata.parse(html, url: URL(string: "https://www.example.com/story?ref=x")!)
    try check(meta.title == "The Real Title ’s here", "og:title wins and entities decode: \(meta.title ?? "nil")")
    try check(meta.summary == "Open Graph description", "og:description first")
    try check(meta.siteName == "Example Times", "site name")
    try check(meta.image?.absoluteString == "https://www.example.com/images/lead.jpg", "relative image resolved")
    try check(meta.author == "Jane Writer", "author meta")
    try check(meta.publishedAt == date("2024-02-03T04:05:06Z"), "article:published_time")
    try check(meta.icon?.absoluteString == "https://www.example.com/touch.png", "touch icon preferred")
    try check(meta.canonicalURL?.absoluteString == "https://example.com/story", "canonical")

    let bare = ArticleMetadata.parse("<html><head><title>Only &lt;title&gt;</title></head></html>", url: URL(string: "https://b.example/p")!)
    try check(bare.title == "Only <title>", "title tag fallback: \(bare.title ?? "nil")")
    try check(bare.icon?.absoluteString == "https://b.example/favicon.ico", "favicon fallback")
    try check(bare.publishedAt == nil && bare.author == nil, "nothing invented")

    let dates = ArticleMetadata.parse(#"<head><meta name="date" content="Tue, 10 Jun 2003 04:00:00 GMT"><meta itemprop="datePublished" content="2001-01-01"></head>"#, url: URL(string: "https://c.example")!)
    try check(dates.publishedAt == date("2001-01-01T00:00:00Z") || dates.publishedAt == date("2003-06-10T04:00:00Z"), "date meta names")
  }

  static func jsonLD() throws {
    let html = """
    <html><head>
    <script type="application/ld+json">{"@context":"https://schema.org","@type":"WebSite","name":"Site"}</script>
    <script type="application/ld+json">
    {"@context":"https://schema.org","@graph":[
      {"@type":"Organization","name":"Org"},
      {"@type":["NewsArticle"],"headline":"LD Headline","datePublished":"2023-11-05T10:00:00-05:00",
       "author":[{"@type":"Person","name":"Ann Reporter"},{"@type":"Person","name":"Second"}],
       "publisher":{"@type":"Organization","name":"The Paper"},
       "image":[{"@type":"ImageObject","url":"https://cdn.example/ld.jpg"}]}
    ]}
    </script>
    </head></html>
    """
    let meta = ArticleMetadata.parse(html, url: URL(string: "https://news.example/a")!)
    try check(meta.title == "LD Headline", "LD headline when no og:title: \(meta.title ?? "nil")")
    try check(meta.author == "Ann Reporter", "LD author list")
    try check(meta.siteName == "The Paper", "LD publisher")
    try check(meta.image?.absoluteString == "https://cdn.example/ld.jpg", "LD image object")
    try check(meta.publishedAt == date("2023-11-05T15:00:00Z"), "LD datePublished with offset")

    let broken = ArticleMetadata.parse(#"<script type="application/ld+json">{not json</script><script type='application/ld+json'>{"@type":"BlogPosting","datePublished":"2022-02-02","author":"Plain Name"}</script>"#, url: URL(string: "https://d.example")!)
    try check(broken.publishedAt == date("2022-02-02T00:00:00Z") && broken.author == "Plain Name", "broken blocks skipped; string author")
  }

  @MainActor static func states() throws {
    let container = try ModelContainer(for: StoredItem.self, StoredHighlight.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
    let context = container.mainContext

    // A new link waits, titled with its host.
    let item = ArticleStates.newItem(id: "a", address: "https://www.example.com/post", title: nil, isVideo: false)
    context.insert(item)
    try check(item.state == "PROCESSING" && item.folder == "inbox" && item.title == "example.com" && item.kind == "article", "new link waits")

    // Filling in adds what's missing.
    let article = ExtractedArticle(
      title: "Post title", author: "Author", siteName: "Example", summary: String(repeating: "s", count: 900),
      image: URL(string: "https://example.com/i.jpg"), icon: URL(string: "https://example.com/f.ico"),
      publishedAt: date("2024-01-01T00:00:00Z"), html: "<p>Body</p>", wordsCount: 1234, finalURL: URL(string: "https://example.com/post")!)
    ArticleStates.fill(item, with: .article(article))
    try check(item.state == "SUCCEEDED" && item.title == "Post title" && item.content == "<p>Body</p>" && item.wordsCount == 1234, "filled in")
    try check(item.siteName == "Example" && item.author == "Author" && item.summary?.count == 600 && item.publishedAt == date("2024-01-01T00:00:00Z"), "details and a trimmed summary")

    // A finished item isn't filled in again.
    ArticleStates.fill(item, with: .article(ExtractedArticle(title: "Other", html: "<p>x</p>", wordsCount: 1, finalURL: article.finalURL)))
    try check(item.title == "Post title" && item.content == "<p>Body</p>", "only PROCESSING items fill in")

    // What you set is kept: a title given when saving, and your progress.
    let titled = ArticleStates.newItem(id: "b", address: "https://example.com/b", title: "  My title ", isVideo: false)
    context.insert(titled)
    titled.progressPercent = 40
    ArticleStates.fill(titled, with: .article(article))
    try check(titled.title == "My title" && titled.progressPercent == 40, "your title and progress kept")

    // Failing, then Try again.
    let failing = ArticleStates.newItem(id: "c", address: "https://example.com/c", title: nil, isVideo: false)
    context.insert(failing)
    ArticleStates.fail(failing)
    try check(failing.state == "FAILED", "failed")
    try check(ArticleStates.retry(failing) && failing.state == "PROCESSING", "Try again waits again")
    try check(!ArticleStates.retry(item), "a finished item doesn't retry")
    ArticleStates.fail(item)
    try check(item.state == "SUCCEEDED", "only waiting items fail")

    // A PDF.
    let pdf = ArticleStates.newItem(id: "d", address: "https://example.com/docs/annual-report_2024.pdf", title: nil, isVideo: false)
    context.insert(pdf)
    ArticleStates.fill(pdf, with: .pdf(URL(string: "https://example.com/docs/annual-report_2024.pdf")!))
    try check(pdf.kind == "pdf" && pdf.state == "SUCCEEDED" && pdf.title == "annual report 2024", "PDF: \(pdf.title)")

    // A video: oEmbed fills its title, channel and thumbnail.
    let video = ArticleStates.newItem(id: "e", address: "https://www.youtube.com/watch?v=M7lc1UVf-VE", title: nil, isVideo: true)
    context.insert(video)
    try check(video.kind == "video" && video.title == "YouTube video", "video waits")
    let details = try JSONDecoder().decode(VideoDetails.self, from: Data(#"{"title":"A talk","author_name":"Channel","thumbnail_url":"https://i.ytimg.com/vi/x/hq.jpg","type":"video"}"#.utf8))
    ArticleStates.fillVideo(video, with: details)
    try check(video.state == "SUCCEEDED" && video.title == "A talk" && video.author == "Channel" && video.siteName == "Channel" && video.image == "https://i.ytimg.com/vi/x/hq.jpg", "video filled")
    let offline = ArticleStates.newItem(id: "f", address: "https://www.youtube.com/watch?v=aaaaaaaaaaa", title: nil, isVideo: true)
    ArticleStates.fillVideo(offline, with: nil)
    try check(offline.state == "SUCCEEDED" && offline.title == "YouTube video", "a video still plays without oEmbed")

    // Saving again: back to the top of Saved, out of Archive, fetched if it never had text.
    item.state = "ARCHIVED"
    item.folder = "following"
    ArticleStates.resave(item, at: date("2025-01-01T00:00:00Z"))
    try check(item.state == "SUCCEEDED" && item.folder == "inbox" && item.savedAt == date("2025-01-01T00:00:00Z"), "resave")
    let feedPost = StoredItem(id: "g", url: "https://example.com/g")
    feedPost.folder = "following"
    ArticleStates.resave(feedPost)
    try check(feedPost.state == "PROCESSING", "a feed post without text is fetched once saved")
  }

  static func pendingSaves() throws {
    let root = FileManager.default.temporaryDirectory.appending(path: "stash-pending-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: root) }
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let first = try PendingSaves.add(url: "https://youtu.be/M7lc1UVf-VE?t=3", html: "<html>video page</html>", in: root)
    try check(first.url == "https://www.youtube.com/watch?v=M7lc1UVf-VE" && !first.hasHTML, "videos are canonical and keep no HTML")
    let second = try PendingSaves.add(url: "example.com/a", html: "<html><body>Page</body></html>", title: "A", note: "  read later  ", in: root)
    try check(second.url == "https://example.com/a" && second.hasHTML && second.note == "read later", "page with HTML and a note")
    let blankNote = try PendingSaves.add(url: "https://example.com/b", note: "   ", in: root)
    try check(blankNote.note == nil, "blank notes dropped")
    try check((try? PendingSaves.add(url: "not a link", in: root)) == nil, "bad links refused")
    let all = PendingSaves.all(in: root)
    try check(all.map(\.id) == [first.id, second.id, blankNote.id], "oldest first: \(all.map(\.url))")
    try check(PendingSaves.html(for: second, in: root) == "<html><body>Page</body></html>", "HTML kept beside it")
    PendingSaves.remove(second, in: root)
    try check(PendingSaves.all(in: root).count == 2 && PendingSaves.html(for: second, in: root) == nil, "removed with its HTML")
  }
}
