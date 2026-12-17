import SwiftUI

/// Watch: Latest (what you were watching, your channels, and new videos by day), one channel
/// or collection, or the videos you've saved.
struct WatchView: View {
  enum Kind: Hashable {
    case channels
    case collection(WatchCollection)
    /// One channel as a page of its own, from the Mac's sidebar.
    case channel(Subscription)
    case saved
  }

  let kind: Kind

  @State private var list = ItemList()
  @State private var subscriptions: [Subscription] = []
  @State private var collections: [WatchCollection] = []
  @State private var savedOrder: [String] = []
  /// The channel you've narrowed the page to.
  @State private var picked: Subscription?
  @State private var collection: WatchCollection?
  @State private var toaster = Toaster()
  @AppStorage("watchShowAll") private var showAll = false
  @AppStorage("watchLength") private var length = LengthFilter.any
  @State private var continuing: [LibraryItem] = []
  @State private var unseenByChannel: [String: Int] = [:]
  @State private var path = NavigationPath()
  /// New videos from each collection, as shelves on Latest's front page (Mac and iPad).
  @State private var shelves: [Shelf] = []
  /// The grid's width, for laying out Continue watching on iPad.
  @State private var gridWidth: CGFloat = 0
  @State private var layoutWidth: CGFloat = 0
  /// Videos archived, saved or deleted from a shelf, until the shelves next load.
  @State private var gone: Set<String> = []
  #if os(iOS)
  /// The paste-a-link box, shown from the toolbar's + (and always on an empty page). The Mac
  /// has the Add sheet instead.
  @State private var showingAdd = false
  #endif
  @State private var confirmingUnfollow = false

  struct Shelf: Identifiable {
    let collection: WatchCollection
    let items: [LibraryItem]
    var id: String { collection.id }
  }

  /// A grid of cards (Mac, and iPad at full width) rather than iPhone's list of rows.
  private var usesGrid: Bool {
    #if os(iOS)
    UIDevice.current.userInterfaceIdiom == .pad && layoutWidth >= 640
    #else
    true
    #endif
  }

  private enum Route: Hashable { case allChannels }

  /// Latest's front page, before you narrow it to a channel or collection.
  private var isFront: Bool {
    if case .channels = kind { return channel == nil && collection == nil }
    return false
  }

  /// The channel the page shows: its own, or the one you've narrowed it to.
  private var channel: Subscription? {
    if case .channel(let fixed) = kind { return subscriptions.first { $0.id == fixed.id } ?? fixed }
    return picked
  }

  private var isChannelPage: Bool {
    if case .channel = kind { return true }
    return false
  }

  private var activeCollection: WatchCollection? {
    if case .collection(let fixed) = kind { return fixed }
    return collection
  }

  private var query: String {
    switch kind {
    case .saved:
      return "in:inbox use:folders type:video sort:saved-asc"
    case .channels, .collection, .channel:
      return [
        "in:following use:folders type:video",
        channel.map { "subscription:\(searchValue($0.searchKey))" } ?? "",
        activeCollection.map { "collection:\($0.id)" } ?? "",
        showAll ? "" : "-is:seen",
        "sort:published-desc",
      ]
      .filter { !$0.isEmpty }
      .joined(separator: " ")
    }
  }

  private var title: String {
    switch kind {
    case .saved: return "Saved videos"
    case .collection(let fixed): return channel?.name ?? fixed.name
    case .channels: return channel?.name ?? collection?.name ?? "Latest"
    case .channel(let fixed): return channel?.name ?? fixed.name
    }
  }

  private var actions: [ItemAction] {
    kind == .saved ? [.archive, .delete] : [.save, .archive]
  }

  /// Saved videos play oldest first, except any pinned on the web, which come first in their order.
  private var videos: [LibraryItem] {
    let items = list.visibleItems.filter { kind == .saved || length.matches($0) }
    guard kind == .saved, !savedOrder.isEmpty else { return items }
    let rank = Dictionary(savedOrder.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
    return items.enumerated().sorted { a, b in
      switch (rank[a.element.id], rank[b.element.id]) {
      case let (ra?, rb?): return ra < rb
      case (.some, nil): return true
      case (nil, .some): return false
      default: return a.offset < b.offset
      }
    }.map(\.element)
  }

  private var channels: [Subscription] { subscriptions.filter(\.isYouTube) }

  var body: some View {
    NavigationStack(path: $path) {
      videoList
      .overlay { emptyState }
      .toasts(toaster)
      .stashPage(title, detail: detail, accentDetail: kind != .saved && !showAll, folio: folio) { tools }
      .pageBack(above, enabled: !above.isEmpty) { goUp() }
      #if os(iOS)
      .toolbar {
        if !above.isEmpty {
          ToolbarItem(placement: .topBarLeading) {
            Button { withAnimation(StashMotion.feedback) { goUp() } } label: {
              Label(above.last ?? "Back", systemImage: "chevron.left")
            }
            .accessibilityLabel("Back to \(above.last ?? "Latest")")
          }
        }
      }
      #endif
      .pageTop {
        path = NavigationPath()
        picked = nil
        collection = nil
      }
      .navigationDestination(for: LibraryItem.self) { item in
        PlayerScreen(item: item, queue: queue(for: item), actions: actions, perform: perform)
          .onAppear { if item.youtubeMadeForKids == false { list.markSeen(item) } }
          .pageBack(above + [title])
      }
      .navigationDestination(for: Route.self) { _ in
        AllChannelsView { picked in
          self.picked = picked
          path = NavigationPath()
        }
        .pageBack([title])
      }
      .refreshable { await FeedFetcher.shared.refresh(); await reload() }
      .task(id: query) { await list.load(query) }
      .task { await loadExtras() }
      #if os(macOS)
      // The Add sheet is the window's, so a channel followed there arrives as a library change.
      .onLibraryChange { await refreshChannels() }
      #endif
      // An iPad widened from Slide Over gets its shelves without a refresh.
      .onChange(of: usesGrid) { _, grid in
        if grid && shelves.isEmpty { Task { shelves = await loadShelves() } }
      }
    }
    // A channel or collection picked inside the page reads as a page of its own: the row of
    // pages steps aside and a Back button takes you up.
    .preference(key: PagePushedKey.self, value: !path.isEmpty || !above.isEmpty)
    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { layoutWidth = $0 }
  }

  /// A grid on Mac and iPad; on iPhone a list, so videos swipe like everything else.
  @ViewBuilder
  private var videoList: some View {
    #if os(iOS)
    if usesGrid {
      videoGrid
    } else {
      List {
        if channel != nil {
          channelHeader
            .listRowSeparator(.hidden)
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 4, trailing: 16))
        } else if addBoxShown {
          WatchAddBox { Task { await reload(); showingAdd = false } }
            .listRowSeparator(.hidden)
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 4, trailing: 16))
        }
        if isFront {
          Group { frontSections }
            .listRowSeparator(.hidden)
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
        }
        ForEach(videos) { item in
          ZStack {
            NavigationLink(value: item) { EmptyView() }.opacity(0)
            VideoCompactRow(item: item, channelName: channel == nil ? channelName(item) : nil, unseen: isUnseen(item))
          }
          .listRowSeparator(.hidden)
          .listRowBackground(Color.clear)
          .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))
          .itemSwipes(item, unseen: isUnseen(item), perform: perform)
          .itemMenu(item, unseen: isUnseen(item), perform: perform) { moveCommands(item) }
          .task { await list.loadMore(after: item) }
        }
        // Saved is a queue you arrange: hold a row and drag it.
        .onMove(perform: kind == .saved ? { from, to in
          var ids = videos.map(\.id)
          ids.move(fromOffsets: from, toOffset: to)
          setSavedOrder(ids)
        } : nil)
        if list.isLoading && !list.items.isEmpty {
          HStack { Spacer(); ProgressView(); Spacer() }.stashListRow()
        }
      }
      .stashList()
    }
    #else
    videoGrid
    #endif
  }

  private var videoGrid: some View {
    // The web's grid: cards at least 232pt wide, 18pt apart, 22pt between rows, in day bands
    // for new videos.
    ScrollView {
      LazyVStack(alignment: .leading, spacing: 26) {
        if channel != nil { channelHeader }
        #if os(iOS)
        if channel == nil && addBoxShown { WatchAddBox { Task { await reload(); showingAdd = false } } }
        #endif
        if isFront { frontSections }
        ForEach(Array(dayGroups.enumerated()), id: \.element.label) { index, group in
          // Collection shelves come after Today's videos, or first when nothing came out today.
          if index == 0 && group.label != "Today" { shelfRows }
          VStack(alignment: .leading, spacing: 14) {
            if kind != .saved {
              HStack(spacing: 10) {
                Kicker(group.label)
                Rectangle().fill(Color.stLine).frame(height: 1)
              }
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 232), spacing: 18, alignment: .top)], spacing: 22) {
              ForEach(group.items) { item in
                NavigationLink(value: item) { card(item) }
                  .buttonStyle(.plain)
                  .cardHover()
                  .itemMenu(item, unseen: isUnseen(item), perform: perform) { moveCommands(item) }
                  .task { await list.loadMore(after: item) }
              }
            }
          }
          if index == 0 && group.label == "Today" { shelfRows }
        }
        if dayGroups.isEmpty { shelfRows }
        if list.isLoading && !list.items.isEmpty {
          ProgressView().controlSize(.small).frame(maxWidth: .infinity).padding()
        }
      }
      .pageWidth()
      .padding(.bottom, 40)
    }
    .scrollContentBackground(.hidden)
    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { gridWidth = $0 }
  }

  /// Continue watching, then your channels, at the top of Latest.
  @ViewBuilder
  private var frontSections: some View {
    if !continuing.isEmpty {
      VStack(alignment: .leading, spacing: 14) {
        WatchBand("Continue watching")
        #if os(macOS)
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 18, alignment: .top), count: 3), spacing: 22) {
          ForEach(continuing.prefix(3)) { item in
            NavigationLink(value: item) { continueCard(item) }
              .buttonStyle(.plain)
          }
        }
        #else
        if usesGrid && continuing.count > 1 && contentWidth >= 820 {
          padContinuing
        } else {
          ScrollView(.horizontal, showsIndicators: false) {
            HStack(alignment: .top, spacing: 14) {
              ForEach(continuing) { item in
                NavigationLink(value: item) { continueCard(item).frame(width: usesGrid ? 300 : 240) }
                  .buttonStyle(.plain)
                  .cardHover()
              }
            }
          }
        }
        #endif
      }
    }
    if !channels.isEmpty {
      VStack(alignment: .leading, spacing: 12) {
        WatchBand("Your channels") {
          Button { path.append(Route.allChannels) } label: {
            Text("All channels ›").font(.stSmall).foregroundStyle(Color.stMuted)
          }
          .buttonStyle(.plain)
          .fixedSize()
        }
        ChannelStrip(
          channels: channels,
          unseen: unseenByChannel,
          onPick: { picked = $0 },
          onAll: { path.append(Route.allChannels) }
        )
      }
    }
  }

  /// Latest's collection shelves (Mac and iPad).
  @ViewBuilder
  private var shelfRows: some View {
    if isFront && usesGrid {
      ForEach(shelves.filter { !shelfItems($0).isEmpty }) { shelf in shelfRow(shelf) }
    }
  }

  /// A shelf's videos you haven't watched or moved since it loaded, at the length you picked.
  /// Today's videos stay in Today, which comes first.
  private func shelfItems(_ shelf: Shelf) -> [LibraryItem] {
    shelf.items.filter {
      list.isUnseen($0) && length.matches($0) && !gone.contains($0.id)
        && dayGroup($0.publishedAt ?? $0.savedAt) != "Today"
    }
  }

  /// Videos on a shelf aren't repeated in the day bands below it.
  private var shelved: Set<String> {
    guard isFront && usesGrid else { return [] }
    return Set(shelves.flatMap { shelfItems($0).map(\.id) })
  }

  /// Up next for a video: the list it came from, or its shelf when Latest hasn't loaded it.
  private func queue(for item: LibraryItem) -> [LibraryItem] {
    if videos.contains(where: { $0.id == item.id }) { return videos }
    return shelves.first { $0.items.contains { $0.id == item.id } }?.items ?? videos
  }

  /// The grid's width inside the page's margins.
  private var contentWidth: CGFloat { min(gridWidth - PageLayout.gutter * 2, PageLayout.maxWidth) }

  /// iPad: the video you were last watching, large, with the next four beside it.
  private var padContinuing: some View {
    let spacing: CGFloat = 18
    let lead = (contentWidth - spacing) * 0.56
    return HStack(alignment: .top, spacing: spacing) {
      if let first = continuing.first {
        NavigationLink(value: first) { continueCard(first) }
          .buttonStyle(.plain)
          .cardHover()
          .frame(width: lead)
      }
      LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 14, alignment: .top), count: 2), spacing: 16) {
        ForEach(continuing.dropFirst().prefix(4)) { item in
          NavigationLink(value: item) { continueCard(item) }
            .buttonStyle(.plain)
            .cardHover()
        }
      }
    }
  }

  /// A collection's newest videos in a row you scroll sideways, with a way into the whole collection.
  private func shelfRow(_ shelf: Shelf) -> some View {
    VStack(alignment: .leading, spacing: 12) {
      WatchBand("New in \(shelf.collection.name)") {
        Button { collection = shelf.collection } label: {
          Text("See all ›").font(.stSmall).foregroundStyle(Color.stMuted)
        }
        .buttonStyle(.plain)
        .fixedSize()
      }
      ScrollView(.horizontal, showsIndicators: false) {
        LazyHStack(alignment: .top, spacing: 16) {
          ForEach(shelfItems(shelf)) { item in
            NavigationLink(value: item) { card(item).frame(width: 260) }
              .buttonStyle(.plain)
              .cardHover()
              .itemMenu(item, unseen: isUnseen(item), perform: perform)
          }
        }
        .padding(.vertical, 4)
      }
    }
  }

  private func continueCard(_ item: LibraryItem) -> some View {
    VideoCard(item: item, channelName: channelName(item), timeLeft: videoTimeLeft(item))
  }

  /// Latest's folio line: the date, your channels and when they were checked.
  private var folio: FolioContent? {
    guard isFront else { return nil }
    return FolioContent(
      items: [FolioContent.today, "\(FolioData.shared.channels) \(FolioData.shared.channels == 1 ? "CHANNEL" : "CHANNELS")"],
      checked: true,
      right: showAll ? nil : list.total.map { "\($0) NEW" }
    )
  }

  /// The pages above this one when you've narrowed it to a channel or collection, outermost
  /// first: "Latest", or "Latest / Talks" for a channel picked inside a collection.
  private var above: [String] {
    let top: String
    switch kind {
    case .saved, .channel: return []
    case .collection(let fixed): top = fixed.name
    case .channels: top = "Latest"
    }
    if channel != nil {
      if case .channels = kind, let collection { return [top, collection.name] }
      return [top]
    }
    if case .channels = kind, collection != nil { return [top] }
    return []
  }

  /// Back out of a channel, then out of a collection.
  private func goUp() {
    if picked != nil { picked = nil } else { collection = nil }
  }

  /// "12 new", "40 videos" or "8 saved" beside the title.
  private var detail: String? {
    guard let total = list.total else { return nil }
    if kind == .saved { return "\(total) saved" }
    return showAll ? (total == 1 ? "1 video" : "\(total) videos") : "\(total) new"
  }

  /// Videos grouped by the day they came out; saved videos stay in one group, in their order.
  private var dayGroups: [(label: String, items: [LibraryItem])] {
    guard kind != .saved else { return [("Saved", videos)] }
    var result: [(label: String, items: [LibraryItem])] = []
    let shelved = self.shelved
    for item in videos where !shelved.contains(item.id) {
      let label = dayGroup(item.publishedAt ?? item.savedAt)
      if let index = result.firstIndex(where: { $0.label == label }) {
        result[index].items.append(item)
      } else {
        result.append((label, [item]))
      }
    }
    return result
  }

  private func card(_ item: LibraryItem) -> some View {
    VideoCard(item: item, channelName: channelName(item), unseen: isUnseen(item))
  }

  private func isUnseen(_ item: LibraryItem) -> Bool { kind != .saved && list.isUnseen(item) }

  // MARK: Toolbar

  @ViewBuilder
  private var tools: some View {
    if kind == .saved, let first = videos.first {
      // Saved, in its order, as one queue: the first video opens with the rest as Up next.
      Button { path.append(first) } label: { Label("Play all", systemImage: "play.fill") }
        .help("Play your saved videos in order")
    }
    if channel == nil {
      #if os(iOS)
      Button { withAnimation(StashMotion.feedback) { showingAdd.toggle() } } label: {
        Label("Add a video or channel", systemImage: showingAdd ? "xmark" : "plus")
      }
      .help("Paste a video or channel link, or search YouTube")
      #else
      addButton.help("Paste a video or channel link, or search YouTube (⌘N)")
      #endif
    }
    if kind != .saved {
      #if os(macOS)
      StashSegmented(selection: $length, LengthFilter.allCases.map { StashSegmented<LengthFilter>.Option($0.title, $0) })
      StashSegmented(selection: $showAll, [.init("New", false), .init("All", true)])
      if !isChannelPage {
        Menu {
          channelPickers(inline: true)
        } label: {
          Label(channel?.name ?? collection?.name ?? "All channels", systemImage: "line.3.horizontal.decrease")
        }
        .menuStyle(.button)
        .buttonStyle(.text)
        .fixedSize()
        .help("Choose a channel or collection")
      }
      #else
      // One filter button in the toolbar, as Mail has: what to show, how long, and from where.
      Menu {
        Picker("Show", selection: $showAll) {
          Text("New").tag(false)
          Text("All videos").tag(true)
        }
        .pickerStyle(.inline)
        Picker(selection: $length) {
          ForEach(LengthFilter.allCases) { Text($0.title).tag($0) }
        } label: {
          Label(length.title, systemImage: "clock")
        }
        .pickerStyle(.menu)
        channelPickers(inline: false)
      } label: {
        Label("Filter", systemImage: isFiltered ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
      }
      #endif
    }
  }

  /// Narrowed to a length, channel or collection beyond the page itself.
  private var isFiltered: Bool {
    length != .any || channel != nil || (kind == .channels && collection != nil)
  }

  @ViewBuilder
  private func channelPickers(inline: Bool) -> some View {
    if inline {
      Picker("Channel", selection: $picked) { channelOptions }
        .pickerStyle(.inline)
    } else {
      Picker(selection: $picked) { channelOptions } label: {
        Label(channel?.name ?? "All channels", systemImage: "person.crop.square")
      }
      .pickerStyle(.menu)
    }
    if case .channels = kind, !collections.isEmpty {
      if inline {
        Picker("Collection", selection: $collection) { collectionOptions }
          .pickerStyle(.inline)
      } else {
        Picker(selection: $collection) { collectionOptions } label: {
          Label(collection?.name ?? "Every collection", systemImage: "square.stack")
        }
        .pickerStyle(.menu)
      }
    }
  }

  @ViewBuilder
  private var channelOptions: some View {
    Text("All channels").tag(Subscription?.none)
    ForEach(channels) { Text($0.name).tag(Optional($0)) }
  }

  @ViewBuilder
  private var collectionOptions: some View {
    Text("Every collection").tag(WatchCollection?.none)
    ForEach(collections) { Text($0.name).tag(Optional($0)) }
  }

  #if os(iOS)
  /// The add box shows when asked for, and on a page with nothing on it yet.
  private var addBoxShown: Bool {
    showingAdd || (!list.isLoading && list.visibleItems.isEmpty && list.error == nil && channel == nil)
  }
  #else
  /// Opens the window's Add sheet.
  private var addButton: some View {
    Button { NotificationCenter.default.post(name: .stashCapture, object: nil) } label: {
      Label("Add a video or channel", systemImage: "plus")
    }
  }
  #endif

  /// On an empty page the Mac offers the Add sheet; iPhone and iPad show the add box.
  @ViewBuilder
  private var emptyActions: some View {
    #if os(macOS)
    if channel == nil { addButton }
    #endif
  }

  /// A channel's own page: its icon, where it's from, and its settings in plain view.
  @ViewBuilder
  private var channelHeader: some View {
    if let channel {
      VStack(alignment: .leading, spacing: 12) {
        HStack(spacing: 12) {
          SiteIcon(url: channel.icon.flatMap(URL.init(string:)), size: 44)
            .background(Color.stLine, in: Circle())
            .clipShape(Circle())
          // The page title already names the channel; this says what it is and where it lives.
          VStack(alignment: .leading, spacing: 2) {
            Text("YouTube channel").font(.ui(14, .medium)).foregroundStyle(Color.stInk)
            Text(collections.first(where: { $0.id == channel.collectionId }).map { "In \($0.name)" } ?? "Not in a collection")
              .font(.stSmall).foregroundStyle(Color.stMuted)
          }
          Spacer(minLength: 0)
          if let url = channel.url.flatMap(URL.init(string:)) {
            Link(destination: url) { Label("Open on YouTube", systemImage: "arrow.up.right.square") }
              .labelStyle(.iconOnly)
              .font(.ui(17))
              .frame(minWidth: 44, minHeight: 44)
              .help("Open on YouTube")
          }
        }
        Toggle(isOn: Binding(
          get: { channel.hideShortVideos ?? false },
          set: { value in updateChannel(channel, hideShortVideos: value) }
        )) {
          VStack(alignment: .leading, spacing: 2) {
            Text("Hide videos under 3 minutes").font(.ui(14))
            Text("For new videos from this channel. Saved videos stay.").font(.stSmall).foregroundStyle(Color.stMuted)
          }
        }
        .tint(Color.stAccent)
        HStack(spacing: 10) {
          if !collections.isEmpty {
            Menu {
              Picker("Collection", selection: Binding(
                get: { channel.collectionId ?? "" },
                set: { value in updateChannel(channel, collectionId: value) }
              )) {
                Text("No collection").tag("")
                ForEach(collections) { Text($0.name).tag($0.id) }
              }
            } label: {
              Label(collections.first(where: { $0.id == channel.collectionId })?.name ?? "Add to a collection",
                    systemImage: "square.stack")
                .font(.ui(13))
                .labelStyle(.titleAndIcon)
            }
            .tint(Color.stAccentText)
            .fixedSize()
          }
          Spacer(minLength: 0)
          Button("Unfollow", role: .destructive) { confirmingUnfollow = true }
            .font(.ui(13))
            .foregroundStyle(.red)
            .buttonStyle(.borderless)
            .confirmationDialog("Unfollow \(channel.name)?", isPresented: $confirmingUnfollow, titleVisibility: .visible) {
              Button("Unfollow", role: .destructive) { unfollow(channel) }
            } message: {
              Text("Its videos leave Latest. Videos you saved stay.")
            }
        }
      }
      .padding(14)
      .background(Color.stSunken, in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
    }
  }

  // MARK: States

  @ViewBuilder
  private var emptyState: some View {
    if list.visibleItems.isEmpty {
      if let error = list.error {
        EmptyBox(title: "Couldn't load", message: error, systemImage: "wifi.exclamationmark", boxed: false) {
          Button("Try again") { Task { await reload() } }
        }
      } else if list.isLoading {
        if usesGrid {
          SkeletonCards(count: 8, minWidth: 232, height: 190).pageWidth().frame(maxHeight: .infinity, alignment: .top)
        } else {
          SkeletonRows()
        }
      } else if kind == .saved {
        EmptyBox(title: "No saved videos", message: "Save videos from your channels to watch them later.", systemImage: "play.rectangle.on.rectangle", boxed: false) { emptyActions }
      } else {
        EmptyBox(title: showAll ? "No videos" : "All caught up", message: showAll ? "Videos from the channels you follow appear here." : "Nothing new from your channels.", systemImage: "play.rectangle", boxed: false) { emptyActions }
      }
    }
  }

  // MARK: Doing things

  private func channelName(_ item: LibraryItem) -> String? {
    guard let value = item.subscription else { return nil }
    return subscriptions.first { $0.url == value || $0.name == value }?.name
  }

  /// Move to the top or bottom of Saved, from a video's menu (the Mac's grid has no drag).
  @ViewBuilder
  private func moveCommands(_ item: LibraryItem) -> some View {
    if kind == .saved, videos.count > 1 {
      let ids = videos.map(\.id)
      if ids.first != item.id {
        Button { setSavedOrder([item.id] + ids.filter { $0 != item.id }) } label: {
          Label("Move to top", systemImage: "arrow.up.to.line")
        }
      }
      if ids.last != item.id {
        Button { setSavedOrder(ids.filter { $0 != item.id } + [item.id]) } label: {
          Label("Move to bottom", systemImage: "arrow.down.to.line")
        }
      }
      Divider()
    }
  }

  private func setSavedOrder(_ ids: [String]) {
    let previous = savedOrder
    withAnimation(StashMotion.feedback) { savedOrder = ids }
    Task {
      do { try await Watch.setSavedOrder(ids) } catch {
        savedOrder = previous
        toaster.show("Couldn't change the order")
      }
    }
  }

  private func reload() async {
    await list.reload(query)
    if kind == .saved { savedOrder = await Watch.savedOrder() }
    if case .channels = kind { await loadFront() }
  }

  private func loadExtras() async {
    if kind == .saved { savedOrder = await Watch.savedOrder() }
    if subscriptions.isEmpty { subscriptions = (try? await Library.subscriptions()) ?? [] }
    // A channel's header names its collection and offers the others.
    if kind != .saved, collections.isEmpty { collections = (try? await Watch.collections()) ?? [] }
    if case .channels = kind { await loadFront() }
  }

  #if os(macOS)
  /// Keeps names, the channel strip and its counts right as channels are followed, filed or left.
  private func refreshChannels() async {
    guard let current = try? await Library.subscriptions() else { return }
    let before = channels
    if current != subscriptions { subscriptions = current }
    if let current = try? await Watch.collections(), current != collections { collections = current }
    if channels != before, case .channels = kind { await loadFront() }
  }
  #endif

  private func loadFront() async {
    async let watching = Watch.continueWatching()
    async let counts = Watch.unseenByChannel()
    async let collectionShelves = loadShelves()
    continuing = await watching
    unseenByChannel = await counts
    shelves = await collectionShelves
    gone = []
  }

  /// Up to six collections with something new, twelve videos each, in the collections' order.
  private func loadShelves() async -> [Shelf] {
    guard usesGrid, case .channels = kind else { return [] }
    if collections.isEmpty { collections = (try? await Watch.collections()) ?? [] }
    let picked = Array(collections.prefix(6))
    let found = await withTaskGroup(of: (String, [LibraryItem]).self) { group in
      for collection in picked {
        group.addTask {
          let query = "in:following use:folders type:video collection:\(collection.id) -is:seen sort:published-desc"
          return (collection.id, (try? await Library.search(query, first: 12).items) ?? [])
        }
      }
      var result: [String: [LibraryItem]] = [:]
      for await (id, items) in group { result[id] = items }
      return result
    }
    return picked.compactMap { collection in
      guard let items = found[collection.id], !items.isEmpty else { return nil }
      return Shelf(collection: collection, items: items)
    }
  }

  private func updateChannel(_ target: Subscription, collectionId: String? = nil, hideShortVideos: Bool? = nil) {
    Task {
      do {
        try await Watch.updateChannel(target.id, collectionId: collectionId, hideShortVideos: hideShortVideos)
        subscriptions = (try? await Library.subscriptions()) ?? subscriptions
        if picked != nil { picked = subscriptions.first { $0.id == target.id } }
        await list.reload(query)
      } catch {
        toaster.show("Couldn't change \(target.name)")
      }
    }
  }

  private func unfollow(_ target: Subscription) {
    Task {
      do {
        try await Watch.unfollow(target)
        picked = nil
        subscriptions.removeAll { $0.id == target.id }
        // A channel's own page goes with it, so the window says so.
        (isChannelPage ? Toaster.shared : toaster).show("Unfollowed \(target.name)")
      } catch {
        toaster.show("Couldn't unfollow \(target.name)")
      }
    }
  }

  private func perform(_ action: ItemAction, _ item: LibraryItem) {
    runItemAction(
      action, item, toaster: toaster,
      remove: { list.remove(item); gone.insert(item.id) },
      restore: { list.restore(item); gone.remove(item.id) },
      refresh: {
        if action == .markSeen || action == .openOriginal { list.markSeen(item) } else { await list.reload(query) }
      }
    )
  }
}

private extension View {
  /// The pointer's highlight over a card on iPad; nothing elsewhere.
  @ViewBuilder
  func cardHover() -> some View {
    #if os(iOS)
    hoverEffect(.highlight)
    #else
    self
    #endif
  }
}
