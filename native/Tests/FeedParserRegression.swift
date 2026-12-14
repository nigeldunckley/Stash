import Foundation

// Feed parsing, dates, link resolution and feed discovery, with small inline samples.
private struct Failure: Error, CustomStringConvertible { let description: String }
private func check(_ value: Bool, _ message: String) throws { if !value { throw Failure(description: message) } }
private func date(_ iso: String) -> Date { ISO8601DateFormatter().date(from: iso)! }

@main struct FeedParserRegression {
  static func main() throws {
    try rss()
    try atom()
    try jsonFeed()
    try youTube()
    try dates()
    try links()
    try discovery()
    try opml()
    try check((try? FeedParser.parse(Data("<html><body>hi</body></html>".utf8), url: URL(string: "https://x.com")!)) == nil, "HTML is not a feed")
    print("PASS: feed parsing (RSS, Atom, JSON Feed, YouTube), dates, links, discovery and OPML")
  }

  static func rss() throws {
    let xml = """
    <?xml version="1.0" encoding="UTF-8"?>
    <rss version="2.0" xmlns:content="http://purl.org/rss/1.0/modules/content/" xmlns:media="http://search.yahoo.com/mrss/" xmlns:dc="http://purl.org/dc/elements/1.1/">
    <channel>
      <title>Example &amp; Co</title>
      <link>https://example.com/</link>
      <image><url>/icon.png</url></image>
      <item>
        <title><![CDATA[First <em>post</em>]]></title>
        <link>/2024/first</link>
        <guid isPermaLink="false">abc-1</guid>
        <pubDate>Tue, 10 Jun 2003 04:00:00 GMT</pubDate>
        <dc:creator>Jane Doe</dc:creator>
        <description>Short summary</description>
        <content:encoded><![CDATA[<p>Hello <img src="pic.jpg"> <a href="/about">about</a> <a href="#n">n</a></p>]]></content:encoded>
      </item>
      <item>
        <title>Second</title>
        <link>https://example.com/second</link>
        <pubDate>Wed, 11 Jun 2003 9:05 +0100</pubDate>
        <author>jo@example.com (Jo Smith)</author>
        <media:thumbnail url="https://cdn.example.com/thumb.jpg"/>
      </item>
      <item>
        <title>Third</title>
        <guid>https://example.com/third</guid>
        <enclosure url="https://cdn.example.com/e.png" type="image/png" length="1"/>
      </item>
      <item>
        <title>Fourth</title>
        <link>https://example.com/fourth</link>
        <media:content url="https://cdn.example.com/m.jpg" medium="image"/>
      </item>
    </channel>
    </rss>
    """
    let feed = try FeedParser.parse(Data(xml.utf8), url: URL(string: "https://example.com/feed.xml")!)
    try check(feed.title == "Example & Co", "RSS title: \(feed.title ?? "nil")")
    try check(feed.siteURL?.absoluteString == "https://example.com/", "RSS site")
    try check(feed.iconURL?.absoluteString == "https://example.com/icon.png", "RSS image url resolved")
    try check(feed.entries.count == 4, "RSS entries: \(feed.entries.count)")
    let first = feed.entries[0]
    try check(first.title == "First post", "CDATA title stripped of tags: \(first.title ?? "nil")")
    try check(first.link?.absoluteString == "https://example.com/2024/first", "relative item link")
    try check(first.guid == "abc-1", "guid")
    try check(first.author == "Jane Doe", "dc:creator")
    try check(first.published == date("2003-06-10T04:00:00Z"), "RFC 822 GMT")
    try check(first.summary == "Short summary", "description as summary")
    try check(first.contentHTML?.contains("src=\"https://example.com/2024/pic.jpg\"") == true, "content image absolutised against the entry: \(first.contentHTML ?? "")")
    try check(first.contentHTML?.contains("href=\"https://example.com/about\"") == true, "content link absolutised")
    try check(first.contentHTML?.contains("href=\"#n\"") == true, "fragment links kept")
    try check(first.imageURL?.absoluteString == "https://example.com/2024/pic.jpg", "image from content")
    try check(feed.entries[1].author == "Jo Smith", "RSS author email (Name)")
    try check(feed.entries[1].published == date("2003-06-11T08:05:00Z"), "single-digit hour, no seconds, +0100")
    try check(feed.entries[1].imageURL?.absoluteString == "https://cdn.example.com/thumb.jpg", "media:thumbnail")
    try check(feed.entries[2].link?.absoluteString == "https://example.com/third", "guid as link")
    try check(feed.entries[2].imageURL?.absoluteString == "https://cdn.example.com/e.png", "image enclosure")
    try check(feed.entries[3].imageURL?.absoluteString == "https://cdn.example.com/m.jpg", "media:content image")
  }

  static func atom() throws {
    let xml = """
    <?xml version="1.0" encoding="utf-8"?>
    <feed xmlns="http://www.w3.org/2005/Atom" xml:base="https://blog.example.org/">
      <title type="text">Atom Blog</title>
      <link rel="self" href="https://blog.example.org/atom.xml"/>
      <link rel="alternate" type="text/html" href="https://blog.example.org/"/>
      <icon>/favicon.ico</icon>
      <author><name>Feed Author</name></author>
      <entry>
        <title type="html">One &amp;amp; two</title>
        <link rel="alternate" type="text/html" href="/posts/one"/>
        <link rel="enclosure" type="image/jpeg" href="https://img.example.org/one.jpg"/>
        <id>tag:blog.example.org,2024:1</id>
        <published>2024-03-01T10:00:00.123+02:00</published>
        <updated>2024-03-02T10:00:00Z</updated>
        <author><name>Ann Writer</name><email>a@example.org</email></author>
        <summary>A summary</summary>
        <content type="html">&lt;p&gt;Body &lt;img src="x.png"&gt;&lt;/p&gt;</content>
      </entry>
      <entry>
        <title>XHTML entry</title>
        <link href="https://blog.example.org/posts/two"/>
        <id>tag:blog.example.org,2024:2</id>
        <updated>2024-03-05</updated>
        <content type="xhtml"><div xmlns="http://www.w3.org/1999/xhtml"><p>Rich <b>text</b> &amp; more</p></div></content>
      </entry>
    </feed>
    """
    let feed = try FeedParser.parse(Data(xml.utf8), url: URL(string: "https://blog.example.org/atom.xml")!)
    try check(feed.title == "Atom Blog", "Atom title")
    try check(feed.siteURL?.absoluteString == "https://blog.example.org/", "Atom alternate site link, not self")
    try check(feed.iconURL?.absoluteString == "https://blog.example.org/favicon.ico", "Atom icon")
    try check(feed.entries.count == 2, "Atom entries")
    let one = feed.entries[0]
    try check(one.title == "One & two", "Atom html title: \(one.title ?? "nil")")
    try check(one.link?.absoluteString == "https://blog.example.org/posts/one", "Atom relative link")
    try check(one.published.map { abs($0.timeIntervalSince(date("2024-03-01T08:00:00Z")) - 0.123) < 0.001 } == true, "ISO 8601 with fraction and offset")
    try check(one.updated == date("2024-03-02T10:00:00Z"), "Atom updated")
    try check(one.author == "Ann Writer", "Atom author name")
    try check(one.summary == "A summary", "Atom summary")
    try check(one.contentHTML?.contains("src=\"https://blog.example.org/posts/x.png\"") == true, "Atom content: \(one.contentHTML ?? "")")
    try check(one.imageURL?.absoluteString == "https://img.example.org/one.jpg", "Atom image enclosure")
    let two = feed.entries[1]
    try check(two.contentHTML?.contains("<b>text</b>") == true && two.contentHTML?.contains("&amp; more") == true, "XHTML content kept as HTML: \(two.contentHTML ?? "")")
    try check(two.updated == date("2024-03-05T00:00:00Z"), "date-only ISO")
  }

  static func jsonFeed() throws {
    let json = """
    {"version":"https://jsonfeed.org/version/1.1","title":"JSON Site","home_page_url":"https://json.example.net/",
     "icon":"https://json.example.net/icon.png","authors":[{"name":"Site Author"}],
     "items":[
      {"id":"1","url":"https://json.example.net/a","title":"A","content_html":"<p><img src='/i.png'></p>","date_published":"2024-01-02T03:04:05Z","summary":"Sum"},
      {"id":2,"url":"/b","title":"B","content_text":"Line one\\nLine <two>","image":"/b.jpg","date_published":"2024-01-03T00:00:00+01:00","authors":[{"name":"Bee"}]}
     ]}
    """
    let feed = try FeedParser.parse(Data(json.utf8), url: URL(string: "https://json.example.net/feed.json")!)
    try check(feed.title == "JSON Site" && feed.siteURL?.host() == "json.example.net", "JSON Feed title and site")
    try check(feed.iconURL?.absoluteString == "https://json.example.net/icon.png", "JSON Feed icon")
    try check(feed.entries.count == 2, "JSON Feed items")
    try check(feed.entries[0].author == "Site Author", "feed author fallback")
    try check(feed.entries[0].imageURL?.absoluteString == "https://json.example.net/i.png", "image from content_html")
    try check(feed.entries[0].published == date("2024-01-02T03:04:05Z"), "JSON date")
    try check(feed.entries[1].guid == "2", "numeric id")
    try check(feed.entries[1].link?.absoluteString == "https://json.example.net/b", "relative url")
    try check(feed.entries[1].contentHTML == "<p>Line one</p><p>Line &lt;two&gt;</p>", "content_text as escaped paragraphs: \(feed.entries[1].contentHTML ?? "")")
    try check(feed.entries[1].imageURL?.absoluteString == "https://json.example.net/b.jpg", "item image")
    try check(feed.entries[1].author == "Bee", "item author")
  }

  static func youTube() throws {
    let xml = """
    <?xml version="1.0" encoding="UTF-8"?>
    <feed xmlns:yt="http://www.youtube.com/xml/schemas/2015" xmlns:media="http://search.yahoo.com/mrss/" xmlns="http://www.w3.org/2005/Atom">
     <link rel="self" href="http://www.youtube.com/feeds/videos.xml?channel_id=UCabc"/>
     <id>yt:channel:abc</id>
     <yt:channelId>UCabc</yt:channelId>
     <title>Channel Name</title>
     <link rel="alternate" href="https://www.youtube.com/channel/UCabc"/>
     <author><name>Channel Name</name><uri>https://www.youtube.com/channel/UCabc</uri></author>
     <published>2015-01-01T00:00:00+00:00</published>
     <entry>
      <id>yt:video:M7lc1UVf-VE</id>
      <yt:videoId>M7lc1UVf-VE</yt:videoId>
      <yt:channelId>UCabc</yt:channelId>
      <title>A video</title>
      <link rel="alternate" href="https://www.youtube.com/watch?v=M7lc1UVf-VE"/>
      <author><name>Channel Name</name></author>
      <published>2024-05-01T12:00:00+00:00</published>
      <updated>2024-05-02T12:00:00+00:00</updated>
      <media:group>
       <media:title>A video</media:title>
       <media:content url="https://www.youtube.com/v/M7lc1UVf-VE?version=3" type="application/x-shockwave-flash" width="640" height="390"/>
       <media:thumbnail url="https://i2.ytimg.com/vi/M7lc1UVf-VE/hqdefault.jpg" width="480" height="360"/>
       <media:description>What the video is about.</media:description>
      </media:group>
     </entry>
     <entry>
      <id>yt:video:shortshort1</id>
      <yt:videoId>shortshort1</yt:videoId>
      <title>A short</title>
      <link rel="alternate" href="https://www.youtube.com/shorts/shortshort1"/>
      <published>2024-05-03T12:00:00+00:00</published>
     </entry>
    </feed>
    """
    let feed = try FeedParser.parse(Data(xml.utf8), url: URL(string: "https://www.youtube.com/feeds/videos.xml?channel_id=UCabc")!)
    try check(feed.title == "Channel Name", "YouTube title")
    try check(feed.entries.count == 2, "YouTube entries")
    let video = feed.entries[0]
    try check(video.videoID == "M7lc1UVf-VE", "yt:videoId")
    try check(video.imageURL?.absoluteString == "https://i2.ytimg.com/vi/M7lc1UVf-VE/hqdefault.jpg", "thumbnail, not the flash media:content")
    try check(video.summary == "What the video is about.", "media:description")
    try check(video.author == "Channel Name", "YouTube author")
    try check(!video.isShort && feed.entries[1].isShort, "Shorts detected by /shorts/ link")
  }

  static func dates() throws {
    let cases: [(String, String)] = [
      ("Mon, 02 Jan 2006 15:04:05 -0700", "2006-01-02T22:04:05Z"),
      ("Mon, 2 Jan 2006 15:04:05 +0000", "2006-01-02T15:04:05Z"),
      ("Monday, 02 Jan 2006 15:04:05 GMT", "2006-01-02T15:04:05Z"),
      ("02 Jan 2006 15:04:05 UT", "2006-01-02T15:04:05Z"),
      ("Mon, 02 Jan 2006 15:04:05 UTC", "2006-01-02T15:04:05Z"),
      ("Mon, 02 Jan 2006 15:04:05 EST", "2006-01-02T20:04:05Z"),
      ("Mon, 02 Jan 2006 15:04:05 PDT", "2006-01-02T22:04:05Z"),
      ("Mon, 02 Jan 06 15:04:05 +0000", "2006-01-02T15:04:05Z"),
      ("Mon,  02  Jan 2006 15:04 +0000", "2006-01-02T15:04:00Z"),
      ("Mon, 02 Jan 2006 15:04:05 +01:00", "2006-01-02T14:04:05Z"),
      ("2006-01-02T15:04:05Z", "2006-01-02T15:04:05Z"),
      ("2006-01-02T15:04:05.999Z", "2006-01-02T15:04:05Z"),
      ("2006-01-02T15:04:05+05:30", "2006-01-02T09:34:05Z"),
      ("2006-01-02T15:04:05+0530", "2006-01-02T09:34:05Z"),
      ("2006-01-02 15:04:05", "2006-01-02T15:04:05Z"),
      ("2006-01-02T15:04:05", "2006-01-02T15:04:05Z"),
      ("2006-01-02", "2006-01-02T00:00:00Z"),
    ]
    for (text, expected) in cases {
      guard let parsed = FeedDates.parse(text) else { throw Failure(description: "date not parsed: \(text)") }
      try check(abs(parsed.timeIntervalSince(date(expected))) < 1, "\(text) gave \(parsed), expected \(expected)")
    }
    try check(FeedDates.parse("not a date") == nil && FeedDates.parse("") == nil && FeedDates.parse(nil) == nil, "bad dates are nil")
  }

  static func links() throws {
    let base = URL(string: "https://example.com/blog/post.html")!
    try check(FeedParser.resolve("../img/a.png", base)?.absoluteString == "https://example.com/img/a.png", "dot-dot")
    try check(FeedParser.resolve("//cdn.example.com/a.png", base)?.absoluteString == "https://cdn.example.com/a.png", "protocol-relative")
    try check(FeedParser.resolve(" /a b ", base)?.absoluteString == "https://example.com/a%20b", "spaces encoded")
    try check(FeedParser.resolve("javascript:alert(1)", base) == nil, "only http(s)")
    try check(FeedParser.resolve("", base) == nil, "empty")
    let html = #"<a href='rel'>x</a><img src="data:image/png;base64,AA"><a href="mailto:a@b.c">m</a><img src="https://x.com/i.png">"#
    let out = FeedParser.absolutise(html, base: base)
    try check(out.contains("href='https://example.com/blog/rel'"), "single quotes: \(out)")
    try check(out.contains("data:image/png") && out.contains("mailto:a@b.c") && out.contains("https://x.com/i.png"), "kept as they are")
    try check(FeedParser.plainText("<p>Hi&nbsp;<b>there</b> &amp; you</p>") == "Hi there & you", "plain text")
  }

  static func discovery() throws {
    let page = URL(string: "https://www.site.example/blog/")!
    let html = """
    <html><head>
    <link rel="icon" href="/fav.png">
    <link rel="stylesheet" href="/s.css">
    <LINK REL="alternate" TYPE="application/rss+xml" TITLE="Posts" HREF="/feed/">
    <link type='application/atom+xml' rel='alternate home' href='https://www.site.example/atom.xml'>
    <link rel="alternate" type="application/feed+json" href="feed.json">
    <link rel="alternate" type="application/rss+xml" href="/comments/feed/" title="Comments">
    <link rel="alternate" hreflang="fr" href="/fr/">
    </head><body><link rel="alternate" type="application/rss+xml" href="/ignored-in-body"></body></html>
    """
    let found = FeedDiscovery.candidates(in: html, page: page)
    try check(found.map(\.absoluteString) == [
      "https://www.site.example/feed/", "https://www.site.example/atom.xml",
      "https://www.site.example/blog/feed.json",
    ], "alternate links, comments feeds last and dropped: \(found)")
    try check(FeedDiscovery.icon(in: html, page: page)?.absoluteString == "https://www.site.example/fav.png", "icon link")
    try check(FeedDiscovery.icon(in: "<head></head>", page: page)?.absoluteString == "https://www.site.example/favicon.ico", "favicon fallback")
    try check(FeedDiscovery.commonPaths(for: page).map(\.absoluteString).prefix(2) == ["https://www.site.example/blog/feed", "https://www.site.example/feed"], "common paths try the page's folder then the root")
    try check(FeedDiscovery.looksLikeFeed(Data("<?xml version='1.0'?><rss>".utf8)) && FeedDiscovery.looksLikeFeed(Data("  <feed xmlns".utf8)), "sniff XML feeds")
    try check(!FeedDiscovery.looksLikeFeed(Data("<!doctype html><html>".utf8)), "sniff HTML")
  }

  static func opml() throws {
    let text = """
    <?xml version="1.0"?>
    <opml version="2.0"><head><title>Subs</title></head><body>
      <outline text="Tech">
        <outline type="rss" text="Daring Fireball" title="Daring Fireball" xmlUrl="https://daringfireball.net/feeds/main" htmlUrl="https://daringfireball.net/"/>
        <outline type="rss" text="Dup" xmlUrl="https://www.daringfireball.net/feeds/main/"/>
      </outline>
      <outline text="Verge &amp; co" xmlUrl="https://www.theverge.com/rss/index.xml"/>
      <outline text="no feed"/>
    </body></opml>
    """
    let outlines = try OPML.parse(Data(text.utf8))
    try check(outlines.count == 3, "three feed outlines: \(outlines)")
    try check(outlines[0].title == "Daring Fireball" && outlines[0].folder == "Tech", "title and folder")
    try check(outlines[2].title == "Verge & co" && outlines[2].folder == nil, "top-level outline")
    let written = OPML.write([
      .init(title: "A & B", feedURL: "https://a.example/feed?x=1&y=2", siteURL: "https://a.example/", folder: nil),
      .init(title: "C", feedURL: "https://c.example/rss", siteURL: nil, folder: "Group"),
    ], title: "Stash")
    let back = try OPML.parse(Data(written.utf8))
    try check(back.count == 2 && back[0].title == "A & B" && back[0].feedURL == "https://a.example/feed?x=1&y=2", "round trip: \(back)")
    try check(back[1].folder == "Group", "folder round trip")
  }
}
