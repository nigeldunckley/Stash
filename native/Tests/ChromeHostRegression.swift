import Foundation

// Checks Chrome's native messaging framing, the helper's replies and stash://save links.
// Built by native/scripts/test-native.sh with NativeMessaging, the Shared folder and this file.

struct Failure: Error, CustomStringConvertible { let description: String }
func check(_ condition: Bool, _ message: String) throws { if !condition { throw Failure(description: message) } }

func framed(_ body: Data, length: Int? = nil) -> Data {
  var size = UInt32(length ?? body.count).littleEndian
  return Data(bytes: &size, count: 4) + body
}

/// A reader over `data` that hands out at most `step` bytes at a time, as a pipe might.
func reader(_ data: Data, step: Int = 7) -> (Int) -> Data {
  var offset = 0
  return { wanted in
    let end = min(offset + min(wanted, step), data.count)
    defer { offset = end }
    return data.subdata(in: offset..<end)
  }
}

func framingError(_ data: Data) -> NativeMessaging.FramingError? {
  do { _ = try NativeMessaging.readMessage(reader(data)); return nil }
  catch { return error as? NativeMessaging.FramingError }
}

@main
enum ChromeHostRegression {
  static func main() throws {
    // Framing: a message split across reads, little-endian length, Unicode.
    let body = Data(#"{"type":"save","url":"https://example.com/é","title":"Café"}"#.utf8)
    let message = try NativeMessaging.readMessage(reader(framed(body)))
    try check(message["title"] as? String == "Café" && message["url"] as? String == "https://example.com/é", "reads a split message")
    try check(framed(body).prefix(4) == Data([UInt8(body.count), 0, 0, 0]), "length is little-endian")

    try check(framingError(Data()) == .endOfInput, "no input")
    try check(framingError(Data([5, 0])) == .truncated, "short length")
    try check(framingError(framed(Data("{\"a\":".utf8), length: 20)) == .truncated, "short body")
    try check(framingError(framed(Data("not json".utf8))) == .notJSON, "bad JSON")
    try check(framingError(framed(Data("[1,2]".utf8))) == .notJSON, "JSON that isn't an object")
    let huge = NativeMessaging.maxIncoming + 1
    try check(framingError(framed(Data(), length: huge)) == .tooLarge(huge), "over Chrome's 64 MiB is refused before reading")

    // Replies: framed, and refused over Chrome's 1 MB limit.
    let reply = try NativeMessaging.frame(["saved": true])
    let echoed = try NativeMessaging.readMessage(reader(reply))
    try check(echoed["saved"] as? Bool == true, "reply round trip")
    do {
      _ = try NativeMessaging.frame(["error": String(repeating: "x", count: NativeMessaging.maxOutgoing)])
      throw Failure(description: "an oversized reply should be refused")
    } catch NativeMessaging.FramingError.tooLarge {}

    // What the helper does with messages, against a temporary App Group folder.
    let root = FileManager.default.temporaryDirectory.appending(path: "stash-chrome-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: root) }
    var notified = 0
    let notify = { notified += 1 }
    try check(NativeMessaging.reply(to: ["type": "ping"], root: root, notify: notify)["ok"] as? Bool == true, "ping")

    let page = "<html><body><p>Hello</p></body></html>"
    var answer = NativeMessaging.reply(to: ["type": "save", "url": "https://example.com/post", "title": "Post", "html": page], root: root, notify: notify)
    try check(answer["saved"] as? Bool == true && answer["video"] as? Bool == false && answer["withPage"] as? Bool == true, "saves a page: \(answer)")
    let saves = PendingSaves.all(in: root)
    try check(saves.count == 1 && saves[0].title == "Post" && PendingSaves.html(for: saves[0], in: root) == page, "left with its HTML")

    answer = NativeMessaging.reply(to: ["type": "save", "url": "https://youtu.be/M7lc1UVf-VE"], root: root, notify: notify)
    try check(answer["video"] as? Bool == true, "YouTube links are videos")

    let bigPage = String(repeating: "a", count: NativeMessaging.maxHTML + 1)
    answer = NativeMessaging.reply(to: ["type": "save", "url": "https://example.com/big", "html": bigPage], root: root, notify: notify)
    try check(answer["saved"] as? Bool == true && answer["withPage"] as? Bool == false, "a huge page is saved by address")

    answer = NativeMessaging.reply(to: ["type": "save", "url": "chrome://settings"], root: root, notify: notify)
    try check(answer["saved"] as? Bool == false && answer["error"] as? String == "Stash saves web pages only.", "refuses non-web pages")
    try check((NativeMessaging.reply(to: ["type": "save"], root: root, notify: notify)["saved"] as? Bool) == false, "needs an address")
    try check((NativeMessaging.reply(to: ["type": "delete", "url": "https://example.com"], root: root, notify: notify)["saved"] as? Bool) == false, "ignores other requests")
    try check(PendingSaves.all(in: root).count == 3 && notified == 3, "only real saves are left and announced")

    // stash://save?url=… is the one thing the scheme does.
    func link(_ text: String) -> String? { URL(string: text).flatMap(SaveLink.address(from:)) }
    try check(link("stash://save?url=https%3A%2F%2Fexample.com%2Fa%3Fb%3D1") == "https://example.com/a?b=1", "save link")
    try check(link("STASH://SAVE?url=https://example.com") != nil, "scheme and host in any case")
    try check(link("stash://save?url=javascript:alert(1)") == nil, "only web addresses")
    try check(link("stash://save?url=file:///etc/passwd") == nil, "no files")
    try check(link("stash://delete?url=https://example.com") == nil, "no other actions")
    try check(link("stash://save/extra?url=https://example.com") == nil, "no paths")
    try check(link("stash://save?url=https://a.com&url=https://b.com") == nil, "one address only")
    try check(link("stash://save?url=https://example.com&archive=1") == nil, "no other parameters")
    try check(link("https://save?url=https://example.com") == nil, "only the stash scheme")

    // The Mac's move to the team-prefixed group folder copies the library and waiting saves,
    // keeps the old folder, never replaces a library already there, and runs once.
    let fm = FileManager.default
    let base = fm.temporaryDirectory.appending(path: "stash-group-\(UUID().uuidString)")
    defer { try? fm.removeItem(at: base) }
    let old = base.appending(path: "old"), new = base.appending(path: "new")
    for folder in [old.appending(path: "PendingSaves"), old.appending(path: ".Stash_SUPPORT"), new.appending(path: "PendingSaves")] {
      try fm.createDirectory(at: folder, withIntermediateDirectories: true)
    }
    for (name, text) in [("Stash.store", "db"), ("Stash.store-wal", "wal"), ("Stash.store-shm", "shm"), ("PendingSaves/a.json", "a"), (".Stash_SUPPORT/blob", "b")] {
      try Data(text.utf8).write(to: old.appending(path: name))
    }
    try Data("new".utf8).write(to: new.appending(path: "PendingSaves/b.json"))
    func text(_ url: URL) -> String? { (try? Data(contentsOf: url)).map { String(decoding: $0, as: UTF8.self) } }
    try check(AppGroup.copyMissing(from: old, to: new), "copy succeeds")
    try check(text(new.appending(path: "Stash.store-wal")) == "wal" && text(new.appending(path: ".Stash_SUPPORT/blob")) == "b", "library and journal copied")
    try check(text(new.appending(path: "PendingSaves/a.json")) == "a" && text(new.appending(path: "PendingSaves/b.json")) == "new", "waiting saves from both kept")
    try check(fm.fileExists(atPath: old.appending(path: "Stash.store").path), "old folder left as a backup")
    try Data("changed".utf8).write(to: old.appending(path: "Stash.store"))
    try fm.removeItem(at: new.appending(path: AppGroup.movedMarker))
    AppGroup.copyMissing(from: old, to: new)
    try check(text(new.appending(path: "Stash.store")) == "db", "a library already there is never replaced")
    try Data("again".utf8).write(to: old.appending(path: "later.txt"))
    AppGroup.copyMissing(from: old, to: new)
    try check(!fm.fileExists(atPath: new.appending(path: "later.txt").path), "runs once")

    print("PASS: Chrome native messaging framing (split reads, truncation, bad JSON, 64 MiB / 1 MB limits), helper saves, stash://save links and the Mac group folder move")
  }
}
