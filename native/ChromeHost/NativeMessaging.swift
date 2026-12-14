import Foundation

/// Chrome's native messaging protocol: every message is a 4-byte length in the machine's byte
/// order (little-endian on every Mac), then that many bytes of UTF-8 JSON. Chrome sends at most
/// 64 MiB and accepts replies of at most 1 MB.
enum NativeMessaging {
  static let maxIncoming = 64 * 1024 * 1024
  static let maxOutgoing = 1024 * 1024
  /// Pages bigger than this are saved by address only; the app then loads the page itself.
  static let maxHTML = 8 * 1024 * 1024

  enum FramingError: Error, Equatable {
    case endOfInput
    case truncated
    case tooLarge(Int)
    case notJSON
  }

  /// Reads one message. `read(n)` returns up to n bytes, and no bytes at the end of input.
  static func readMessage(_ read: (Int) -> Data) throws -> [String: Any] {
    let header = try readExactly(4, read, atStart: true)
    let length = Int(header.withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) }.littleEndian)
    guard length <= maxIncoming else { throw FramingError.tooLarge(length) }
    let body = try readExactly(length, read, atStart: false)
    guard let object = try? JSONSerialization.jsonObject(with: body), let message = object as? [String: Any] else {
      throw FramingError.notJSON
    }
    return message
  }

  /// Frames a reply. Replies over Chrome's 1 MB limit are refused rather than cut short.
  static func frame(_ object: [String: Any]) throws -> Data {
    let body = try JSONSerialization.data(withJSONObject: object)
    guard body.count <= maxOutgoing else { throw FramingError.tooLarge(body.count) }
    var length = UInt32(body.count).littleEndian
    return Data(bytes: &length, count: 4) + body
  }

  private static func readExactly(_ count: Int, _ read: (Int) -> Data, atStart: Bool) throws -> Data {
    var data = Data()
    data.reserveCapacity(count)
    while data.count < count {
      let chunk = read(min(count - data.count, 1 << 20))
      if chunk.isEmpty { throw atStart && data.isEmpty ? FramingError.endOfInput : FramingError.truncated }
      data.append(chunk)
    }
    return data
  }

  /// What the host does with one message from the extension. `root` is where saves are left
  /// (the App Group's folder in the app; a temporary folder in tests).
  static func reply(to message: [String: Any], root: URL?, notify: () -> Void = AppGroup.postPendingSave) -> [String: Any] {
    switch message["type"] as? String {
    case "ping":
      return ["ok": true]
    case "save":
      guard let url = message["url"] as? String else { return ["saved": false, "error": "Stash didn't get the page's address."] }
      var html = message["html"] as? String
      if let page = html, page.utf8.count > maxHTML { html = nil }
      do {
        let save = try PendingSaves.add(url: url, html: html, title: message["title"] as? String, in: root)
        notify()
        return ["saved": true, "video": YouTubeLink.isVideo(save.url), "withPage": save.hasHTML]
      } catch is LinkValidation.ValidationError {
        return ["saved": false, "error": "Stash saves web pages only."]
      } catch {
        // Chrome keeps a host's standard error in its log, which helps when a save fails.
        FileHandle.standardError.write(Data("Stash: couldn't leave the save: \(error)\n".utf8))
        return ["saved": false, "error": "Stash couldn't save this page."]
      }
    default:
      return ["saved": false, "error": "Stash didn't understand the extension. Update Stash and the extension."]
    }
  }
}
