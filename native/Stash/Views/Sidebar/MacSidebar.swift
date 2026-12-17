#if os(macOS)
import SwiftUI

/// The sidebar's badges. Only the sidebar reads them: redrawing the window around a page that has
/// something pushed, such as All channels, can leave that page blank.
@MainActor
@Observable
final class SidebarCounts {
  /// What's new in Feeds and Watch, matching their Unseen and New views.
  var unseen = Library.Unseen()
  /// New Discover suggestions.
  var suggestions: Int?
}

/// The Mac window's system sidebar: a source list on Liquid Glass with Home, a Read section and
/// a Watch section that fold, and counts as badges. Feeds opens to show each feed you follow, and
/// Channels each YouTube channel. Clicking the page you're on takes it back
/// to its top.
struct MacSidebar: View {
  @Binding var section: AppSection
  let collections: [WatchCollection]
  /// The feeds and YouTube channels you follow, by name.
  let subscriptions: [Subscription]
  let counts: SidebarCounts

  @Environment(EditionModel.self) private var edition
  @Environment(\.openURL) private var openURL
  /// The feed or channel being asked about before it's unfollowed.
  @State private var unfollowing: Subscription?
  @AppStorage("sidebarReadOpen") private var readOpen = true
  @AppStorage("sidebarWatchOpen") private var watchOpen = true
  @AppStorage("sidebarFeedsOpen") private var feedsOpen = true
  @AppStorage("sidebarChannelsOpen") private var channelsOpen = false

  private var unseen: Library.Unseen { counts.unseen }
  private var feeds: [Subscription] { subscriptions.filter { !$0.isYouTube } }
  private var channels: [Subscription] { subscriptions.filter(\.isYouTube) }

  var body: some View {
    List(selection: selection) {
      row("Home", "house", .home)
      if edition.isOut {
        row("The Edition", "newspaper", .edition, badge: edition.isFresh ? Text("New") : nil)
      }

      Section(isExpanded: $readOpen) {
        if feeds.isEmpty {
          feedsRow
        } else {
          DisclosureGroup(isExpanded: $feedsOpen) {
            ForEach(feeds) { source($0, .feed($0.id)) }
          } label: {
            feedsRow
          }
          .tag(AppSection.feeds)
        }
        row("Saved", "bookmark", .saved, landing: .saved)
        row("Highlights", "highlighter", .highlights)
        row("Discover", "safari", .discover, badge: counts.suggestions.flatMap { $0 > 0 ? Text("\($0) new") : nil })
        row("Archive", "archivebox", .archive, landing: .archived)
        row("Trash", "trash", .trash, landing: .trashed)
      } header: {
        header("Read", help: "Follow a site or save a link (⌘N)")
      }

      Section(isExpanded: $watchOpen) {
        row("Latest", "play.rectangle", .channels, badge: count(unseen.videos))
        row("Saved", "bookmark", .savedVideos, landing: .savedVideo)
        ForEach(collections) { collection in
          Label {
            Text(collection.name)
          } icon: {
            Image(systemName: "circle.fill")
              .foregroundStyle(Color(hexString: collection.color) ?? .stMuted)
              .imageScale(.small)
          }
          .tag(AppSection.collection(collection.id))
        }
        if !channels.isEmpty {
          DisclosureGroup(isExpanded: $channelsOpen) {
            ForEach(channels) { source($0, .channel($0.id)) }
          } label: {
            // It's a heading rather than a page, so clicking it opens and closes it.
            Label("Channels", systemImage: "person.crop.square")
              .frame(maxWidth: .infinity, alignment: .leading)
              .contentShape(Rectangle())
              .onTapGesture { channelsOpen.toggle() }
          }
        }
      } header: {
        header("Watch", help: "Follow a channel or save a video (⌘N)")
      }
    }
    .listStyle(.sidebar)
    .confirmationDialog(
      "Unfollow \(unfollowing?.name ?? "this feed")?",
      isPresented: Binding(get: { unfollowing != nil }, set: { if !$0 { unfollowing = nil } }),
      titleVisibility: .visible,
      presenting: unfollowing
    ) { subscription in
      Button("Unfollow", role: .destructive) { unfollow(subscription) }
    } message: { subscription in
      Text(subscription.isYouTube
        ? "Its videos leave Latest. Videos you saved stay."
        : "Its new posts leave Feeds. Posts you've opened or saved stay.")
    }
    .navigationSplitViewColumnWidth(min: 200, ideal: 230, max: 300)
    .safeAreaInset(edge: .bottom, spacing: 0) {
      SettingsLink {
        Label("Settings", systemImage: "gearshape")
          .frame(maxWidth: .infinity, alignment: .leading)
          .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .foregroundStyle(Color.secondary)
      .padding(.horizontal, 18)
      .padding(.vertical, 12)
      .help("Settings (⌘,)")
    }
  }

  private var feedsRow: some View {
    row("Feeds", "dot.radiowaves.up.forward", .feeds, badge: count(unseen.articles))
  }

  /// A feed or channel you follow, with its icon and how much is new.
  private func source(_ subscription: Subscription, _ target: AppSection) -> some View {
    Label {
      Text(subscription.name).lineLimit(1)
    } icon: {
      SiteIcon(url: subscription.icon.flatMap(URL.init(string:)), size: 16)
    }
    .badge(count(unseen.bySource[subscription.searchKey]))
    .help(subscription.name)
    .contextMenu { sourceMenu(subscription) }
    .tag(target)
  }

  /// What a right-click on a feed or channel offers.
  @ViewBuilder
  private func sourceMenu(_ subscription: Subscription) -> some View {
    let new = unseen.bySource[subscription.searchKey] ?? 0
    Button("Mark All as Read", systemImage: "checkmark") { markAllSeen(subscription, count: new) }
      .disabled(new == 0)
    if let address = subscription.url.flatMap(URL.init(string:)) {
      // Looked up on the click, as the menu is made for every row before it's opened.
      Button("Open Website", systemImage: "safari") {
        if let site = Feeds.website(of: subscription) { openURL(site) }
      }
      Button("Copy Feed Address", systemImage: "link") { copyLink(address) }
    }
    if subscription.isYouTube, !collections.isEmpty {
      Picker("Move to Collection", systemImage: "square.stack", selection: Binding(
        get: { subscription.collectionId ?? "" },
        set: { move(subscription, to: $0) }
      )) {
        Text("None").tag("")
        ForEach(collections) { Text($0.name).tag($0.id) }
      }
      .pickerStyle(.menu)
    }
    Divider()
    Button("Unfollow…", systemImage: "minus.circle", role: .destructive) { unfollowing = subscription }
  }

  /// Waits a few seconds first, so it can be undone, as Feeds' own Mark all seen does.
  private func markAllSeen(_ subscription: Subscription, count: Int) {
    let kind = subscription.isYouTube ? "type:video" : "-type:video"
    _ = SeenActions.stage(
      query: "in:following use:folders \(kind) subscription:\(searchValue(subscription.searchKey)) -is:seen",
      count: count, toaster: .shared) {}
  }

  /// An empty id takes the channel out of its collection.
  private func move(_ channel: Subscription, to collectionId: String) {
    Task {
      do { try await Watch.updateChannel(channel.id, collectionId: collectionId) } catch {
        Toaster.shared.show("Couldn't move \(channel.name)")
      }
    }
  }

  private func unfollow(_ subscription: Subscription) {
    do {
      try Feeds.unfollow(subscription.id)
      Toaster.shared.show("Unfollowed \(subscription.name)")
    } catch {
      Toaster.shared.show("Couldn't unfollow \(subscription.name). Try again.")
    }
  }

  /// A section's name, with a + that opens the Add sheet.
  private func header(_ title: String, help: String) -> some View {
    HStack {
      Text(title)
      Spacer(minLength: 0)
      Button { NotificationCenter.default.post(name: .stashCapture, object: nil) } label: {
        Label("Add to \(title)", systemImage: "plus")
          .labelStyle(.iconOnly)
          .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .foregroundStyle(.secondary)
      .help(help)
    }
    // In line with the badges below it.
    .padding(.trailing, 12)
  }

  /// The List's selection. Picking the page you're already on sends it back to its top.
  private var selection: Binding<AppSection?> {
    Binding(
      get: { section },
      set: { if let value = $0 { select(value) } }
    )
  }

  private func select(_ target: AppSection) {
    if section == target {
      NotificationCenter.default.post(name: .stashPageTop, object: nil)
    } else {
      section = target
    }
  }

  /// A count as a badge, or none when there's nothing new.
  private func count(_ value: Int?) -> Text? {
    guard let value, value > 0 else { return nil }
    return Text(value, format: .number)
  }

  /// A sidebar row. `landing` marks the icon as where saves, archives and deletes fly to.
  /// The badge goes on before the tag: a row whose tag sits under `.badge` can't be selected.
  @ViewBuilder
  private func row(_ title: String, _ symbol: String, _ target: AppSection, landing: MomentKind? = nil, badge: Text? = nil) -> some View {
    Label {
      HStack {
        Text(title)
        if let landing { Spacer(minLength: 0); LandingCount(kind: landing) }
      }
    } icon: {
      Image(systemName: symbol)
        .background { if let landing { Color.clear.momentTarget(landing) } }
    }
    .badge(badge)
    .tag(target)
  }
}
#endif
