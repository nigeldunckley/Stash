import Foundation

/// PDFs saved to the library, kept on this device so they open straight away and offline. Each is
/// downloaded the first time it's opened into the caches folder, which the system may clear; it
/// is simply downloaded again.
enum PDFStore {
  /// Larger files open in the system's viewer instead.
  static let maxBytes = 150 * 1024 * 1024

  enum Failure: LocalizedError {
    case badAnswer(Int), notAPDF, tooBig

    var errorDescription: String? {
      switch self {
      case let .badAnswer(status): return "The site answered with an error (\(status))."
      case .notAPDF: return "That address didn't give a PDF."
      case .tooBig: return "That PDF is too big to keep here (150 MB limit)."
      }
    }
  }

  private static var folder: URL? {
    guard let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first else { return nil }
    let folder = caches.appending(path: "PDFs", directoryHint: .isDirectory)
    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    return folder
  }

  static func file(for id: String) -> URL? {
    folder?.appending(path: "\(id).pdf")
  }

  /// A PDF starts with "%PDF-", though some files have a few bytes of junk before it.
  static func isPDF(_ head: Data) -> Bool {
    head.prefix(1024).range(of: Data("%PDF-".utf8)) != nil
  }

  /// The PDF on this device, downloading it first if it isn't here yet.
  static func fetch(_ remote: URL, id: String) async throws -> URL {
    guard let destination = file(for: id) else { throw Failure.notAPDF }
    if FileManager.default.fileExists(atPath: destination.path) { return destination }
    var request = URLRequest(url: remote, timeoutInterval: 60)
    request.setValue("application/pdf,*/*;q=0.5", forHTTPHeaderField: "Accept")
    let (temporary, response) = try await URLSession.shared.download(for: request)
    defer { try? FileManager.default.removeItem(at: temporary) }
    let status = (response as? HTTPURLResponse)?.statusCode ?? 200
    guard (200..<300).contains(status) else { throw Failure.badAnswer(status) }
    let size = (try? FileManager.default.attributesOfItem(atPath: temporary.path)[.size] as? Int) ?? 0
    guard size <= maxBytes else { throw Failure.tooBig }
    let head = try FileHandle(forReadingFrom: temporary).read(upToCount: 1024) ?? Data()
    guard isPDF(head) else { throw Failure.notAPDF }
    try? FileManager.default.removeItem(at: destination)
    try FileManager.default.moveItem(at: temporary, to: destination)
    return destination
  }

  static func remove(id: String) {
    if let file = file(for: id) { try? FileManager.default.removeItem(at: file) }
  }
}

/// How far through a PDF you are, kept as the library keeps it for articles: a percentage, and
/// the page (counting from 0) in the anchor.
enum PDFProgress {
  /// 0 on the first page, 100 on the last.
  static func percent(page: Int, count: Int) -> Double {
    guard count > 1 else { return page > 0 ? 100 : 0 }
    return (Double(min(max(page, 0), count - 1)) / Double(count - 1) * 100).rounded()
  }

  /// The page to open on, never past the end.
  static func page(anchor: Int?, count: Int) -> Int {
    min(max(anchor ?? 0, 0), max(count - 1, 0))
  }
}
