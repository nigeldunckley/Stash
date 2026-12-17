import SwiftUI

#if os(macOS)
/// An article in a window of its own (File ▸ Open in New Window, or a row's menu), so you can
/// read one thing while browsing another. Videos stay in the main window: there's one player.
struct ItemWindow: View {
  let id: String?
  @State private var item: LibraryItem?
  @State private var missing = false
  @Environment(\.dismiss) private var dismiss

  var body: some View {
    Group {
      if let item {
        NavigationStack {
          ListReader(item: item, actions: actions(item), perform: perform)
        }
        .id(item.id)
      } else if missing {
        EmptyBox(message: "This is no longer in your library.", systemImage: "doc.questionmark", boxed: false)
          .frame(maxWidth: .infinity, maxHeight: .infinity)
      } else {
        ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
      }
    }
    .frame(minWidth: 480, minHeight: 420)
    .background(Color.stSurface)
    .navigationTitle(item?.title ?? "Stash")
    .task(id: id) { load() }
  }

  private func load() {
    item = id.flatMap { StashStore.shared.item($0)?.libraryItem }
    missing = item == nil
  }

  private func actions(_ item: LibraryItem) -> [ItemAction] {
    let swipes = ItemAction.swipes(for: item)
    return swipes.leading + swipes.trailing
  }

  private func perform(_ action: ItemAction, _ item: LibraryItem) {
    Task {
      try? await action.run(on: item)
      LibraryChanges.shared.publish()
      if action == .delete { dismiss() } else { load() }
    }
  }
}

/// "Open in New Window", for an article's menu.
struct OpenInWindowButton: View {
  let item: LibraryItem
  @Environment(\.openWindow) private var openWindow

  var body: some View {
    if !Watch.isVideo(item) {
      Button { openWindow(id: "item", value: item.id) } label: {
        Label("Open in New Window", systemImage: "macwindow.badge.plus")
      }
    }
  }
}
#endif

extension View {
  /// Lets a row be dragged out as its link (into Mail, Notes, a browser or the desktop).
  @ViewBuilder
  func itemDrag(_ item: LibraryItem) -> some View {
    if let url = item.originalURL {
      #if os(macOS)
      draggable(RowDrag.started(url))
      #else
      draggable(url)
      #endif
    } else {
      self
    }
  }
}
