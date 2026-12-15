import SwiftUI

/// Search across the library: the Search tab on iPhone and iPad. Articles and videos are
/// scopes of the same search; highlights keep their own search on the Highlights page.
struct SearchView: View {
  enum Scope: String, CaseIterable, Identifiable {
    case everything = "All", articles = "Articles", videos = "Videos"
    var id: String { rawValue }

    /// The part of the library query that narrows to this scope.
    var filter: String {
      switch self {
      case .everything: return ""
      case .articles: return " -type:video"
      case .videos: return " type:video"
      }
    }
  }

  @State private var text = ""
  @State private var submitted = ""
  @State private var scope: Scope = .everything
  @State private var list = ItemList()

  var body: some View {
    NavigationStack {
      Group {
        if submitted.isEmpty {
          ContentUnavailableView(
            "Search Stash",
            systemImage: "magnifyingglass",
            description: Text("Find articles and videos by title, source or words in the page.")
          )
        } else {
          ItemListView(
            title: "Search",
            list: list,
            query: "use:folders \(submitted)\(scope.filter)",
            leading: nil,
            trailing: [.archive, .delete],
            emptyTitle: "No results",
            emptyMessage: "Nothing in Stash matches “\(submitted)”.",
            embedded: true
          ) {
            EmptyView()
          }
          // A new search or scope starts a fresh list rather than reloading in place.
          .id("\(submitted)|\(scope.rawValue)")
        }
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity)
      .background(Color.stPage)
      .navigationTitle("Search")
      .searchable(text: $text, prompt: "Articles and videos")
      .searchScopes($scope) {
        ForEach(Scope.allCases) { Text($0.rawValue).tag($0) }
      }
      .onSubmit(of: .search) { submitted = text.trimmingCharacters(in: .whitespacesAndNewlines) }
      // Typing pauses for a moment before searching, so each letter doesn't load a list.
      .task(id: text) {
        try? await Task.sleep(for: .milliseconds(350))
        guard !Task.isCancelled else { return }
        submitted = text.trimmingCharacters(in: .whitespacesAndNewlines)
      }
    }
  }
}
