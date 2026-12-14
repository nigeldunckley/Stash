import SwiftUI

/// What the Share sheet shows: where the link went (Saved, or Watch for a video), with an
/// optional note, then it closes.
struct ShareView: View {
  enum Phase: Equatable {
    case loading
    case ready(url: String, isVideo: Bool)
    case saved(isVideo: Bool)
    case failed(String)
  }

  let phase: Phase
  @Binding var note: String
  let onSave: () -> Void
  let onCancel: () -> Void

  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      HStack(alignment: .firstTextBaseline) {
        Text(heading)
          .font(.system(size: 17, weight: .semibold))
          .foregroundStyle(ShareColors.ink)
        Spacer()
        if case .ready = phase {
          Button("Cancel", action: onCancel)
            .buttonStyle(.plain)
            .foregroundStyle(ShareColors.muted)
        }
      }
      switch phase {
      case .loading:
        ProgressView().frame(maxWidth: .infinity)
      case let .ready(url, _):
        Text(url)
          .font(.system(size: 12, design: .monospaced))
          .foregroundStyle(ShareColors.muted)
          .lineLimit(2)
          .truncationMode(.middle)
        TextField("Add a note (optional)", text: $note, axis: .vertical)
          .textFieldStyle(.plain)
          .lineLimit(1...4)
          .padding(10)
          .background(ShareColors.sunken, in: RoundedRectangle(cornerRadius: 8))
          .foregroundStyle(ShareColors.ink)
        Button(action: onSave) {
          Text("Save to Stash")
            .font(.system(size: 15, weight: .semibold))
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
            .background(ShareColors.accent, in: RoundedRectangle(cornerRadius: 10))
            .foregroundStyle(ShareColors.onAccent)
        }
        .buttonStyle(.plain)
        .keyboardShortcut(.defaultAction)
      case let .saved(isVideo):
        Label(isVideo ? "Saved to Watch" : "Saved to Saved", systemImage: "checkmark.circle.fill")
          .font(.system(size: 15, weight: .medium))
          .foregroundStyle(ShareColors.ink)
          .labelStyle(.titleAndIcon)
          .symbolRenderingMode(.multicolor)
        Text("It's filled in next time Stash is open.")
          .font(.system(size: 12))
          .foregroundStyle(ShareColors.muted)
      case let .failed(message):
        Text(message)
          .font(.system(size: 13))
          .foregroundStyle(ShareColors.muted)
        Button("Close", action: onCancel).buttonStyle(.plain).foregroundStyle(ShareColors.accentText)
      }
    }
    .padding(20)
    .frame(minWidth: 320, maxWidth: 480)
    .background(ShareColors.page)
  }

  private var heading: String {
    switch phase {
    case .loading: "Stash"
    case let .ready(_, isVideo): isVideo ? "Save video to Watch" : "Save to Stash"
    case .saved: "Saved"
    case .failed: "Couldn't save"
    }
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
