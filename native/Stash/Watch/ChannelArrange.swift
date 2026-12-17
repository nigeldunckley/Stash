import SwiftUI
import UniformTypeIdentifiers

/// Making, changing and ordering Watch collections, as the web does. Each collection is a
/// label marked "Watch collection"; which labels are collections, and their order, is the
/// `watch.collections` list kept with your account.
extension Watch {
  /// New collections take the next of these in turn.
  static let collectionColors = [
    "#4C7BF3", "#E5484D", "#F5A524", "#8E4EC6", "#30A46C", "#12A594", "#E54D8F", "#8B8D98",
  ]

  /// Saves the order of the collections. A collection not in `ids` (made on another device
  /// meanwhile) keeps its place after them.
  @MainActor
  static func setCollectionOrder(_ ids: [String]) async throws {
    let store = StashStore.shared
    let all = store.collections()
    let rest = all.filter { !ids.contains($0.id) }
    for collection in all {
      let order = ids.firstIndex(of: collection.id) ?? (ids.count + (rest.firstIndex { $0 === collection } ?? 0))
      if collection.sortOrder != order {
        collection.sortOrder = order
        collection.updatedAt = .now
      }
    }
    try store.save()
    LibraryChanges.shared.publish()
  }

  /// Makes a collection, reusing one with the same name rather than duplicating it.
  @MainActor
  static func createCollection(name: String, color: String) async throws -> WatchCollection {
    let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { throw StashError.server("Give the collection a name.") }
    let store = StashStore.shared
    let all = store.collections()
    if let existing = all.first(where: { $0.name.lowercased() == trimmed.lowercased() }) {
      return existing.watchCollection
    }
    let collection = StoredCollection(
      id: UUID().uuidString.lowercased(), name: trimmed, color: color,
      sortOrder: (all.map(\.sortOrder).max() ?? -1) + 1)
    store.context.insert(collection)
    try store.save()
    LibraryChanges.shared.publish()
    return collection.watchCollection
  }

  @MainActor
  static func updateCollection(_ collection: WatchCollection, name: String, color: String) async throws {
    let store = StashStore.shared
    guard let stored = store.collection(collection.id) else { throw StashError.server("Couldn't find that collection.") }
    let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
    stored.name = trimmed.isEmpty ? collection.name : trimmed
    stored.color = color
    stored.updatedAt = .now
    try store.save()
    LibraryChanges.shared.publish()
  }

  /// Deleting a collection also takes it off its channels and videos.
  @MainActor
  static func deleteCollection(_ collection: WatchCollection) async throws {
    let store = StashStore.shared
    for stored in store.collections() where stored.id == collection.id { store.context.delete(stored) }
    for subscription in store.subscriptions() where subscription.collectionId == collection.id {
      subscription.collectionId = nil
      subscription.updatedAt = .now
    }
    for item in store.items() where item.collectionId == collection.id {
      item.collectionId = nil
      item.touch()
    }
    try store.save()
    LibraryChanges.shared.publish()
  }
}

/// A channel or collection being dragged on All channels. Its own type, so only this app's
/// drop areas take it, never a text field.
struct ArrangeDrag: Codable, Transferable {
  let kind: String
  let id: String

  static var transferRepresentation: some TransferRepresentation {
    CodableRepresentation(contentType: .stashArrange)
  }
}

#if os(macOS)
/// What a drop area on All channels can be given on the Mac: something being arranged, or a link
/// from elsewhere, which is the window's to save. The link itself is read by `LinkHover`.
private struct ArrangeOrLink: Transferable {
  var arrange: ArrangeDrag?

  static var transferRepresentation: some TransferRepresentation {
    DataRepresentation(importedContentType: .stashArrange) { data in
      ArrangeOrLink(arrange: try JSONDecoder().decode(ArrangeDrag.self, from: data))
    }
    DataRepresentation(importedContentType: .url) { _ in ArrangeOrLink() }
    DataRepresentation(importedContentType: .fileURL) { _ in ArrangeOrLink() }
    DataRepresentation(importedContentType: .plainText) { _ in ArrangeOrLink() }
  }
}
#endif

extension View {
  /// A drop area for arranging channels and collections. On the Mac it also passes a dropped
  /// link on to the window, as the drop area underneath never hears about it.
  func arrangeDrop(_ area: String, action: @escaping ([ArrangeDrag]) -> Bool, isTargeted: @escaping (Bool) -> Void) -> some View {
    #if os(macOS)
    dropDestination(for: ArrangeOrLink.self) { items, _ in
      let arranged = items.compactMap(\.arrange)
      return arranged.isEmpty ? LinkHover.isLink && LinkHover.shared.drop() : action(arranged)
    } isTargeted: { isOver in
      LinkHover.shared.track(area, isOver)
      if !isOver || !LinkHover.isLink { isTargeted(isOver) }
    }
    #else
    dropDestination(for: ArrangeDrag.self) { items, _ in action(items) } isTargeted: { isTargeted($0) }
    #endif
  }
}

extension UTType {
  static let stashArrange = UTType(exportedAs: "com.nigeldunckley.stash.arrange")
}

extension Subscription {
  /// The same channel filed in another collection, or in none.
  func filed(in collectionId: String?) -> Subscription {
    Subscription(
      id: id, name: name, type: type, url: url, icon: icon, status: status,
      collectionId: collectionId, hideShortVideos: hideShortVideos, youtubeImported: youtubeImported,
      youtubeManualFollow: youtubeManualFollow, youtubeExcluded: youtubeExcluded, lastFetchedAt: lastFetchedAt
    )
  }
}

extension Color {
  /// A colour from the web's "#RRGGBB" strings, such as a collection's label colour.
  init?(hexString: String) {
    let digits = hexString.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
    guard digits.count == 6, let value = UInt32(digits, radix: 16) else { return nil }
    self.init(hex: value)
  }
}

/// Naming a collection and picking its colour, for a new one or to change one.
struct CollectionSheet: View {
  enum Purpose: Identifiable {
    /// A new collection, with the channel dropped on "New collection" to move into it.
    case new(Subscription?, color: String)
    case edit(WatchCollection)

    var id: String {
      switch self {
      case .new(let channel, _): "new-\(channel?.id ?? "")"
      case .edit(let collection): collection.id
      }
    }
  }

  let purpose: Purpose
  let onSave: (_ name: String, _ color: String) -> Void

  @State private var name: String
  @State private var color: String
  @FocusState private var focused: Bool
  @Environment(\.dismiss) private var dismiss

  init(_ purpose: Purpose, onSave: @escaping (_ name: String, _ color: String) -> Void) {
    self.purpose = purpose
    self.onSave = onSave
    switch purpose {
    case .new(_, let color):
      _name = State(initialValue: "")
      _color = State(initialValue: color)
    case .edit(let collection):
      _name = State(initialValue: collection.name)
      _color = State(initialValue: collection.color)
    }
  }

  private var title: String {
    switch purpose {
    case .new(let channel?, _): "New collection for \(channel.name)"
    case .new: "New collection"
    case .edit: "Change collection"
    }
  }

  private var trimmed: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

  var body: some View {
    VStack(alignment: .leading, spacing: 18) {
      Text(title)
        .font(.ui(17, .semibold, relativeTo: .headline))
        .foregroundStyle(Color.stInk)
        .lineLimit(2)
      TextField("Name, such as Tech", text: $name)
        .textFieldStyle(.roundedBorder)
        .focused($focused)
        .onSubmit(save)
      HStack(spacing: 10) {
        ForEach(Watch.collectionColors, id: \.self) { hex in
          Button { color = hex } label: {
            Circle()
              .fill(Color(hexString: hex) ?? .stMuted)
              .frame(width: 22, height: 22)
              .padding(3)
              .overlay(Circle().strokeBorder(color == hex ? Color.stInk : .clear, lineWidth: 1.5))
          }
          .buttonStyle(.plain)
          .accessibilityLabel("Colour \(hex)")
          .accessibilityAddTraits(color == hex ? .isSelected : [])
        }
      }
      HStack {
        Spacer()
        Button("Cancel") { dismiss() }
          .keyboardShortcut(.cancelAction)
        Button("Save", action: save)
          .keyboardShortcut(.defaultAction)
          .disabled(trimmed.isEmpty)
      }
    }
    .padding(24)
    .frame(minWidth: 340)
    .onAppear { focused = true }
    #if os(iOS)
    .presentationDetents([.height(260)])
    #endif
  }

  private func save() {
    guard !trimmed.isEmpty else { return }
    onSave(trimmed, color)
    dismiss()
  }
}
