import AuthenticationServices
import SwiftUI
import UniformTypeIdentifiers

/// YouTube in Settings: your API key (for finding channels and checking videos), your Google
/// OAuth client id (for importing subscriptions), and the two ways to import. Watch's channel
/// list shows the short form: a line on what's set up, and the import buttons.
struct YouTubeConnectionView: View {
  var onChange: () -> Void = {}
  /// The Settings group, rather than Watch's short form.
  var inSettings = false

  @Environment(\.webAuthenticationSession) private var webAuthenticationSession
  @State private var apiKey = ""
  @State private var clientID = ""
  @State private var hasKey = false
  @State private var hasClient = false
  @State private var busy = false
  @State private var message: String?
  @State private var importingTakeout = false

  var body: some View {
    Group {
      if inSettings { settings } else { short }
    }
    .onAppear(perform: load)
    .fileImporter(isPresented: $importingTakeout, allowedContentTypes: [.commaSeparatedText, .plainText]) { result in
      importTakeout(result)
    }
  }

  // MARK: Settings

  private var settings: some View {
    SettingsGroup("YouTube", footer: message ?? help) {
      if YouTubeKeys.builtIn.apiKey != nil {
        SettingsRow("API key") { builtInLabel }
      } else {
        SettingsRow("API key") {
          HStack(spacing: 10) {
            SecureField("Paste your key", text: $apiKey)
              .textFieldStyle(.roundedBorder)
              .frame(minWidth: 120, maxWidth: 240)
              .onSubmit(saveKey)
            Button(hasKey && apiKey == YouTubeKeys.enteredAPIKey ? "Saved" : "Save", action: saveKey)
              .buttonStyle(.text)
              .disabled(apiKey == (YouTubeKeys.enteredAPIKey ?? ""))
          }
        }
      }
      if YouTubeKeys.builtIn.clientID != nil {
        SettingsRow("OAuth client id") { builtInLabel }
      } else {
        SettingsRow("OAuth client id") {
          HStack(spacing: 10) {
            TextField("….apps.googleusercontent.com", text: $clientID)
              .textFieldStyle(.roundedBorder)
              .autocorrectionDisabled()
              #if os(iOS)
              .textInputAutocapitalization(.never)
              #endif
              .frame(minWidth: 120, maxWidth: 240)
              .onSubmit(saveClient)
            Button(hasClient && clientID == YouTubeKeys.enteredClientID ? "Saved" : "Save", action: saveClient)
              .buttonStyle(.text)
              .disabled(clientID == (YouTubeKeys.enteredClientID ?? ""))
          }
        }
      }
      SettingsRow("Import your subscriptions") {
        if busy {
          ProgressView().controlSize(.small)
        } else {
          Button("Sign in to Google…", action: importFromYouTube).buttonStyle(.text).disabled(!hasClient)
        }
      }
      SettingsRow("Import from Google Takeout", divider: false) {
        Button("Choose file…") { importingTakeout = true }.buttonStyle(.text).disabled(busy)
      }
    }
  }

  private var builtInLabel: some View {
    Text("Built into this app").font(.ui(13)).foregroundStyle(Color.stMuted)
  }

  private var help: String {
    "Stash talks to YouTube with your own free key from Google Cloud (YouTube Data API v3): it finds channels by name or @handle and checks new videos. "
      + "Importing signs in to Google once, read-only, with an iOS OAuth client id from the same project; a Google Takeout subscriptions.csv works without one. "
      + "Following here never changes YouTube. The README has the steps."
  }

  // MARK: Watch

  private var short: some View {
    VStack(alignment: .leading, spacing: 10) {
      Text("YouTube").font(.stSection).foregroundStyle(Color.stInk)
      Text(message ?? (hasKey
        ? "Search for a channel by name or @handle below, or bring in the channels you subscribe to on YouTube."
        : "Paste a youtube.com/channel/… link below, or import a Google Takeout subscriptions file. Add a YouTube API key in Settings › YouTube to search by name or @handle."))
      importButtons
      Text("Following here never changes YouTube. Captions are in the player’s speed menu.")
    }
    .font(.stSmall)
    .foregroundStyle(Color.stMuted)
    .frame(maxWidth: .infinity, alignment: .leading)
  }

  private var importButtons: some View {
    HStack(spacing: 14) {
      if busy {
        ProgressView().controlSize(.small)
      } else {
        if hasClient {
          Button("Import from YouTube…", action: importFromYouTube).buttonStyle(.text)
        }
        Button("Import Takeout file…") { importingTakeout = true }.buttonStyle(.text)
      }
    }
  }

  // MARK: Doing things

  private func load() {
    apiKey = YouTubeKeys.enteredAPIKey ?? ""
    clientID = YouTubeKeys.enteredClientID ?? ""
    hasKey = YouTubeAPI.hasKey
    hasClient = YouTubeKeys.clientID != nil
  }

  private func saveKey() {
    let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
    YouTubeKeys.apiKey = key
    load()
    guard !key.isEmpty else { message = "The API key is removed."; return }
    message = "Checking the key…"
    Task {
      do {
        // One unit: look up YouTube's own channel.
        _ = try await YouTubeAPI.channels(["forHandle": "@YouTube"])
        message = "The key works. New videos are checked from now on."
        await YouTubeVideoChecks.run(force: true)
        onChange()
      } catch {
        message = error.localizedDescription
      }
    }
  }

  private func saveClient() {
    let id = clientID.trimmingCharacters(in: .whitespacesAndNewlines)
    if !id.isEmpty, GoogleSignIn.callbackScheme(for: id) == nil {
      message = GoogleSignIn.Failure.badClientID.localizedDescription
      return
    }
    YouTubeKeys.clientID = id
    load()
    message = id.isEmpty ? "The client id is removed." : "Saved. Import from YouTube signs in to Google once to read your subscriptions."
  }

  private func importFromYouTube() {
    guard let clientID = YouTubeKeys.clientID else { message = GoogleSignIn.Failure.noClientID.localizedDescription; return }
    busy = true
    message = nil
    Task {
      defer { busy = false }
      do {
        let request = try GoogleSignIn.request(clientID: clientID)
        let callback = try await webAuthenticationSession.authenticate(using: request.url, callbackURLScheme: request.callbackScheme)
        let code = try GoogleSignIn.code(from: callback, for: request)
        let token = try await GoogleSignIn.token(code: code, clientID: clientID, request: request)
        let count = try await Watch.importSubscriptions(token: token)
        message = count == 0
          ? "You already follow every channel you subscribe to on YouTube."
          : "Following \(count) new \(count == 1 ? "channel" : "channels"). Their videos arrive in Watch as they're fetched."
        onChange()
      } catch let error as ASWebAuthenticationSessionError where error.code == .canceledLogin {
        message = nil
      } catch {
        message = error.localizedDescription
      }
    }
  }

  private func importTakeout(_ result: Result<URL, Error>) {
    guard case let .success(url) = result else { return }
    let access = url.startAccessingSecurityScopedResource()
    defer { if access { url.stopAccessingSecurityScopedResource() } }
    guard let data = try? Data(contentsOf: url) else { message = "Couldn't read that file."; return }
    Task {
      do {
        let count = try await Feeds.importYouTubeTakeout(data)
        message = count == 0
          ? "You already follow every channel in that file."
          : "Following \(count) new \(count == 1 ? "channel" : "channels"). Their videos arrive in Watch as they're fetched."
        onChange()
      } catch {
        message = error.localizedDescription
      }
    }
  }
}
