import Foundation

/// What Stash's notifications say and when they fire. Nothing here talks to the system, so the
/// tests can check it.
enum NotificationContent {
  struct Message: Equatable {
    var title: String
    var body: String
  }

  struct NewVideo: Equatable {
    var title: String
    var channel: String
    /// The video's library id and thumbnail, so a single new video can open itself, be saved
    /// from the notification and show its picture.
    var id: String? = nil
    var image: String? = nil
  }

  /// Where a tap on a notification goes: The Edition, Latest, or one video.
  enum Route: String { case edition, watch, video }

  /// The new-video notification's buttons.
  static let videoCategory = "com.nigeldunckley.stash.video"
  static let watchAction = "watch"
  static let saveAction = "save"

  // MARK: The Edition

  static let edition = Message(title: "The Edition is out", body: "This week's issue is ready to read.")

  /// Every week on the issue's day (0 is Sunday) and hour, as `UNCalendarNotificationTrigger`
  /// wants it (weekday 1 is Sunday).
  static func editionTrigger(day: Int, hour: Int) -> DateComponents {
    DateComponents(hour: min(23, max(0, hour)), minute: 0, weekday: min(6, max(0, day)) + 1)
  }

  // MARK: New videos

  /// Videos found in a feed run, announced together: one for a channel by name, several as a
  /// count with the channels they came from.
  static func videos(_ videos: [NewVideo]) -> Message? {
    guard let first = videos.first else { return nil }
    if videos.count == 1 { return Message(title: first.channel, body: first.title) }
    var channels: [String] = []
    for video in videos where !channels.contains(video.channel) { channels.append(video.channel) }
    return Message(title: "\(videos.count) new videos", body: list(channels))
  }

  /// "A", "A and B", "A, B and C", "A, B, C and 2 more".
  static func list(_ names: [String], shown: Int = 3) -> String {
    switch names.count {
    case 0: return ""
    case 1: return names[0]
    case 2...shown: return names.dropLast().joined(separator: ", ") + " and " + names[names.count - 1]
    default: return names.prefix(shown).joined(separator: ", ") + " and \(names.count - shown) more"
    }
  }

  /// A video is worth announcing when its channel has been fetched before (following a channel
  /// or importing many doesn't announce its back catalogue), it isn't a Short, and it came out
  /// in the last three days.
  static func shouldAnnounce(published: Date?, isShort: Bool, channelWasFetchedBefore: Bool, now: Date = .now) -> Bool {
    guard channelWasFetchedBefore, !isShort else { return false }
    return now.timeIntervalSince(published ?? now) < 3 * 86_400
  }
}
