import Foundation
import UserNotifications

/// Local notifications, so there's no server and no push: The Edition on its day and hour, and
/// new videos when a feed run finds them. Both are off until you turn them on in Settings ›
/// Notifications, which is also where the system asks for permission.
final class Notifier: NSObject, UNUserNotificationCenterDelegate {
  static let shared = Notifier()
  static let editionKey = "notifyEdition"
  static let videosKey = "notifyVideos"
  private static let editionRequest = "com.nigeldunckley.stash.edition"

  /// A tap that arrived before the app's window was ready to act on it.
  @MainActor var pendingRoute: NotificationContent.Route?
  /// The video a tapped new-video notification was about.
  @MainActor var pendingVideoID: String?

  private var center: UNUserNotificationCenter { .current() }

  /// Listens for taps. Call once at launch.
  func start() {
    center.delegate = self
    // One new video: Watch now opens it, Save for later saves it without opening Stash.
    let watch = UNNotificationAction(identifier: NotificationContent.watchAction, title: "Watch now",
                                     options: [.foreground], icon: UNNotificationActionIcon(systemImageName: "play.fill"))
    let save = UNNotificationAction(identifier: NotificationContent.saveAction, title: "Save for later",
                                    options: [], icon: UNNotificationActionIcon(systemImageName: "bookmark"))
    center.setNotificationCategories([
      UNNotificationCategory(identifier: NotificationContent.videoCategory, actions: [watch, save], intentIdentifiers: []),
    ])
  }

  // MARK: Permission

  /// Whether Stash may notify, without asking.
  func isAllowed() async -> Bool {
    let status = await center.notificationSettings().authorizationStatus
    return status == .authorized || status == .provisional
  }

  /// Asks the first time. False once you've said no, until you change it in System Settings.
  func authorize() async -> Bool {
    let status = await center.notificationSettings().authorizationStatus
    if status == .denied { return false }
    if status == .authorized || status == .provisional { return true }
    return (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
  }

  // MARK: The Edition

  /// Schedules (or removes) the weekly notification to match the setting and the issue's day and
  /// hour. The system repeats it, so it arrives with Stash closed.
  func syncEdition(day: Int, hour: Int) async {
    center.removePendingNotificationRequests(withIdentifiers: [Self.editionRequest])
    guard UserDefaults.standard.bool(forKey: Self.editionKey), await isAllowed() else { return }
    let content = UNMutableNotificationContent()
    content.title = NotificationContent.edition.title
    content.body = NotificationContent.edition.body
    content.sound = .default
    content.userInfo = ["route": NotificationContent.Route.edition.rawValue]
    let trigger = UNCalendarNotificationTrigger(dateMatching: NotificationContent.editionTrigger(day: day, hour: hour), repeats: true)
    do {
      try await center.add(UNNotificationRequest(identifier: Self.editionRequest, content: content, trigger: trigger))
    } catch {
      print("Stash notifications: couldn't schedule The Edition: \(error)")
    }
  }

  // MARK: New videos

  /// Announces videos a feed run found, if you asked for that.
  func announce(_ videos: [NotificationContent.NewVideo]) async {
    guard UserDefaults.standard.bool(forKey: Self.videosKey), await isAllowed(),
          let message = NotificationContent.videos(videos) else { return }
    let content = UNMutableNotificationContent()
    content.title = message.title
    content.body = message.body
    content.threadIdentifier = "videos"
    content.userInfo = ["route": NotificationContent.Route.watch.rawValue]
    // One video: its thumbnail, its buttons, and a tap that opens it rather than Latest.
    if videos.count == 1, let video = videos.first, let id = video.id {
      content.userInfo = ["route": NotificationContent.Route.video.rawValue, "itemID": id]
      content.categoryIdentifier = NotificationContent.videoCategory
      if let attachment = await thumbnail(video.image) { content.attachments = [attachment] }
    }
    do {
      try await center.add(UNNotificationRequest(identifier: "com.nigeldunckley.stash.videos.\(UUID().uuidString)", content: content, trigger: nil))
    } catch {
      print("Stash notifications: couldn't announce videos: \(error)")
    }
  }

  /// The video's picture as a file the notification can show. Nil when there's none or it
  /// doesn't download quickly; the notification goes without.
  private func thumbnail(_ address: String?) async -> UNNotificationAttachment? {
    guard let address, let url = URL(string: address) else { return nil }
    var request = URLRequest(url: url)
    request.timeoutInterval = 8
    guard let (data, response) = try? await URLSession.shared.data(for: request),
          (response as? HTTPURLResponse)?.statusCode == 200, !data.isEmpty else { return nil }
    let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).jpg")
    guard (try? data.write(to: file)) != nil else { return nil }
    return try? UNNotificationAttachment(identifier: "thumbnail", url: file)
  }

  // MARK: Taps

  func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
    let info = response.notification.request.content.userInfo
    guard let name = info["route"] as? String,
          let route = NotificationContent.Route(rawValue: name) else { return }
    let itemID = info["itemID"] as? String
    if response.actionIdentifier == NotificationContent.saveAction, let itemID {
      try? await Library.move(itemID, to: "inbox")
      return
    }
    await MainActor.run {
      pendingRoute = route
      pendingVideoID = itemID
      NotificationCenter.default.post(name: .stashOpenRoute, object: route.rawValue)
    }
  }
}

extension Notification.Name {
  /// A tap on a notification: the object is a `NotificationContent.Route` raw value.
  static let stashOpenRoute = Notification.Name("stashOpenRoute")
}
