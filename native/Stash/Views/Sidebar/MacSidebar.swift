#if os(macOS)
import SwiftUI

/// The Mac window's system sidebar: a source list on Liquid Glass with Home, a Read section and
/// a Watch section that fold, and counts as badges. Clicking the page you're on takes it back
/// to its top.
struct MacSidebar: View {
  @Binding var section: AppSection
  let collections: [WatchCollection]
  /// Unseen articles across all feeds, matching the Feeds page's Unseen view.
  let feedsCount: Int?
  /// Unseen videos from your channels.
  let channelsCount: Int?
  /// New Discover suggestions.
  let discoverCount: Int?

  @Environment(EditionModel.self) private var edition
  @AppStorage("sidebarReadOpen") private var readOpen = true
  @AppStorage("sidebarWatchOpen") private var watchOpen = true

  var body: some View {
    List(selection: selection) {
      row("Home", "house", .home)
      if edition.isOut {
        row("The Edition", "newspaper", .edition, badge: edition.isFresh ? Text("New") : nil)
      }

      Section("Read", isExpanded: $readOpen) {
        row("Feeds", "dot.radiowaves.up.forward", .feeds, badge: count(feedsCount))
        row("Saved", "bookmark", .saved, landing: .saved)
        row("Highlights", "highlighter", .highlights)
        row("Discover", "safari", .discover, badge: discoverCount.flatMap { $0 > 0 ? Text("\($0) new") : nil })
        row("Archive", "archivebox", .archive, landing: .archived)
        row("Trash", "trash", .trash, landing: .trashed)
      }

      Section("Watch", isExpanded: $watchOpen) {
        row("Latest", "play.rectangle", .channels, badge: count(channelsCount))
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
      }
    }
    .listStyle(.sidebar)
    .navigationSplitViewColumnWidth(min: 200, ideal: 230, max: 300)
    .safeAreaInset(edge: .bottom, spacing: 0) {
      Button { select(.settings) } label: {
        Label("Settings", systemImage: "gearshape")
          .frame(maxWidth: .infinity, alignment: .leading)
          .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .foregroundStyle(section == .settings ? Color.primary : Color.secondary)
      .padding(.horizontal, 18)
      .padding(.vertical, 12)
      .help("Settings (⌘,)")
    }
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
