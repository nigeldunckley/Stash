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

  private var center: UNUserNotificationCenter { .current() }

  /// Listens for taps. Call once at launch.
  func start() {
    center.delegate = self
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
    do {
      try await center.add(UNNotificationRequest(identifier: "com.nigeldunckley.stash.videos.\(UUID().uuidString)", content: content, trigger: nil))
    } catch {
      print("Stash notifications: couldn't announce videos: \(error)")
    }
  }

  // MARK: Taps

  func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
    guard let name = response.notification.request.content.userInfo["route"] as? String,
          let route = NotificationContent.Route(rawValue: name) else { return }
    await MainActor.run {
      pendingRoute = route
      NotificationCenter.default.post(name: .stashOpenRoute, object: route.rawValue)
    }
  }
}

extension Notification.Name {
  /// A tap on a notification: the object is a `NotificationContent.Route` raw value.
  static let stashOpenRoute = Notification.Name("stashOpenRoute")
}
