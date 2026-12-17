import SwiftUI

/// One thing you can add: its picture, what it is, and a button (or what became of it).
struct AddResultRow<Trailing: View>: View {
  var icon: URL?
  /// A symbol in place of the picture.
  var systemImage: String?
  let title: String
  var detail = ""
  var detailLines = 1
  @ViewBuilder let trailing: () -> Trailing

  var body: some View {
    HStack(spacing: 12) {
      Group {
        if let systemImage {
          Image(systemName: systemImage)
            .font(.ui(16))
            .foregroundStyle(Color.stMuted)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.stSunken)
        } else {
          FadeImage(url: icon)
        }
      }
      .frame(width: 36, height: 36)
      .clipShape(Circle())
      VStack(alignment: .leading, spacing: 2) {
        Text(title)
          .font(.ui(14, .medium))
          .foregroundStyle(Color.stInk)
          .lineLimit(1)
        if !detail.isEmpty {
          Text(detail)
            .font(.mono(11))
            .foregroundStyle(Color.stMuted)
            .lineLimit(detailLines)
        }
      }
      Spacer(minLength: 8)
      trailing()
    }
    .padding(.horizontal, 12)
    .padding(.vertical, 10)
    .background(Color.stSurface, in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
    .overlay(RoundedRectangle(cornerRadius: Radius.md, style: .continuous).strokeBorder(Color.stLine, lineWidth: 1))
  }
}

#if os(iOS)
/// Watch's add box on iPhone and iPad (the Mac has AddSheet): paste a video link to save it,
/// paste a channel link or @handle to follow it, or type a name to search YouTube for channels.
struct WatchAddBox: View {
  /// Called after a video is saved or a channel followed, so the page can refresh.
  var onAdded: () -> Void = {}

  @State private var text = ""
  @State private var state: LookupState = .idle
  @State private var busy: String?
  @State private var done: Set<String> = []
  @State private var followedFeeds: Set<String> = []

  private enum LookupState {
    case idle
    case loading
    case video(url: String, channel: ChannelMatch?)
    case channels([ChannelMatch])
    case none(String)
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      CaptureField(text: $text, prompt: "Paste a video or channel link, or search YouTube")
      results
    }
    .task(id: text) { await lookUp() }
    .task { await loadFollowed() }
  }

  // MARK: Results

  @ViewBuilder
  private var results: some View {
    switch state {
    case .idle:
      EmptyView()
    case .loading:
      SkeletonRows(count: 1)
    case .video(let url, let channel):
      VStack(spacing: 8) {
        AddResultRow(systemImage: "play.rectangle", title: "Save this video", detail: "It goes in Watch › Saved") {
          action("Save", id: url, done: "Saved") { save(url) }
        }
        if let channel { channelRow(channel) }
      }
    case .channels(let channels):
      VStack(spacing: 8) {
        ForEach(channels.prefix(6)) { channelRow($0) }
      }
    case .none(let message):
      Text(message)
        .font(.ui(13))
        .foregroundStyle(Color.stMuted)
        .padding(.horizontal, 2)
    }
  }

  private func channelRow(_ channel: ChannelMatch) -> some View {
    AddResultRow(
      icon: channel.avatar.flatMap(URL.init(string:)),
      title: channel.title,
      detail: [channel.handle, channel.subscribers].compactMap { $0 }.joined(separator: " · ")
    ) {
      if followedFeeds.contains(channel.feedUrl) && !done.contains(channel.feedUrl) {
        Label("Following", systemImage: "checkmark")
          .font(.ui(12, .medium))
          .foregroundStyle(Color.stMuted)
      } else {
        action("Follow", id: channel.feedUrl, done: "Following") { follow(channel) }
      }
    }
  }

  @ViewBuilder
  private func action(_ title: String, id: String, done doneTitle: String, run: @escaping () -> Void) -> some View {
    if done.contains(id) {
      Label(doneTitle, systemImage: "checkmark")
        .font(.ui(12, .medium))
        .foregroundStyle(Color.stMuted)
    } else {
      Button(title, action: run)
        .buttonStyle(.textProminent)
        .disabled(busy != nil)
    }
  }

  // MARK: Looking up

  /// Runs a moment after typing stops; links straight away.
  private func lookUp() async {
    let input = AddInput(text)
    switch input {
    case .empty:
      state = .idle
      return
    case .page(let value) where !AddInput.looksLikeYouTube(value):
      state = .none("Paste a YouTube video or channel link.")
      return
    case .video(let url):
      state = .video(url: url, channel: nil)
      let channel = try? await Watch.lookupChannel(url)
      if !Task.isCancelled { state = .video(url: url, channel: channel) }
      return
    case .channel, .words, .page:
      break
    }
    if !AddInput.isLink(text.trimmingCharacters(in: .whitespacesAndNewlines)) {
      try? await Task.sleep(for: .milliseconds(350))
      if Task.isCancelled { return }
    }
    state = .loading
    do {
      let channels = try await Watch.channels(for: input)
      if !Task.isCancelled { state = .channels(channels) }
    } catch {
      if !Task.isCancelled { state = .none(error.localizedDescription) }
    }
  }

  private func loadFollowed() async {
    let subscriptions = (try? await Library.subscriptions()) ?? []
    followedFeeds = Set(subscriptions.compactMap(\.url))
  }

  // MARK: Doing things

  private func save(_ url: String) {
    busy = url
    Task {
      do {
        try await Library.save(url: url)
        Moments.shared.saved(title: url, link: url)
        done.insert(url)
        onAdded()
      } catch {
        state = .none(error.localizedDescription)
      }
      busy = nil
    }
  }

  private func follow(_ channel: ChannelMatch) {
    busy = channel.feedUrl
    Task {
      do {
        try await Watch.follow(channel)
        done.insert(channel.feedUrl)
        followedFeeds.insert(channel.feedUrl)
        onAdded()
      } catch {
        state = .none("Couldn't follow \(channel.title). Try again in a moment.")
      }
      busy = nil
    }
  }
}
#endif
