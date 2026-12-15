import SwiftUI
#if os(iOS)
import BackgroundTasks
#endif

@main
struct StashApp: App {
  @State private var session = Session()
  /// One video player for the whole app.
  @State private var player = PlayerController()
  /// The Edition's state, so the sidebar knows when an issue is out.
  @State private var edition = EditionModel()
  #if os(iOS)
  @AppStorage("mobileAppearance") private var mobileAppearance = "system"
  #endif
  #if os(macOS)
  /// The feed timer, and opening at login, outlive the window.
  @NSApplicationDelegateAdaptor(MacAppDelegate.self) private var appDelegate
  /// Shared with the Mac sidebar, so ⌃⌘S and its strip button stay in step.
  @AppStorage("sidebarHidden") private var sidebarHidden = false
  #endif

  @Environment(\.scenePhase) private var scenePhase

  init() {
    StashFonts.register()
    #if DEBUG
    if AppPreview.enabled {
      StashStore.inMemory = true
      StashStore.seed = AppPreview.seed
    }
    #endif
    // Changes from other devices refresh open lists, as local changes do.
    StashStore.onRemoteChange = { LibraryChanges.shared.publish() }
    // Taps on The Edition and new-video notifications.
    Notifier.shared.start()
    _ = StashStore.shared
  }

  var body: some Scene {
    WindowGroup {
      RootView()
        .environment(session)
        .environment(player)
        .environment(edition)
        .font(.stBody)
        .foregroundStyle(Color.stInk)
        .tint(.stAccent)
        // Content scrolls under the system's glass bars, fading softly at their edge.
        .scrollEdgeEffectStyle(.soft, for: .all)
        #if os(iOS)
        .preferredColorScheme(mobileAppearance == "system" ? nil : mobileAppearance == "light" ? .light : .dark)
        #endif
        // Feeds are fetched on this device: at launch, on coming back to the app (if the last
        // run was a while ago) and, on the Mac, every 15 minutes while it's running (MacAppDelegate).
        .task {
          // Saved links (including ones the extensions left) are filled in on this device.
          ArticleQueue.shared.listenForExtensions()
          ArticleQueue.shared.run()
          #if os(macOS)
          ChromeConnection.refresh()
          #endif
          await FeedFetcher.shared.refreshIfStale()
          #if DEBUG
          await FeedSelfCheck.runIfAsked()
          await ArticleSelfCheck.runIfAsked()
          #endif
        }
        // stash://save?url=… (Chrome's extension, when its helper isn't connected) saves the
        // address. It's the only thing the scheme does.
        .onOpenURL { link in
          guard let address = SaveLink.address(from: link) else { return }
          Task { _ = try? await Library.save(url: address) }
        }
        .handlesExternalEvents(preferring: ["*"], allowing: ["*"])
    }
    .onChange(of: scenePhase) { _, phase in
      switch phase {
      case .active:
        ArticleQueue.shared.run()
        Task { await FeedFetcher.shared.refreshIfStale() }
      #if os(iOS)
      case .background: FeedSchedule.requestBackgroundRefresh()
      #endif
      default: break
      }
    }
    #if os(iOS)
    // iOS wakes the app now and then (roughly every half hour, as it sees fit) to fetch.
    .backgroundTask(.appRefresh(FeedSchedule.refreshTask)) {
      FeedSchedule.requestBackgroundRefresh()
      await FeedFetcher.shared.refresh()
    }
    #endif
    #if os(macOS)
    .defaultSize(width: 1240, height: 820)
    .windowToolbarStyle(.unified)
    .windowBackgroundDragBehavior(.enabled)
    .commands {
      #if DEBUG
      if AppPreview.enabled {
        CommandMenu("Preview") {
          Button("Minimum window") { previewWindow(width: 640, height: 560) }
          Button("Compact window") { previewWindow(width: 760, height: 640) }
          Button("Standard window") { previewWindow(width: 1240, height: 820) }
        }
      }
      #endif
      CommandGroup(replacing: .newItem) {
        Button("Save a Link…") { NotificationCenter.default.post(name: .stashCapture, object: nil) }
          .keyboardShortcut("n", modifiers: .command)
      }
      CommandGroup(after: .windowArrangement) {
        Button("Float Video on Top") { NotificationCenter.default.post(name: .stashPopOut, object: nil) }
          .keyboardShortcut("p", modifiers: [.option, .command])
      }
      CommandMenu("Reading") {
        Button("Larger text") { NotificationCenter.default.post(name: .stashLargerText, object: nil) }
          .keyboardShortcut("+", modifiers: .command)
        Button("Smaller text") { NotificationCenter.default.post(name: .stashSmallerText, object: nil) }
          .keyboardShortcut("-", modifiers: .command)
        Divider()
        Button("Find in Article…") { NotificationCenter.default.post(name: .stashFind, object: nil) }
          .keyboardShortcut("f", modifiers: .command)
        Button("Listen") { NotificationCenter.default.post(name: .stashListen, object: nil) }
          .keyboardShortcut("l", modifiers: [.option, .command])
        Divider()
        Button("Toggle Focus mode") { NotificationCenter.default.post(name: .stashToggleFocus, object: nil) }
          .keyboardShortcut("f", modifiers: [.option, .command])
      }
      CommandMenu("Go") {
        Button("Back") { NotificationCenter.default.post(name: .stashBack, object: nil) }
          .keyboardShortcut("[", modifiers: .command)
        Button("Forward") { NotificationCenter.default.post(name: .stashForward, object: nil) }
          .keyboardShortcut("]", modifiers: .command)
        Divider()
        GoCommands()
      }
      CommandGroup(replacing: .sidebar) {
        Button(sidebarHidden ? "Show Sidebar" : "Hide Sidebar") { sidebarHidden.toggle() }
          .keyboardShortcut("s", modifiers: [.control, .command])
      }
    }
    #endif
    #if os(iOS)
    // The iPadOS menu bar (and the ⌘ overlay on a hardware keyboard) lists these.
    .commands {
      CommandGroup(replacing: .newItem) {
        Button("Save a Link…") { NotificationCenter.default.post(name: .stashCapture, object: nil) }
          .keyboardShortcut("n", modifiers: .command)
      }
      CommandGroup(replacing: .appSettings) {
        Button("Settings…") { NotificationCenter.default.post(name: .stashOpenSettings, object: nil) }
          .keyboardShortcut(",", modifiers: .command)
      }
      CommandMenu("Go") { GoCommands() }
      CommandMenu("Reading") {
        Button("Find in Article…") { NotificationCenter.default.post(name: .stashFind, object: nil) }
          .keyboardShortcut("f", modifiers: .command)
        Button("Listen") { NotificationCenter.default.post(name: .stashListen, object: nil) }
          .keyboardShortcut("l", modifiers: [.option, .command])
      }
    }
    #endif
    #if os(macOS)
    // An article in a window of its own (a row's menu: Open in New Window).
    WindowGroup("Article", id: "item", for: String.self) { $id in
      ItemWindow(id: id)
        .environment(session)
        .environment(player)
        .environment(edition)
        .font(.stBody)
        .foregroundStyle(Color.stInk)
        .tint(.stAccent)
    }
    .defaultSize(width: 780, height: 900)
    .handlesExternalEvents(matching: [])
    #endif
    #if os(macOS)
    // Stash › Settings… (⌘,): its own window, with a pane for each part of the app.
    Settings {
      SettingsView()
        .environment(session)
        .environment(player)
        .environment(edition)
        .tint(.stAccent)
    }
    #endif
  }

  #if os(macOS) && DEBUG
  private func previewWindow(width: CGFloat, height: CGFloat) {
    NSApplication.shared.windows.first { $0.isVisible && $0.contentView != nil }?
      .setContentSize(CGSize(width: width, height: height))
  }
  #endif
}

/// The library opens straight away: there's no account to sign in to.
struct RootView: View {
  var body: some View {
    MainView()
  }
}

/// Go › Home, Feeds, Saved and Latest videos, on ⌘1 to ⌘4.
private struct GoCommands: View {
  var body: some View {
    Button("Home") { go(.home) }.keyboardShortcut("1", modifiers: .command)
    Button("Feeds") { go(.feeds) }.keyboardShortcut("2", modifiers: .command)
    Button("Saved") { go(.saved) }.keyboardShortcut("3", modifiers: .command)
    Button("Latest Videos") { go(.channels) }.keyboardShortcut("4", modifiers: .command)
  }

  private func go(_ section: AppSection) {
    NotificationCenter.default.post(name: .stashGo, object: section.key)
  }
}
