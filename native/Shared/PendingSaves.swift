import Foundation

/// Saves made by the Share and Safari extensions, waiting for the app.
///
/// An extension doesn't open the library itself: the library syncs with iCloud, and that
/// belongs in one process. Instead it writes a small file into the App Group container (with
/// the page's HTML beside it when the browser gave it), and the app turns each into a library
/// item as soon as it's running: straight away if it is, otherwise when it next opens.
struct PendingSave: Codable, Equatable, Sendable {
  var id: String
  var url: String
  var title: String?
  var note: String?
  var savedAt: Date
  /// Whether the page's HTML was left beside it (`<id>.html`).
  var hasHTML: Bool
}

enum PendingSaves {
  static func folder(in root: URL? = AppGroup.supportFolder) -> URL? {
    guard let root else { return nil }
    let folder = root.appending(path: "PendingSaves", directoryHint: .isDirectory)
    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    return folder
  }

  /// Leaves a save for the app. Answers the save, or throws if the address isn't a web page.
  @discardableResult
  static func add(url: String, html: String? = nil, title: String? = nil, note: String? = nil, in root: URL? = AppGroup.supportFolder) throws -> PendingSave {
    let address = YouTubeLink.canonical(try LinkValidation.url(url).absoluteString)
    guard let folder = folder(in: root) else { throw CocoaError(.fileNoSuchFile) }
    let trimmedNote = note?.trimmingCharacters(in: .whitespacesAndNewlines)
    let page = html.flatMap { $0.isEmpty ? nil : $0 }
    let save = PendingSave(
      id: UUID().uuidString.lowercased(), url: address, title: title,
      note: trimmedNote?.isEmpty == false ? trimmedNote : nil, savedAt: .now, hasHTML: page != nil && !YouTubeLink.isVideo(address))
    if save.hasHTML, let page {
      try Data(page.utf8).write(to: folder.appending(path: "\(save.id).html"), options: .atomic)
    }
    // The record goes last, so the app never sees a save whose HTML is still being written.
    let encoder = JSONEncoder()
    encoder.dateEncodingStrategy = .iso8601
    try encoder.encode(save).write(to: folder.appending(path: "\(save.id).json"), options: .atomic)
    return save
  }

  /// Waiting saves, oldest first.
  static func all(in root: URL? = AppGroup.supportFolder) -> [PendingSave] {
    guard let folder = folder(in: root),
          let names = try? FileManager.default.contentsOfDirectory(atPath: folder.path) else { return [] }
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .iso8601
    return names.filter { $0.hasSuffix(".json") }
      .compactMap { try? decoder.decode(PendingSave.self, from: Data(contentsOf: folder.appending(path: $0))) }
      .sorted { $0.savedAt < $1.savedAt }
  }

  static func html(for save: PendingSave, in root: URL? = AppGroup.supportFolder) -> String? {
    guard save.hasHTML, let folder = folder(in: root),
          let data = try? Data(contentsOf: folder.appending(path: "\(save.id).html")) else { return nil }
    return String(decoding: data, as: UTF8.self)
  }

  /// Removes a save once the app has it.
  static func remove(_ save: PendingSave, in root: URL? = AppGroup.supportFolder) {
    guard let folder = folder(in: root) else { return }
    try? FileManager.default.removeItem(at: folder.appending(path: "\(save.id).json"))
    try? FileManager.default.removeItem(at: folder.appending(path: "\(save.id).html"))
  }
}
