import Foundation

enum LinkValidation {
  static func url(_ input: String) throws -> URL {
    let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
    let value = text.contains("://") ? text : "https://" + text
    guard !text.isEmpty, !text.contains(where: \.isWhitespace),
          let parts = URLComponents(string: value),
          ["http", "https"].contains(parts.scheme?.lowercased() ?? ""),
          let host = parts.host, host.contains("."),
          parts.user == nil, parts.password == nil, let url = parts.url else {
      throw ValidationError()
    }
    return url
  }

  struct ValidationError: LocalizedError {
    var errorDescription: String? { "Enter a website address, such as example.com/article." }
  }
}
