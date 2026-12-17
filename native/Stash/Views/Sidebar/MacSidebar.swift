#if os(macOS)
import SwiftUI

/// The Mac window's system sidebar: a source list on Liquid Glass with Home, a Read section and
/// a Watch section that fold, and counts as badges. Feeds opens to show each feed you follow, and
/// Channels each YouTube channel. Clicking the page you're on takes it back
/// to its top.
struct MacSidebar: View {
  @Binding var section: AppSection
  let collections: [WatchCollection]
  /// The feeds and YouTube channels you follow, by name.
  let subscriptions: [Subscription]
  /// What's new in Feeds and Watch, matching their Unseen and New views.
  let unseen: Library.Unseen
  /// New Discover suggestions.
  let discoverCount: Int?

  @Environment(EditionModel.self) private var edition
  @AppStorage("sidebarReadOpen") private var readOpen = true
  @AppStorage("sidebarWatchOpen") private var watchOpen = true
  @AppStorage("sidebarFeedsOpen") private var feedsOpen = true
  @AppStorage("sidebarChannelsOpen") private var channelsOpen = false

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
        row("Discover", "safari", .discover, badge: discoverCount.flatMap { $0 > 0 ? Text("\($0) new") : nil })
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
    .tag(target)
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
