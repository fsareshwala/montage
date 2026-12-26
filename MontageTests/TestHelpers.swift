import CoreGraphics
import Foundation
import SwiftUI
import Testing
import UIKit
import UniformTypeIdentifiers

/// Parent serialized suite ensuring AVFoundation / CoreMedia fixture writers, thumbnail generators,
/// preview players, and export sessions never contend concurrently across media test suites.
@Suite("Media Pipeline", .serialized)
enum MediaPipelineTests {
  @Suite("iOS Compatibility Layers", .serialized)
  struct CompatibilityLayerTests {}

  @Suite("VideoMergeEngine", .serialized)
  struct VideoMergeEngineTests {}
}

/// Thread-safe event recorder for verifying async progress and phase callbacks in tests.
final class LockedRecorder<Event: Sendable>: @unchecked Sendable {
  private let lock = NSLock()
  private var events: [Event] = []

  func record(_ event: Event) {
    lock.lock()
    events.append(event)
    lock.unlock()
  }

  func snapshot() -> [Event] {
    lock.lock()
    defer { lock.unlock() }
    return events
  }
}

extension Bundle {
  /// Returns the embedded `ShareExtension.appex` bundle inside the host app's `PlugIns` directory.
  static func embeddedShareExtension() throws -> Bundle {
    let pluginsURL = try #require(Bundle.main.builtInPlugInsURL)
    let extensionURL = pluginsURL.appendingPathComponent("ShareExtension.appex", isDirectory: true)
    return try #require(Bundle(url: extensionURL))
  }
}

/// Builds an `NSItemProvider` advertising a QuickTime movie file representation for Share Extension tests.
func makeMovieItemProvider(url: URL, suggestedName: String? = nil) -> NSItemProvider {
  let provider = NSItemProvider()
  provider.suggestedName = suggestedName
  provider.registerFileRepresentation(
    forTypeIdentifier: UTType.movie.identifier,
    fileOptions: [],
    visibility: .all
  ) { completion in
    completion(url, false, nil)
    return nil
  }
  return provider
}

/// Verifies that a user-facing string is non-empty and adheres to Montage's copy constraints.
func expectValidUserFacingCopy(
  _ copy: String,
  sourceLocation: SourceLocation = #_sourceLocation
) {
  #expect(!copy.isEmpty, sourceLocation: sourceLocation)
  #expect(
    !copy.contains("&"),
    "Unexpected '&' character found in copy: \(copy)",
    sourceLocation: sourceLocation
  )
  #expect(
    !copy.localizedCaseInsensitiveContains("outing"),
    "Unexpected 'outing' wording found in copy: \(copy)",
    sourceLocation: sourceLocation
  )
}

/// Verifies that a SwiftUI view hosts and lays out cleanly inside `UIHostingController`.
@MainActor
func expectRendersSafely<Content: View>(
  _ view: Content,
  in targetSize: CGSize,
  sourceLocation: SourceLocation = #_sourceLocation
) {
  let controller = UIHostingController(rootView: view)
  controller.loadViewIfNeeded()
  let fittedSize = controller.sizeThatFits(in: targetSize)
  #expect(fittedSize.width > 0, sourceLocation: sourceLocation)
  #expect(fittedSize.height > 0, sourceLocation: sourceLocation)
}

/// Thread-safe one-shot continuation gate ensuring bounded-timeout test waits resume at most once.
final class OnceTestResumeGate: @unchecked Sendable {
  private let lock = NSLock()
  private var continuation: CheckedContinuation<Bool, Never>?
  private var resolvedOutcome: Bool?

  func install(_ continuation: CheckedContinuation<Bool, Never>) {
    lock.lock()
    if let resolvedOutcome {
      lock.unlock()
      continuation.resume(returning: resolvedOutcome)
      return
    }

    self.continuation = continuation
    lock.unlock()
  }

  @discardableResult
  func tryResume(didSucceed: Bool) -> Bool {
    lock.lock()
    if resolvedOutcome != nil {
      lock.unlock()
      return false
    }

    resolvedOutcome = didSucceed
    let pending = continuation
    continuation = nil
    lock.unlock()

    pending?.resume(returning: didSucceed)
    return true
  }
}

/// Serializes `@MainActor` tests that attach `UIWindow` hierarchies or drive modal presentations on
/// the shared `UIWindowScene` so parallel Swift Testing suites never steal `keyWindow`
/// mid-transition or drop UIKit presentation completion callbacks.
@MainActor
enum TestWindowSceneCoordinator {
  private static var isLocked = false
  private static var waiters: [OnceTestResumeGate] = []

  static func withExclusiveAccess<Result>(
    timeoutSeconds: TimeInterval = 30.0,
    sourceLocation: SourceLocation = #_sourceLocation,
    operation: @MainActor () async throws -> Result
  ) async rethrows -> Result {
    let acquired = await acquire(timeoutSeconds: timeoutSeconds, sourceLocation: sourceLocation)
    defer {
      if acquired {
        release()
      }
    }

    return try await operation()
  }

  private static func acquire(
    timeoutSeconds: TimeInterval,
    sourceLocation: SourceLocation
  ) async -> Bool {
    if !isLocked {
      isLocked = true
      return true
    }

    let gate = OnceTestResumeGate()
    waiters.append(gate)

    let timeoutTask = Task {
      try? await Task.sleep(for: .seconds(timeoutSeconds))
      _ = gate.tryResume(didSucceed: false)
    }

    let didAcquire = await withCheckedContinuation { continuation in
      gate.install(continuation)
    }
    timeoutTask.cancel()

    if !didAcquire {
      waiters.removeAll { candidate in
        return candidate === gate
      }
      Issue.record(
        "Timed out after \(timeoutSeconds)s waiting for exclusive UIWindowScene test access",
        sourceLocation: sourceLocation
      )
    }

    return didAcquire
  }

  private static func release() {
    while !waiters.isEmpty {
      let nextGate = waiters.removeFirst()
      if nextGate.tryResume(didSucceed: true) {
        return
      }
    }

    isLocked = false
  }
}

/// Presents `viewControllerToPresent` without animation and awaits UIKit's completion callback
/// under a bounded timeout so dropped headless CI completion blocks fail fast instead of hanging.
@MainActor
func presentForTesting(
  _ viewControllerToPresent: UIViewController,
  from presenter: UIViewController,
  timeoutSeconds: TimeInterval = 5.0,
  sourceLocation: SourceLocation = #_sourceLocation
) async {
  let gate = OnceTestResumeGate()
  let timeoutTask = Task {
    try? await Task.sleep(for: .seconds(timeoutSeconds))
    _ = gate.tryResume(didSucceed: false)
  }

  presenter.present(viewControllerToPresent, animated: false) {
    _ = gate.tryResume(didSucceed: true)
  }

  let completed = await withCheckedContinuation { continuation in
    gate.install(continuation)
  }
  timeoutTask.cancel()

  if !completed {
    Issue.record(
      "Timed out after \(timeoutSeconds)s waiting for UIViewController.present completion",
      sourceLocation: sourceLocation
    )
  }
}

/// Dismisses `viewController` without animation and awaits UIKit's completion callback under a
/// bounded timeout so dropped headless CI completion blocks fail fast instead of hanging.
@MainActor
func dismissForTesting(
  _ viewController: UIViewController,
  timeoutSeconds: TimeInterval = 5.0,
  sourceLocation: SourceLocation = #_sourceLocation
) async {
  let gate = OnceTestResumeGate()
  let timeoutTask = Task {
    try? await Task.sleep(for: .seconds(timeoutSeconds))
    _ = gate.tryResume(didSucceed: false)
  }

  viewController.dismiss(animated: false) {
    _ = gate.tryResume(didSucceed: true)
  }

  let completed = await withCheckedContinuation { continuation in
    gate.install(continuation)
  }
  timeoutTask.cancel()

  if !completed {
    Issue.record(
      "Timed out after \(timeoutSeconds)s waiting for UIViewController.dismiss completion",
      sourceLocation: sourceLocation
    )
  }
}

/// Drives UIKit's supported manual appearance transition APIs (`beginAppearanceTransition` /
/// `endAppearanceTransition`) so standalone controller lifecycle tests never leave `_appearState`
/// mid-transition or emit appearance-callback misuse warnings.
@MainActor
func performAppearanceTransitionForTesting(
  on viewController: UIViewController,
  isAppearing: Bool
) {
  viewController.beginAppearanceTransition(isAppearing, animated: false)
  viewController.endAppearanceTransition()
}

/// Polls `condition` on `@MainActor` up to `timeoutSeconds`, yielding and sleeping in short
/// intervals so background actors make forward progress on low-vCPU CI VMs without infinite spins.
@MainActor
@discardableResult
func pollUntilForTesting(
  timeoutSeconds: TimeInterval = 5.0,
  pollIntervalMilliseconds: UInt64 = 10,
  description: String = "asynchronous condition",
  sourceLocation: SourceLocation = #_sourceLocation,
  condition: () -> Bool
) async -> Bool {
  if condition() {
    return true
  }

  await Task.yield()
  if condition() {
    return true
  }

  let deadline = ContinuousClock.now + .seconds(timeoutSeconds)
  while ContinuousClock.now < deadline {
    try? await Task.sleep(for: .milliseconds(pollIntervalMilliseconds))
    if condition() {
      return true
    }
  }

  let satisfied = condition()
  if !satisfied {
    Issue.record(
      "Timed out after \(timeoutSeconds)s waiting for \(description)",
      sourceLocation: sourceLocation
    )
  }

  return satisfied
}

/// Awaits the next element from `stream` with a bounded timeout so missed test signals fail fast
/// instead of hanging Xcode Cloud for the 10-minute execution time allowance.
@discardableResult
func awaitStreamSignalForTesting<Element: Sendable>(
  from stream: AsyncStream<Element>,
  timeoutSeconds: TimeInterval = 5.0,
  description: String = "AsyncStream signal",
  sourceLocation: SourceLocation = #_sourceLocation
) async -> Element? {
  let outcome: Element?? = await withTaskGroup(of: Element??.self) { group in
    group.addTask {
      var iterator = stream.makeAsyncIterator()
      let value = await iterator.next()
      return .some(value)
    }

    group.addTask {
      try? await Task.sleep(for: .seconds(timeoutSeconds))
      return nil
    }

    let firstCompleted = await group.next() ?? nil
    group.cancelAll()
    return firstCompleted
  }

  guard let unwrapped = outcome else {
    if !Task.isCancelled {
      Issue.record(
        "Timed out after \(timeoutSeconds)s waiting for \(description)",
        sourceLocation: sourceLocation
      )
    }

    return nil
  }

  return unwrapped
}
