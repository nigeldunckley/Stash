import SwiftUI
import UniformTypeIdentifiers

/// Settings' "Back up" and "Restore": the whole library to and from one file.
struct BackupSettings: View {
  @State private var exporting = false
  @State private var importing = false
  @State private var document = BackupDocument(data: Data())
  @State private var message: String?

  var body: some View {
    SettingsGroup("Backup", footer: message ?? "Articles, highlights, progress, feeds and collections in one file. Restoring adds to what's here and removes nothing.") {
      SettingsRow("Back up your library") {
        Button("Back Up…", action: backUp).buttonStyle(.text)
      }
      SettingsRow("Restore from a backup", divider: false) {
        Button("Restore…") { importing = true }.buttonStyle(.text)
      }
    }
    .fileExporter(isPresented: $exporting, document: document, contentType: .json, defaultFilename: "Stash backup.json") { result in
      switch result {
      case .success: message = "Backup saved."
      case .failure: message = "Couldn't save the backup."
      }
    }
    .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { restore($0) }
  }

  private func backUp() {
    do {
      document = BackupDocument(data: try LibraryBackup.export(from: StashStore.shared.context))
      exporting = true
    } catch {
      message = "Couldn't read your library."
    }
  }

  private func restore(_ result: Result<URL, Error>) {
    guard case let .success(url) = result else { return }
    let access = url.startAccessingSecurityScopedResource()
    defer { if access { url.stopAccessingSecurityScopedResource() } }
    do {
      let counts = try LibraryBackup.restore(Data(contentsOf: url), into: StashStore.shared.context)
      LibraryChanges.shared.publish()
      message = "Restored \(counts.items) articles and videos and \(counts.feeds) feeds."
    } catch {
      message = "That file isn't a Stash backup, or it couldn't be read."
    }
  }
}

struct BackupDocument: FileDocument {
  static let readableContentTypes: [UTType] = [.json]
  var data: Data

  init(data: Data) { self.data = data }

  init(configuration: ReadConfiguration) throws {
    data = configuration.file.regularFileContents ?? Data()
  }

  func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
    FileWrapper(regularFileWithContents: data)
  }
}
