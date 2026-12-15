import Foundation

/// The subscriptions list in a Google Takeout export (YouTube and YouTube Music ›
/// subscriptions › subscriptions.csv): one row per channel with its id, address and title.
/// Header names are translated in other languages, so rows are recognised by their
/// `UC…` channel id rather than by the header.
enum YouTubeTakeout {
  struct Channel: Equatable {
    var id: String
    var title: String
  }

  enum Failure: Error { case notSubscriptions }

  static func parse(_ data: Data) throws -> [Channel] {
    var text = String(decoding: data, as: UTF8.self)
    if text.hasPrefix("\u{FEFF}") { text.removeFirst() }
    var channels: [Channel] = []
    var seen = Set<String>()
    for row in rows(text) {
      guard let index = row.firstIndex(where: isChannelID) else { continue }
      let id = row[index].trimmingCharacters(in: .whitespaces)
      guard seen.insert(id).inserted else { continue }
      // The title is the last column that isn't the id or an address.
      let titleColumn = row.indices.last { $0 != index && !row[$0].isEmpty && !row[$0].contains("://") }
      let title = titleColumn.map { row[$0].trimmingCharacters(in: .whitespacesAndNewlines) }
      channels.append(Channel(id: id, title: title?.isEmpty == false ? title! : "YouTube channel \(id.suffix(6))"))
    }
    guard !channels.isEmpty else { throw Failure.notSubscriptions }
    return channels
  }

  static func isChannelID(_ value: String) -> Bool {
    value.trimmingCharacters(in: .whitespaces).wholeMatch(of: #/UC[\w-]{22}/#) != nil
  }

  /// RFC 4180 rows: quoted fields may hold commas, doubled quotes and line breaks.
  static func rows(_ text: String) -> [[String]] {
    var rows: [[String]] = []
    var row: [String] = []
    var field = ""
    var quoted = false
    var chars = text.makeIterator()
    var pending: Character?
    while let char = pending ?? chars.next() {
      pending = nil
      if quoted {
        if char == "\"" {
          let next = chars.next()
          if next == "\"" { field.append("\"") } else { quoted = false; pending = next }
        } else {
          field.append(char)
        }
        continue
      }
      switch char {
      case "\"": quoted = true
      case ",": row.append(field); field = ""
      case "\n", "\r\n", "\r":
        row.append(field); field = ""
        if row.contains(where: { !$0.isEmpty }) { rows.append(row) }
        row = []
      default: field.append(char)
      }
    }
    row.append(field)
    if row.contains(where: { !$0.isEmpty }) { rows.append(row) }
    return rows
  }
}
