import Foundation
import MediaPlayer
#if os(iOS)
import UIKit
#else
import AppKit
#endif

/// Tells the system what Stash is playing, so the Lock Screen, Control Center, AirPods, the
/// Mac's media keys and Now Playing in the menu bar show and control Stash's video.
///
/// The video is YouTube's embedded player in a web view, which the system can't see into, so
/// the title, channel, artwork, position and rate are published here and the remote commands
/// are routed back to `PlayerController`.
@MainActor
final class NowPlaying {
  private weak var player: PlayerController?
  private var artworkFor: String?
  private var artwork: MPMediaItemArtwork?
  private var lastPublished: (id: String, playing: Bool, rate: Double, time: Double, at: Date)?

  init(player: PlayerController) {
    self.player = player
    let center = MPRemoteCommandCenter.shared()
    center.playCommand.addTarget { [weak self] _ in self?.run { if !$0.isPlaying { $0.toggle() } } ?? .noActionableNowPlayingItem }
    center.pauseCommand.addTarget { [weak self] _ in self?.run { if $0.isPlaying { $0.toggle() } } ?? .noActionableNowPlayingItem }
    center.togglePlayPauseCommand.addTarget { [weak self] _ in self?.run { $0.toggle() } ?? .noActionableNowPlayingItem }
    center.skipForwardCommand.preferredIntervals = [10]
    center.skipBackwardCommand.preferredIntervals = [10]
    center.skipForwardCommand.addTarget { [weak self] _ in self?.run { $0.skip(10) } ?? .noActionableNowPlayingItem }
    center.skipBackwardCommand.addTarget { [weak self] _ in self?.run { $0.skip(-10) } ?? .noActionableNowPlayingItem }
    center.nextTrackCommand.addTarget { [weak self] _ in self?.run { $0.next() } ?? .noActionableNowPlayingItem }
    center.changePlaybackPositionCommand.addTarget { [weak self] event in
      guard let event = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
      return self?.run { $0.seek(to: event.positionTime) } ?? .noActionableNowPlayingItem
    }
    center.changePlaybackRateCommand.supportedPlaybackRates = PlayerController.speeds.map { NSNumber(value: $0) }
    center.changePlaybackRateCommand.addTarget { [weak self] event in
      guard let event = event as? MPChangePlaybackRateCommandEvent else { return .commandFailed }
      return self?.run { $0.setRate(Double(event.playbackRate)) } ?? .noActionableNowPlayingItem
    }
  }

  private func run(_ action: (PlayerController) -> Void) -> MPRemoteCommandHandlerStatus {
    // Listen has the commands while it's reading an article.
    guard !Listener.shared.isActive else { return .noActionableNowPlayingItem }
    guard let player, player.item != nil else { return .noActionableNowPlayingItem }
    action(player)
    update()
    return .success
  }

  /// Publishes the current video, its position and whether it's playing. Cheap to call on
  /// every progress tick: it only writes when something a viewer would notice has changed.
  func update() {
    // Listen publishes its own Now Playing while it reads.
    if Listener.shared.isActive { lastPublished = nil; return }
    let info = MPNowPlayingInfoCenter.default()
    guard let player, let item = player.item, player.host != .none else {
      if lastPublished != nil {
        info.nowPlayingInfo = nil
        info.playbackState = .stopped
        lastPublished = nil
      }
      return
    }
    // The system extrapolates the position from the rate, so a steady tick needs no write:
    // only a new video, play or pause, a new speed, or a jump (a seek) does.
    if let last = lastPublished, last.id == item.id, last.playing == player.isPlaying, last.rate == player.rate {
      let expected = last.time + (last.playing ? Date.now.timeIntervalSince(last.at) * last.rate : 0)
      if abs(expected - player.time) < 3 { return }
    }
    lastPublished = (item.id, player.isPlaying, player.rate, player.time, .now)

    var values: [String: Any] = [
      MPMediaItemPropertyTitle: item.title,
      MPMediaItemPropertyArtist: item.author ?? item.source,
      MPMediaItemPropertyPlaybackDuration: player.duration,
      MPNowPlayingInfoPropertyElapsedPlaybackTime: player.time,
      MPNowPlayingInfoPropertyPlaybackRate: player.isPlaying ? player.rate : 0,
      MPNowPlayingInfoPropertyDefaultPlaybackRate: player.rate,
      MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.video.rawValue,
    ]
    if artworkFor == item.id, let artwork { values[MPMediaItemPropertyArtwork] = artwork }
    info.nowPlayingInfo = values
    info.playbackState = player.isPlaying ? .playing : .paused
    MPRemoteCommandCenter.shared().nextTrackCommand.isEnabled = !player.upNext.isEmpty
    if artworkFor != item.id { loadArtwork(for: item) }
  }

  /// The video's thumbnail, fetched once per video and added to what's showing.
  private func loadArtwork(for item: LibraryItem) {
    artworkFor = item.id
    artwork = nil
    guard let url = item.imageURL else { return }
    Task {
      guard let (data, _) = try? await URLSession.shared.data(from: url), artworkFor == item.id else { return }
      #if os(iOS)
      guard let image = UIImage(data: data) else { return }
      #else
      guard let image = NSImage(data: data) else { return }
      #endif
      // Built outside the main actor: the system asks for sizes from its own queue.
      artwork = Self.artwork(image)
      lastPublished = nil
      update()
    }
  }

  #if os(iOS)
  private nonisolated static func artwork(_ image: UIImage) -> MPMediaItemArtwork {
    MPMediaItemArtwork(boundsSize: image.size) { _ in image }
  }
  #else
  private nonisolated static func artwork(_ image: NSImage) -> MPMediaItemArtwork {
    MPMediaItemArtwork(boundsSize: image.size) { _ in image }
  }
  #endif
}
