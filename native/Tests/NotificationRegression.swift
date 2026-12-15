import Foundation

// What notifications say and when they fire, with small inline samples.
private struct Failure: Error, CustomStringConvertible { let description: String }
private func check(_ value: Bool, _ message: String) throws { if !value { throw Failure(description: message) } }

@main struct NotificationRegression {
  static func main() throws {
    let saturday = NotificationContent.editionTrigger(day: 6, hour: 7)
    try check(saturday.weekday == 7 && saturday.hour == 7 && saturday.minute == 0, "Saturday 07:00 is weekday 7: \(saturday)")
    let sunday = NotificationContent.editionTrigger(day: 0, hour: 5)
    try check(sunday.weekday == 1 && sunday.hour == 5, "Sunday is weekday 1")
    let clamped = NotificationContent.editionTrigger(day: 9, hour: 40)
    try check(clamped.weekday == 7 && clamped.hour == 23, "out-of-range day and hour are clamped")

    try check(NotificationContent.videos([]) == nil, "nothing to announce")
    let one = NotificationContent.videos([.init(title: "Why it works", channel: "Some Channel")])
    try check(one == .init(title: "Some Channel", body: "Why it works"), "one video: channel as title")
    let two = NotificationContent.videos([.init(title: "a", channel: "A"), .init(title: "b", channel: "B"), .init(title: "c", channel: "A")])
    try check(two == .init(title: "3 new videos", body: "A and B"), "channels listed once: \(String(describing: two))")
    let many = NotificationContent.videos((1...6).map { .init(title: "t\($0)", channel: "C\($0)") })
    try check(many == .init(title: "6 new videos", body: "C1, C2, C3 and 3 more"), "long lists are cut: \(String(describing: many))")
    try check(NotificationContent.list(["A", "B", "C"]) == "A, B and C", "three names")

    let now = Date(timeIntervalSince1970: 1_800_000_000)
    let hoursAgo = { (h: Double) in now.addingTimeInterval(-h * 3600) }
    try check(NotificationContent.shouldAnnounce(published: hoursAgo(5), isShort: false, channelWasFetchedBefore: true, now: now), "a fresh video")
    try check(!NotificationContent.shouldAnnounce(published: hoursAgo(5), isShort: false, channelWasFetchedBefore: false, now: now), "first fetch of a channel stays quiet")
    try check(!NotificationContent.shouldAnnounce(published: hoursAgo(5), isShort: true, channelWasFetchedBefore: true, now: now), "Shorts stay quiet")
    try check(!NotificationContent.shouldAnnounce(published: hoursAgo(24 * 5), isShort: false, channelWasFetchedBefore: true, now: now), "old videos stay quiet")
    try check(NotificationContent.shouldAnnounce(published: nil, isShort: false, channelWasFetchedBefore: true, now: now), "no date counts as new")
    print("PASS: notification content, The Edition's weekly trigger and which videos are announced")
  }
}
