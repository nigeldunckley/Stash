import Foundation

/// OPML subscription lists: reading any outline with an xmlUrl (folders flattened to their
/// name), and writing one outline per feed, grouped by folder.
enum OPML {
  struct Outline: Equatable {
    var title: String
    var feedURL: String
    var siteURL: String?
    var folder: String?
  }

  enum Failure: Error { case notOPML }

  static func parse(_ data: Data) throws -> [Outline] {
    let reader = Reader()
    let parser = XMLParser(data: data)
    parser.shouldResolveExternalEntities = false
    parser.delegate = reader
    _ = parser.parse()
    guard reader.sawOPML else { throw Failure.notOPML }
    return reader.outlines
  }

  static func write(_ outlines: [Outline], title: String, date: Date = .now) -> String {
    func attr(_ text: String) -> String {
      text.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
        .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
    }
    func line(_ outline: Outline, indent: String) -> String {
      var parts = "type=\"rss\" text=\"\(attr(outline.title))\" title=\"\(attr(outline.title))\" xmlUrl=\"\(attr(outline.feedURL))\""
      if let site = outline.siteURL { parts += " htmlUrl=\"\(attr(site))\"" }
      return "\(indent)<outline \(parts)/>"
    }
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.timeZone = TimeZone(identifier: "UTC")
    formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss 'GMT'"
    var lines = [
      "<?xml version=\"1.0\" encoding=\"UTF-8\"?>",
      "<opml version=\"2.0\">",
      "  <head>",
      "    <title>\(attr(title))</title>",
      "    <dateCreated>\(formatter.string(from: date))</dateCreated>",
      "  </head>",
      "  <body>",
    ]
    for outline in outlines where outline.folder == nil { lines.append(line(outline, indent: "    ")) }
    var folders: [String] = []
    for outline in outlines { if let folder = outline.folder, !folders.contains(folder) { folders.append(folder) } }
    for folder in folders {
      lines.append("    <outline text=\"\(attr(folder))\" title=\"\(attr(folder))\">")
      for outline in outlines where outline.folder == folder { lines.append(line(outline, indent: "      ")) }
      lines.append("    </outline>")
    }
    lines += ["  </body>", "</opml>", ""]
    return lines.joined(separator: "\n")
  }

  private final class Reader: NSObject, XMLParserDelegate {
    var outlines: [Outline] = []
    var sawOPML = false
    /// Open outlines: a folder's name, or nil for a feed outline.
    private var stack: [String?] = []

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String] = [:]) {
      switch name.lowercased() {
      case "opml": sawOPML = true
      case "outline":
        let attrs = Dictionary(attributes.map { ($0.key.lowercased(), $0.value) }, uniquingKeysWith: { a, _ in a })
        let text = (attrs["title"]?.isEmpty == false ? attrs["title"] : attrs["text"])?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let feed = attrs["xmlurl"]?.trimmingCharacters(in: .whitespacesAndNewlines), !feed.isEmpty {
          let folder = stack.last { $0 != nil }.flatMap { $0 }
          outlines.append(Outline(title: text?.isEmpty == false ? text! : feed, feedURL: feed, siteURL: attrs["htmlurl"], folder: folder))
          stack.append(nil)
        } else {
          stack.append(text ?? "")
        }
      default: break
      }
    }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
      if name.lowercased() == "outline", !stack.isEmpty { stack.removeLast() }
    }
  }
}
