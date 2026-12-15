import SwiftUI

/// The player's scrubber: a track with a gap at each chapter, a knob you can drag, and the
/// chapter and time you're on shown above it while you drag (or hover, on Mac).
struct ChapterScrubber: View {
  let time: Double
  let duration: Double
  let chapters: [Chapter]
  /// Where the knob is while it's being dragged, so the time beside it can follow.
  var onScrub: (Double?) -> Void
  /// The drag ended here.
  var onCommit: (Double) -> Void

  @State private var dragging: Double?
  @State private var hover: Double?
  @Environment(\.isEnabled) private var isEnabled
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  private static let track: CGFloat = 5
  private static let gap: CGFloat = 3

  var body: some View {
    GeometryReader { geometry in
      let width = geometry.size.width
      let shown = dragging ?? time
      let fraction = duration > 0 ? min(max(shown / duration, 0), 1) : 0
      ZStack(alignment: .leading) {
        segments(width: width, played: fraction)
        Circle()
          .fill(Color.stAccent)
          .frame(width: knob, height: knob)
          .shadow(color: .black.opacity(0.2), radius: 2, y: 1)
          .offset(x: width * fraction - knob / 2)
          .opacity(isEnabled ? 1 : 0)
        if let preview = dragging ?? hover, duration > 0 {
          label(at: preview)
            .fixedSize()
            .alignmentGuide(.leading) { dimensions in
              let centre = width * min(max(preview / duration, 0), 1)
              return -(min(max(centre - dimensions.width / 2, 0), max(0, width - dimensions.width)))
            }
            // Below the track, over Stash's own controls: nothing may cover YouTube's player.
            .offset(y: 28)
            .zIndex(1)
            .transition(.opacity)
            .allowsHitTesting(false)
        }
      }
      .frame(maxHeight: .infinity)
      .contentShape(Rectangle())
      .gesture(
        DragGesture(minimumDistance: 0)
          .onChanged { value in
            let seconds = seconds(at: value.location.x, width: width)
            if dragging == nil { withAnimation(reduceMotion ? nil : StashMotion.feedback) { dragging = seconds } }
            dragging = seconds
            onScrub(seconds)
          }
          .onEnded { value in
            let seconds = seconds(at: value.location.x, width: width)
            withAnimation(reduceMotion ? nil : StashMotion.feedback) { dragging = nil }
            onScrub(nil)
            onCommit(seconds)
          }
      )
      #if os(macOS)
      .onContinuousHover { phase in
        switch phase {
        case .active(let point): hover = seconds(at: point.x, width: width)
        case .ended: hover = nil
        }
      }
      #endif
    }
    .frame(height: 28)
    .accessibilityElement()
    .accessibilityLabel("Playback position")
    .accessibilityValue(accessibilityValue)
    .accessibilityAdjustableAction { direction in
      switch direction {
      case .increment: onCommit(min(time + 10, duration))
      case .decrement: onCommit(max(time - 10, 0))
      @unknown default: break
      }
    }
  }

  private var knob: CGFloat { dragging == nil ? 13 : 18 }

  /// The track, split at each chapter after the first, played part in the accent colour.
  private func segments(width: CGFloat, played: Double) -> some View {
    let starts = duration > 0 ? chapters.map { $0.start / duration }.filter { $0 > 0 && $0 < 1 } : []
    let bounds = [0.0] + starts + [1.0]
    let thick = dragging == nil ? Self.track : Self.track + 3
    return ZStack(alignment: .leading) {
      ForEach(0..<(bounds.count - 1), id: \.self) { index in
        let start = bounds[index], end = bounds[index + 1]
        let inset = index == 0 ? 0 : Self.gap / 2
        let trail = index == bounds.count - 2 ? 0 : Self.gap / 2
        let segmentWidth = max(0, width * (end - start) - inset - trail)
        let fill = min(max((played - start) / max(end - start, 0.0001), 0), 1)
        Capsule()
          .fill(Color.stInk.opacity(0.16))
          .overlay(alignment: .leading) {
            Capsule().fill(Color.stAccent).frame(width: segmentWidth * fill)
          }
          .frame(width: segmentWidth, height: thick)
          .offset(x: width * start + inset)
      }
    }
    .frame(height: thick)
  }

  private func label(at seconds: Double) -> some View {
    HStack(spacing: 6) {
      if let chapter = chapters.last(where: { $0.start <= seconds }) {
        Text(chapter.title).lineLimit(1).frame(maxWidth: 220)
      }
      Text(Watch.timecode(seconds)).monospacedDigit().foregroundStyle(Color.stMuted)
    }
    .font(.stDetail)
    .foregroundStyle(Color.stInk)
    .padding(.horizontal, 10)
    .padding(.vertical, 5)
    .glassEffect(.regular, in: .capsule)
  }

  private func seconds(at x: CGFloat, width: CGFloat) -> Double {
    guard width > 0, duration > 0 else { return 0 }
    return min(max(Double(x / width), 0), 1) * duration
  }

  private var accessibilityValue: String {
    let base = "\(Watch.timecode(time)) of \(Watch.timecode(duration))"
    guard let chapter = chapters.last(where: { $0.start <= time }) else { return base }
    return "\(base), \(chapter.title)"
  }
}

/// A player control on Liquid Glass. The app's accent tint would fill the system's `.glass`
/// buttons orange on Mac, so these draw their own glass: clear for most, accent for Play.
struct PlayerGlassButtonStyle: ButtonStyle {
  var prominent = false
  var capsule = false

  func makeBody(configuration: Configuration) -> some View {
    let glass: Glass = prominent ? .regular.tint(Color.stAccent).interactive() : .regular.interactive()
    configuration.label
      .foregroundStyle(prominent ? Color.white : Color.stInk)
      .padding(.horizontal, capsule ? 6 : 0)
      .contentShape(capsule ? AnyShape(Capsule()) : AnyShape(Circle()))
      .glassEffect(glass, in: capsule ? AnyShape(Capsule()) : AnyShape(Circle()))
      .opacity(configuration.isPressed ? 0.75 : 1)
  }
}

extension ButtonStyle where Self == PlayerGlassButtonStyle {
  static var playerGlass: PlayerGlassButtonStyle { PlayerGlassButtonStyle() }
  static var playerGlassProminent: PlayerGlassButtonStyle { PlayerGlassButtonStyle(prominent: true) }
  static var playerGlassCapsule: PlayerGlassButtonStyle { PlayerGlassButtonStyle(capsule: true) }
}
