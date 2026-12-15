import CryptoKit
import Security
import Foundation

/// Signing in to Google just long enough to read your YouTube subscriptions (read-only scope),
/// with OAuth 2.0 for native apps: PKCE and the client id's reversed-domain redirect, and no
/// client secret. The access token is used once and forgotten; nothing about the sign-in is kept.
enum GoogleSignIn {
  static let scope = "https://www.googleapis.com/auth/youtube.readonly"

  struct Request {
    var url: URL
    var callbackScheme: String
    var redirectURI: String
    var verifier: String
    var state: String
  }

  enum Failure: LocalizedError {
    case noClientID, badClientID, cancelled, refused(String), noCode

    var errorDescription: String? {
      switch self {
      case .noClientID: return "Add a Google OAuth client id in Settings › YouTube first."
      case .badClientID: return "That doesn't look like a Google OAuth client id. It ends in .apps.googleusercontent.com."
      case .cancelled: return "Signing in was cancelled."
      case let .refused(reason): return "Google didn't sign you in (\(reason))."
      case .noCode: return "Google didn't send Stash back a sign-in."
      }
    }
  }

  /// "1234-abc.apps.googleusercontent.com" -> "com.googleusercontent.apps.1234-abc".
  static func callbackScheme(for clientID: String) -> String? {
    let suffix = ".apps.googleusercontent.com"
    guard clientID.hasSuffix(suffix) else { return nil }
    let prefix = clientID.dropLast(suffix.count)
    guard !prefix.isEmpty, prefix.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" }) else { return nil }
    return "com.googleusercontent.apps.\(prefix)"
  }

  static func request(clientID: String) throws -> Request {
    guard let scheme = callbackScheme(for: clientID) else { throw Failure.badClientID }
    let verifier = randomString()
    let state = randomString()
    let challenge = Data(SHA256.hash(data: Data(verifier.utf8))).base64URL
    let redirect = "\(scheme):/oauth2redirect"
    var parts = URLComponents(string: "https://accounts.google.com/o/oauth2/v2/auth")!
    parts.queryItems = [
      .init(name: "client_id", value: clientID),
      .init(name: "redirect_uri", value: redirect),
      .init(name: "response_type", value: "code"),
      .init(name: "scope", value: scope),
      .init(name: "code_challenge", value: challenge),
      .init(name: "code_challenge_method", value: "S256"),
      .init(name: "state", value: state),
      .init(name: "prompt", value: "select_account"),
    ]
    return Request(url: parts.url!, callbackScheme: scheme, redirectURI: redirect, verifier: verifier, state: state)
  }

  /// The code in Google's redirect, after checking it answers this request.
  static func code(from callback: URL, for request: Request) throws -> String {
    let items = URLComponents(url: callback, resolvingAgainstBaseURL: false)?.queryItems ?? []
    func value(_ name: String) -> String? { items.first { $0.name == name }?.value }
    if let error = value("error") { throw error == "access_denied" ? Failure.cancelled : Failure.refused(error) }
    guard value("state") == request.state, let code = value("code"), !code.isEmpty else { throw Failure.noCode }
    return code
  }

  /// Swaps the code for an access token.
  static func token(code: String, clientID: String, request: Request) async throws -> String {
    var post = URLRequest(url: URL(string: "https://oauth2.googleapis.com/token")!, timeoutInterval: 20)
    post.httpMethod = "POST"
    post.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
    var form = URLComponents()
    form.queryItems = [
      .init(name: "client_id", value: clientID),
      .init(name: "code", value: code),
      .init(name: "code_verifier", value: request.verifier),
      .init(name: "grant_type", value: "authorization_code"),
      .init(name: "redirect_uri", value: request.redirectURI),
    ]
    post.httpBody = Data((form.percentEncodedQuery ?? "").replacingOccurrences(of: "+", with: "%2B").utf8)
    let (data, response) = try await URLSession.shared.data(for: post)
    struct Answer: Decodable { var access_token: String?; var error: String?; var error_description: String? }
    let answer = try? JSONDecoder().decode(Answer.self, from: data)
    guard (response as? HTTPURLResponse)?.statusCode == 200, let token = answer?.access_token else {
      throw Failure.refused(answer?.error_description ?? answer?.error ?? "no token")
    }
    return token
  }

  private static func randomString() -> String {
    var bytes = [UInt8](repeating: 0, count: 32)
    _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
    return Data(bytes).base64URL
  }
}

private extension Data {
  var base64URL: String {
    base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
      .replacingOccurrences(of: "=", with: "")
  }
}
