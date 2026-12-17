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
