import Foundation
import Observation

/// Who the reader shows as the owner of highlights. There's no account to sign in to: the
/// library belongs to whoever is signed in to iCloud on this device.
@MainActor
@Observable
final class Session {
  let viewer: Viewer = .local
}
