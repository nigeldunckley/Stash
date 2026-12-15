import AVFoundation
import MediaPlayer
import SwiftUI
import WebKit

/// Listen: reads the article aloud with the system's best voice, marking the sentence it's on
/// in the page. It carries on with the screen locked, and the Lock Screen, Control Center,
/// AirPods and the Mac's media keys control it.
@MainActor
@Observable
final class Listener: NSObject {
  static let shared = Listener()

  /// An article is being read (playing or paused).
  private(set) var isActive = false
  private(set) var isSpeaking = false
  /// The sentence being read, counting from 0.
  private(set) var sentence = 0
  private(set) var sentenceCount = 0
  /// What's being read, for Now Playing and the reader's Listen bar.
  private(set) var itemID: String?
  private(set) var title = ""
  private(set) var source = ""
  private(set) var failure: String?
  var rate: Double = UserDefaults.standard.object(forKey: "listenRate") as? Double ?? 1 {
    didSet {
      UserDefaults.standard.set(rate, forKey: "listenRate")
      if isActive { restart(at: sentence, playing: isSpeaking) }
    }
  }

  static let rates: [Double] = [0.8, 1, 1.25, 1.5, 1.75, 2]

  @ObservationIgnored private let synthesizer = AVSpeechSynthesizer()
  @ObservationIgnored private var sentences: [String] = []
  @ObservationIgnored private weak var webView: WKWebView?
  @ObservationIgnored private var queued: [ObjectIdentifier: Int] = [:]
  /// Bumped on every restart, so the old queue's callbacks are ignored.
  @ObservationIgnored private var generation = 0
  @ObservationIgnored private var commandsAdded = false
  /// Pauses whatever video is playing when reading starts.
  @ObservationIgnored var pauseOtherAudio: (() -> Void)?

  override private init() {
    super.init()
    synthesizer.delegate = self
  }

  // MARK: Starting and stopping

  /// Reads the article in this web view, from the first sentence on screen.
  func start(webView: WKWebView, item: LibraryItem) async {
    stop()
    failure = nil
    self.webView = webView
    let raw = try? await webView.evaluateJavaScript("window.stashListen ? window.stashListen.collect() : []")
    let found = (raw as? [String] ?? []).filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    guard !found.isEmpty else {
      failure = "There’s no text here to read."
      return
    }
    let first = (try? await webView.evaluateJavaScript("window.stashListen.firstVisible()")) as? Int ?? 0
    sentences = found
    sentenceCount = found.count
    itemID = item.id
    title = item.title
    source = item.author ?? item.source
    isActive = true
    pauseOtherAudio?()
    activateAudio()
    addCommands()
    restart(at: min(max(first, 0), found.count - 1), playing: true)
  }

  func stop() {
    generation += 1
    synthesizer.stopSpeaking(at: .immediate)
    webView?.evaluateJavaScript("window.stashListen && window.stashListen.clear()", completionHandler: nil)
    isActive = false
    isSpeaking = false
    sentence = 0
    sentenceCount = 0
    itemID = nil
    sentences = []
    queued = [:]
    MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
    MPNowPlayingInfoCenter.default().playbackState = .stopped
  }

  func toggle() {
    guard isActive else { return }
    if isSpeaking {
      synthesizer.pauseSpeaking(at: .word)
      isSpeaking = false
    } else if synthesizer.isPaused {
      pauseOtherAudio?()
      synthesizer.continueSpeaking()
      isSpeaking = true
    } else {
      restart(at: sentence, playing: true)
    }
    publish()
  }

  /// Moves by whole sentences.
  func skip(_ count: Int) {
    guard isActive else { return }
    restart(at: min(max(sentence + count, 0), max(sentenceCount - 1, 0)), playing: true)
  }

  /// Queues every sentence from `index` on, at the current rate.
  private func restart(at index: Int, playing: Bool) {
    generation += 1
    synthesizer.stopSpeaking(at: .immediate)
    queued = [:]
    sentence = index
    mark(index)
    guard playing, index < sentences.count else { isSpeaking = false; publish(); return }
    let voice = Self.voice
    for (offset, text) in sentences[index...].enumerated() {
      let utterance = AVSpeechUtterance(string: text)
      utterance.voice = voice
      utterance.rate = Self.speechRate(rate)
      utterance.postUtteranceDelay = 0.05
      queued[ObjectIdentifier(utterance)] = index + offset
      synthesizer.speak(utterance)
    }
    isSpeaking = true
    publish()
  }

  /// The system's rate scale isn't linear: 0.5 is normal speech, 1 is very fast.
  private static func speechRate(_ multiplier: Double) -> Float {
    let normal = Double(AVSpeechUtteranceDefaultSpeechRate)
    let value = multiplier <= 1
      ? normal * multiplier
      : normal + (Double(AVSpeechUtteranceMaximumSpeechRate) - normal) * (multiplier - 1) * 0.45
    return Float(min(max(value, Double(AVSpeechUtteranceMinimumSpeechRate)), Double(AVSpeechUtteranceMaximumSpeechRate)))
  }

  /// The best installed voice in the reader's language: Premium, then Enhanced, then any.
  private static var voice: AVSpeechSynthesisVoice? {
    let language = AVSpeechSynthesisVoice.currentLanguageCode()
    let prefix = String(language.prefix(2))
    let voices = AVSpeechSynthesisVoice.speechVoices().filter { $0.language == language }
    let fallback = AVSpeechSynthesisVoice.speechVoices().filter { $0.language.hasPrefix(prefix) }
    let pool = voices.isEmpty ? fallback : voices
    return pool.max { $0.quality.rawValue < $1.quality.rawValue } ?? AVSpeechSynthesisVoice(language: language)
  }

  private func mark(_ index: Int) {
    webView?.evaluateJavaScript("window.stashListen && window.stashListen.mark(\(index))", completionHandler: nil)
  }

  // MARK: The system

  private func activateAudio() {
    #if os(iOS)
    try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio)
    try? AVAudioSession.sharedInstance().setActive(true)
    #endif
  }

  /// Gives audio back to video, which plays as a movie.
  private func releaseAudio() {
    #if os(iOS)
    try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
    #endif
  }

  private func publish() {
    guard isActive else { return }
    let info = MPNowPlayingInfoCenter.default()
    info.nowPlayingInfo = [
      MPMediaItemPropertyTitle: title,
      MPMediaItemPropertyArtist: source,
      MPMediaItemPropertyPlaybackDuration: Double(sentenceCount),
      MPNowPlayingInfoPropertyElapsedPlaybackTime: Double(sentence),
      MPNowPlayingInfoPropertyPlaybackRate: 0.0,
      MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.audio.rawValue,
    ]
    info.playbackState = isSpeaking ? .playing : .paused
  }

  /// Remote commands act on Listen while it's reading; Watch's own commands step aside then.
  private func addCommands() {
    guard !commandsAdded else { return }
    commandsAdded = true
    let center = MPRemoteCommandCenter.shared()
    center.playCommand.addTarget { [weak self] _ in self?.handle { if !$0.isSpeaking { $0.toggle() } } ?? .noActionableNowPlayingItem }
    center.pauseCommand.addTarget { [weak self] _ in self?.handle { if $0.isSpeaking { $0.toggle() } } ?? .noActionableNowPlayingItem }
    center.togglePlayPauseCommand.addTarget { [weak self] _ in self?.handle { $0.toggle() } ?? .noActionableNowPlayingItem }
    center.skipForwardCommand.addTarget { [weak self] _ in self?.handle { $0.skip(2) } ?? .noActionableNowPlayingItem }
    center.skipBackwardCommand.addTarget { [weak self] _ in self?.handle { $0.skip(-2) } ?? .noActionableNowPlayingItem }
  }

  private func handle(_ action: (Listener) -> Void) -> MPRemoteCommandHandlerStatus {
    guard isActive else { return .noActionableNowPlayingItem }
    action(self)
    return .success
  }

  fileprivate func started(_ utterance: AVSpeechUtterance) {
    guard let index = queued[ObjectIdentifier(utterance)] else { return }
    sentence = index
    mark(index)
    publish()
  }

  fileprivate func finished(_ utterance: AVSpeechUtterance) {
    guard let index = queued[ObjectIdentifier(utterance)] else { return }
    queued[ObjectIdentifier(utterance)] = nil
    if index >= sentenceCount - 1 {
      stop()
      releaseAudio()
    }
  }
}

extension Listener: AVSpeechSynthesizerDelegate {
  nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didStart utterance: AVSpeechUtterance) {
    Task { @MainActor in self.started(utterance) }
  }

  nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
    Task { @MainActor in self.finished(utterance) }
  }
}

// MARK: The page

enum ListenScript {
  /// Splits the article into sentences (as ranges, so the page isn't changed), finds the first
  /// one on screen, and marks the one being read with a CSS highlight.
  static let source = """
  (function () {
    var sentences = [];
    var blocks = 'p, li, h1, h2, h3, h4, h5, h6, blockquote, figcaption, pre, dd, dt, td, th';
    function root() { return document.querySelector('.article-inner-css') || document.body; }
    function locate(nodes, offset) {
      for (var i = 0; i < nodes.length; i++) {
        var n = nodes[i];
        if (offset <= n.start + n.node.nodeValue.length) return [n.node, offset - n.start];
      }
      var last = nodes[nodes.length - 1];
      return [last.node, last.node.nodeValue.length];
    }
    function collect() {
      sentences = [];
      var segmenter = window.Intl && Intl.Segmenter ? new Intl.Segmenter(undefined, { granularity: 'sentence' }) : null;
      root().querySelectorAll(blocks).forEach(function (block) {
        if (block.querySelector(blocks)) return;
        if (block.closest('[class*="colophon"], nav, [aria-hidden="true"], button')) return;
        var walker = document.createTreeWalker(block, NodeFilter.SHOW_TEXT);
        var nodes = [], text = '';
        while (walker.nextNode()) {
          var node = walker.currentNode;
          if (node.parentElement && node.parentElement.closest('script, style, sup')) continue;
          nodes.push({ node: node, start: text.length });
          text += node.nodeValue;
        }
        if (!text.trim()) return;
        var parts = segmenter ? Array.from(segmenter.segment(text)) : [{ segment: text, index: 0 }];
        parts.forEach(function (part) {
          var s = part.segment;
          if (!s.trim()) return;
          var start = part.index + (s.length - s.replace(/^\\s+/, '').length);
          var end = part.index + s.replace(/\\s+$/, '').length;
          var range = document.createRange();
          var a = locate(nodes, start), b = locate(nodes, end);
          range.setStart(a[0], a[1]);
          range.setEnd(b[0], b[1]);
          sentences.push({ text: s.trim(), range: range });
        });
      });
      return sentences.map(function (s) { return s.text; });
    }
    function firstVisible() {
      for (var i = 0; i < sentences.length; i++) {
        var r = sentences[i].range.getBoundingClientRect();
        if (r.height > 0 && r.bottom > 60) return i;
      }
      return 0;
    }
    function mark(i) {
      var s = sentences[i];
      if (!s) return;
      if (window.CSS && CSS.highlights && window.Highlight) CSS.highlights.set('stash-listen', new Highlight(s.range));
      var r = s.range.getBoundingClientRect();
      if (r.top < 70 || r.bottom > window.innerHeight - 140) {
        var el = s.range.startContainer.parentElement;
        if (el) el.scrollIntoView({ block: 'center', behavior: 'smooth' });
      }
    }
    function clear() { if (window.CSS && CSS.highlights) CSS.highlights.delete('stash-listen'); }
    var style = document.createElement('style');
    // The mark on the sentence being read; and Appearance's line spacing, which the reader's
    // own styles only give to some blocks.
    style.textContent = '::highlight(stash-listen) { background-color: rgba(255, 79, 0, 0.24); }'
      + ' .article-inner-css p, .article-inner-css li, .article-inner-css dd { line-height: var(--line-height) !important; }';
    document.head.appendChild(style);
    window.stashListen = { collect: collect, firstVisible: firstVisible, mark: mark, clear: clear };
  })();
  """
}

// MARK: The Listen bar

/// Play, pause, a sentence back or on, speed and stop, on glass at the foot of the reader.
struct ListenBar: View {
  @State private var listener = Listener.shared

  var body: some View {
    GlassEffectContainer(spacing: 8) {
      HStack(spacing: 8) {
        VStack(alignment: .leading, spacing: 2) {
          Text("Listening").font(.ui(12, .semibold)).foregroundStyle(Color.stInk)
          Text("Sentence \(listener.sentence + 1) of \(listener.sentenceCount)")
            .font(.stDetail).monospacedDigit().foregroundStyle(Color.stMuted)
        }
        .padding(.leading, 8)
        Spacer(minLength: 4)
        Button { listener.skip(-1) } label: { Image(systemName: "backward.fill").frame(width: 36, height: 36) }
          .accessibilityLabel("Previous sentence")
        Button { listener.toggle() } label: {
          Image(systemName: listener.isSpeaking ? "pause.fill" : "play.fill")
            .contentTransition(.symbolEffect(.replace))
            .frame(width: 40, height: 40)
        }
        .buttonStyle(.playerGlassProminent)
        .accessibilityLabel(listener.isSpeaking ? "Pause" : "Play")
        Button { listener.skip(1) } label: { Image(systemName: "forward.fill").frame(width: 36, height: 36) }
          .accessibilityLabel("Next sentence")
        Menu {
          Picker("Speed", selection: $listener.rate) {
            ForEach(Listener.rates, id: \.self) { rate in
              Text(rate == 1 ? "Normal" : "\(rate.formatted())×").tag(rate)
            }
          }
        } label: {
          Text("\(listener.rate.formatted())×")
            .font(.stDetail).monospacedDigit().foregroundStyle(Color.stInk)
            .padding(.horizontal, 10)
            .frame(minWidth: 36, minHeight: 36)
            .glassEffect(.regular.interactive(), in: .capsule)
        }
        .menuIndicator(.hidden).fixedSize()
        .buttonStyle(.plain)
        .accessibilityLabel("Speed")
        Button { listener.stop() } label: { Image(systemName: "xmark").frame(width: 36, height: 36) }
          .accessibilityLabel("Stop listening")
      }
      .buttonStyle(.playerGlass)
      .font(.ui(14))
      .padding(6)
      .glassEffect(.regular, in: .capsule)
    }
    .frame(maxWidth: 520)
    .padding(.horizontal, 16)
    .padding(.bottom, 8)
  }
}
