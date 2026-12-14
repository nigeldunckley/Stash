import Foundation

/// stash://save?url=<address>: the one thing Stash's URL scheme does. Chrome's extension uses it
/// when Stash's Chrome helper isn't connected. Anything else, or an address that isn't a web
/// page, is ignored.
enum SaveLink {
  static func address(from link: URL) -> String? {
    guard link.scheme?.lowercased() == "stash", link.host?.lowercased() == "save",
          link.path.isEmpty || link.path == "/",
          let items = URLComponents(url: link, resolvingAgainstBaseURL: false)?.queryItems,
          items.count == 1, items[0].name == "url", let value = items[0].value,
          let url = try? LinkValidation.url(value)
    else { return nil }
    return url.absoluteString
  }
}
