import Foundation
import WebKit

/// Loads a page in a hidden web view, so pages built by JavaScript and consent redirects work,
/// then runs Mozilla's Readability in it. When the web view can't load the page, the page is
/// downloaded directly and read the same way. HTML a browser already gave (from the Share or
/// Safari extension) is read as it is, with the page's own scripts off, so it stays as seen.
@MainActor
final class ArticleExtractor: NSObject {
  static let timeout: TimeInterval = 20
  /// How long a loaded page gets for its scripts to fill it in before it's read.
  static let settle: TimeInterval = 1.5

  private static let readability: String = {
    guard let url = Bundle.main.url(forResource: "Readability", withExtension: "js"),
          let source = try? String(contentsOf: url, encoding: .utf8) else { return "" }
    return source
  }()

  private var webView: WKWebView?
  private var finished: CheckedContinuation<Void, Error>?
  private var pdf: URL?

  static func extract(url: URL, html: String? = nil) async throws -> ExtractionResult {
    if url.pathExtension.lowercased() == "pdf" { return .pdf(url) }
    let extractor = ArticleExtractor()
    defer { extractor.tearDown() }
    if let html {
      return try await extractor.read(html: html, baseURL: url)
    }
    do {
      return try await extractor.load(url)
    } catch let error as ExtractionError where error.isNotAnArticle {
      throw error
    } catch {
      // The web view couldn't load it (or timed out): download it and read that instead.
      let (data, response) = try await URLSession.shared.data(for: request(url))
      let finalURL = response.url ?? url
      if (response.mimeType ?? "").lowercased() == "application/pdf" { return .pdf(finalURL) }
      guard (response as? HTTPURLResponse).map({ (200..<300).contains($0.statusCode) }) ?? true else {
        throw ExtractionError.loadFailed("HTTP \((response as! HTTPURLResponse).statusCode)")
      }
      let text = String(decoding: data, as: UTF8.self)
      let fallback = ArticleExtractor()
      defer { fallback.tearDown() }
      return try await fallback.read(html: text, baseURL: finalURL)
    }
  }

  static func request(_ url: URL) -> URLRequest {
    var request = URLRequest(url: url, timeoutInterval: timeout)
    request.setValue("text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8", forHTTPHeaderField: "Accept")
    return request
  }

  // MARK: Loading

  private func makeWebView(scripts: Bool) -> WKWebView {
    let configuration = WKWebViewConfiguration()
    configuration.websiteDataStore = .default()
    configuration.defaultWebpagePreferences.allowsContentJavaScript = scripts
    configuration.mediaTypesRequiringUserActionForPlayback = .all
    #if os(iOS)
    configuration.allowsInlineMediaPlayback = false
    #endif
    let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 1024, height: 1400), configuration: configuration)
    view.navigationDelegate = self
    webView = view
    return view
  }

  private func load(_ url: URL) async throws -> ExtractionResult {
    let view = makeWebView(scripts: true)
    view.load(Self.request(url))
    try await waitForLoad()
    if let pdf { return .pdf(pdf) }
    try await Task.sleep(for: .seconds(Self.settle))
    return try await readLoadedPage(fallbackURL: url)
  }

  private func read(html: String, baseURL: URL) async throws -> ExtractionResult {
    let view = makeWebView(scripts: false)
    view.loadHTMLString(html, baseURL: baseURL)
    try await waitForLoad()
    return try await readLoadedPage(fallbackURL: baseURL)
  }

  /// Waits for the web view to finish, fail, or run out of time. The timeout ends the wait itself
  /// by resuming the continuation: a task group racing a sleep against it would hang for good,
  /// because the group waits for the continuation's task, which nothing would ever resume.
  private func waitForLoad() async throws {
    let timer = Task { @MainActor [weak self] in
      try? await Task.sleep(for: .seconds(Self.timeout))
      guard !Task.isCancelled else { return }
      self?.complete(.failure(ExtractionError.timedOut))
    }
    defer { timer.cancel() }
    try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
      finished = continuation
    }
  }

  /// Runs the script with the same time limit as a load: a page whose own scripts keep it busy
  /// would otherwise never answer, and the article would wait for good.
  private func evaluate(_ script: String, in webView: WKWebView) async throws -> Any? {
    let once = Once()
    return try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Any?, Error>) in
      once.continuation = continuation
      webView.evaluateJavaScript(script) { value, error in
        once.resume(with: error.map { .failure($0) } ?? .success(value))
      }
      Task { @MainActor in
        try? await Task.sleep(for: .seconds(Self.timeout))
        once.resume(with: .failure(ExtractionError.timedOut))
      }
    }
  }

  /// Resumes a script's continuation exactly once, whether the page or the timeout gets there first.
  @MainActor private final class Once {
    var continuation: CheckedContinuation<Any?, Error>?
    func resume(with result: Result<Any?, Error>) {
      continuation?.resume(with: result)
      continuation = nil
    }
  }

  private func complete(_ result: Result<Void, Error>) {
    finished?.resume(with: result)
    finished = nil
  }

  private func tearDown() {
    webView?.stopLoading()
    webView?.navigationDelegate = nil
    webView = nil
    complete(.failure(CancellationError()))
  }

  // MARK: Reading

  private func readLoadedPage(fallbackURL: URL) async throws -> ExtractionResult {
    guard let webView else { throw ExtractionError.notAnArticle }
    let pageURL = webView.url.flatMap { $0.scheme?.hasPrefix("http") == true ? $0 : nil } ?? fallbackURL
    let script = Self.readability + """

      ;(() => {
        const page = document.documentElement.outerHTML;
        let article = null;
        try { article = new Readability(document.cloneNode(true), { charThreshold: 300 }).parse(); } catch (e) {}
        return { page, article };
      })()
      """
    let value = try await evaluate(script, in: webView)
    guard let result = value as? [String: Any], let page = result["page"] as? String else { throw ExtractionError.notAnArticle }
    guard let article = result["article"] as? [String: Any], let content = article["content"] as? String,
          let text = article["textContent"] as? String, text.split(whereSeparator: \.isWhitespace).count >= 40 else {
      throw ExtractionError.notAnArticle
    }
    let metadata = ArticleMetadata.parse(page, url: pageURL)
    func string(_ key: String) -> String? {
      (article[key] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
    }
    return .article(ExtractedArticle(
      title: string("title") ?? metadata.title,
      author: metadata.author ?? string("byline"),
      siteName: string("siteName") ?? metadata.siteName,
      summary: metadata.summary ?? string("excerpt"),
      image: metadata.image ?? FeedParser.firstImage(in: content, base: pageURL),
      icon: metadata.icon,
      publishedAt: metadata.publishedAt ?? FeedDates.parse(string("publishedTime")),
      html: FeedParser.absolutise(content, base: pageURL),
      wordsCount: text.split(whereSeparator: \.isWhitespace).count,
      finalURL: pageURL))
  }
}

extension ArticleExtractor: WKNavigationDelegate {
  func webView(_ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse) async -> WKNavigationResponsePolicy {
    let isPDF = navigationResponse.response.mimeType?.lowercased() == "application/pdf"
    if isPDF, navigationResponse.isForMainFrame, let url = navigationResponse.response.url {
      pdf = url
      complete(.success(()))
      return .cancel
    }
    return .allow
  }

  func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
    complete(.success(()))
  }

  func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
    complete(.failure(ExtractionError.loadFailed(error.localizedDescription)))
  }

  func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
    // A cancelled navigation is usually a page replacing itself (a consent redirect): keep waiting.
    if (error as NSError).code == NSURLErrorCancelled { return }
    complete(.failure(ExtractionError.loadFailed(error.localizedDescription)))
  }

  func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
    complete(.failure(ExtractionError.loadFailed("The page stopped responding.")))
  }
}

extension ExtractionError {
  var isNotAnArticle: Bool { if case .notAnArticle = self { true } else { false } }
}
