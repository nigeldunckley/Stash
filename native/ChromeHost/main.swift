import Foundation

// Stash's native messaging host for Chrome. Chrome starts it for each save (see
// native/ChromeExtension), sends one message on standard input and reads one reply from standard
// output. The save is left in the App Group for the app, as the Safari extension does.

let input = FileHandle.standardInput
let reply: [String: Any]
do {
  let message = try NativeMessaging.readMessage { (try? input.read(upToCount: $0)) ?? Data() }
  reply = NativeMessaging.reply(to: message, root: AppGroup.supportFolder)
} catch NativeMessaging.FramingError.tooLarge {
  reply = ["saved": false, "error": "This page is too big to send to Stash."]
} catch {
  reply = ["saved": false, "error": "Stash couldn't read what Chrome sent."]
}
if let data = try? NativeMessaging.frame(reply) {
  FileHandle.standardOutput.write(data)
}
exit(0)
