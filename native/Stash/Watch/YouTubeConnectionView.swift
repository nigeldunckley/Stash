import SwiftUI

/// Importing your YouTube subscriptions went through the server's Google connection. Stash now
/// keeps your library on your devices, so this returns once channels can be fetched there.
/// Until then, follow channels one at a time below.
struct YouTubeConnectionView: View {
  var onChange: () -> Void = {}

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      Text("YouTube").font(.stSection).foregroundStyle(Color.stInk)
      Text("Importing your YouTube subscriptions is coming back soon. Until then, follow a channel by pasting its youtube.com/channel/… link below.")
      Text("Following here never changes YouTube. Captions are in the YouTube player.")
    }
    .font(.stSmall)
    .foregroundStyle(Color.stMuted)
    .frame(maxWidth: .infinity, alignment: .leading)
  }
}
