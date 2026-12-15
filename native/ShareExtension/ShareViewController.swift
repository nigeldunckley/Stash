import SwiftUI
import UniformTypeIdentifiers
#if os(iOS)
import UIKit
typealias PlatformViewController = UIViewController
#else
import AppKit
typealias PlatformViewController = NSViewController
#endif

/// The Share sheet's Stash: takes a link or a web page from any app and leaves it for the app
/// to save (see PendingSaves). From Safari on iPhone and iPad it also takes the page's HTML.
@objc(ShareViewController)
final class ShareViewController: PlatformViewController {
  private let model = ShareModel()

  #if os(macOS)
  override var nibName: NSNib.Name? { nil }
  override func loadView() {
    view = NSView(frame: NSRect(x: 0, y: 0, width: 360, height: 300))
  }
  #endif

  override func viewDidLoad() {
    super.viewDidLoad()
    model.close = { [weak self] cancelled in self?.finish(cancelled: cancelled) }
    let host = HostingController(rootView: ShareRoot(model: model))
    addChild(host)
    host.view.translatesAutoresizingMaskIntoConstraints = false
    view.addSubview(host.view)
    NSLayoutConstraint.activate([
      host.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
      host.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
      host.view.topAnchor.constraint(equalTo: view.topAnchor),
      host.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
    ])
    #if os(macOS)
    host.sizingOptions = .preferredContentSize
    preferredContentSize = NSSize(width: 360, height: 300)
    #endif
    Task { await model.load(extensionContext?.inputItems as? [NSExtensionItem] ?? []) }
  }

  private func finish(cancelled: Bool) {
    if cancelled {
      extensionContext?.cancelRequest(withError: NSError(domain: NSCocoaErrorDomain, code: NSUserCancelledError))
    } else {
      extensionContext?.completeRequest(returningItems: nil)
    }
  }
}

#if os(iOS)
typealias HostingController = UIHostingController
#else
typealias HostingController = NSHostingController
#endif

private struct ShareRoot: View {
  @Bindable var model: ShareModel
  var body: some View {
    ShareView(
      phase: model.phase, summary: model.summary, collections: model.collections, collection: $model.collection,
      note: $model.note, onSave: { model.save() }, onCancel: { model.close?(true) })
  }
}

@MainActor
@Observable
final class ShareModel {
  var phase: ShareView.Phase = .loading
  var note = ""
  var summary: PageSummary?
  var collections: [ShareCollections.Entry] = []
  var collection: String?
  @ObservationIgnored var close: ((Bool) -> Void)?
  @ObservationIgnored private var shared: (url: String, title: String?, html: String?)?

  func load(_ items: [NSExtensionItem]) async {
    shared = await Self.find(in: items)
    guard let shared, let url = try? LinkValidation.url(shared.url) else {
      phase = .failed("There's no web link to save here.")
      return
    }
    let isVideo = YouTubeLink.isVideo(url.absoluteString)
    if isVideo { collections = ShareCollections.read() }
    phase = .ready(url: url.absoluteString, isVideo: isVideo)
    summary = await PageSummary.load(url: url, title: shared.title, html: shared.html)
  }

  func save() {
    guard let shared else { return }
    do {
      let save = try PendingSaves.add(
        url: shared.url, html: shared.html, title: summary?.title ?? shared.title, note: note, collectionId: collection)
      AppGroup.postPendingSave()
      phase = .saved(isVideo: YouTubeLink.isVideo(save.url))
      Task {
        try? await Task.sleep(for: .seconds(1.2))
        close?(false)
      }
    } catch {
      phase = .failed("Stash couldn't save that link. Try again from Stash.")
    }
  }

  /// The page (from Safari's preprocessing), else a URL, else a URL in shared text.
  static func find(in items: [NSExtensionItem]) async -> (url: String, title: String?, html: String?)? {
    let providers = items.flatMap { $0.attachments ?? [] }
    for provider in providers where provider.hasItemConformingToTypeIdentifier(UTType.propertyList.identifier) {
      if let dictionary = try? await provider.loadItem(forTypeIdentifier: UTType.propertyList.identifier) as? [String: Any],
         let results = dictionary[NSExtensionJavaScriptPreprocessingResultsKey] as? [String: Any],
         let url = results["url"] as? String {
        return (url, results["title"] as? String, results["html"] as? String)
      }
    }
    for provider in providers where provider.hasItemConformingToTypeIdentifier(UTType.url.identifier) {
      if let url = try? await provider.loadItem(forTypeIdentifier: UTType.url.identifier) as? URL, url.scheme?.hasPrefix("http") == true {
        let title = items.first?.attributedContentText?.string
        return (url.absoluteString, title?.isEmpty == false ? title : nil, nil)
      }
    }
    for provider in providers where provider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier) {
      if let text = try? await provider.loadItem(forTypeIdentifier: UTType.plainText.identifier) as? String,
         let link = text.split(whereSeparator: \.isWhitespace).first(where: { $0.hasPrefix("http") }) {
        return (String(link), nil, nil)
      }
    }
    return nil
  }
}
