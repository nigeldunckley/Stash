import PDFKit
import SwiftUI

/// Reads a saved PDF in the app with PDFKit, opening where you left off. The PDF is downloaded
/// once (`PDFStore`); if that fails, you can still open it in the system's viewer.
struct PDFReaderScreen: View {
  let item: LibraryItem
  let actions: [ItemAction]
  let perform: (ItemAction, LibraryItem) -> Void
  var embedded = false

  @Environment(\.openURL) private var openURL
  @State private var loading: Loading = .loading
  @State private var page = 0
  @State private var pageCount = 0
  /// The page last known to be stored, so only a real change is saved (set once the document opens).
  @State private var saved: Int?

  private enum Loading {
    case loading
    case ready(URL)
    case failed(String)
  }

  private var remote: URL? { URL(string: item.originalArticleUrl ?? item.url) }

  var body: some View {
    Group {
      switch loading {
      case .loading:
        ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
      case let .ready(file):
        PDFPane(file: file, startAnchor: item.readingProgressAnchorIndex, page: $page, pageCount: $pageCount)
          .overlay(alignment: .bottomTrailing) { pageBadge }
      case let .failed(message):
        EmptyBox(title: "Couldn't open this PDF", message: message, systemImage: "doc.richtext", boxed: false) {
          HStack(spacing: 14) {
            Button("Try again") { Task { await load() } }
            if let remote { Button("Open in your PDF viewer") { openURL(remote) } }
          }
          .buttonStyle(.text)
        }
      }
    }
    .background(Color.stPage)
    .modifier(ScreenChrome(embedded: embedded, title: item.source) { toolbar })
    .task(id: item.id) { await load() }
    // Remember the page a moment after you stop turning pages. Opening on the page you left
    // doesn't count as reading.
    .task(id: page) {
      guard pageCount > 0 else { return }
      if saved == nil { saved = PDFProgress.page(anchor: item.readingProgressAnchorIndex, count: pageCount) }
      guard page != saved else { return }
      try? await Task.sleep(for: .milliseconds(800))
      guard !Task.isCancelled else { return }
      try? await Library.setProgress(item.id, percent: PDFProgress.percent(page: page, count: pageCount), anchor: page)
      saved = page
    }
  }

  private var pageBadge: some View {
    Text("\(page + 1) / \(pageCount)")
      .font(.mono(11))
      .foregroundStyle(Color.stMuted)
      .padding(.horizontal, 10)
      .padding(.vertical, 5)
      .background(Color.stSurface, in: Capsule())
      .overlay(Capsule().strokeBorder(Color.stLine, lineWidth: 1))
      .padding(12)
      .opacity(pageCount > 0 ? 1 : 0)
      .allowsHitTesting(false)
      .accessibilityHidden(true)
  }

  private func load() async {
    guard let remote else { loading = .failed("This item has no web address."); return }
    loading = .loading
    page = 0
    pageCount = 0
    saved = nil
    do {
      let file = try await PDFStore.fetch(remote, id: item.id)
      // A file can start with %PDF- and still not open (truncated, damaged): forget it so
      // "Try again" downloads a fresh copy.
      guard PDFDocument(url: file) != nil else {
        PDFStore.remove(id: item.id)
        throw PDFStore.Failure.notAPDF
      }
      loading = .ready(file)
    } catch {
      loading = .failed(error.localizedDescription)
    }
  }

  @ToolbarContentBuilder
  private var toolbar: some ToolbarContent {
    ToolbarItemGroup(placement: .primaryAction) {
      #if os(iOS)
      Menu {
        ForEach(actions, id: \.self) { action in
          Button(role: action == .delete ? .destructive : nil) { perform(action, item) } label: {
            Label(action.title(for: item), systemImage: action.systemImage)
          }
        }
        if let remote { Link("Open original", destination: remote) }
      } label: { Label("More", systemImage: "ellipsis") }
      #else
      ForEach(actions, id: \.self) { action in
        Button(role: action == .delete ? .destructive : nil) { perform(action, item) } label: {
          Label(action.title(for: item), systemImage: action.systemImage)
        }
        .help(action.title(for: item))
      }
      if let remote {
        ShareLink(item: remote)
        Link(destination: remote) { Label("Open original", systemImage: "safari") }.help("Open original")
      }
      #endif
    }
  }
}

/// PDFKit's view, reporting the page you're on and how many there are.
private struct PDFPane {
  let file: URL
  let startAnchor: Int?
  @Binding var page: Int
  @Binding var pageCount: Int

  final class Coordinator: NSObject {
    var parent: PDFPane
    init(_ parent: PDFPane) { self.parent = parent }

    @objc func pageChanged(_ note: Notification) {
      guard let view = note.object as? PDFView, let current = view.currentPage, let document = view.document else { return }
      let index = document.index(for: current)
      DispatchQueue.main.async { self.parent.page = index }
    }
  }

  func makeCoordinator() -> Coordinator { Coordinator(self) }

  func configure(_ view: PDFView, _ context: Context) {
    view.autoScales = true
    view.displayMode = .singlePageContinuous
    view.displayDirection = .vertical
    view.document = PDFDocument(url: file)
    if let document = view.document {
      let count = document.pageCount
      let start = PDFProgress.page(anchor: startAnchor, count: count)
      DispatchQueue.main.async { pageCount = count }
      if start > 0, let first = document.page(at: start) { view.go(to: first) }
    }
    NotificationCenter.default.addObserver(context.coordinator, selector: #selector(Coordinator.pageChanged(_:)), name: .PDFViewPageChanged, object: view)
  }
}

#if os(macOS)
extension PDFPane: NSViewRepresentable {
  func makeNSView(context: Context) -> PDFView {
    let view = PDFView()
    view.backgroundColor = NSColor(Color.stPage)
    configure(view, context)
    return view
  }

  func updateNSView(_ view: PDFView, context: Context) { context.coordinator.parent = self }
}
#else
extension PDFPane: UIViewRepresentable {
  func makeUIView(context: Context) -> PDFView {
    let view = PDFView()
    view.backgroundColor = UIColor(Color.stPage)
    configure(view, context)
    return view
  }

  func updateUIView(_ view: PDFView, context: Context) { context.coordinator.parent = self }
}
#endif
