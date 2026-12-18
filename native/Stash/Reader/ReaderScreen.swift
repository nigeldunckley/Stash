import SwiftUI
import WebKit

/// The reader: native toolbar and controls around the article itself.
struct ReaderScreen: View {
  let item: LibraryItem
  let actions: [ItemAction]
  let perform: (ItemAction, LibraryItem) -> Void
  /// Shown inside Home's preview card, which brings its own header and buttons.
  var embedded = false
  var paneControls = false
  var onBack: (() -> Void)?
  var onFocus: (() -> Void)?

  @Environment(Session.self) private var session
  @Environment(\.dismiss) private var dismiss
  @Environment(\.isActivePage) private var isActivePage
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @ScaledMetric(relativeTo: .body) private var typeScale: CGFloat = 1
  /// The article picked from the colophon's "Next up", read here in place of `item`.
  @State private var next: LibraryItem?
  /// What the colophon offers to read next, once it's known.
  @State private var upNext: LibraryItem?
  @State private var onScreen = false
  /// Made when the screen first appears, rather than every time SwiftUI rebuilds this view.
  @State private var reader: ReaderController?
  @State private var loadError: String?
  /// The article the "Finished" offer to archive has been made for, so it comes once.
  @State private var offeredFinish: String?
  @AppStorage("readerFontSize") private var fontSize = 20
  @AppStorage("readerFont") private var fontFamily = "Newsreader"
  @AppStorage("readerWidth") private var lineWidth = 640
  @AppStorage("readerTheme") private var themeKey = ReaderTheme.system.rawValue
  @AppStorage("readerLineHeight") private var lineHeight = ReaderSpacing.standard.rawValue
  @AppStorage("readerJustify") private var justify = false
  @AppStorage("readerNightInDark") private var nightInDark = true
  #if os(iOS)
  @AppStorage("padReaderContentsVisible") private var showsContents = true
  #else
  @AppStorage("macReaderContentsVisible") private var showsContents = false
  #endif
  @State private var availableWidth: CGFloat = 0
  @Environment(PlayerController.self) private var player
  @State private var listener = Listener.shared
  /// iPhone: the bottom bar steps aside while you read on, and comes back when you scroll up.
  @State private var barsHidden = false
  #if os(macOS)
  @State private var finding = false
  @State private var findText = ""
  @State private var findMissed = false
  @FocusState private var findFocused: Bool
  #endif
  private var toaster: Toaster { Toaster.shared }

  /// The chosen theme, except that Paper and Sepia give way to Night when the system is dark
  /// (unless that's turned off in Appearance).
  private var theme: ReaderTheme {
    let chosen = ReaderTheme(rawValue: themeKey) ?? .system
    guard nightInDark, systemScheme == .dark, chosen == .paper || chosen == .sepia else { return chosen }
    return .night
  }
  /// Listen is reading this article.
  private var listening: Bool { listener.isActive && listener.itemID == current.id }

  var body: some View {
    Group {
      if let reader {
        readingArea(reader)
      } else {
        ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
      }
    }
    .background(theme.background ?? Color.stPage)
    // A fixed theme sets light or dark for everything over the page, so its bars, buttons
    // and the Appearance panel stay readable on it.
    .environment(\.colorScheme, theme.colorScheme ?? systemScheme)
    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { availableWidth = $0 }
    .modifier(ScreenChrome(embedded: embedded, title: current.source) { toolbar })
    #if os(iOS)
    .toolbar { if phoneReadingBar && isActivePage { bottomBar } }
    .toolbarVisibility(phoneReadingBar && barsHidden ? .hidden : .automatic, for: .bottomBar)
    .animation(reduceMotion ? nil : StashMotion.fade, value: barsHidden)
    #endif
    .safeAreaInset(edge: .top, spacing: 0) {
      VStack(spacing: 0) {
        if paneControls { paneToolbar }
        #if os(macOS)
        if finding { findBar }
        #endif
      }
    }
    .safeAreaInset(edge: .bottom, spacing: 0) {
      if listening { ListenBar().transition(.move(edge: .bottom).combined(with: .opacity)) }
    }
    .animation(reduceMotion ? nil : StashMotion.change, value: listening)
    .modifier(InspectorIfWide(enabled: inspectorAvailable, isPresented: $showsContents) {
      if let reader { contentsInspector(reader) }
    })
    .modifier(ReaderObservers(screen: self))
  }

  /// Menu commands, the article changing, and the screen coming and going.
  fileprivate func observe<V: View>(_ content: V) -> some View {
    content
    .onReceive(NotificationCenter.default.publisher(for: .stashFind)) { _ in
      if onScreen && isActivePage { find() }
    }
    .onReceive(NotificationCenter.default.publisher(for: .stashListen)) { _ in
      if onScreen && isActivePage { listen() }
    }
    .onChange(of: current.id) { _, _ in if listener.isActive { listener.stop() } }
    .task(id: current.id) { await load() }
    .onAppear { onScreen = true }
    // The colophon's handler holds this screen, so let go of it when the screen goes.
    .onDisappear {
      onScreen = false
      reader?.onColophon = nil
      if listening { listener.stop() }
    }
  }

  /// Appearance settings and reading progress.
  fileprivate func observeSettings<V: View>(_ content: V) -> some View {
    content
    .onChange(of: themeKey) { _, _ in reader?.send("updateTheme", ["themeName": theme.webTheme]) }
    .onChange(of: systemScheme) { _, _ in reader?.send("updateTheme", ["themeName": theme.webTheme]) }
    .onChange(of: nightInDark) { _, _ in reader?.send("updateTheme", ["themeName": theme.webTheme]) }
    .onChange(of: lineHeight) { _, value in reader?.send("updateLineHeight", ["lineHeight": value]) }
    .onChange(of: justify) { _, value in reader?.send("updateJustifyText", ["justifyText": value]) }
    .onReceive(NotificationCenter.default.publisher(for: .stashLargerText)) { _ in
      if onScreen && isActivePage { fontSize = min(40, fontSize + 2) }
    }
    .onReceive(NotificationCenter.default.publisher(for: .stashSmallerText)) { _ in
      if onScreen && isActivePage { fontSize = max(12, fontSize - 2) }
    }
    .onChange(of: fontSize) { _, _ in updateSize() }
    .onChange(of: typeScale) { _, _ in updateSize() }
    .onChange(of: fontFamily) { _, font in reader?.send("updateFontFamily", ["fontFamily": font]) }
    .onChange(of: lineWidth) { _, width in reader?.send("stashReaderWidth", ["width": width]) }
    .onChange(of: reader?.progress ?? 0) { old, new in
      offerArchiveIfFinished(from: old, to: new)
      // Reading on hides the bar; going back up, or reaching the end, brings it back.
      if new > old + 0.004, new < 0.97, old > 0 { barsHidden = true }
      else if new < old - 0.002 || new >= 0.97 { barsHidden = false }
    }
  }

  /// The contents inspector beside the article on iPad and Mac, when there's room.
  private var inspectorAvailable: Bool {
    #if os(iOS)
    paneControls && UIDevice.current.userInterfaceIdiom == .pad && availableWidth >= 600
    #else
    false
    #endif
  }

  // MARK: Find and Listen

  private func find() {
    #if os(iOS)
    reader?.presentFind()
    #else
    finding = true
    findFocused = true
    #endif
  }

  private func listen() {
    guard let reader, reader.isReady else { return }
    if listening { listener.toggle(); return }
    listener.pauseOtherAudio = { [player] in if player.isPlaying { player.toggle() } }
    let item = current
    Task {
      await listener.start(webView: reader.webView, item: item)
      if let failure = listener.failure { toaster.show(failure) }
    }
  }

  private var listenLabel: String { listening ? (listener.isSpeaking ? "Pause listening" : "Resume listening") : "Listen" }
  private var listenIcon: String { listening && listener.isSpeaking ? "pause.circle" : "headphones" }

  #if os(macOS)
  /// Find in the article: Return for the next match, Shift-Return for the one before.
  private var findBar: some View {
    HStack(spacing: 8) {
      Image(systemName: "magnifyingglass").foregroundStyle(Color.stMuted)
      TextField("Find in article", text: $findText)
        .textFieldStyle(.plain)
        .focused($findFocused)
        .onSubmit { findNext(backwards: NSEvent.modifierFlags.contains(.shift)) }
        .onChange(of: findText) { _, _ in findNext(backwards: false) }
        .onExitCommand { closeFind() }
      if findMissed && !findText.isEmpty {
        Text("Not found").font(.stDetail).foregroundStyle(Color.stMuted)
      }
      Button { findNext(backwards: true) } label: { Image(systemName: "chevron.up") }
        .help("Previous (⇧↩)").disabled(findText.isEmpty)
      Button { findNext(backwards: false) } label: { Image(systemName: "chevron.down") }
        .help("Next (↩)").disabled(findText.isEmpty)
      Button("Done") { closeFind() }
    }
    .buttonStyle(.borderless)
    .font(.ui(13))
    .padding(.horizontal, 12)
    .padding(.vertical, 7)
    .glassEffect(.regular, in: .capsule)
    .frame(maxWidth: 520)
    .padding(.vertical, 8)
    .frame(maxWidth: .infinity)
  }

  private func findNext(backwards: Bool) {
    let text = findText
    Task {
      let found = await reader?.find(text, backwards: backwards) ?? false
      if text == findText { findMissed = !found }
    }
  }

  private func closeFind() {
    finding = false
    findText = ""
    findMissed = false
  }
  #endif

  /// A button's tooltip, with its key on Mac.
  private static func help(for action: ItemAction, item: LibraryItem) -> String {
    #if os(macOS)
    if action == .archive || action == .unarchive { return "\(action.title(for: item)) (⌘⌫)" }
    #endif
    return action.title(for: item)
  }

  /// Most of the way through, the article counts as read. If it wasn't read before, offer to
  /// archive it (once, and never forced): it stays in Saved unless you take the offer.
  private func offerArchiveIfFinished(from old: Double, to new: Double) {
    let item = current
    guard onScreen, isActivePage, reader?.isReady == true,
          old < ReadingProgress.finished, new >= ReadingProgress.finished,
          offeredFinish != item.id, item.progress < ReadingProgress.finished,
          !item.isArchived, !item.isDeleted else { return }
    offeredFinish = item.id
    toaster.show("Finished", action: "Archive") {
      if currentActions.contains(.archive), next == nil {
        perform(.archive, item)
      } else {
        colophonPicked("archive", item: item)
      }
    }
  }

  private var phoneReadingBar: Bool {
    #if os(iOS)
    !embedded && !paneControls && UIDevice.current.userInterfaceIdiom == .phone
    #else
    false
    #endif
  }

  @ViewBuilder
  private func readingArea(_ reader: ReaderController) -> some View {
    article(reader)
  }

  @Environment(\.colorScheme) private var systemScheme

  private func contentsInspector(_ reader: ReaderController) -> some View {
    VStack(alignment: .leading, spacing: 18) {
      Text("Contents")
        .font(.ui(15, .semibold))
        .foregroundStyle(Color.stInk)
      Text(current.title)
        .font(.reading(21, .medium, relativeTo: .title3))
        .foregroundStyle(Color.stInk)
      if let line = reader.sections?.line {
        HStack(alignment: .top, spacing: 7) {
          Circle().fill(Color.stAccent).frame(width: 6, height: 6).padding(.top, 5)
          Text(line).font(.ui(12)).foregroundStyle(Color.stAccentText)
        }
      }
      ProgressView(value: reader.progress)
        .tint(Color.stAccent)
        .accessibilityLabel("Reading progress")
      Text("\(Int(reader.progress * 100))% read")
        .font(.stDetail).foregroundStyle(Color.stMuted)
      Button { reader.openContents() } label: { Label("Open full contents", systemImage: "list.bullet") }
        .buttonStyle(.text)
        .disabled((reader.sections?.count ?? 0) < 2)
      Spacer()
    }
    .padding(20)
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    .inspectorColumnWidth(min: 200, ideal: 240, max: 320)
  }

  #if os(iOS)
  /// iPhone: the system's glass bottom bar.
  @ToolbarContentBuilder
  private var bottomBar: some ToolbarContent {
    ToolbarItemGroup(placement: .bottomBar) {
      Button { reader?.openContents() } label: { Label("Contents", systemImage: "list.bullet") }
        .disabled((reader?.sections?.count ?? 0) < 2)
      ReaderTextButton()
      Button { listen() } label: { Label(listenLabel, systemImage: listenIcon) }
        .disabled(reader?.isReady != true)
      Button { find() } label: { Label("Find in article", systemImage: "magnifyingglass") }
        .disabled(reader?.isReady != true)
    }
    ToolbarSpacer(.flexible, placement: .bottomBar)
    ToolbarItemGroup(placement: .bottomBar) {
      if let action = currentActions.first(where: { $0 != .delete }) {
        Button { perform(action, current) } label: { Label(action.title(for: current), systemImage: action.systemImage) }
      }
      if let url = current.originalURL {
        ShareLink(item: url) { Label("Share", systemImage: "square.and.arrow.up") }
      }
    }
  }
  #endif

  private func article(_ reader: ReaderController) -> some View {
    ReaderWebView(webView: reader.webView)
      // iPhone: the page runs on under the bottom bar, as in Safari, and the web view insets its
      // own scrolling for it. Hiding the bar as you read on then leaves the page the same size,
      // rather than resizing it (and reflowing the article) in the middle of a scroll.
      .ignoresSafeArea(.container, edges: phoneReadingBar && !listening ? .bottom : [])
      .opacity(reader.isReady ? 1 : 0)
      .animation(StashMotion.fade, value: reader.isReady)
      .overlay { placeholder(reader) }
      // Its own view, so the progress coming in as you scroll redraws the rail and nothing else.
      .overlay(alignment: .top) { ReadingRail(reader: reader) }
      .safeAreaInset(edge: .bottom) {
        if let error = reader.actionError {
          HStack {
            Text(error).font(.stSmall)
            Button("Try again") { reader.retryAction() }.buttonStyle(.text)
          }
          .padding(12).frame(maxWidth: .infinity).background(Color.stPanel)
        }
      }
  }

  private var effectiveSize: Int { Int((Double(fontSize) * Double(typeScale)).rounded()) }
  private func updateSize() { reader?.send("updateFontSize", ["fontSize": effectiveSize]) }

  private var paneToolbar: some View {
    ViewThatFits(in: .horizontal) {
      HStack(spacing: 12) {
        if let onBack { Button(action: onBack) { Label("Back", systemImage: "chevron.left") }.help("Back to the list") }
        ForEach(currentActions.filter { $0 != .delete }, id: \.self) { action in
          Button { perform(action, current) } label: { Label(action.title(for: current), systemImage: action.systemImage) }
            .help(Self.help(for: action, item: current))
        }
        Spacer(minLength: 4)
        ReaderTextButton()
        Button { listen() } label: { Label(listenLabel, systemImage: listenIcon) }
          .help("\(listenLabel) (⌥⌘L)")
          .disabled(reader?.isReady != true)
        Button { find() } label: { Label("Find in article", systemImage: "magnifyingglass") }
          .help("Find in article (⌘F)")
          .disabled(reader?.isReady != true)
        if inspectorAvailable {
          Button { showsContents.toggle() } label: { Label(showsContents ? "Hide contents" : "Show contents", systemImage: "sidebar.right") }
            .help(showsContents ? "Hide contents inspector" : "Show contents inspector")
        }
        if let url = current.originalURL { ShareLink(item: url); Link(destination: url) { Label("Open original", systemImage: "safari") }.help("Open original") }
        if currentActions.contains(.delete) {
          Menu {
            Button("Delete", role: .destructive) { perform(.delete, current) }
          } label: { Label("More", systemImage: "ellipsis") }.help("More actions")
        }
        if let onFocus { Button(action: onFocus) { Label("Focus", systemImage: "arrow.up.left.and.arrow.down.right") }.help("Toggle Focus mode") }
      }
      HStack {
        if let onBack { Button(action: onBack) { Label("Back", systemImage: "chevron.left") }.help("Back to the list") }
        Spacer()
        ReaderTextButton()
        Button { listen() } label: { Label(listenLabel, systemImage: listenIcon) }
          .help(listenLabel)
          .disabled(reader?.isReady != true)
        Menu {
          ForEach(currentActions, id: \.self) { action in
            Button { perform(action, current) } label: { Label(action.title(for: current), systemImage: action.systemImage) }.help(action.title(for: current))
          }
          if let url = current.originalURL { ShareLink(item: url); Link("Open original", destination: url) }
          if let onFocus { Button("Toggle Focus", action: onFocus) }
        } label: { Label("More", systemImage: "ellipsis") }
      }
    }
    .labelStyle(.iconOnly)
    .buttonStyle(.borderless)
    // On a fixed theme the buttons take its ink, so they show on its page colour.
    .foregroundStyle(theme.colorScheme == nil ? Color.stInk : theme.ink)
    .font(.ui(15))
    .padding(.horizontal, 20)
    .frame(height: 48)
    .background(theme.background ?? Color.stPage)
    .overlay(alignment: .bottom) { Rectangle().fill(Color.stLine).frame(height: 1) }
  }

  @ViewBuilder
  private func placeholder(_ reader: ReaderController) -> some View {
    if let loadError = loadError ?? reader.navigationError, !reader.isReady {
      EmptyBox(title: "Couldn't open this", message: loadError, systemImage: "doc.text", boxed: false) {
        // Downloads the article again if that's what failed, then reopens it.
        Button("Try again") { Task { await ArticleQueue.shared.retry(current.id); await load() } }
        if let url = current.originalURL { Link("Open original", destination: url) }
      }
    } else if !reader.isReady {
      ProgressView()
    }
  }

  @ToolbarContentBuilder
  private var toolbar: some ToolbarContent {
    #if os(iOS)
    // The source, and under it the section you're in; tap for the contents.
    ToolbarItem(placement: .principal) {
      Button { reader?.openContents() } label: {
        VStack(spacing: 1) {
          Text(current.source)
            .font(.ui(15, .semibold))
            .foregroundStyle(Color.stInk)
            .lineLimit(1)
          if let line = reader?.sections?.line {
            Text(line)
              .font(.mono(10))
              .tracking(0.5)
              .foregroundStyle(Color.stMuted)
              .lineLimit(1)
              .transition(.opacity)
          }
        }
        .frame(maxWidth: 240)
        .animation(StashMotion.fade, value: reader?.sections?.line)
      }
      .buttonStyle(.plain)
      .disabled((reader?.sections?.count ?? 0) < 2)
      .accessibilityLabel(reader?.sections?.line.map { "\(current.source), \($0). Show contents" } ?? current.source)
    }
    #endif
    ToolbarItemGroup(placement: .primaryAction) {
      if phoneReadingBar {
        Menu {
          ForEach(currentActions, id: \.self) { action in
            Button(role: action == .delete ? .destructive : nil) { perform(action, current) } label: {
              Label(action.title(for: current), systemImage: action.systemImage)
            }
          }
          if let url = current.originalURL { Link("Open original", destination: url) }
        } label: { Label("More", systemImage: "ellipsis") }
      } else {
        ForEach(currentActions, id: \.self) { action in
          Button(role: action == .delete ? .destructive : nil) {
            perform(action, current)
          } label: {
            Label(action.title, systemImage: action.systemImage)
          }
          .help(action.title)
        }
        ReaderTextButton()
        Button { listen() } label: { Label(listenLabel, systemImage: listenIcon) }
          .help("\(listenLabel) (⌥⌘L)")
          .disabled(reader?.isReady != true)
        if let url = current.originalURL {
          ShareLink(item: url)
          Link(destination: url) { Label("Open original", systemImage: "safari") }.help("Open original")
        }
      }
    }
  }

  /// What's showing: the item you opened, or what you went on to from its colophon.
  private var current: LibraryItem { next ?? item }
  /// The toolbar's actions, worked out again for an article reached from the colophon.
  private var currentActions: [ItemAction] { next.map { ItemAction.defaults(for: $0) } ?? actions }

  // MARK: Colophon

  /// The facts and buttons at the end of the article, as on the web.
  private func colophon(for item: LibraryItem) -> [String: Any] {
    var facts: [[String: String]] = []
    if let minutes = item.readingMinutes { facts.append(["label": "Length", "value": "\(minutes) min"]) }
    let highlights = item.highlightsCount ?? 0
    facts.append(["label": "Highlights", "value": highlights == 0 ? "None" : "\(highlights) kept"])
    if !item.source.isEmpty { facts.append(["label": "From", "value": item.source]) }
    if let saved = item.savedAt {
      let formatter = DateFormatter()
      formatter.locale = Locale(identifier: "en_GB")
      formatter.dateFormat = "EEE d MMM"
      facts.append(["label": "Saved", "value": formatter.string(from: saved)])
    }
    var result: [String: Any] = [
      "facts": facts,
      "archived": item.isArchived,
      // On Mac the reader sits beside its list, so there's nothing to close.
      "canClose": !embedded,
    ]
    // Beside a list (Mac) or in a preview card, the page that holds the reader moves on itself.
    if !embedded, let upNext {
      let kicker = ["Next", upNext.readingMinutes.map { "\($0) min" }, upNext.progress >= 0.03 ? "Pick up again" : "Newest in Saved"]
        .compactMap { $0 }
        .joined(separator: " · ")
      result["next"] = ["title": upNext.title, "kicker": kicker]
    }
    return result
  }

  /// What to read next, in Home's Up next order: something you've started, then the newest save.
  private static func nextUp(after item: LibraryItem) async -> LibraryItem? {
    let open: (LibraryItem) -> Bool = { $0.id != item.id && !$0.isArchived && $0.progress < ReadingProgress.finished }
    let started = try? await Library.search("in:inbox use:folders -type:video is:reading sort:read-desc", first: 4)
    if let found = started?.items.first(where: open) { return found }
    let newest = try? await Library.search("in:inbox use:folders -type:video is:unread sort:saved-desc", first: 4)
    return newest?.items.first(where: open)
  }

  private func colophonPicked(_ choice: String, item: LibraryItem) {
    if choice == "archiveNext" || choice == "archive" {
      let generation = reader?.loadGeneration
      Task {
        do {
          try await Library.setArchived(item.id, true)
          Moments.shared.archivedOffList(item)
          guard generation == reader?.loadGeneration else { return }
          reader?.send("stashColophonResult", ["archived": true])
          toaster.show("Archived", undo: {
            Task {
              do { try await Library.setArchived(item.id, false) }
              catch { toaster.show("Couldn't move this article back to Saved. Try again.") }
            }
          })
          if choice == "archiveNext", let upNext { reader?.reset(); next = upNext }
          else if let onBack { onBack() }
          else if !embedded { dismiss() }
        } catch {
          guard generation == reader?.loadGeneration else { return }
          reader?.send("stashColophonResult", [:])
          toaster.show("Couldn't archive this article. Try again.")
        }
      }
      return
    }
    switch choice {
    case "next":
      if let upNext {
        reader?.reset()
        next = upNext
      }
    default:
      dismiss()
    }
  }

  private func load() async {
    loadError = nil
    let reader = self.reader ?? ReaderController()
    self.reader = reader
    do {
      let viewer = session.viewer
      let item = current
      async let nextUp = Self.nextUp(after: item)
      let content = try await Library.article(username: viewer.profile.username, slug: item.slug)
      upNext = await nextUp
      guard !Task.isCancelled, item.id == current.id else { return }
      reader.onColophon = { choice in colophonPicked(choice, item: item) }
      let html = ReaderPage.html(
        for: content,
        viewer: viewer,
        settings: .init(
          fontSize: effectiveSize, fontFamily: fontFamily, lineHeight: lineHeight, width: lineWidth,
          theme: theme.webTheme, justify: justify
        ),
        colophon: colophon(for: item)
      )
      await reader.load(html: html)
    } catch {
      // A load that was cancelled (the screen changed, or a newer load took over) isn't a
      // failure, and an article that's already showing doesn't need an error over it.
      if Task.isCancelled || error is CancellationError || (error as? URLError)?.code == .cancelled
        || reader.isReady {
        return
      }
      loadError = error.localizedDescription
    }
  }
}

private struct ReaderObservers: ViewModifier {
  let screen: ReaderScreen
  func body(content: Content) -> some View {
    screen.observeSettings(screen.observe(content))
  }
}

/// `.inspector` where it's offered (iPad and Mac panes), nothing elsewhere.
private struct InspectorIfWide<Panel: View>: ViewModifier {
  let enabled: Bool
  @Binding var isPresented: Bool
  @ViewBuilder let panel: () -> Panel

  func body(content: Content) -> some View {
    if enabled {
      content.inspector(isPresented: $isPresented) { panel() }
    } else {
      content
    }
  }
}

/// The thin bar along the top showing how far through you are, with a notch where each section
/// starts on iPhone.
private struct ReadingRail: View {
  let reader: ReaderController

  var body: some View {
    GeometryReader { geometry in
      Rectangle()
        .fill(Color.stAccent)
        .frame(width: geometry.size.width * reader.progress, height: 2)
      #if os(iOS)
      if let marks = reader.sections?.marks, (reader.sections?.count ?? 0) > 1 {
        ForEach(Array(marks.enumerated()), id: \.offset) { _, mark in
          Rectangle()
            .fill(Color.stMuted.opacity(0.6))
            .frame(width: 1, height: 6)
            .offset(x: geometry.size.width * min(max(mark, 0), 1))
        }
      }
      #endif
    }
    .frame(height: 2)
    .opacity(reader.isReady ? 1 : 0)
    .allowsHitTesting(false)
  }
}

#if os(iOS)
struct ReaderWebView: UIViewRepresentable {
  let webView: WKWebView
  func makeUIView(context: Context) -> WKWebView { webView }
  func updateUIView(_ view: WKWebView, context: Context) {}
}
#else
struct ReaderWebView: NSViewRepresentable {
  let webView: WKWebView
  func makeNSView(context: Context) -> WKWebView { webView }
  func updateNSView(_ view: WKWebView, context: Context) {}
}
#endif
