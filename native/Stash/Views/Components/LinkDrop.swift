#if os(macOS)
import AppKit
import SwiftUI
import UniformTypeIdentifiers
import WebKit

/// Finds the web link in something pasted or dropped: a link, a .webloc file (a link dragged to
/// the desktop), or text with a link in it.
@MainActor
enum PastedLink {
  static let types: [UTType] = [.url, .fileURL, .plainText]

  static func read(_ pasteboard: NSPasteboard) -> String? {
    for url in urls(pasteboard) {
      if !url.isFileURL { return url.absoluteString }
      if let link = weblocLink(url) { return link }
    }
    return textLink(pasteboard)
  }

  /// Whether there's a link to read, without opening any files.
  static func isWaiting(in pasteboard: NSPasteboard) -> Bool {
    !urls(pasteboard).isEmpty || textLink(pasteboard) != nil
  }

  /// Web links and .webloc files.
  private static func urls(_ pasteboard: NSPasteboard) -> [URL] {
    let found = pasteboard.readObjects(forClasses: [NSURL.self]) as? [URL] ?? []
    return found.filter { url in
      url.isFileURL ? url.pathExtension.lowercased() == "webloc" : ["http", "https"].contains(url.scheme?.lowercased() ?? "")
    }
  }

  private static func weblocLink(_ file: URL) -> String? {
    guard let data = try? Data(contentsOf: file),
          let contents = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else { return nil }
    return contents["URL"] as? String
  }

  /// The first web address in the text, as it was written. A file's own name isn't one.
  private static func textLink(_ pasteboard: NSPasteboard) -> String? {
    guard pasteboard.availableType(from: [.fileURL]) == nil,
          let text = pasteboard.string(forType: .string)?.prefix(10_000).description,
          let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else { return nil }
    let matches = detector.matches(in: text, range: NSRange(text.startIndex..., in: text))
    return matches.first { ["http", "https"].contains($0.url?.scheme?.lowercased() ?? "") }
      .flatMap { Range($0.range, in: text) }.map { String(text[$0]) }
  }
}

/// A row being dragged out of Stash as its link (see `itemDrag`). It's already in the library,
/// so the window doesn't offer to save it on the way past.
@MainActor
enum RowDrag {
  private static var url: URL?
  /// Which drag it is, once it's been over the window, so a later one from a browser still counts.
  private static var drag: Int?

  static func started(_ link: URL) -> URL {
    url = link
    drag = nil
    return link
  }

  static func isOver(_ pasteboard: NSPasteboard) -> Bool {
    guard let url, (pasteboard.readObjects(forClasses: [NSURL.self]) as? [URL])?.first == url else { return false }
    if drag == nil { drag = pasteboard.changeCount }
    return drag == pasteboard.changeCount
  }
}

/// Which drop areas a link is being held over, for the window's "Drop to save" outline.
@MainActor
@Observable
final class LinkHover {
  static let shared = LinkHover()
  private var areas: Set<String> = []
  var isOver: Bool { !areas.isEmpty }

  /// Whether what's being dragged has a link to save, rather than something being arranged here.
  static var isLink: Bool {
    let drag = NSPasteboard(name: .drag)
    return !RowDrag.isOver(drag) && PastedLink.isWaiting(in: drag)
  }

  func track(_ area: String, _ isOver: Bool) {
    if isOver && Self.isLink { areas.insert(area) } else { areas.remove(area) }
  }

  /// Opens the Add sheet with a link that's just been dropped.
  func drop() -> Bool {
    areas = []
    guard let link = PastedLink.read(NSPasteboard(name: .drag)) else { return false }
    NotificationCenter.default.post(name: .stashCapture, object: link)
    return true
  }
}

/// Takes links dropped on the window, behind everything in it. Drop areas in front take drags
/// over them instead, so those that arrange things hand links on (see `arrangeDrop`).
struct WindowLinkDrop: NSViewRepresentable {
  func makeNSView(context: Context) -> DropView { DropView() }
  func updateNSView(_ view: DropView, context: Context) {}

  final class DropView: NSView {
    private static let area = "window"

    override init(frame: NSRect) {
      super.init(frame: frame)
      registerForDraggedTypes([.URL, .fileURL, .string])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("Made in code") }

    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
      guard LinkHover.isLink else { return [] }
      LinkHover.shared.track(Self.area, true)
      return .copy
    }

    override func draggingUpdated(_ sender: any NSDraggingInfo) -> NSDragOperation { LinkHover.isLink ? .copy : [] }
    override func draggingExited(_ sender: (any NSDraggingInfo)?) { LinkHover.shared.track(Self.area, false) }
    override func draggingEnded(_ sender: any NSDraggingInfo) { LinkHover.shared.track(Self.area, false) }
    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool { LinkHover.shared.drop() }
  }
}

/// Edit › Paste (⌘V) for the whole window, when nothing in it wants the paste. It sits at the end
/// of the window's responder chain, as `.onPasteCommand` only works once something has focus.
struct WindowPaste: NSViewRepresentable {
  let open: (String) -> Void

  func makeNSView(context: Context) -> Anchor { Anchor() }
  func updateNSView(_ view: Anchor, context: Context) { view.responder.open = open }

  final class Anchor: NSView {
    let responder = PasteResponder()

    override func viewWillMove(toWindow newWindow: NSWindow?) {
      super.viewWillMove(toWindow: newWindow)
      if let window, window.nextResponder === responder { window.nextResponder = responder.nextResponder }
    }

    override func viewDidMoveToWindow() {
      super.viewDidMoveToWindow()
      guard let window, window.nextResponder !== responder else { return }
      responder.nextResponder = window.nextResponder
      window.nextResponder = responder
    }
  }

  final class PasteResponder: NSResponder, NSUserInterfaceValidations {
    var open: (String) -> Void = { _ in }

    @objc func paste(_ sender: Any?) {
      if let link = PastedLink.read(.general) { open(link) } else { NSSound.beep() }
    }

    /// Goes by what kind of thing is copied; it's only read once you paste.
    func validateUserInterfaceItem(_ item: any NSValidatedUserInterfaceItem) -> Bool {
      item.action != #selector(paste(_:)) || NSPasteboard.general.availableType(from: [.URL, .fileURL, .string]) != nil
    }
  }
}

/// A web view that leaves links to the window: one dropped on it isn't opened in the page, and ⌘V
/// goes on to `WindowPaste` unless you're typing in a field on the page.
final class WindowLinksWebView: WKWebView {
  override init(frame: CGRect, configuration: WKWebViewConfiguration) {
    super.init(frame: frame, configuration: configuration)
    unregisterDraggedTypes()
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("Made in code") }

  // Web views are offered every drag over them, registered or not, so this one answers for links
  // itself, as `WindowLinkDrop` does.
  private var area: String { "web \(ObjectIdentifier(self))" }

  override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
    guard LinkHover.isLink else { return super.draggingEntered(sender) }
    LinkHover.shared.track(area, true)
    return .copy
  }

  override func draggingUpdated(_ sender: any NSDraggingInfo) -> NSDragOperation {
    LinkHover.isLink ? .copy : super.draggingUpdated(sender)
  }

  override func draggingExited(_ sender: (any NSDraggingInfo)?) {
    LinkHover.shared.track(area, false)
    super.draggingExited(sender)
  }

  override func draggingEnded(_ sender: any NSDraggingInfo) {
    LinkHover.shared.track(area, false)
    super.draggingEnded(sender)
  }

  override func prepareForDragOperation(_ sender: any NSDraggingInfo) -> Bool {
    LinkHover.isLink || super.prepareForDragOperation(sender)
  }

  override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
    LinkHover.isLink ? LinkHover.shared.drop() : super.performDragOperation(sender)
  }

  override func concludeDragOperation(_ sender: (any NSDraggingInfo)?) {
    if !LinkHover.isLink { super.concludeDragOperation(sender) }
  }

  private static let typing = """
    (() => {
      const field = document.activeElement
      return !!field && (field.isContentEditable || ['INPUT', 'TEXTAREA'].includes(field.tagName))
    })()
    """

  /// Stands in for WKWebView's own `paste:`, which takes every paste whether the page wants it or not.
  @objc(paste:) func pasteFromMenu(_ sender: Any?) {
    evaluateJavaScript(Self.typing) { [weak self] typing, _ in
      guard let self else { return }
      let action = #selector(pasteFromMenu(_:))
      if typing as? Bool == true, let original = WKWebView.instanceMethod(for: action) {
        unsafeBitCast(original, to: (@convention(c) (AnyObject, Selector, Any?) -> Void).self)(self, action, sender)
      } else {
        nextResponder?.tryToPerform(action, with: sender)
      }
    }
  }
}

/// The dashed outline over the window while a link is held over it. It watches for the link
/// itself: redrawing the whole window mid-drag would lose the page you've opened.
struct DropToSaveOverlay: View {
  var body: some View {
    ZStack {
      if LinkHover.shared.isOver { outline.transition(.opacity) }
    }
    .animation(StashMotion.fade, value: LinkHover.shared.isOver)
    .allowsHitTesting(false)
  }

  private var outline: some View {
    RoundedRectangle(cornerRadius: Radius.lg, style: .continuous)
      .strokeBorder(Color.stAccent, style: StrokeStyle(lineWidth: 2, dash: [8, 6]))
      .background(Color.stAccent.opacity(0.06), in: RoundedRectangle(cornerRadius: Radius.lg, style: .continuous))
      .overlay {
        Label("Drop to save", systemImage: "plus")
          .font(.ui(15, .semibold))
          .foregroundStyle(Color.stInk)
          .padding(.horizontal, 18)
          .padding(.vertical, 12)
          .glassEffect(.regular, in: Capsule())
      }
      .padding(8)
  }
}
#endif
