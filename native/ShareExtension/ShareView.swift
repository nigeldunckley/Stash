import SwiftUI

/// What the Share sheet shows: a card for the link (picture, title, site and length), where
/// it goes, an optional Watch collection and note, and a glass Save button. Once saved it
/// shows a tick and closes itself.
struct ShareView: View {
  enum Phase: Equatable {
    case loading
    case ready(url: String, isVideo: Bool)
    case saved(isVideo: Bool)
    case failed(String)
  }

  let phase: Phase
  let summary: PageSummary?
  let collections: [ShareCollections.Entry]
  @Binding var collection: String?
  @Binding var note: String
  let onSave: () -> Void
  let onCancel: () -> Void

  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      header
      switch phase {
      case .loading:
        ProgressView().frame(maxWidth: .infinity, minHeight: 80)
      case let .ready(url, isVideo):
        card(url: url, isVideo: isVideo)
        destination(isVideo: isVideo)
        TextField("Add a note", text: $note, axis: .vertical)
          .textFieldStyle(.plain)
          .lineLimit(1...4)
          .padding(.horizontal, 12)
          .padding(.vertical, 10)
          .background(ShareColors.sunken, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
          .foregroundStyle(ShareColors.ink)
        Button(action: onSave) {
          Text("Save")
            .font(.system(size: 15, weight: .semibold))
            .frame(maxWidth: .infinity)
            .padding(.vertical, 6)
        }
        .buttonStyle(.glassProminent)
        .tint(ShareColors.accent)
        .controlSize(.large)
        .keyboardShortcut(.defaultAction)
      case let .saved(isVideo):
        VStack(spacing: 10) {
          Image(systemName: "checkmark.circle.fill")
            .font(.system(size: 44, weight: .semibold))
            .foregroundStyle(ShareColors.accent)
            .symbolEffect(.bounce, options: .nonRepeating)
          Text(isVideo ? "Saved to Watch" : "Saved to Read")
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(ShareColors.ink)
          Text("Stash fills it in next time it's open.")
            .font(.system(size: 12))
            .foregroundStyle(ShareColors.muted)
        }
        .frame(maxWidth: .infinity, minHeight: 150)
        .transition(.scale(scale: 0.9).combined(with: .opacity))
      case let .failed(message):
        Text(message)
          .font(.system(size: 13))
          .foregroundStyle(ShareColors.muted)
        Button("Close", action: onCancel).buttonStyle(.plain).foregroundStyle(ShareColors.accentText)
      }
    }
    .padding(20)
    .frame(minWidth: 320, idealWidth: 360, maxWidth: 480, alignment: .top)
    #if os(iOS)
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    #endif
    .background(ShareColors.page)
    .animation(.smooth(duration: 0.3), value: phase)
    .animation(.smooth(duration: 0.3), value: summary)
  }

  private var header: some View {
    HStack(alignment: .firstTextBaseline) {
      Text(heading)
        .font(.system(size: 17, weight: .semibold))
        .foregroundStyle(ShareColors.ink)
      Spacer()
      if case .ready = phase {
        Button("Cancel", action: onCancel)
          .buttonStyle(.plain)
          .foregroundStyle(ShareColors.muted)
          .keyboardShortcut(.cancelAction)
      }
    }
  }

  private var heading: String {
    switch phase {
    case .loading, .ready: "Save to Stash"
    case .saved: "Saved"
    case .failed: "Couldn't save"
    }
  }

  private func card(url: String, isVideo: Bool) -> some View {
    HStack(alignment: .top, spacing: 12) {
      thumbnail(isVideo: isVideo)
      VStack(alignment: .leading, spacing: 4) {
        Text(summary?.title ?? url)
          .font(.system(size: 15, weight: .semibold, design: .serif))
          .foregroundStyle(ShareColors.ink)
          .lineLimit(3)
          .fixedSize(horizontal: false, vertical: true)
          .redacted(reason: summary == nil ? .placeholder : [])
        Text(detail(url: url, isVideo: isVideo))
          .font(.system(size: 12))
          .foregroundStyle(ShareColors.muted)
          .lineLimit(1)
      }
      Spacer(minLength: 0)
    }
    .padding(10)
    .background(ShareColors.sunken.opacity(0.6), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
  }

  private func detail(url: String, isVideo: Bool) -> String {
    let site = summary?.site ?? URL(string: url).flatMap(PageSummary.host) ?? ""
    if isVideo { return site.isEmpty ? "Video" : "\(site) · Video" }
    guard let minutes = summary?.minutes else { return site }
    return "\(site) · \(minutes) min read"
  }

  private func thumbnail(isVideo: Bool) -> some View {
    let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
    return ZStack {
      shape.fill(ShareColors.sunken)
      if let image = summary?.image {
        AsyncImage(url: image) { picture in
          picture.resizable().scaledToFill()
        } placeholder: {
          Color.clear
        }
      } else {
        Image(systemName: isVideo ? "play.rectangle" : "doc.text")
          .font(.system(size: 22))
          .foregroundStyle(ShareColors.muted)
      }
    }
    .frame(width: isVideo ? 112 : 76, height: isVideo ? 63 : 76)
    .clipShape(shape)
  }

  private func destination(isVideo: Bool) -> some View {
    HStack(spacing: 8) {
      Label(isVideo ? "Watch" : "Read", systemImage: isVideo ? "play.rectangle" : "book")
        .font(.system(size: 13, weight: .medium))
        .foregroundStyle(ShareColors.ink)
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .glassEffect(.regular, in: .capsule)
        .accessibilityLabel(isVideo ? "Goes to Watch" : "Goes to Read")
      if isVideo, !collections.isEmpty {
        Menu {
          Picker("Collection", selection: $collection) {
            Text("No collection").tag(String?.none)
            ForEach(collections) { entry in
              Text(entry.name).tag(Optional(entry.id))
            }
          }
          .pickerStyle(.inline)
        } label: {
          HStack(spacing: 6) {
            Circle().fill(Color(hex: selected?.color)).frame(width: 8, height: 8)
              .opacity(selected == nil ? 0 : 1)
            Text(selected?.name ?? "Collection")
            Image(systemName: "chevron.up.chevron.down").font(.system(size: 10, weight: .semibold))
          }
          .font(.system(size: 13, weight: .medium))
          .foregroundStyle(ShareColors.ink)
          .padding(.horizontal, 12)
          .padding(.vertical, 7)
          .glassEffect(.regular.interactive(), in: .capsule)
        }
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
      }
      Spacer(minLength: 0)
    }
  }

  private var selected: ShareCollections.Entry? {
    collections.first { $0.id == collection }
  }
}

/// Stash's colours (Theme.swift), for the extension, which doesn't share the app's code.
enum ShareColors {
  static let page = Color(light: 0xFFFFFF, dark: 0x09090B)
  static let sunken = Color(light: 0xF4F4F5, dark: 0x18181B)
  static let ink = Color(light: 0x09090B, dark: 0xFAFAFA)
  static let muted = Color(light: 0x71717A, dark: 0xA1A1AA)
  static let accent = Color(light: 0xFF4F00, dark: 0xFF5A14)
  static let accentText = Color(light: 0xC23A00, dark: 0xFF8A50)
  static let onAccent = Color(light: 0x09090B, dark: 0x09090B)
}

extension Color {
  /// A collection's "#RRGGBB" colour, grey when it can't be read.
  init(hex: String?) {
    let value = hex.flatMap { UInt32($0.trimmingCharacters(in: CharacterSet(charactersIn: "#")), radix: 16) } ?? 0x8B8D98
    self.init(light: value, dark: value)
  }

  init(light: UInt32, dark: UInt32) {
    #if os(iOS)
    self.init(uiColor: UIColor { $0.userInterfaceStyle == .dark ? UIColor(rgb: dark) : UIColor(rgb: light) })
    #else
    self.init(nsColor: NSColor(name: nil) { $0.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? NSColor(rgb: dark) : NSColor(rgb: light) })
    #endif
  }
}

#if os(iOS)
extension UIColor {
  convenience init(rgb: UInt32) {
    self.init(red: CGFloat((rgb >> 16) & 0xFF) / 255, green: CGFloat((rgb >> 8) & 0xFF) / 255, blue: CGFloat(rgb & 0xFF) / 255, alpha: 1)
  }
}
#else
extension NSColor {
  convenience init(rgb: UInt32) {
    self.init(srgbRed: CGFloat((rgb >> 16) & 0xFF) / 255, green: CGFloat((rgb >> 8) & 0xFF) / 255, blue: CGFloat(rgb & 0xFF) / 255, alpha: 1)
  }
}
#endif
