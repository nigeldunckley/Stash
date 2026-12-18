import ImageIO
import SwiftUI

/// An image that fades in once it loads, over Stash's sunken grey. When `url` can't be loaded
/// (a guessed bigger copy that doesn't exist), `fallback` is tried instead.
struct FadeImage: View {
  let url: URL?
  var fallback: URL?
  var contentMode: ContentMode = .fill
  /// The most pixels across to decode. Thumbnails ask for a few hundred, so scrolling a list
  /// doesn't decode and upload 1,600-pixel pictures for 88-point covers.
  var maxPixels: Int = 1600

  @State private var image: Image?
  @State private var loaded: URL?

  init(url: URL?, fallback: URL? = nil, contentMode: ContentMode = .fill, maxPixels: Int = 1600) {
    self.url = url
    self.fallback = fallback
    self.contentMode = contentMode
    self.maxPixels = maxPixels
    // A picture already decoded shows straight away, so a row scrolled back into view doesn't
    // flash grey and fade it in again.
    if let url, let cached = PictureCache.picture(for: url, maxPixels: maxPixels) {
      _image = State(initialValue: Image(decorative: cached, scale: 1))
      _loaded = State(initialValue: url)
    }
  }

  var body: some View {
    ZStack {
      if let image {
        image.resizable().aspectRatio(contentMode: contentMode).transition(.opacity)
      } else {
        Color.stSunken
      }
    }
    .task(id: url) { await load() }
  }

  /// Pictures are kept on disk between launches, so lists don't fetch them again.
  private static let session: URLSession = {
    let configuration = URLSessionConfiguration.default
    configuration.urlCache = URLCache(memoryCapacity: 64 << 20, diskCapacity: 512 << 20)
    return URLSession(configuration: configuration)
  }()

  private func load() async {
    guard loaded != url || image == nil else { return }
    if loaded != url { image = nil }
    if let url, let cached = PictureCache.picture(for: url, maxPixels: maxPixels) {
      image = Image(decorative: cached, scale: 1)
      loaded = url
      return
    }
    var candidates = [url].compactMap { $0 }
    if let fallback, fallback != url { candidates.append(fallback) }
    for candidate in candidates {
      guard let (data, response) = try? await Self.session.data(from: candidate) else { continue }
      if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) { continue }
      guard let picture = await Self.decode(data, maxPixels: maxPixels) else { continue }
      if let url { PictureCache.store(picture, for: url, maxPixels: maxPixels) }
      let next = Image(decorative: picture, scale: 1)
      guard !Task.isCancelled else { return }
      withAnimation(.easeOut(duration: 0.25)) { image = next }
      loaded = url
      return
    }
  }

  /// Decodes the picture away from the main thread, scaled down to at most `maxPixels` across,
  /// so big header images don't stutter lists or fill memory.
  private nonisolated static func decode(_ data: Data, maxPixels: Int) async -> CGImage? {
    await Task.detached(priority: .userInitiated) {
      guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
      let options: [CFString: Any] = [
        kCGImageSourceCreateThumbnailFromImageAlways: true,
        kCGImageSourceCreateThumbnailWithTransform: true,
        kCGImageSourceShouldCacheImmediately: true,
        kCGImageSourceThumbnailMaxPixelSize: maxPixels,
      ]
      return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }.value
  }
}

/// Decoded pictures, kept in memory (and let go of when memory runs short) so lists that scroll
/// rows away and back don't fetch and decode them again.
enum PictureCache {
  private final class Entry {
    let picture: CGImage
    init(_ picture: CGImage) { self.picture = picture }
  }

  private nonisolated(unsafe) static let cache: NSCache<NSString, Entry> = {
    let cache = NSCache<NSString, Entry>()
    cache.totalCostLimit = 96 << 20
    return cache
  }()

  private static func key(_ url: URL, _ maxPixels: Int) -> NSString { "\(maxPixels) \(url.absoluteString)" as NSString }

  static func picture(for url: URL, maxPixels: Int) -> CGImage? {
    cache.object(forKey: key(url, maxPixels))?.picture
  }

  static func store(_ picture: CGImage, for url: URL, maxPixels: Int) {
    cache.setObject(Entry(picture), forKey: key(url, maxPixels), cost: picture.bytesPerRow * picture.height)
  }
}

/// Grey placeholder rows while a list loads, in place of a spinner, as on the web.
struct SkeletonRows: View {
  var count = 6

  @State private var pulse = false
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.isActivePage) private var isActivePage

  var body: some View {
    VStack(spacing: 0) {
      ForEach(0..<count, id: \.self) { index in
        HStack(spacing: 12) {
          RoundedRectangle(cornerRadius: 4).frame(width: 18, height: 18)
          VStack(alignment: .leading, spacing: 7) {
            RoundedRectangle(cornerRadius: 3).frame(height: 12).frame(maxWidth: index.isMultiple(of: 2) ? 420 : 320)
            RoundedRectangle(cornerRadius: 3).frame(width: 110, height: 9)
          }
          .frame(maxWidth: .infinity, alignment: .leading)
          RoundedRectangle(cornerRadius: Radius.sm).frame(width: 72, height: 48)
        }
        .foregroundStyle(Color.stSunken)
        .padding(.vertical, 10)
        .padding(.horizontal, 12)
        .frame(minHeight: 68)
        .overlay(alignment: .bottom) {
          if index < count - 1 { Rectangle().fill(Color.stLine).frame(height: 1) }
        }
      }
    }
    .opacity(pulse ? 0.55 : 1)
    .animation(reduceMotion || !isActivePage ? nil : .easeInOut(duration: 0.9).repeatForever(autoreverses: true), value: pulse)
    .onAppear { pulse = !reduceMotion && isActivePage }
    .onChange(of: reduceMotion) { _, value in pulse = !value && isActivePage }
    .onChange(of: isActivePage) { _, active in pulse = active && !reduceMotion }
    .onDisappear { pulse = false }
    .accessibilityLabel("Loading")
  }
}

/// A bordered box with rounded corners, as the web draws its lists.
struct ListBox<Content: View>: View {
  @ViewBuilder var content: () -> Content

  var body: some View {
    LazyVStack(spacing: 0) { content() }
      .background(Color.stSurface)
      .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
      .overlay(RoundedRectangle(cornerRadius: Radius.md, style: .continuous).strokeBorder(Color.stLine, lineWidth: 1))
  }
}

/// Grey placeholder cards while a grid loads.
struct SkeletonCards: View {
  var count = 6
  var minWidth: CGFloat = 300
  var height: CGFloat = 170

  @State private var pulse = false
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.isActivePage) private var isActivePage

  var body: some View {
    LazyVGrid(columns: [GridItem(.adaptive(minimum: minWidth), spacing: 18, alignment: .top)], spacing: 18) {
      ForEach(0..<count, id: \.self) { _ in
        RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
          .fill(Color.stSunken)
          .frame(height: height)
      }
    }
    .opacity(pulse ? 0.55 : 1)
    .animation(reduceMotion || !isActivePage ? nil : .easeInOut(duration: 0.9).repeatForever(autoreverses: true), value: pulse)
    .onAppear { pulse = !reduceMotion && isActivePage }
    .onChange(of: reduceMotion) { _, value in pulse = !value && isActivePage }
    .onChange(of: isActivePage) { _, active in pulse = active && !reduceMotion }
    .onDisappear { pulse = false }
    .accessibilityLabel("Loading")
  }
}
