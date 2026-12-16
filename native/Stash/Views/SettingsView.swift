import SwiftUI
import UniformTypeIdentifiers

struct SettingsView: View {
  @Environment(EditionModel.self) private var edition
  @AppStorage("readerFontSize") private var fontSize = 20
  @AppStorage("readerFont") private var fontFamily = "Newsreader"
  @AppStorage("readerTheme") private var readerTheme = ReaderTheme.system.rawValue
  @AppStorage("readerLineHeight") private var lineHeight = ReaderSpacing.standard.rawValue
  @AppStorage("readerWidth") private var lineWidth = 640
  @AppStorage("readerJustify") private var justify = false
  @AppStorage("readerNightInDark") private var nightInDark = true
  @AppStorage("sounds") private var sounds = false
  @AppStorage("watchOnLeave") private var onLeave = "mini"
  @AppStorage("watchOnSwitch") private var onSwitch = "float"
  @AppStorage("watchOnFinish") private var onFinish = "ask"
  #if os(iOS)
  @AppStorage("mobileAppearance") private var mobileAppearance = "system"
  #endif
  /// Kept with your account (watch.hideShorts), so the server leaves Shorts out everywhere.
  @State private var hideShorts = true
  @State private var shortsLoaded = false
  @Environment(\.openURL) private var openURL
  @State private var importingOPML = false
  @State private var exportingOPML = false
  @State private var opmlDocument = OPMLDocument(text: "")
  @State private var opmlMessage: String?
  @AppStorage(Notifier.editionKey) private var notifyEdition = false
  @AppStorage(Notifier.videosKey) private var notifyVideos = false
  @State private var notifyMessage: String?
  #if os(macOS)
  @State private var opensAtLogin = LoginItem.isOn
  @State private var loginMessage: String?
  #endif
  #if os(macOS)
  @State private var browserConnections = ChromeConnection.connections
  @State private var chromeMessage: String?
  #endif

  var body: some View {
    #if os(macOS)
    TabView {
      Tab("General", systemImage: "gearshape") { pane { general } }
      Tab("Reading", systemImage: "textformat.size") { pane { readingPane } }
      Tab("Watch", systemImage: "play.rectangle") { pane { watchPane } }
      Tab("Feeds", systemImage: "dot.radiowaves.up.forward") { pane { feedsPane } }
      Tab("The Edition", systemImage: "newspaper") { pane { editionPane } }
      Tab("Notifications", systemImage: "bell.badge") { pane { notificationsPane } }
    }
    .frame(width: 560)
    .task { await loadShorts() }
    #else
    Form {
      general
      readingPane
      watchPane
      feedsPane
      editionPane
      notificationsPane
    }
    .formStyle(.grouped)
    .navigationTitle("Settings")
    .navigationBarTitleDisplayMode(.inline)
    .task { await loadShorts() }
    #endif
  }

  #if os(macOS)
  /// One pane of the Settings window: a grouped form that sizes to its contents.
  private func pane<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
    Form { content() }
      .formStyle(.grouped)
      .scrollContentBackground(.hidden)
      .frame(minHeight: 320, idealHeight: 520)
  }
  #endif

  private func loadShorts() async {
    guard let fields = try? await Personalization.fields() else { return }
    hideShorts = (fields["watch"] as? [String: Any])?["hideShorts"] as? Bool != false
    shortsLoaded = true
  }

  // MARK: Panes

  @ViewBuilder
  private var general: some View {
    SettingsGroup("Library") {
      SettingsRow("Kept", divider: StashStore.shared.syncProblem != nil) {
        value(StashStore.shared.syncsWithICloud ? "On this device and in iCloud" : "On this device only")
      }
      if let problem = StashStore.shared.syncProblem {
        SettingsRow("iCloud", divider: false) { value(problem) }
      }
    }

    BackupSettings()

    SettingsGroup("This device", footer: "A soft paper slip when you save and a drawer closing when you archive.") {
      #if os(iOS)
      SettingsRow("Appearance") {
        Picker("Appearance", selection: $mobileAppearance) {
          Text("System").tag("system")
          Text("Light").tag("light")
          Text("Dark").tag("dark")
        }
        .settingsPicker()
      }
      #endif
      SettingsRow("Sounds", divider: false) {
        Toggle("Sounds", isOn: $sounds)
          .labelsHidden()
          .toggleStyle(.switch)
          .tint(Color.stAccent)
          .controlSize(.small)
      }
    }

    #if os(macOS)
    SettingsGroup(
      "On this Mac",
      footer: loginMessage ?? "Stash keeps fetching feeds and sending notifications after you close its window. It stops when you quit it (⌘Q). Opening at login starts it hidden."
    ) {
      SettingsRow("Open Stash at login", divider: false) {
        Toggle("Open Stash at login", isOn: $opensAtLogin)
          .labelsHidden()
          .toggleStyle(.switch)
          .tint(Color.stAccent)
          .controlSize(.small)
      }
    }
    .onChange(of: opensAtLogin) { _, on in
      guard on != LoginItem.isOn else { return }
      loginMessage = LoginItem.set(on)
      opensAtLogin = LoginItem.isOn
    }
    #endif

    SettingsGroup("About") {
      SettingsRow("Version", divider: false) { value(Self.version) }
    }
  }

  @ViewBuilder
  private var readingPane: some View {
    SettingsGroup("Reading", footer: "The same as the reader's Appearance panel. With Night in dark mode on, Paper and Sepia switch to Night when your Mac or iPhone is dark.") {
      SettingsRow("Theme") {
        Picker("Theme", selection: $readerTheme) {
          ForEach(ReaderTheme.allCases) { Text($0.title).tag($0.rawValue) }
        }
        .settingsPicker()
      }
      SettingsRow("Font") {
        Picker("Font", selection: $fontFamily) {
          ForEach(ReaderAppearancePanel.fonts, id: \.self) { Text($0).tag($0) }
        }
        .settingsPicker()
      }
      SettingsRow("Text size") {
        Stepper("\(fontSize) pt", value: $fontSize, in: 12...40, step: 2)
          .font(.ui(13))
          .monospacedDigit()
      }
      SettingsRow("Line spacing") {
        Picker("Line spacing", selection: $lineHeight) {
          ForEach(ReaderSpacing.allCases) { Text($0.title).tag($0.rawValue) }
        }
        .settingsPicker()
      }
      SettingsRow("Line width") {
        Picker("Line width", selection: $lineWidth) {
          Text("Narrow").tag(560)
          Text("Standard").tag(640)
          Text("Wide").tag(720)
        }
        .settingsPicker()
      }
      SettingsRow("Justify text", divider: false) {
        Toggle("Justify text", isOn: $justify)
          .labelsHidden()
          .toggleStyle(.switch)
          .tint(Color.stAccent)
          .controlSize(.small)
      }
      SettingsRow("Night in dark mode", divider: false) {
        Toggle("Night in dark mode", isOn: $nightInDark)
          .labelsHidden()
          .toggleStyle(.switch)
          .tint(Color.stAccent)
          .controlSize(.small)
      }
    }

    SettingsGroup("Listen", footer: "Listen reads articles with the best voice on this device. Premium and Enhanced voices sound much more natural: download them in System Settings › Accessibility › \(Self.spokenContent).") {
      SettingsRow("Voices", divider: false) {
        Button("Get more voices…") { openVoiceSettings() }.buttonStyle(.text)
      }
    }
  }

  @ViewBuilder
  private var watchPane: some View {
    SettingsGroup(
      "Watch",
      footer: "Shorts from the channels you follow stay out of Watch, Home and their counts. Shorts you save yourself still show. A Short is a vertical video of three minutes or less."
    ) {
      SettingsRow("Hide Shorts", divider: false) {
        Toggle("Hide Shorts", isOn: Binding(get: { hideShorts }, set: { setHideShorts($0) }))
          .labelsHidden()
          .toggleStyle(.switch)
          .tint(Color.stAccent)
          .controlSize(.small)
      }
    }
    .disabled(!shortsLoaded)

    SettingsGroup("Watch: when you leave a playing video") {
      SettingsChoice("Keep playing in the mini player", detail: "It keeps playing on screen until you close it.", value: "mini", selection: $onLeave)
      SettingsChoice("Pause", detail: "Your place is saved for next time.", value: "pause", selection: $onLeave, divider: false)
    }

    SettingsGroup("Watch: when you finish a saved video") {
      SettingsChoice("Ask me", detail: "A note offers to archive it, with Undo.", value: "ask", selection: $onFinish)
      SettingsChoice("Archive it", detail: "It moves to the archive by itself, with Undo.", value: "archive", selection: $onFinish)
      SettingsChoice("Keep it in Saved", detail: "Nothing moves; it shows as watched.", value: "keep", selection: $onFinish, divider: false)
    }

    #if os(macOS)
    SettingsGroup("Watch: when you switch to another app") {
      SettingsChoice("Float the video on top", detail: "It pops out by itself and comes back when you return.", value: "float", selection: $onSwitch)
      SettingsChoice("Only when I ask", detail: "Use ⌥⌘P or the float button on the video.", value: "ask", selection: $onSwitch)
      SettingsChoice("Keep playing sound only", detail: "Good for talks and podcasts.", value: "sound", selection: $onSwitch, divider: false)
    }
    #endif

    YouTubeConnectionView(inSettings: true)
  }

  @ViewBuilder
  private var feedsPane: some View {
    SettingsGroup("Feeds", footer: opmlMessage ?? "Feeds are checked on this device: when Stash opens, every 5 minutes on the Mac, and in the background on iPhone and iPad.") {
      SettingsRow("Import from another reader") {
        Button("Import OPML…") { importingOPML = true }.buttonStyle(.text)
      }
      SettingsRow("Export your feeds", divider: false) {
        Button("Export OPML…") {
          opmlDocument = OPMLDocument(text: Feeds.exportOPML())
          exportingOPML = true
        }
        .buttonStyle(.text)
      }
    }
    .fileImporter(isPresented: $importingOPML, allowedContentTypes: OPMLDocument.readableContentTypes) { result in
      importOPML(result)
    }
    .fileExporter(isPresented: $exportingOPML, document: opmlDocument, contentType: .opml, defaultFilename: "Stash feeds.opml") { result in
      if case .failure = result { opmlMessage = "Couldn't export your feeds." }
    }

    #if os(macOS)
    SettingsGroup(
      "Browsers",
      footer: chromeMessage ?? "Add the Stash extension to Chrome, Helium or another Chromium-based browser (see the README), then connect that browser here once. Until then, it saves the address only."
    ) {
      ForEach(browserConnections) { connection in
        SettingsRow(connection.name) {
          HStack(spacing: 12) {
            value("Connected")
            Button("Disconnect") {
              ChromeConnection.disconnect(connection)
              browserConnections = ChromeConnection.connections
              chromeMessage = "\(connection.name) is disconnected."
            }
            .buttonStyle(.text)
          }
        }
      }
      SettingsRow(browserConnections.isEmpty ? "Save pages from your browser" : "Another browser", divider: false) {
        Menu("Connect…") {
          ForEach(ChromeConnection.unconnectedBrowsers) { browser in
            Button(browser.name) { connectBrowser(browser) }
          }
          Divider()
          Button("Other browser…") { connectBrowser(nil) }
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
      }
    }
    #endif

  }

  @ViewBuilder
  private var editionPane: some View {
    SettingsGroup(
      "The Edition",
      footer: "A weekly issue of what you missed. It shows in the sidebar while it's out, until you mark it read."
    ) {
      SettingsRow("New issue on") {
        Picker("New issue on", selection: setting("day", edition.state?.day ?? 6)) {
          ForEach(0..<7) { Text(EditionSchedule.dayNames[$0]).tag($0) }
        }
        .settingsPicker()
      }
      SettingsRow("At") {
        Picker("At", selection: setting("hour", edition.state?.hour ?? 7)) {
          ForEach(5..<13) { Text(String(format: "%02d:00", $0)).tag($0) }
        }
        .settingsPicker()
      }
      SettingsRow("Show it on Home") {
        Toggle("Show it on Home", isOn: setting("showOnHome", edition.state?.showOnHome ?? true))
          .labelsHidden()
          .toggleStyle(.switch)
          .tint(Color.stAccent)
          .controlSize(.small)
      }
      SettingsRow("Up next on Home", divider: false) {
        Picker("Up next on Home", selection: setting("upNext", edition.state?.upNext ?? 5)) {
          ForEach(3...5, id: \.self) { Text("\($0) saves").tag($0) }
        }
        .settingsPicker()
      }
    }
    .disabled(edition.state == nil)

  }

  @ViewBuilder
  private var notificationsPane: some View {
    SettingsGroup(
      "Notifications",
      footer: notifyMessage ?? "Only on this device. The Edition arrives on the day and hour above. New videos are announced when a feed run finds them: on the Mac while Stash is open, on iPhone and iPad whenever iOS lets it fetch in the background."
    ) {
      SettingsRow("The Edition is out") {
        Toggle("The Edition is out", isOn: $notifyEdition)
          .labelsHidden()
          .toggleStyle(.switch)
          .tint(Color.stAccent)
          .controlSize(.small)
      }
      SettingsRow("New videos", divider: false) {
        Toggle("New videos", isOn: $notifyVideos)
          .labelsHidden()
          .toggleStyle(.switch)
          .tint(Color.stAccent)
          .controlSize(.small)
      }
    }
    .onChange(of: notifyEdition) { _, on in turnedOn(on, key: Notifier.editionKey) }
    .onChange(of: notifyVideos) { _, on in turnedOn(on, key: Notifier.videosKey) }

  }

  private static var spokenContent: String {
    #if os(macOS)
    "Spoken Content › System voice › Manage Voices"
    #else
    "Spoken Content › Voices"
    #endif
  }

  private func openVoiceSettings() {
    #if os(macOS)
    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.universalaccess?SpokenContent") { openURL(url) }
    #else
    if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
    #endif
  }

  #if os(macOS)
  private func connectBrowser(_ browser: ChromeConnection.Browser?) {
    chromeMessage = ChromeConnection.connect(browser)
    browserConnections = ChromeConnection.connections
  }
  #endif

  private func importOPML(_ result: Result<URL, Error>) {
    guard case let .success(url) = result else { return }
    let access = url.startAccessingSecurityScopedResource()
    defer { if access { url.stopAccessingSecurityScopedResource() } }
    guard let data = try? Data(contentsOf: url) else { opmlMessage = "Couldn't read that file."; return }
    Task {
      do {
        let count = try await Feeds.importOPML(data)
        opmlMessage = count == 0 ? "You already follow every feed in that file." : "Following \(count) new \(count == 1 ? "feed" : "feeds"). Their posts arrive in Feeds as they're fetched."
      } catch {
        opmlMessage = error.localizedDescription
      }
    }
  }

  /// Asks for permission the first time one is turned on, and turns it back off if that's refused.
  private func turnedOn(_ on: Bool, key: String) {
    notifyMessage = nil
    Task {
      if on, !(await Notifier.shared.authorize()) {
        if key == Notifier.editionKey { notifyEdition = false } else { notifyVideos = false }
        notifyMessage = "Turn on notifications for Stash in System Settings to get these."
      }
      if key == Notifier.editionKey, let state = edition.state {
        await Notifier.shared.syncEdition(day: state.day, hour: state.hour)
      }
    }
  }

  private func value(_ text: String) -> some View {
    Text(text)
      .font(.ui(13))
      .foregroundStyle(Color.stMuted)
      .lineLimit(1)
      .truncationMode(.middle)
      .textSelection(.enabled)
  }

  /// A setting kept with The Edition on your account, shared with the web app.
  private func setting<Value>(_ key: String, _ value: Value) -> Binding<Value> {
    Binding(get: { value }, set: { newValue in Task { await edition.set(key, newValue) } })
  }

  /// Saves the switch with your account, keeping Watch's other settings, then refreshes the lists.
  private func setHideShorts(_ value: Bool) {
    let previous = hideShorts
    hideShorts = value
    Task {
      do {
        try await Personalization.update("watch") { current in
          var watch = current as? [String: Any] ?? [:]
          watch["hideShorts"] = value
          return watch
        }
        LibraryChanges.shared.publish()
      } catch {
        hideShorts = previous
      }
    }
  }

  private static var version: String {
    let info = Bundle.main.infoDictionary
    let version = info?["CFBundleShortVersionString"] as? String ?? "1.0"
    let build = info?["CFBundleVersion"] as? String ?? "1"
    return "\(version) (\(build))"
  }
}

/// A group of settings: a section of a grouped form, with a footer that explains it.
struct SettingsGroup<Content: View>: View {
  let title: String
  var footer: String?
  @ViewBuilder var content: () -> Content

  init(_ title: String, footer: String? = nil, @ViewBuilder content: @escaping () -> Content) {
    self.title = title
    self.footer = footer
    self.content = content
  }

  var body: some View {
    Section {
      content()
    } header: {
      Text(title)
    } footer: {
      if let footer {
        Text(footer)
          .font(.ui(12, relativeTo: .footnote))
          .foregroundStyle(.secondary)
          .fixedSize(horizontal: false, vertical: true)
      }
    }
  }
}

/// One setting: its name on the left, its control on the right.
struct SettingsRow<Control: View>: View {
  let label: String
  @ViewBuilder var control: () -> Control

  /// `divider` is kept for callers; the form draws its own separators.
  init(_ label: String, divider: Bool = true, @ViewBuilder control: @escaping () -> Control) {
    self.label = label
    self.control = control
  }

  var body: some View {
    LabeledContent(label) { control() }
  }
}

/// One of a group's choices, with a line saying what it does and a checkmark when chosen.
struct SettingsChoice: View {
  let title: String
  let detail: String
  let value: String
  @Binding var selection: String

  init(_ title: String, detail: String, value: String, selection: Binding<String>, divider: Bool = true) {
    self.title = title
    self.detail = detail
    self.value = value
    self._selection = selection
  }

  var body: some View {
    Button { selection = value } label: {
      HStack(alignment: .firstTextBaseline, spacing: 12) {
        VStack(alignment: .leading, spacing: 2) {
          Text(title).foregroundStyle(.primary)
          Text(detail).font(.ui(12, relativeTo: .footnote)).foregroundStyle(.secondary)
        }
        Spacer(minLength: 0)
        Image(systemName: "checkmark")
          .font(.body.weight(.semibold))
          .foregroundStyle(Color.stAccent)
          .opacity(selection == value ? 1 : 0)
      }
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityAddTraits(selection == value ? .isSelected : [])
  }
}

private extension View {
  /// A picker that shows its choice as a quiet menu.
  func settingsPicker() -> some View {
    labelsHidden()
      .pickerStyle(.menu)
      .tint(Color.stInk2)
      .fixedSize()
  }
}

extension UTType {
  /// OPML subscription lists. Files without a declared type are read as XML.
  static let opml = UTType(filenameExtension: "opml", conformingTo: .xml) ?? .xml
}

/// An OPML file for the exporter.
struct OPMLDocument: FileDocument {
  static let readableContentTypes: [UTType] = [.opml, .xml]
  var text: String

  init(text: String) { self.text = text }

  init(configuration: ReadConfiguration) throws {
    text = configuration.file.regularFileContents.map { String(decoding: $0, as: UTF8.self) } ?? ""
  }

  func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
    FileWrapper(regularFileWithContents: Data(text.utf8))
  }
}
