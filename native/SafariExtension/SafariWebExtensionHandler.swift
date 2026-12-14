import Foundation
import SafariServices

/// The Safari extension's native side: takes the page the toolbar button sent and leaves it for
/// the app to save (see PendingSaves).
final class SafariWebExtensionHandler: NSObject, NSExtensionRequestHandling {
  func beginRequest(with context: NSExtensionContext) {
    let request = context.inputItems.first as? NSExtensionItem
    let message = request?.userInfo?[SFExtensionMessageKey] as? [String: Any]
    var reply: [String: Any] = ["saved": false]
    if let message, message["type"] as? String == "save", let url = message["url"] as? String {
      do {
        let save = try PendingSaves.add(url: url, html: message["html"] as? String, title: message["title"] as? String)
        AppGroup.postPendingSave()
        reply = ["saved": true, "video": YouTubeLink.isVideo(save.url)]
      } catch {
        reply = ["saved": false, "error": "Stash can't save this page."]
      }
    }
    let response = NSExtensionItem()
    response.userInfo = [SFExtensionMessageKey: reply]
    context.completeRequest(returningItems: [response], completionHandler: nil)
  }
}
