import SwiftUI

enum AppSection: Hashable {
  case home, edition, feeds, saved, highlights, discover, archive, trash, channels, savedVideos, settings
  /// The Search tab on iPhone and iPad.
  case search
  case collection(String)
  /// Mac only: one feed or YouTube channel you follow, from the sidebar.
  case feed(String), channel(String)
  /// iPhone only: Read and Watch, each with a row of pages along the top.
  case read, watch

  /// Kept between launches as text.
  var key: String {
    switch self {
    case .home: return "home"
    case .edition: return "edition"
    case .feeds: return "feeds"
    case .saved: return "saved"
    case .highlights: return "highlights"
    case .discover: return "discover"
    case .archive: return "archive"
    case .trash: return "trash"
    case .channels: return "channels"
    case .savedVideos: return "savedVideos"
    case .settings: return "settings"
    case .search: return "search"
    case .read: return "read"
    case .watch: return "watch"
    case .collection(let id): return "collection:\(id)"
    case .feed(let id): return "feed:\(id)"
    case .channel(let id): return "channel:\(id)"
    }
  }

  init(key: String) {
    switch key {
    case "edition": self = .edition
    case "feeds": self = .feeds
    case "saved": self = .saved
    case "highlights": self = .highlights
    case "discover": self = .discover
    case "archive": self = .archive
    case "trash": self = .trash
    case "channels": self = .channels
    case "savedVideos": self = .savedVideos
    case "settings": self = .settings
    case "search": self = .search
    case "read": self = .read
    case "watch": self = .watch
    case let other where other.hasPrefix("collection:"): self = .collection(String(other.dropFirst(11)))
    #if os(macOS)
    case let other where other.hasPrefix("feed:"): self = .feed(String(other.dropFirst(5)))
    case let other where other.hasPrefix("channel:"): self = .channel(String(other.dropFirst(8)))
    #endif
    default: self = .home
    }
  }
}

/// A sidebar on Mac and iPad, and four tabs on iPhone. The Edition opens from Home or Read’s More menu.
struct MainView: View {
  @Environment(EditionModel.self) private var edition
  @Environment(\.scenePhase) private var scenePhase
  @SceneStorage("section") private var storedSection = "home"
  @State private var section: AppSection = .home
  @State private var collections: [WatchCollection] = []
  /// Which page Read and Watch show on iPhone.
  @State private var readPage: AppSection = .feeds
  @State private var watchPage: AppSection = .channels
  @SceneStorage("readPage") private var readPageKey = "feeds"
  @SceneStorage("watchPage") private var watchPageKey = "channels"
  @State private var showingEdition = false
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(PlayerController.self) private var player
  #if os(iOS)
  /// The full player, opened from the mini player.
  @State private var showingPlayer = false
  /// "Save a link", from Home or ⌘N on an iPad keyboard.
  @State private var capturing = false
  @State private var showingSettings = false
  /// Which pages the iPad's tab bar and sidebar show, as the person arranged them.
  @AppStorage("tabCustomization") private var tabCustomization = TabViewCustomization()
  #endif

  var body: some View {
    shell
      .toasts(Toaster.shared)
      .onAppear {
        let restored = AppSection(key: storedSection)
        // Restore a valid destination; The Edition no longer occupies a temporary tab.
        #if os(iOS)
        let savedRead = AppSection(key: readPageKey)
        readPage = [.feeds, .saved, .highlights, .discover, .archive, .trash].contains(savedRead) ? savedRead : .feeds
        let savedWatch = AppSection(key: watchPageKey)
        watchPage = savedWatch == .savedVideos ? .savedVideos : .channels
        if case .collection = savedWatch { watchPage = savedWatch }
        if restored == .edition || restored == .settings { section = .home } else { go(restored) }
        if wide { fitSections() }
        #else
        section = (restored == .edition && !edition.isOut) || restored == .settings ? .home : restored
        #endif
      }
      .onChange(of: section) { _, value in storedSection = value.key }
      .onChange(of: readPage) { _, value in readPageKey = value.key }
      .onChange(of: watchPage) { _, value in watchPageKey = value.key }
      .onChange(of: collections) { _, current in
        #if os(iOS)
        if case .collection(let id) = watchPage, !current.contains(where: { $0.id == id }) { watchPage = .channels }
        if case .collection(let id) = section, !current.contains(where: { $0.id == id }) { section = .channels }
        #endif
      }
      .onReceive(NotificationCenter.default.publisher(for: .stashBrowseFeeds)) { _ in go(.feeds) }
      .onReceive(NotificationCenter.default.publisher(for: .stashOpenRoute)) { _ in
        Task { await openNotificationRoute() }
      }
      .onChange(of: LibraryChanges.shared.revision) { _, _ in
        Task { collections = (try? await Watch.collections()) ?? collections }
      }
      .onChange(of: edition.isOut) { _, out in if !out && section == .edition { section = .home } }
      .onChange(of: scenePhase) { _, phase in
        if phase == .active { LibraryChanges.shared.publish(); Task { await edition.refresh() } }
        #if os(iOS)
        if phase == .active { fitSections() }
        #endif
      }
      .task {
        collections = (try? await Watch.collections()) ?? []
        #if os(iOS)
        // A collection restored from last time that's gone (or couldn't load) falls back to Latest.
        if case .collection(let id) = section, !collections.contains(where: { $0.id == id }) { section = .channels }
        #endif
      }
      .task {
        let launchedInto = storedSection
        await edition.refresh()
        #if os(macOS)
        if launchedInto == "edition" && edition.isOut { section = .edition }
        #else
        if wide && launchedInto == "edition" && edition.isOut { section = .edition }
        #endif
        // A notification opened the app: where it points beats where you left off.
        await openNotificationRoute()
      }
  }

  #if os(macOS)
  /// Stash's own floating sidebar beside the page, rather than the system sidebar.
  private var shell: some View {
    MacShell(section: $section, collections: collections)
  }
  #else
  /// iPad keeps a place for every page; iPhone folds them into Read and Watch.
  private var wide: Bool { UIDevice.current.userInterfaceIdiom == .pad }

  private var shell: some View {
    tabs
    // iPhone: the video you left is the tab bar's accessory, just above the tabs.
    .modifier(MiniAccessorySlot(enabled: !wide && player.host == .mini) { showingPlayer = true })
    // iPad: a card in the corner.
    .overlay(alignment: .bottomTrailing) {
      if wide && player.host == .mini {
        MiniPlayer(onExpand: { showingPlayer = true })
          .frame(maxWidth: 460)
          .padding(20)
          .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
      }
    }
    .animation(reduceMotion ? StashMotion.fade : StashMotion.player, value: player.host == .mini)
    .linkCapture(isPresented: $capturing)
    .sheet(isPresented: $showingEdition) {
      NavigationStack {
        EditionView(onPutAway: { showingEdition = false })
          .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Done") { showingEdition = false } } }
      }
    }
    // Settings is pushed from Home's toolbar rather than taking a tab.
    .sheet(isPresented: $showingSettings) {
      NavigationStack {
        SettingsView()
          .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { showingSettings = false } } }
      }
    }
    .sheet(isPresented: $showingPlayer) {
      if let item = player.item {
        NavigationStack {
          PlayerScreen(item: item, queue: player.queue, actions: playerActions(for: item), perform: performFromPlayer, resumePlayback: false, onMini: { showingPlayer = false })
            .toasts(Toaster.shared)
            .toolbar {
              ToolbarItem(placement: .cancellationAction) {
                Button("Done") { showingPlayer = false }
              }
            }
        }
      }
    }
    // The Go menu and ⌘N, ⌘, from the iPad's menu bar (StashApp's commands).
    .onReceive(NotificationCenter.default.publisher(for: .stashGo)) { note in
      guard let key = note.object as? String else { return }
      go(AppSection(key: key))
    }
    .onReceive(NotificationCenter.default.publisher(for: .stashCapture)) { _ in capturing = true }
    .onReceive(NotificationCenter.default.publisher(for: .stashOpenSettings)) { _ in showingSettings = true }
  }

  /// What the player opened from the mini player offers, as the list it came from would.
  private func playerActions(for item: LibraryItem) -> [ItemAction] {
    if item.isFeedItem { return [.save, .archive] }
    return item.isArchived ? [.unarchive, .delete] : [.archive, .delete]
  }

  /// Runs a Save, Archive or Delete from the reopened player. Lists catch up on their own,
  /// as every library change is published.
  private func performFromPlayer(_ action: ItemAction, _ item: LibraryItem) {
    runItemAction(action, item, toaster: Toaster.shared, remove: {}, restore: {})
  }

  /// One system TabView. On iPhone: Home, Read, Watch and Search in the floating glass tab bar.
  /// On iPad it adapts into a sidebar with Read and Watch sections; the tab bar at the top
  /// keeps the main pages and the rest live in the sidebar.
  private var tabs: some View {
    TabView(selection: $section) {
      Tab("Home", systemImage: "house", value: AppSection.home) {
        page(.home) { HomeView(go: go) }
      }
      .customizationID("home")

      if wide {
        TabSection("Read") {
          padTab("Feeds", "text.alignleft", .feeds, inTabBar: true) { FeedsView() }
          padTab("Saved", "bookmark", .saved, inTabBar: true) { SavedView(archive: false) }
          if edition.isOut {
            padTab("The Edition", "newspaper", .edition) { EditionView(onPutAway: { section = .feeds }) }
          }
          padTab("Highlights", "highlighter", .highlights) { HighlightsView() }
          padTab("Discover", "safari", .discover) { DiscoverView() }
          padTab("Archive", "archivebox", .archive) { SavedView(archive: true) }
          padTab("Trash", "trash", .trash) { SavedView(archive: false, trash: true) }
        }
        .customizationID("read")

        TabSection("Watch") {
          padTab("Latest", "play.rectangle", .channels, inTabBar: true) { WatchView(kind: .channels) }
          padTab("Saved videos", "bookmark", .savedVideos) { WatchView(kind: .saved) }
          ForEach(collections) { collection in
            padTab(collection.name, "folder", .collection(collection.id)) { WatchView(kind: .collection(collection)) }
          }
        }
        .customizationID("watch")
      } else {
        Tab("Read", systemImage: "text.alignleft", value: AppSection.read) {
          readRow.environment(\.isActivePage, section == .read)
        }
        .customizationID("read")
        Tab("Watch", systemImage: "play.rectangle", value: AppSection.watch) {
          watchRow.environment(\.isActivePage, section == .watch)
        }
        .customizationID("watch")
      }

      Tab(value: AppSection.search, role: .search) {
        SearchView()
      }
      .customizationID("search")
    }
    .tabViewStyle(.sidebarAdaptable)
    .tabViewCustomization($tabCustomization)
  }

  /// A page with its own place in the iPad sidebar. Only the main ones also sit in the tab bar.
  private func padTab<Content: View>(
    _ title: String, _ icon: String, _ value: AppSection, inTabBar: Bool = false,
    @ViewBuilder _ content: @escaping () -> Content
  ) -> some TabContent<AppSection> {
    Tab(title, systemImage: icon, value: value) {
      page(value) { content() }
    }
    .customizationID(value.key)
    .defaultVisibility(inTabBar ? .automatic : .hidden, for: .tabBar)
  }

  /// Only the page in front checks for new posts and owns the toolbar.
  private func page<Content: View>(_ value: AppSection, @ViewBuilder _ content: () -> Content) -> some View {
    content().environment(\.isActivePage, section == value)
  }

  /// Normalises restored destinations for iPhone tabs and the iPad sidebar.
  private func fitSections() {
    if wide {
      if section == .read { section = readPage == .edition && !edition.isOut ? .feeds : readPage }
      if section == .watch { section = watchPage }
      if section == .settings { section = .home }
    } else {
      switch section {
      case .feeds, .saved, .highlights, .discover, .archive, .trash:
        readPage = section
        section = .read
      case .edition:
        readPage = edition.isOut ? .edition : .feeds
        section = .read
      case .channels, .savedVideos, .collection:
        watchPage = section
        section = .watch
      case .settings:
        section = .home
      default: break
      }
    }
  }

  private var readRow: some View {
    PageRow(selection: $readPage, pages: [(.feeds, "Feeds"), (.saved, "Saved")], extras: [
      (.highlights, "Highlights"), (.discover, "Discover"), (.archive, "Archive"), (.trash, "Trash"),
    ] + (edition.isOut ? [(.edition, "The Edition")] : []), moreTitle: "More") { page in
      switch page {
      case .saved: SavedView(archive: false)
      case .archive: SavedView(archive: true)
      case .trash: SavedView(archive: false, trash: true)
      case .edition: EditionView(onPutAway: { readPage = .feeds })
      case .highlights: HighlightsView()
      case .discover: DiscoverView()
      default: FeedsView()
      }
    }
  }

  private var watchRow: some View {
    PageRow(selection: $watchPage, pages: [(.channels, "Latest"), (.savedVideos, "Saved")], extras: Array(watchPages.dropFirst(2)), moreTitle: "Collections") { page in
      switch page {
      case .savedVideos: WatchView(kind: .saved)
      case .collection(let id):
        if let collection = collections.first(where: { $0.id == id }) {
          WatchView(kind: .collection(collection))
        } else {
          WatchView(kind: .channels)
        }
      default: WatchView(kind: .channels)
      }
    }
  }
  #endif

  private var watchPages: [(AppSection, String)] {
    [(AppSection.channels, "Latest"), (AppSection.savedVideos, "Saved")]
      + collections.map { (AppSection.collection($0.id), $0.name) }
  }

  /// Opens what a tapped notification pointed at: The Edition, or Watch for new videos.
  private func openNotificationRoute() async {
    guard let route = Notifier.shared.pendingRoute else { return }
    Notifier.shared.pendingRoute = nil
    switch route {
    case .edition:
      // The app may have been open since before the issue came out: ask again whether it's out.
      await edition.refresh()
      go(edition.isOut ? .edition : .home)
    case .watch: go(.channels)
    case .video:
      // Open Latest, then the video itself: in the player on iPhone and iPad, in the mini
      // player on the Mac.
      go(.channels)
      let id = Notifier.shared.pendingVideoID
      Notifier.shared.pendingVideoID = nil
      guard let id, let item = try? await Library.search("includes:\(id)", first: 1).items.first else { return }
      player.queue = [item]
      player.play(item)
      #if os(iOS)
      showingPlayer = true
      #else
      player.host = .mini
      #endif
    }
  }

  /// Goes to a part of the app. On iPhone, pages inside Read and Watch open their tab.
  private func go(_ target: AppSection) {
    #if os(iOS)
    // Settings opens over the page you're on, from Home's toolbar or ⌘,.
    if target == .settings { showingSettings = true; return }
    if wide {
      // On iPad every page has its own place in the sidebar.
      if target == .edition && !edition.isOut { showingEdition = true; return }
      switch target {
      case .read: section = readPage
      case .watch: section = watchPage
      default: section = target
      }
      return
    }
    switch target {
    case .edition:
      showingEdition = true
      return
    case .feeds, .saved, .highlights, .discover, .archive, .trash:
      readPage = target
      section = .read
      return
    case .channels, .savedVideos, .collection:
      watchPage = target
      section = .watch
      return
    default: break
    }
    #endif
    section = target
  }
}

#if os(iOS)
/// A row of pages along the top of a tab, as on the web app's iPhone layout.
struct PageRow<Content: View>: View {
  @Environment(\.isActivePage) private var tabActive
  @Binding var selection: AppSection
  let pages: [(AppSection, String)]
  var extras: [(AppSection, String)] = []
  var moreTitle = "More"
  @ViewBuilder let content: (AppSection) -> Content
  @State private var visited: [AppSection] = []
  /// Pages that have something pushed on them: a video, a channel, All channels.
  @State private var pushed: Set<AppSection> = []

  var body: some View {
    ZStack {
      ForEach(visited, id: \.self) { page in
        let active = page == selection
        content(page)
          .onPreferenceChange(PagePushedKey.self) { isPushed in
            if isPushed { pushed.insert(page) } else { pushed.remove(page) }
          }
          .opacity(active ? 1 : 0)
          .allowsHitTesting(active)
          .disabled(!active)
          .accessibilityHidden(!active)
          .environment(\.isActivePage, active && tabActive)
          .zIndex(active ? 1 : 0)
      }
    }
    .onAppear { visit(selection) }
    .onChange(of: selection) { _, page in visit(page) }
    // The pages scroll under the row, which takes the system's scroll edge effect.
    // Only a page's own front shows the row; a pushed page gets the plain back button alone.
    .safeAreaBar(edge: .top, spacing: 0) {
      if !pushed.contains(selection) { row }
    }
  }

  private var row: some View {
    ViewThatFits(in: .horizontal) {
      HStack(spacing: 8) {
        primaryPages
        moreMenu
        Spacer(minLength: 0)
      }
      VStack(alignment: .leading, spacing: 6) {
        HStack(spacing: 8) { primaryPages; Spacer(minLength: 0) }
        moreMenu.frame(maxWidth: .infinity, alignment: .leading)
      }
    }
    .padding(.horizontal, 16)
    .padding(.vertical, 6)
  }

  @ViewBuilder
  private var primaryPages: some View {
    ForEach(pages, id: \.0) { page, title in
      Button(title) { selection = page }
        .font(.ui(13, selection == page ? .medium : .regular, relativeTo: .subheadline))
        .foregroundStyle(selection == page ? Color.stPage : Color.stInk)
        .padding(.horizontal, 12)
        .frame(minHeight: 44)
        .background(selection == page ? Color.stInk : Color.stSunken, in: Capsule())
        .buttonStyle(.plain)
        .accessibilityAddTraits(selection == page ? .isSelected : [])
    }
  }

  @ViewBuilder
  private var moreMenu: some View {
    if !extras.isEmpty {
      Menu {
        ForEach(extras, id: \.0) { page, title in
          Button { selection = page } label: {
            if selection == page { Label(title, systemImage: "checkmark") } else { Text(title) }
          }
        }
      } label: {
        Label(extras.first(where: { $0.0 == selection })?.1 ?? moreTitle, systemImage: "chevron.down")
          .font(.ui(13, extraSelected ? .medium : .regular, relativeTo: .subheadline))
          .lineLimit(1).truncationMode(.middle)
          .padding(.horizontal, 12).frame(minHeight: 44)
          // A collection that's open looks as chosen as Latest or Saved would.
          .foregroundStyle(extraSelected ? Color.stPage : Color.stInk)
          .background(extraSelected ? Color.stInk : Color.clear, in: Capsule())
      }
      .accessibilityAddTraits(extraSelected ? .isSelected : [])
      .accessibilityLabel(moreTitle)
      .accessibilityValue(extras.first(where: { $0.0 == selection })?.1 ?? "")
    }
  }

  private var extraSelected: Bool { extras.contains { $0.0 == selection } }

  private func visit(_ page: AppSection) {
    guard !visited.contains(page) else { return }
    visited.append(page)
    if visited.count > 8 { visited.removeFirst() }
  }
}
#endif

/// Whether a page inside Read or Watch has pushed something, so the page row above it steps aside.
struct PagePushedKey: PreferenceKey {
  static let defaultValue = false
  static func reduce(value: inout Bool, nextValue: () -> Bool) { value = value || nextValue() }
}

#if os(iOS)
/// The mini player in the tab bar's bottom accessory slot, shown only while a video is minimised.
private struct MiniAccessorySlot: ViewModifier {
  let enabled: Bool
  let onExpand: () -> Void

  func body(content: Content) -> some View {
    if #available(iOS 26.1, *) {
      content.tabViewBottomAccessory(isEnabled: enabled) { MiniAccessory(onExpand: onExpand) }
    } else {
      content.tabViewBottomAccessory { if enabled { MiniAccessory(onExpand: onExpand) } }
    }
  }
}
#endif
