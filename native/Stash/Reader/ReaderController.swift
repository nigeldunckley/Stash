import SwiftUI
import WebKit
import Observation

/// Runs the web view that shows one article, and carries out what the reader asks
/// for (creating highlights, saving reading progress) against the Stash server.
@MainActor
@Observable
final class ReaderController: NSObject {
  let webView: WKWebView
  private(set) var isReady = false
  private(set) var progress: Double = 0
  private(set) var actionError: String?
  private(set) var navigationError: String?
  private(set) var loadGeneration = 0
  /// The article's sections, from the reader's margin map, for the iPhone top bar.
  private(set) var sections: ReaderSections?
  @ObservationIgnored private var failedAction: (String, [String: Any])?
  @ObservationIgnored private var html: String?
  /// What the reader picked in the colophon: "next", "archiveNext", "archive" or "close".
  @ObservationIgnored var onColophon: ((String) -> Void)?

  override init() {
    let config = WKWebViewConfiguration()
    // A private store per article: it only ever holds the sign-in cookie set below.
    config.websiteDataStore = .nonPersistent()
    #if os(iOS)
    config.allowsInlineMediaPlayback = true
    config.dataDetectorTypes = []
    #endif
    let controller = WKUserContentController()
    controller.addUserScript(WKUserScript(
      source: ReaderPage.script,
      injectionTime: .atDocumentEnd,
      forMainFrameOnly: true
    ))
    // The margin map announces the sections and which one you're in; pass that on.
    controller.addUserScript(WKUserScript(
      source: """
      window.addEventListener('stash:sections', function (e) {
        var d = e.detail || {};
        window.webkit.messageHandlers.stashSections.postMessage({
          count: d.count || 0,
          number: d.current ? d.current.number : 0,
          label: d.current ? d.current.label : '',
          marks: d.marks || []
        });
      });
      // A tick each time a scrub of the map crosses into another section.
      window.addEventListener('stash:tick', function () {
        window.webkit.messageHandlers.stashTick.postMessage({});
      });
      """,
      injectionTime: .atDocumentStart,
      forMainFrameOnly: true
    ))
    // Listen: sentences, and the mark on the one being read.
    controller.addUserScript(WKUserScript(source: ListenScript.source, injectionTime: .atDocumentEnd, forMainFrameOnly: true))
    config.userContentController = controller
    #if os(macOS)
    webView = WindowLinksWebView(frame: .zero, configuration: config)
    #else
    webView = WKWebView(frame: .zero, configuration: config)
    #endif
    super.init()

    let proxy = MessageProxy(self)
    controller.add(proxy, name: "stashAction")
    controller.add(proxy, name: "readingProgressUpdate")
    controller.add(proxy, name: "stashColophon")
    controller.add(proxy, name: "stashFinished")
    controller.add(proxy, name: "stashSections")
    controller.add(proxy, name: "stashTick")
    webView.navigationDelegate = self
    webView.isInspectable = true
    #if os(iOS)
    webView.isOpaque = false
    webView.backgroundColor = .clear
    webView.scrollView.backgroundColor = .clear
    // ⌘F and the Find button use the system's find bar.
    webView.isFindInteractionEnabled = true
    #endif
  }

  /// Loads the page. Everything it needs is in the page itself; the reader's saves come back
  /// through the bridge to the local store.
  func load(html: String) async {
    reset()
    let generation = loadGeneration
    self.html = html
    navigationError = nil
    actionError = nil
    guard generation == loadGeneration, !Task.isCancelled else { return }
    webView.loadHTMLString(html, baseURL: StashConfig.server)
  }

  /// Clears the page ready for a different article.
  func reset() {
    loadGeneration += 1
    isReady = false
    progress = 0
    sections = nil
    failedAction = nil
    actionError = nil
    navigationError = nil
  }

  /// Fires one of the reader's settings events, such as a new font size.
  func send(_ event: String, _ values: [String: Any]) {
    let script = ReaderPage.event(event, values)
    webView.evaluateJavaScript("window.stashPreservePosition ? window.stashPreservePosition(() => { \(script) }) : \(script)", completionHandler: nil)
  }

  #if os(iOS)
  /// The system's find bar over the article.
  func presentFind() {
    webView.findInteraction?.presentFindNavigator(showingReplace: false)
  }
  #else
  /// Finds the next (or previous) match and selects it; nil when there's none.
  func find(_ text: String, backwards: Bool = false) async -> Bool {
    guard !text.isEmpty else { return false }
    let configuration = WKFindConfiguration()
    configuration.backwards = backwards
    configuration.wraps = true
    configuration.caseSensitive = false
    return (try? await webView.find(text, configuration: configuration))?.matchFound ?? false
  }
  #endif

  /// Opens the reader's contents (a sheet inside the page on iPhone).
  func openContents() {
    webView.evaluateJavaScript("window.dispatchEvent(new Event('stash:contents'))", completionHandler: nil)
  }

  #if os(iOS)
  /// One generator, kept prepared, so the ticks land as the scrub crosses each heading.
  @ObservationIgnored private var tickGenerator: UIImpactFeedbackGenerator?
  #endif

  /// A light tap as a scrub of the reading map crosses into another section (iPhone only).
  fileprivate func tick() {
    #if os(iOS)
    let generator = tickGenerator ?? UIImpactFeedbackGenerator(style: .light)
    tickGenerator = generator
    generator.impactOccurred(intensity: 0.7)
    generator.prepare()
    #endif
  }

  fileprivate func handleSections(_ body: Any) {
    guard let values = body as? [String: Any] else { return }
    let count = (values["count"] as? NSNumber)?.intValue ?? 0
    let marks = (values["marks"] as? [NSNumber])?.map(\.doubleValue) ?? []
    let number = (values["number"] as? NSNumber)?.intValue ?? 0
    let label = values["label"] as? String ?? ""
    let next = ReaderSections(count: count, number: number, label: label, marks: marks)
    if next != sections { sections = next }
  }

  fileprivate func handleProgress(_ body: Any) {
    if let values = body as? [String: Any], let value = values["progress"] as? Double {
      progress = min(max(value / 100, 0), 1)
    }
  }

  /// Does what the reader asked, then hands the answer back to the waiting request.
  fileprivate func handleAction(_ body: Any) {
    guard let message = body as? [String: Any],
          let action = message["actionID"] as? String,
          let requestId = message["requestId"] as? Int,
          let documentID = message["documentID"] as? String else { return }
    let input = message["input"] as? [String: Any] ?? [:]
    let generation = loadGeneration
    Task {
      var result: Any = NSNull()
      var failure: Any = NSNull()
      do {
        result = try await ReaderBridge.perform(action, input: input)
        if ReaderBridge.isQuiet(action) {
          // Nothing in the lists changed, and the banner belongs to the other actions.
        } else if action == "articleReadingProgress" {
          LibraryChanges.shared.publishProgress(whileReading: true)
        } else {
          LibraryChanges.shared.publish()
        }
        guard generation == loadGeneration else { return }
        if !ReaderBridge.isQuiet(action) {
          actionError = nil
          failedAction = nil
        }
      } catch is ReaderBridge.Unsupported {
        failure = "Unsupported action"
      } catch {
        guard generation == loadGeneration else { return }
        actionError = "Couldn't save your changes. Try again."
        failure = actionError!
        failedAction = (action, input)
      }
      // A response from the previous article must not resolve a request in the next one.
      let values: [Any] = [documentID, requestId, result, failure]
      guard let data = try? JSONSerialization.data(withJSONObject: values),
            let json = String(data: data, encoding: .utf8) else { return }
      webView.evaluateJavaScript("(() => { const [doc,id,result,error] = \(json); if (window.stashDocumentID === doc) window.stashReply(id,result,error); })()", completionHandler: nil)
    }
  }

  func retryAction() {
    guard let (action, input) = failedAction else { return }
    let generation = loadGeneration
    Task {
      do {
        _ = try await ReaderBridge.perform(action, input: input)
        LibraryChanges.shared.publish()
        guard generation == loadGeneration else { return }
        actionError = nil
        failedAction = nil
      } catch {
        guard generation == loadGeneration else { return }
        actionError = "Couldn't save your changes. Try again."
      }
    }
  }

  private func openExternally(_ url: URL) {
    #if os(iOS)
    UIApplication.shared.open(url)
    #else
    NSWorkspace.shared.open(url)
    #endif
  }
}

extension ReaderController: WKNavigationDelegate {
  func webView(
    _ webView: WKWebView,
    decidePolicyFor navigationAction: WKNavigationAction
  ) async -> WKNavigationActionPolicy {
    let isMainFrame = navigationAction.targetFrame?.isMainFrame ?? true
    // Embedded media in an article (videos, tweets) loads normally.
    if !isMainFrame { return .allow }
    // Links in the article open in the browser.
    if navigationAction.navigationType == .linkActivated, let url = navigationAction.request.url {
      openExternally(url)
      return .cancel
    }
    // The page itself loads once; anything that tries to replace it afterwards is ignored.
    return isReady ? .cancel : .allow
  }

  func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
    isReady = true
  }

  func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
    navigationError = "Couldn't open this article. Try again or open the original."
  }

  func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
    guard (error as? URLError)?.code != .cancelled else { return }
    navigationError = "Couldn't open this article. Try again or open the original."
  }

  /// The system can stop a web view in the background; put the article back.
  func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
    isReady = false
    if let html { webView.loadHTMLString(html, baseURL: StashConfig.server) }
  }
}

/// Holds the controller weakly, so the web view's handlers don't keep it alive.
@MainActor
private final class MessageProxy: NSObject, WKScriptMessageHandler {
  weak var owner: ReaderController?

  init(_ owner: ReaderController) { self.owner = owner }

  func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
    switch message.name {
    case "stashAction": owner?.handleAction(message.body)
    case "stashSections": owner?.handleSections(message.body)
    case "stashTick": owner?.tick()
    case "stashColophon":
      if let choice = (message.body as? [String: Any])?["choice"] as? String { owner?.onColophon?(choice) }
    case "stashFinished":
      // The end mark stamping down as you reach the last line.
      #if os(iOS)
      UIImpactFeedbackGenerator(style: .rigid).impactOccurred(intensity: 0.8)
      #endif
      break
    default: owner?.handleProgress(message.body)
    }
  }
}

/// The article's sections as the margin map sees them.
struct ReaderSections: Equatable {
  let count: Int
  /// The section you're in (from 1), or 0 before the first.
  let number: Int
  let label: String
  /// Where each section starts, as a fraction of the page's scroll.
  let marks: [Double]

  /// "03 USING THE EXPANSION CARDS", once there's more than one section.
  var line: String? {
    guard count > 1, number > 0, !label.isEmpty else { return nil }
    return String(format: "%02d ", number) + label.uppercased()
  }
}
