import Foundation
import Observation
import SwiftUI

/// Keeps open pages up to date without replacing their navigation or scroll state.
@MainActor
@Observable
final class LibraryChanges {
  static let shared = LibraryChanges()
  private(set) var revision = 0
  private(set) var pendingRemovals: Set<String> = []
  @ObservationIgnored private var lists: [WeakList] = []
  @ObservationIgnored private var pending: Task<Void, Never>?
  @ObservationIgnored private var progressUpdate: Task<Void, Never>?
  /// Runs after each change is published (the app copies the Watch collections for the Share sheet).
  @ObservationIgnored var afterPublish: (() -> Void)?

  func beginRemoval(_ id: String) -> Bool { pendingRemovals.insert(id).inserted }
  func endRemoval(_ id: String) { pendingRemovals.remove(id) }

  @ObservationIgnored private var lastProgress = ContinuousClock.now

  /// Progress changed: the lists catch up a little later, rather than reloading every time.
  /// `whileReading` waits until the progress has stopped changing for a few seconds (you've
  /// stopped scrolling), so lists don't reload beside or behind an article mid-scroll; it still
  /// catches up within a minute of reading on.
  func publishProgress(whileReading: Bool = false) {
    lastProgress = .now
    guard progressUpdate == nil else { return }
    let started = ContinuousClock.now
    progressUpdate = Task {
      if whileReading {
        while !Task.isCancelled {
          try? await Task.sleep(for: .seconds(1))
          if lastProgress.duration(to: .now) >= .seconds(5) || started.duration(to: .now) >= .seconds(60) { break }
        }
      } else {
        try? await Task.sleep(for: .seconds(10))
      }
      guard !Task.isCancelled else { return }
      progressUpdate = nil
      publish()
    }
  }

  private struct WeakList { weak var value: ItemList? }

  func track(_ list: ItemList) {
    lists.removeAll { $0.value == nil }
    lists.append(WeakList(value: list))
  }

  func publish() {
    pending?.cancel()
    pending = Task {
      try? await Task.sleep(for: .milliseconds(250))
      guard !Task.isCancelled else { return }
      revision += 1
      afterPublish?()
      lists.removeAll { $0.value == nil }
      for list in lists { list.value?.invalidate() }
    }
  }
}

extension View {
  /// Runs after each change to the library. Watching `revision` in a page's own body redraws the
  /// page every time, and on the Mac that rebuilds whatever it has open, which pauses a video.
  func onLibraryChange(_ action: @escaping @MainActor () async -> Void) -> some View {
    background(LibraryChangeWatcher(action: action))
  }
}

private struct LibraryChangeWatcher: View {
  let action: @MainActor () async -> Void

  var body: some View {
    Color.clear.onChange(of: LibraryChanges.shared.revision) { _, _ in Task { await action() } }
  }
}
