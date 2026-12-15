import SwiftUI

/// The reader's colours. The web reader draws the page; the app matches the space around it.
enum ReaderTheme: String, CaseIterable, Identifiable {
  case system, paper, sepia, night, black

  var id: Self { self }

  var title: String {
    switch self {
    case .system: return "Auto"
    case .paper: return "Paper"
    case .sepia: return "Sepia"
    case .night: return "Night"
    case .black: return "True Black"
    }
  }

  /// The theme's name in the web reader.
  var webTheme: String {
    switch self {
    case .system: return "System"
    case .paper: return "Light"
    case .sepia: return "Sepia"
    case .night: return "Dark"
    case .black: return "Black"
    }
  }

  /// The page colour, matching the web reader's; Auto follows the app.
  var background: Color? {
    switch self {
    case .system: return nil
    case .paper: return Color(red: 1, green: 1, blue: 1)
    case .sepia: return Color(red: 0xFD / 255, green: 0xF6 / 255, blue: 0xE3 / 255)
    case .night: return Color(red: 0x11 / 255, green: 0x11 / 255, blue: 0x13 / 255)
    case .black: return Color.black
    }
  }

  var ink: Color {
    switch self {
    case .system: return Color.stInk
    case .paper: return Color(red: 0x27 / 255, green: 0x27 / 255, blue: 0x2A / 255)
    case .sepia: return Color(red: 0x5F / 255, green: 0x4B / 255, blue: 0x32 / 255)
    case .night: return Color(red: 0xD4 / 255, green: 0xD4 / 255, blue: 0xD8 / 255)
    case .black: return Color(red: 0xE4 / 255, green: 0xE4 / 255, blue: 0xE7 / 255)
    }
  }

  /// Light or dark around a fixed theme, so bars and controls stay readable on it.
  var colorScheme: ColorScheme? {
    switch self {
    case .system: return nil
    case .paper, .sepia: return .light
    case .night, .black: return .dark
    }
  }
}

/// How tightly lines sit, as the web reader's percentage.
enum ReaderSpacing: Int, CaseIterable, Identifiable {
  case compact = 140, standard = 160, loose = 185
  var id: Self { self }
  var title: String {
    switch self {
    case .compact: return "Compact"
    case .standard: return "Standard"
    case .loose: return "Loose"
    }
  }
  var symbol: String {
    switch self {
    case .compact: return "text.alignleft"
    case .standard: return "text.justify.left"
    case .loose: return "line.3.horizontal"
    }
  }
}

/// The reader's Appearance button: a popover on Mac and iPad, a half-height sheet over the
/// article on iPhone, so each change shows on the page as you make it.
struct ReaderTextButton: View {
  var verticalLabel = false
  @State private var showing = false

  var body: some View {
    Button { showing.toggle() } label: {
      if verticalLabel {
        VStack(spacing: 4) {
          Image(systemName: "textformat.size").font(.ui(19))
          Text("Text").font(.ui(11))
        }
        .frame(minWidth: 52, minHeight: 48)
      } else {
        Label("Appearance", systemImage: "textformat.size")
      }
    }
    .help("Reading appearance")
    #if os(iOS)
    .modifier(AppearancePresentation(showing: $showing))
    #else
    .popover(isPresented: $showing, arrowEdge: .bottom) {
      ReaderAppearancePanel().frame(width: 320)
    }
    #endif
  }
}

#if os(iOS)
private struct AppearancePresentation: ViewModifier {
  @Binding var showing: Bool

  func body(content: Content) -> some View {
    if UIDevice.current.userInterfaceIdiom == .phone {
      content.sheet(isPresented: $showing) {
        ReaderAppearancePanel(onDone: { showing = false })
          .presentationDetents([.height(470), .large])
          .presentationBackgroundInteraction(.enabled(upThrough: .height(470)))
      }
    } else {
      content.popover(isPresented: $showing) {
        ReaderAppearancePanel().frame(width: 340)
      }
    }
  }
}
#endif

/// Theme, font, size, spacing, width and justification. Every change goes straight to the page.
struct ReaderAppearancePanel: View {
  var onDone: (() -> Void)?
  @AppStorage("readerTheme") private var theme = ReaderTheme.system.rawValue
  @AppStorage("readerFontSize") private var size = 20
  @AppStorage("readerFont") private var font = "Newsreader"
  @AppStorage("readerWidth") private var width = 640
  @AppStorage("readerLineHeight") private var lineHeight = ReaderSpacing.standard.rawValue
  @AppStorage("readerJustify") private var justify = false
  @AppStorage("readerNightInDark") private var nightInDark = true

  static let fonts = ["Newsreader", "Literata", "Geist"]

  var body: some View {
    VStack(alignment: .leading, spacing: 20) {
      HStack {
        Text("Appearance").font(.ui(17, .semibold)).foregroundStyle(.primary)
        Spacer()
        if let onDone {
          Button(role: .close, action: onDone)
        }
      }

      themes

      section("Font") {
        Picker("Font", selection: $font) {
          ForEach(Self.fonts, id: \.self) { name in
            Text(name).tag(name)
          }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
      }

      section("Size") {
        HStack(spacing: 12) {
          stepButton("textformat.size.smaller", "Smaller text", enabled: size > 12) { size = max(12, size - 2) }
          Slider(value: Binding(get: { Double(size) }, set: { size = Int($0) }), in: 12...40, step: 2)
            .tint(Color.stAccent)
            .accessibilityLabel("Text size")
            .accessibilityValue("\(size) points")
          stepButton("textformat.size.larger", "Larger text", enabled: size < 40) { size = min(40, size + 2) }
        }
      }

      section("Spacing") {
        Picker("Line spacing", selection: $lineHeight) {
          ForEach(ReaderSpacing.allCases) { Text($0.title).tag($0.rawValue) }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
      }

      section("Width") {
        Picker("Line width", selection: $width) {
          Text("Narrow").tag(560)
          Text("Standard").tag(640)
          Text("Wide").tag(720)
        }
        .pickerStyle(.segmented)
        .labelsHidden()
      }

      VStack(spacing: 10) {
        Toggle("Justify text", isOn: $justify)
        Toggle("Paper and Sepia turn to Night in dark mode", isOn: $nightInDark)
      }
      .font(.ui(14))
      .tint(Color.stAccent)
    }
    .padding(20)
  }

  private var themes: some View {
    HStack(spacing: 10) {
      ForEach(ReaderTheme.allCases) { option in
        let selected = theme == option.rawValue
        Button { theme = option.rawValue } label: {
          VStack(spacing: 6) {
            Text("Aa")
              .font(.reading(18, .medium, relativeTo: .body))
              .foregroundStyle(option.ink)
              .frame(maxWidth: .infinity, minHeight: 46)
              .background {
                if let background = option.background {
                  RoundedRectangle(cornerRadius: 10, style: .continuous).fill(background)
                } else {
                  // Auto: half light, half dark.
                  RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(LinearGradient(stops: [
                      .init(color: .white, location: 0.5), .init(color: Color(white: 0.07), location: 0.5),
                    ], startPoint: .topLeading, endPoint: .bottomTrailing))
                }
              }
              .overlay {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                  .strokeBorder(selected ? Color.stAccent : Color.stLine, lineWidth: selected ? 2 : 1)
              }
            Text(option.title)
              .font(.ui(11, selected ? .semibold : .regular))
              .foregroundStyle(selected ? .primary : .secondary)
              .lineLimit(1)
              .minimumScaleFactor(0.8)
          }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(option.title) theme")
        .accessibilityAddTraits(selected ? .isSelected : [])
      }
    }
  }

  private func section<Content: View>(_ title: String, @ViewBuilder _ content: () -> Content) -> some View {
    VStack(alignment: .leading, spacing: 8) {
      Text(title).font(.ui(12, .medium)).foregroundStyle(.secondary)
      content()
    }
  }

  private func stepButton(_ symbol: String, _ label: String, enabled: Bool, _ action: @escaping () -> Void) -> some View {
    Button(action: action) {
      Image(systemName: symbol).frame(width: 28, height: 28)
    }
    .buttonStyle(.borderless)
    .disabled(!enabled)
    .accessibilityLabel(label)
  }
}
