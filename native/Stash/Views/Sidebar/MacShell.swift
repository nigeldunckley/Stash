#if os(macOS)
import SwiftUI

/// The Mac window: a NavigationSplitView with the system's glass sidebar and a window toolbar
/// (Back, Forward, Add). ⌃⌘S or the toolbar's sidebar button hides the sidebar. Pages you've
/// visited stay alive behind the one in front, so each keeps its scroll position.
struct MacShell: View {
  @Binding var section: AppSection
  let collections: [WatchCollection]

  @Environment(\.scenePhase) private var scenePhase
  @Environment(\.openSettings) private var openSettings
  @Environment(PlayerController.self) private var player
  @AppStorage("sidebarHidden") private var sidebarHidden = false
  @SceneStorage("readerFocus") private var readerFocus = false
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  /// The sidebar shows unless you've hidden it (⌃⌘S, the toolbar's button) or Focus is on.
  private var sidebarVisible: Bool { !sidebarHidden && !readerFocus }
  private var columnVisibility: Binding<NavigationSplitViewVisibility> {
    Binding(
      get: { sidebarVisible ? .all : .detailOnly },
      set: { value in
        sidebarHidden = value == .detailOnly
        if value != .detailOnly { readerFocus = false }
      }
    )
  }
  /// The feeds and channels you follow, kept up to date by `loadCounts`, and what's new from them.
  @State private var subscriptions: [Subscription]?
  /// Read straight from the library until then: the sidebar's folding rows need them from the
  /// start, as AppKit warns about rows that gain their contents while they're being laid out.
  private var following: [Subscription] { subscriptions ?? Library.following() }
  @State private var unseen = Library.Unseen()
  @State private var discoverCount: Int?
  /// The Add sheet, with what was pasted or dropped to start it off.
  @State private var adding: AddRequest?
  /// Pages you've visited, newest last. They stay alive behind the current one, so each keeps
  /// its scroll position and anything it has open.
  @State private var visited: [AppSection] = []
  /// Back and Forward: where each page has drilled in, and the sidebar pages you've been to.
  @State private var navigator = Navigator()
  /// The full player, opened from the mini player over whatever page you're on.
  @State private var showingPlayer = false
  @State private var floating: FloatingPlayer?
  /// Where the mini player sits, from 0 (left or top) to 1 (right or bottom) of the room it
  /// has, so it keeps its place as the window changes size; and how wide it is.
  @AppStorage("miniPlayerX") private var miniX = 1.0
  @AppStorage("miniPlayerY") private var miniY = 1.0
  @AppStorage("miniPlayerWidth") private var miniWidth = 340.0
  /// The card's size as laid out (video plus title and controls).
  @State private var miniSize = CGSize(width: 340, height: 300)
  /// The card's frame while it's being moved or resized, and where it started.
  @State private var miniLive: CGRect?
  @State private var miniStart: CGRect?

  /// How many pages stay alive at once.
  private static let keepAlive = 6

  var body: some View {
    NavigationSplitView(columnVisibility: columnVisibility) {
      MacSidebar(
        section: $section,
        collections: collections,
        subscriptions: following,
        unseen: unseen,
        discoverCount: discoverCount
      )
    } detail: {
      ZStack {
        ForEach(visited, id: \.self) { visitedSection in
          let active = visitedSection == section && !showingPlayer
          page(visitedSection)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .opacity(active ? 1 : 0)
            .allowsHitTesting(active)
            // Hidden pages don't take key presses or keyboard shortcuts.
            .disabled(!active)
            .accessibilityHidden(!active)
            .environment(\.isActivePage, active)
            .environment(\.pageSection, visitedSection)
            .environment(navigator)
            .zIndex(active ? 1 : 0)
        }
        if showingPlayer, let item = player.item {
          expandedPlayer(item).zIndex(2)
        }
      }
      .frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity)
      // Esc goes back out of whatever you've opened (or closes the full player). It comes
      // after text fields and preview cards have had their turn.
      .onExitCommand { goBack(escape: true) }
      .overlay { miniPlayer }
      .toolbar { windowToolbar }
    }
    // The window can't shrink below what a list and its reader need beside the sidebar.
    .frame(minWidth: 640, minHeight: 560)
    .overlay { DropToSaveOverlay() }
    // Links dropped anywhere in the window that nothing in front wants. It's behind the split view
    // because a page with something pushed, such as a video, takes the place of all that's in it.
    .background { WindowLinkDrop() }
    // ⌘V with a link copied. A text field with the cursor in it takes the paste first.
    .background(WindowPaste { add($0) })
    .sheet(item: $adding) { request in AddSheet(text: request.text) { adding = nil } }
    // A row swooshing into its place in the sidebar.
    .overlay { MacFlightLayer(sidebarVisible: sidebarVisible) }
    .animation(StashMotion.layout(reduceMotion: reduceMotion), value: readerFocus)
    .animation(reduceMotion ? StashMotion.fade : StashMotion.player, value: player.host == .mini)
    .animation(reduceMotion ? StashMotion.fade : StashMotion.player, value: showingPlayer)
    .background(MacWindowTitle(title: windowTitle))
    .onReceive(NotificationCenter.default.publisher(for: .stashCapture)) { note in
      add(note.object as? String ?? "")
    }
    .onReceive(NotificationCenter.default.publisher(for: .stashOpenSettings)) { _ in openSettings() }
    .onReceive(NotificationCenter.default.publisher(for: .stashGo)) { note in
      if let key = note.object as? String { section = AppSection(key: key) }
    }
    .onReceive(NotificationCenter.default.publisher(for: .stashPopOut)) { _ in floating?.toggle() }
    .onReceive(NotificationCenter.default.publisher(for: .stashBack)) { _ in goBack(escape: false) }
    .onReceive(NotificationCenter.default.publisher(for: .stashForward)) { _ in
      guard !sheetOpen, let next = navigator.travel(1, from: section) else { return }
      section = next
    }
    .onReceive(NotificationCenter.default.publisher(for: .stashPageTop)) { _ in
      showingPlayer = false
      navigator.goToTop(in: section)
    }
    .onChange(of: player.host) { _, host in
      if host == .mini { showingPlayer = false }
      floating?.sync()
    }
    .onAppear { if floating == nil { floating = FloatingPlayer(player: player) } }
    .onAppear { visit(section); navigator.record(section) }
    .onChange(of: section) { old, value in
      // Settings is its own window now, not a page.
      if value == .settings { section = old == .settings ? .home : old; openSettings(); return }
      readerFocus = false
      showingPlayer = false
      visit(value)
      navigator.record(value)
    }
    .onChange(of: collections) { _, current in
      // A collection that's gone shouldn't linger as a hidden page.
      forget { page in
        if case .collection(let id) = page { return !current.contains { $0.id == id } }
        return false
      }
    }
    .onChange(of: subscriptions) { _, current in
      // Nor should a feed or channel you've unfollowed, which leaves you on the page for them all.
      guard let current else { return }
      let gone: (AppSection) -> Bool = { page in
        switch page {
        case .feed(let id), .channel(let id): return !current.contains { $0.id == id }
        default: return false
        }
      }
      if gone(section) {
        if case .feed = section { section = .feeds } else { section = .channels }
      }
      forget(gone)
    }
    .task(id: section) { await loadCounts() }
    .onChange(of: LibraryChanges.shared.revision) { _, _ in Task { await loadCounts() } }
    .onChange(of: scenePhase) { _, phase in if phase == .active { Task { await loadCounts() } } }
  }

  private var windowTitle: String {
    if showingPlayer { return player.item?.title ?? "Watch" }
    // A video open on a Watch page names the window, rather than the page it came from.
    if case .screen = player.host, let item = player.item, isWatchPage(section) { return item.title }
    switch section {
    case .home, .search: return "Home"
    case .edition: return "The Edition"
    case .feeds, .read: return "Feeds"
    case .saved: return "Saved"
    case .highlights: return "Highlights"
    case .discover: return "Discover"
    case .archive: return "Archive"
    case .trash: return "Trash"
    case .channels, .watch: return "Latest videos"
    case .savedVideos: return "Saved videos"
    case .settings: return "Settings"
    case .collection(let id): return collections.first(where: { $0.id == id })?.name ?? "Latest videos"
    case .feed(let id): return subscription(id)?.name ?? "Feeds"
    case .channel(let id): return subscription(id)?.name ?? "Latest videos"
    }
  }

  private func subscription(_ id: String) -> Subscription? { following.first { $0.id == id } }

  private func isWatchPage(_ page: AppSection) -> Bool {
    switch page {
    case .channels, .watch, .savedVideos, .collection, .channel: return true
    default: return false
    }
  }

  /// The page for the chosen sidebar item. Each page keeps its own navigation, so opening an
  /// article pushes inside the page and the sidebar stays put.
  @ViewBuilder
  private func page(_ target: AppSection) -> some View {
    switch target {
    case .home, .read, .watch, .search: HomeView(go: { section = $0 })
    case .edition: EditionView(onPutAway: { section = .home })
    case .feeds: FeedsView()
    case .saved: SavedView(archive: false)
    case .highlights: HighlightsView()
    case .discover: DiscoverView()
    case .archive: SavedView(archive: true)
    case .trash: SavedView(archive: false, trash: true)
    case .channels: WatchView(kind: .channels)
    case .savedVideos: WatchView(kind: .saved)
    case .collection(let id):
      if let collection = collections.first(where: { $0.id == id }) {
        WatchView(kind: .collection(collection)).id(id)
      } else {
        WatchView(kind: .channels)
      }
    case .feed(let id):
      // Blank only for the moment between unfollowing it and moving to Feeds.
      if let feed = subscription(id) { FeedsView(feed: feed) } else { Color.stPage }
    case .channel(let id):
      if let channel = subscription(id) { WatchView(kind: .channel(channel)) } else { Color.stPage }
    case .settings: SettingsView()
    }
  }

  /// Back and Forward, and Add, in the window's toolbar.
  @ToolbarContentBuilder
  private var windowToolbar: some ToolbarContent {
    ToolbarItemGroup(placement: .navigation) {
      Button { goBack(escape: false) } label: { Label("Back", systemImage: "chevron.left") }
        .help("Back (⌘[)")
        .disabled(!canGoBack)
      Button {
        if !sheetOpen, let next = navigator.travel(1, from: section) { section = next }
      } label: { Label("Forward", systemImage: "chevron.right") }
        .help("Forward (⌘])")
        .disabled(!navigator.canTravel(1, from: section))
    }
    ToolbarItem(placement: .primaryAction) {
      Button { add() } label: { Label("Add to Stash", systemImage: "plus") }
        .help("Save a link, or follow a site or channel (⌘N)")
    }
  }

  /// Opens the Add sheet, unless it's already open.
  private func add(_ text: String = "") {
    if adding == nil { adding = AddRequest(text: text) }
  }

  private var canGoBack: Bool {
    readerFocus || showingPlayer || navigator.canGoUp(in: section) || navigator.canTravel(-1, from: section)
  }

  /// The video you left, over the page. Drag it anywhere (it snaps to nearby edges) and drag a
  /// corner to resize it; it remembers both.
  @ViewBuilder
  private var miniPlayer: some View {
    if player.host == .mini {
      GeometryReader { geometry in
        let rect = miniLive ?? miniRest(in: geometry.size)
        MiniPlayer(
          onExpand: { showingPlayer = true },
          width: rect.width,
          onMove: { value in miniMove(value, in: geometry.size) },
          onResize: { corner, value in miniResize(corner, value, in: geometry.size) }
        )
        .onGeometryChange(for: CGSize.self) { $0.size } action: { miniSize = $0 }
        .position(x: rect.midX, y: rect.midY)
      }
      .transition(.opacity)
    }
  }

  private static let miniInset: CGFloat = 16
  private static let miniWidths: ClosedRange<CGFloat> = 260...760

  /// The card's height for a width: the video grows, the title and controls don't.
  private func cardHeight(for width: CGFloat) -> CGFloat {
    miniSize.height - videoHeight(miniSize.width) + videoHeight(width)
  }

  private func clampWidth(_ width: CGFloat) -> CGFloat {
    min(max(width, Self.miniWidths.lowerBound), Self.miniWidths.upperBound)
  }

  /// The room the card can move in.
  private func miniBounds(_ size: CGSize) -> CGRect {
    CGRect(origin: .zero, size: size).insetBy(dx: Self.miniInset, dy: Self.miniInset)
  }

  /// Where the card sits when nothing is dragging it.
  private func miniRest(in size: CGSize) -> CGRect {
    let bounds = miniBounds(size)
    let width = min(clampWidth(CGFloat(miniWidth)), max(Self.miniWidths.lowerBound, bounds.width))
    let height = cardHeight(for: width)
    return CGRect(
      x: bounds.minX + CGFloat(miniX) * max(0, bounds.width - width),
      y: bounds.minY + CGFloat(miniY) * max(0, bounds.height - height),
      width: width,
      height: height
    )
  }

  /// Keeps a frame inside the page.
  private func clamp(_ rect: CGRect, in size: CGSize) -> CGRect {
    let bounds = miniBounds(size)
    var rect = rect
    rect.origin.x = min(max(rect.minX, bounds.minX), max(bounds.minX, bounds.maxX - rect.width))
    rect.origin.y = min(max(rect.minY, bounds.minY), max(bounds.minY, bounds.maxY - rect.height))
    return rect
  }

  private func miniMove(_ value: DragGesture.Value?, in size: CGSize) {
    guard let value else { return miniSettle(in: size, snap: true) }
    let start = miniStart ?? miniRest(in: size)
    miniStart = start
    miniLive = clamp(start.offsetBy(dx: value.translation.width, dy: value.translation.height), in: size)
  }

  private func miniResize(_ corner: ResizeCorner, _ value: DragGesture.Value?, in size: CGSize) {
    guard let value else { return miniSettle(in: size, snap: false) }
    let start = miniStart ?? miniRest(in: size)
    miniStart = start
    let grow = corner.isLeading ? -value.translation.width : value.translation.width
    let room = miniBounds(size).width
    let width = min(max(start.width + grow, Self.miniWidths.lowerBound), min(Self.miniWidths.upperBound, room))
    let height = cardHeight(for: width)
    // The opposite corner stays put.
    let rect = CGRect(
      x: corner.isLeading ? start.maxX - width : start.minX,
      y: corner.isTop ? start.maxY - height : start.minY,
      width: width,
      height: height
    )
    miniLive = clamp(rect, in: size)
  }

  /// Saves where the card ended up, snapping to an edge it was dropped near.
  private func miniSettle(in size: CGSize, snap: Bool) {
    defer { miniStart = nil }
    guard let rect = miniLive else { return }
    let bounds = miniBounds(size)
    let spareX = bounds.width - rect.width, spareY = bounds.height - rect.height
    var x = spareX > 0 ? Double((rect.minX - bounds.minX) / spareX) : 1
    var y = spareY > 0 ? Double((rect.minY - bounds.minY) / spareY) : 1
    if snap {
      let near: CGFloat = 28
      if rect.minX - bounds.minX < near { x = 0 } else if bounds.maxX - rect.maxX < near { x = 1 }
      if rect.minY - bounds.minY < near { y = 0 } else if bounds.maxY - rect.maxY < near { y = 1 }
    }
    withAnimation(reduceMotion ? nil : StashMotion.change) {
      miniX = min(max(x, 0), 1)
      miniY = min(max(y, 0), 1)
      miniWidth = Double(rect.width)
      miniLive = nil
    }
  }

  /// The full player for whatever is playing, over the page, with a way back down.
  private func expandedPlayer(_ item: LibraryItem) -> some View {
    NavigationStack {
      PlayerScreen(item: item, queue: player.queue, actions: [], perform: { _, _ in }, resumePlayback: false, onMini: { showingPlayer = false })
        .toolbar {
          ToolbarItem(placement: .navigation) {
            // Esc closes it too (see goBack).
            Button { showingPlayer = false } label: { Label("Close the player", systemImage: "chevron.down") }
              .help("Close the player; the video keeps playing in the corner (Esc)")
          }
        }
    }
    .background(Color.stPage)
    .transition(.opacity)
  }

  /// Back: closes the full player, then goes up out of whatever the page has open, then (for
  /// ⌘[, not Esc) back to the sidebar page you were on before.
  private func goBack(escape: Bool) {
    if readerFocus {
      readerFocus = false
    } else if showingPlayer {
      showingPlayer = false
    } else if navigator.goUp(in: section) {
      return
    } else if !escape, !sheetOpen, let previous = navigator.travel(-1, from: section) {
      section = previous
    }
  }

  /// A sheet such as the Sort is in front, so the page behind shouldn't change.
  private var sheetOpen: Bool { NSApp.keyWindow?.sheetParent != nil }

  private func visit(_ page: AppSection) {
    visited.removeAll { $0 == page }
    visited.append(page)
    if visited.count > Self.keepAlive { visited.removeFirst(visited.count - Self.keepAlive) }
  }

  /// Drops pages for things that no longer exist, from those kept alive and from Back and Forward.
  private func forget(_ gone: (AppSection) -> Bool) {
    visited.removeAll(where: gone)
    navigator.forget(where: gone)
  }

  /// The feeds and channels you follow, what's new from each, and Discover's "new" count.
  private func loadCounts() async {
    if let current = try? await Library.subscriptions() { subscriptions = current }
    unseen = Library.unseen()
    discoverCount = try? await Discover.newCount()
  }
}

/// Retained navigation stacks can publish an old title. The visible page owns the window title.
private struct MacWindowTitle: NSViewRepresentable {
  let title: String
  func makeNSView(context: Context) -> TitleView { TitleView() }
  func updateNSView(_ view: TitleView, context: Context) { view.visibleTitle = title }

  final class TitleView: NSView {
    var visibleTitle = "Home" { didSet { applyTitle() } }
    private var titleObservation: NSKeyValueObservation?
    override func viewDidMoveToWindow() {
      super.viewDidMoveToWindow()
      titleObservation = window?.observe(\.title) { [weak self] _, _ in
        DispatchQueue.main.async { self?.applyTitle() }
      }
      applyTitle()
    }
    private func applyTitle() {
      guard let window, window.title != visibleTitle else { return }
      window.title = visibleTitle
    }
  }
}

/// The swoosh over the window, in its own view so a flight doesn't redraw the whole shell.
private struct MacFlightLayer: View {
  let sidebarVisible: Bool

  var body: some View {
    let moment = sidebarVisible ? Moments.shared.current : nil
    MomentFlight(moment: moment, target: moment.flatMap { Moments.shared.targets[$0.kind] })
  }
}
#endif
