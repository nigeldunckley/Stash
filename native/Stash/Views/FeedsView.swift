import SwiftUI

/// New posts from the feeds you follow, newest first.
struct FeedsView: View {
  #if os(macOS)
  /// The one feed to show, picked in the sidebar; nil shows them all.
  var feed: Subscription?
  private var source: Subscription? { feed }
  #else
  @State private var source: Subscription?
  #endif
  @State private var list = ItemList()
  @State private var subscriptions: [Subscription] = []
  @AppStorage("feedsShowAll") private var showAll = false
  @State private var sorting = false
  @State private var markTask: Task<Void, Never>?
  @State private var toaster = Toaster()
  #if os(iOS)
  @State private var adding = false
  @State private var newFeed = ""
  @State private var following = false
  #endif
  /// Cards (the usual rows) or the Wire.
  @AppStorage("feedsWire") private var wire = false

  private var scope: String {
    [
      "in:following use:folders -type:video",
      source.map { "subscription:\(searchValue($0.searchKey))" } ?? "",
    ]
    .filter { !$0.isEmpty }
    .joined(separator: " ")
  }

  private var query: String {
    [scope, showAll ? "" : "-is:seen", "sort:published-desc"]
      .filter { !$0.isEmpty }
      .joined(separator: " ")
  }

  var body: some View {
    ItemListView(
      title: source?.name ?? "Feeds",
      list: list,
      query: query,
      leading: .save,
      trailing: [.archive],
      showsUnseen: true,
      subscriptionName: name(for:),
      onOpen: { item in Task { try? await Library.markSeen([item.id]) } },
      emptyTitle: showAll ? "No posts" : "All caught up",
      emptyMessage: showAll ? "Posts from the feeds you follow appear here." : "Nothing new from your feeds.",
      countLabel: showAll ? "posts" : "unseen",
      groupsByDay: true,
      wire: wire,
      live: true,
      folio: folio
    ) {
      #if os(iOS)
      // One filter button in the toolbar, as Mail has: what to show, and from which feed.
      Menu {
        Picker("Show", selection: $showAll) {
          Text("Unseen").tag(false)
          Text("All posts").tag(true)
        }
        .pickerStyle(.inline)
        Picker(selection: $source) {
          Text("All feeds").tag(Subscription?.none)
          ForEach(subscriptions.filter { !$0.isYouTube }) { subscription in
            Text(subscription.name).tag(Optional(subscription))
          }
        } label: {
          Label(source?.name ?? "All feeds", systemImage: "dot.radiowaves.up.forward")
        }
        .pickerStyle(.menu)
      } label: {
        Label("Filter", systemImage: source == nil ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill")
      }
      #else
      StashSegmented(selection: $showAll, [.init("Unseen", false), .init("All", true)])
      #endif
      Menu {
        Picker("Layout", selection: $wire) {
          Text("Cards").tag(false)
          Text("Wire").tag(true)
        }
        if !showAll, (list.total ?? 0) >= 3 {
          Button("Sort through feeds", systemImage: "rectangle.stack") { sorting = true }
        }
        Button("Mark all seen", systemImage: "checkmark") { markAllSeen() }
          .disabled(markTask != nil || list.visibleItems.isEmpty)
        Divider()
        #if os(iOS)
        Button("Follow a feed…", systemImage: "plus") { newFeed = ""; adding = true }
          .disabled(following)
        #else
        Button("Follow a feed…", systemImage: "plus") { NotificationCenter.default.post(name: .stashCapture, object: nil) }
        #endif
        if let source {
          Button("Unfollow \(source.name)", systemImage: "minus.circle", role: .destructive) { unfollow(source) }
        }
      } label: { Label("More", systemImage: "ellipsis") }
      #if os(macOS)
      .buttonStyle(.text)
      #endif
      .help("Change the layout or act on this feed")
    }
    .toasts(toaster)
    #if os(iOS)
    .alert("Follow a feed", isPresented: $adding) {
      TextField("Website or feed address", text: $newFeed)
        .keyboardType(.URL)
        .textInputAutocapitalization(.never)
        .autocorrectionDisabled()
      Button("Follow") { follow(newFeed) }
      Button("Cancel", role: .cancel) {}
    } message: {
      Text("Paste a website or its feed. Stash finds the feed and checks it for new posts.")
    }
    #endif
    .task { await loadSubscriptions() }
    .onLibraryChange { await loadSubscriptions() }
    .sortSheet(isPresented: $sorting, scope: scope) { Task { await list.reload(query) } }
  }

  /// The mono line above the title. How many feeds there are is left off one feed's own page.
  private var folio: FolioContent {
    let count = "\(FolioData.shared.feeds) \(FolioData.shared.feeds == 1 ? "FEED" : "FEEDS")"
    #if os(macOS)
    let items = feed == nil ? [FolioContent.today, count] : [FolioContent.today]
    #else
    let items = [FolioContent.today, count]
    #endif
    return FolioContent(items: items, checked: true, right: showAll ? nil : list.total.map { "\($0) UNSEEN" })
  }

  private func loadSubscriptions() async {
    if let current = try? await Library.subscriptions(), current != subscriptions { subscriptions = current }
  }

  private func name(for item: LibraryItem) -> String? {
    guard let value = item.subscription else { return nil }
    return subscriptions.first { $0.url == value || $0.name == value }?.name
  }

  #if os(iOS)
  private func follow(_ address: String) {
    guard !address.trimmingCharacters(in: .whitespaces).isEmpty else { return }
    following = true
    toaster.show("Looking for the feed…")
    Task {
      do {
        let name = try await Feeds.follow(address)
        toaster.show("Following \(name)")
        subscriptions = (try? await Library.subscriptions()) ?? subscriptions
        await list.reload(query)
      } catch {
        toaster.show((error as? StashError)?.localizedDescription ?? "Couldn't find a feed at that address.")
      }
      following = false
    }
  }
  #endif

  private func unfollow(_ target: Subscription) {
    do {
      try Feeds.unfollow(target.id)
      #if os(macOS)
      // This page goes with the feed, so the window says so.
      Toaster.shared.show("Unfollowed \(target.name)")
      #else
      source = nil
      subscriptions.removeAll { $0.id == target.id }
      toaster.show("Unfollowed \(target.name)")
      #endif
    } catch {
      toaster.show("Couldn't unfollow \(target.name). Try again.")
    }
  }

  private func markAllSeen() {
    markTask?.cancel()
    let snapshot = "\(scope) -is:seen"
    let count = showAll ? nil : list.total
    markTask = SeenActions.stage(query: snapshot, count: count, toaster: toaster) {
      markTask = nil
    }
  }
}
