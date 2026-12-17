#if os(macOS)
import SwiftUI

/// A request for the Add sheet, with whatever was pasted or dropped to start it off.
struct AddRequest: Identifiable {
  let id = UUID()
  var text = ""
}

/// The Mac's one place to add things (⌘N, the toolbar's +, Feeds' and Watch's own +). Paste or
/// type a link, an @handle or a name, and it lists what can be done with it: save the page or
/// video, or follow the site or channel. Return runs the first, ⌘Return the second.
struct AddSheet: View {
  let close: () -> Void
  @State private var model: AddModel
  @FocusState private var focused: Bool

  init(text: String = "", close: @escaping () -> Void) {
    self.close = close
    _model = State(initialValue: AddModel(text: text))
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      Text("Add to Stash").font(.stSection).foregroundStyle(Color.stInk)
      TextField("Paste a link, or type a YouTube channel's name", text: $model.text)
        .textFieldStyle(.plain)
        .font(.stBody)
        .focused($focused)
        .onSubmit(submit)
        .autocorrectionDisabled()
        .padding(12)
        .background(Color.stSunken, in: RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
        .accessibilityLabel("Link, @handle or channel name")
      ForEach(Array(model.options.enumerated()), id: \.element.id) { index, option in
        row(option, index: index)
      }
      if let line = model.looking ?? model.note ?? hint {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
          if model.looking != nil { ProgressView().controlSize(.mini) }
          Text(line)
            .font(.stSmall)
            .foregroundStyle(Color.stMuted)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.updatesFrequently)
        }
      }
      HStack {
        Spacer()
        if model.finished {
          Button("Done", action: close)
            .buttonStyle(.textProminent)
            .keyboardShortcut(.defaultAction)
            // Esc closes the sheet too; a button can only hold one shortcut.
            .background {
              Button("Close", action: close)
                .keyboardShortcut(.cancelAction)
                .opacity(0)
                .accessibilityHidden(true)
            }
        } else {
          Button(model.anythingDone ? "Done" : "Cancel", action: close)
            .buttonStyle(.text)
            .keyboardShortcut(.cancelAction)
        }
      }
    }
    .padding(20)
    .frame(width: 480)
    .background(Color.stPanel)
    .onAppear { focused = true }
    .onChange(of: model.text, initial: true) { _, _ in model.lookUp() }
    .onDisappear { model.stopLooking() }
  }

  private var hint: String? {
    model.options.isEmpty && model.input == .empty
      ? "Save a page or a video, or follow a site or a YouTube channel." : nil
  }

  /// Return in the field does what the highlighted button would.
  private func submit() {
    if model.finished { close() } else if let first = model.options.first { model.run(first) }
  }

  private func row(_ option: AddModel.Option, index: Int) -> some View {
    let status = model.status(option)
    return AddResultRow(
      icon: option.icon, systemImage: option.systemImage, title: option.title,
      detail: status.message ?? option.detail, detailLines: status.message == nil ? 1 : 3
    ) {
      switch status {
      case .done:
        Label(option.doneTitle, systemImage: "checkmark")
          .font(.ui(12, .medium))
          .foregroundStyle(Color.stMuted)
          .fixedSize()
      case .working:
        ProgressView().controlSize(.small)
      case .ready, .failed:
        button(option, index: index, title: status == .ready ? option.verb : "Try again")
      }
    }
  }

  @ViewBuilder
  private func button(_ option: AddModel.Option, index: Int, title: String) -> some View {
    if index == 0 {
      Button { model.run(option) } label: { keyed(title, "↩") }
        .buttonStyle(.textProminent)
        .keyboardShortcut(.defaultAction)
    } else if index == 1 {
      Button { model.run(option) } label: { keyed(title, "⌘↩") }
        .buttonStyle(.text)
        .keyboardShortcut(.return, modifiers: .command)
    } else {
      Button(title) { model.run(option) }.buttonStyle(.text)
    }
  }

  /// A button's words with the key that presses it.
  private func keyed(_ title: String, _ key: String) -> some View {
    HStack(spacing: 6) {
      Text(title)
      Text(key).font(.mono(11)).opacity(0.6).accessibilityHidden(true)
    }
    .fixedSize()
  }
}

/// Works out what the text is, looks up what can be followed, and keeps track of what's done.
@MainActor
@Observable
final class AddModel {
  enum Option: Identifiable {
    case save(String, isVideo: Bool)
    case channel(ChannelMatch)
    case feed(Feeds.Found)

    var id: String {
      switch self {
      case .save(let url, _): return "save:\(url)"
      case .channel(let channel): return channel.feedUrl
      case .feed(let found): return found.feedURL.absoluteString
      }
    }

    var title: String {
      switch self {
      case .save(_, let isVideo): return isVideo ? "Save to Watch" : "Save this page"
      case .channel(let channel): return "Follow \(channel.title)"
      case .feed(let found): return "Follow \(found.name)"
      }
    }

    var detail: String {
      switch self {
      case .save(_, let isVideo): return isVideo ? "It goes in Watch › Saved" : "It goes in Saved"
      case .channel(let channel):
        return [channel.handle, channel.subscribers].compactMap { $0 }.joined(separator: " · ")
      case .feed(let found):
        return "New posts in Feeds · \(found.feedURL.host() ?? "")"
      }
    }

    var icon: URL? {
      switch self {
      case .save: return nil
      case .channel(let channel): return channel.avatar.flatMap(URL.init(string:))
      case .feed(let found): return found.icon
      }
    }

    var systemImage: String? {
      switch self {
      case .save(_, let isVideo): return isVideo ? "play.rectangle" : "bookmark"
      case .channel: return nil
      case .feed(let found): return found.icon == nil ? "dot.radiowaves.up.forward" : nil
      }
    }

    var verb: String { if case .save = self { return "Save" } else { return "Follow" } }
    var doneTitle: String { if case .save = self { return "Saved" } else { return "Following" } }
  }

  enum Status: Equatable {
    case ready
    case working(String)
    case done(String?)
    case failed(String)

    var message: String? {
      switch self {
      case .ready: return nil
      case .working(let message), .failed(let message): return message
      case .done(let message): return message
      }
    }

    var isDone: Bool { if case .done = self { return true } else { return false } }
  }

  var text: String
  private(set) var input = AddInput.empty
  /// What can be done with it, the likeliest first.
  private(set) var options: [Option] = []
  /// What's being looked up, while it is.
  private(set) var looking: String?
  /// Why there's nothing to follow.
  private(set) var note: String?
  /// Follows this sheet has made or tried, and anything followed already, by option.
  private var follows: [String: Status] = [:]
  /// Saves this sheet has made or tried, by option. Each keeps its own progress message.
  private var captures: [String: LinkCapture] = [:]
  @ObservationIgnored private var lookup: Task<Void, Never>?

  init(text: String) { self.text = text }

  /// The likeliest thing is done, so Return closes the sheet.
  var finished: Bool { options.first.map { status($0).isDone } ?? false }
  var anythingDone: Bool { options.contains { status($0).isDone } }

  func status(_ option: Option) -> Status {
    guard case .save = option else { return follows[option.id] ?? .ready }
    guard let capture = captures[option.id] else { return .ready }
    if capture.accepted { return .done(capture.message) }
    switch capture.phase {
    case .failed: return .failed(capture.message ?? "Couldn't save it. Try again.")
    case .editing: return .ready
    default: return .working(capture.message ?? "Saving…")
    }
  }

  // MARK: Looking up

  /// Offers what it can straight away, then looks up the rest a moment after typing stops.
  func lookUp() {
    let next = AddInput(text)
    guard next != input else { return }
    input = next
    lookup?.cancel()
    note = nil
    options = []
    let delay: Int
    switch next {
    case .empty:
      looking = nil
      return
    case .video(let url):
      options = [.save(url, isVideo: true)]
      looking = "Looking up its channel…"
      delay = 350
    case .channel:
      looking = "Looking up the channel…"
      delay = 350
    case .page(let url):
      options = [.save(url, isVideo: false)]
      looking = "Looking for a feed to follow…"
      delay = 500
    case .words:
      looking = "Searching YouTube for channels…"
      delay = 500
    }
    lookup = Task {
      try? await Task.sleep(for: .milliseconds(delay))
      guard !Task.isCancelled else { return }
      await find(next)
      if !Task.isCancelled { looking = nil }
    }
  }

  func stopLooking() { lookup?.cancel() }

  private func find(_ input: AddInput) async {
    switch input {
    case .empty: break
    case .video(let url):
      guard let channel = try? await Watch.lookupChannel(url), !Task.isCancelled else { return }
      offer(.channel(channel))
    case .page(let address):
      guard let url = try? LinkValidation.url(address), let found = try? await Feeds.find(url),
            !Task.isCancelled else { return }
      // The address is the feed itself, so following is likelier than saving it as a page.
      let first = found.page == nil && options.allSatisfy { status($0) == .ready }
      offer(.feed(found), first: first)
    case .channel, .words:
      do {
        let channels = try await Watch.channels(for: input)
        guard !Task.isCancelled else { return }
        for channel in channels.prefix(6) { offer(.channel(channel)) }
      } catch {
        if !Task.isCancelled { note = error.localizedDescription }
      }
    }
  }

  private func offer(_ option: Option, first: Bool = false) {
    guard !options.contains(where: { $0.id == option.id }) else { return }
    if follows[option.id] == nil, Feeds.isFollowing(option.id) { follows[option.id] = .done(nil) }
    options.insert(option, at: first ? 0 : options.count)
  }

  // MARK: Doing things

  /// Saves or follows. It carries on if the sheet is closed meanwhile. Saving and following
  /// both publish the change, so open pages refresh.
  func run(_ option: Option) {
    switch status(option) {
    case .ready, .failed: break
    case .working, .done: return
    }
    switch option {
    case .save(let url, let isVideo):
      let capture = captures[option.id] ?? LinkCapture()
      captures[option.id] = capture
      capture.text = url
      Task {
        await capture.submit()
        if isVideo, capture.accepted { Moments.shared.saved(title: url, link: url) }
      }
    case .channel(let channel):
      follow(option) { try await Watch.follow(channel) }
    case .feed(let found):
      follow(option) { try await Feeds.follow(found) }
    }
  }

  private func follow(_ option: Option, _ start: @escaping @MainActor () async throws -> Void) {
    follows[option.id] = .working("Following, and fetching what's new…")
    Task {
      do {
        try await start()
        follows[option.id] = .done(nil)
      } catch {
        follows[option.id] = .failed("Couldn't follow it. Try again in a moment.")
      }
    }
  }
}
#endif
