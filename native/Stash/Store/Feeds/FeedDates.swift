import Foundation

/// Dates as feeds write them: RFC 822 for RSS (with its many variations) and ISO 8601 for
/// Atom and JSON Feed.
enum FeedDates {
  static func parse(_ raw: String?) -> Date? {
    guard var text = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
    if let date = iso8601(text) { return date }
    // RFC 822: drop the day name ("Tue," or "Tuesday,"), tidy spacing and zone names.
    if let comma = text.firstIndex(of: ","), text[..<comma].allSatisfy(\.isLetter) {
      text = String(text[text.index(after: comma)...]).trimmingCharacters(in: .whitespaces)
    }
    text = text.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
    for (zone, offset) in [(" UT", " +0000"), (" UTC", " +0000"), (" Z", " +0000")] where text.hasSuffix(zone) {
      text = String(text.dropLast(zone.count)) + offset
    }
    // Two-digit years ("02 Jan 06"): 70 and later are the 1900s, as RFC 822 dates go.
    if let match = text.range(of: #"^\d{1,2} [A-Za-z]{3,} \d{2} "#, options: .regularExpression) {
      let year = text[match].split(separator: " ")[2]
      let century = (Int(year) ?? 0) >= 70 ? "19" : "20"
      text = text.replacingCharacters(in: match, with: text[match].split(separator: " ").prefix(2).joined(separator: " ") + " " + century + year + " ")
    }
    // "+00:00" style offsets in RFC 822 dates.
    text = text.replacingOccurrences(of: #" ([+-]\d\d):(\d\d)$"#, with: " $1$2", options: .regularExpression)
    for format in rfc822Formats {
      let formatter = rfcFormatter
      formatter.dateFormat = format
      if let date = formatter.date(from: text) { return date }
    }
    return nil
  }

  private static let rfc822Formats = [
    "d MMM yyyy HH:mm:ss Z", "d MMM yyyy HH:mm:ss zzz", "d MMM yyyy HH:mm Z", "d MMM yyyy HH:mm zzz",
    "d MMM yyyy HH:mm:ss",
    "d MMMM yyyy HH:mm:ss Z", "d MMM yyyy", "MMM d, yyyy HH:mm:ss Z", "MMM d, yyyy",
  ]

  private static var rfcFormatter: DateFormatter {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.timeZone = TimeZone(identifier: "UTC")
    formatter.isLenient = false
    return formatter
  }

  private static func iso8601(_ text: String) -> Date? {
    guard text.count >= 10, text.first?.isNumber == true, text.dropFirst(4).first == "-" else { return nil }
    let full = ISO8601DateFormatter()
    full.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    if let date = full.date(from: text) { return date }
    full.formatOptions = [.withInternetDateTime]
    if let date = full.date(from: text) { return date }
    let formatter = rfcFormatter
    // Variations: a space for "T", no zone (taken as UTC), offsets without colons, date only.
    for format in [
      "yyyy-MM-dd'T'HH:mm:ssZ", "yyyy-MM-dd'T'HH:mm:ss.SSSZ", "yyyy-MM-dd HH:mm:ssZ", "yyyy-MM-dd HH:mm:ss Z",
      "yyyy-MM-dd'T'HH:mm:ss", "yyyy-MM-dd'T'HH:mm:ss.SSS", "yyyy-MM-dd HH:mm:ss", "yyyy-MM-dd'T'HH:mmZ",
      "yyyy-MM-dd'T'HH:mm", "yyyy-MM-dd",
    ] {
      formatter.dateFormat = format
      if let date = formatter.date(from: text) { return date }
    }
    return nil
  }
}
