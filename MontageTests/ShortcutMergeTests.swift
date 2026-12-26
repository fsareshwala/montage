import AVFoundation
import CoreGraphics
import CoreLocation
import CoreMedia
import Foundation
import Photos
import Testing
import UIKit
import UniformTypeIdentifiers

@testable import Montage

@Suite("Apple Shortcuts (AppIntents) Support")
struct ShortcutMergeTests {

  @Test("Shortcuts runner merges media cleanly without touching Photo Library and validates minimum clip count")
  func shortcutsRunnerMergesMediaCleanlyAndValidatesMinimumClipCount() async throws {
    let suiteName = "com.sareshwala.faraaz.montage.tests.shortcut-gate.\(UUID().uuidString)"
    let tempDir = FileManager.default.temporaryDirectory
      .appendingPathComponent("montage-shortcut-gate-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    defer {
      UserDefaults(suiteName: suiteName)?.removePersistentDomain(forName: suiteName)
      try? FileManager.default.removeItem(at: tempDir)
    }

    let settings = await MainActor.run {
      let defaults = UserDefaults(suiteName: suiteName)!
      defaults.removePersistentDomain(forName: suiteName)
      return AppSettings(defaults: defaults)
    }

    let events = ShortcutEventRecorder()
    let spyLibrary = SpyPhotoLibraryController()
    let engine = VideoMergeEngine(photoLibrary: spyLibrary)
    let runner = ShortcutMergeRunner(
      settingsProvider: { return settings },
      engine: engine,
      analytics: events
    )

    let clipA = tempDir.appendingPathComponent("a.mov")
    let clipB = tempDir.appendingPathComponent("b.mov")
    try await Self.writeSyntheticVideo(to: clipA, durationSeconds: 2.0)
    try await Self.writeSyntheticVideo(to: clipB, durationSeconds: 2.0)

    do {
      _ = try await runner.execute(
        media: [ShortcutMediaPayload(storage: .fileURL(clipA), filename: "a.mov")],
        parameters: ShortcutMergeParameters()
      )
      Issue.record("Expected insufficientMedia error when only 1 untrimmed clip is supplied")
    } catch let error as ShortcutMergeError {
      #expect(error == .insufficientMedia)
    }

    let failedEvents = events.snapshot()
    #expect(failedEvents.count == 1)
    if case .shortcutMergeExecuted(let outcome, _, _, _, _, _) = failedEvents[0] {
      #expect(outcome == .failed)
    } else {
      Issue.record("Expected shortcutMergeExecuted event")
    }

    let output = try await runner.execute(
      media: [
        ShortcutMediaPayload(storage: .fileURL(clipA), filename: "a.mov"),
        ShortcutMediaPayload(storage: .fileURL(clipB), filename: "b.mov"),
      ],
      parameters: ShortcutMergeParameters()
    )
    defer {
      try? FileManager.default.removeItem(at: output.outputURL)
    }

    #expect(output.clipCount == 2)
    #expect(spyLibrary.saveVideoCalls() == 0)
    #expect(spyLibrary.deleteAssetsCalls() == 0)
  }

  @Test("resolveConfiguration applies presets, explicit overrides, errors on missing presets, and forces no source cleanup")
  func resolveConfigurationAppliesPresetsOverridesAndForcesNoSourceCleanup() throws {
    let audioDir = FileManager.default.temporaryDirectory
      .appendingPathComponent("montage-shortcut-preset-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: audioDir, withIntermediateDirectories: true)
    defer {
      try? FileManager.default.removeItem(at: audioDir)
    }

    let customAudioFile = audioDir.appendingPathComponent("preset_track.wav")
    try Data("stub".utf8).write(to: customAudioFile)

    let preset = MergePreset(
      name: "Vacation",
      defaultClipOrder: .chronological,
      transitionStyle: .crossDissolve,
      blurredBackgroundFillEnabled: false,
      dateAndLocationStampsEnabled: true,
      highlightMode: .fiveSeconds,
      backgroundMusic: .customFile(
        relativeFilename: "preset_track.wav",
        displayName: "Preset Track"
      ),
      autoTrimEnabled: true,
      autoTrimInterval: .fifteenSeconds,
      deleteSourceClipsAfterMerge: true
    )

    let hostConfig = MergeConfiguration(
      defaultClipOrder: .selectionOrder,
      transitionStyle: .none,
      deleteSourceClipsAfterMerge: true,
      autoTrimEnabled: false,
      autoTrimInterval: .thirtySeconds,
      blurredBackgroundFillEnabled: true,
      dateAndLocationStampsEnabled: false,
      highlightMode: .off,
      backgroundMusic: .none
    )

    // Preset with no overrides keeps preset values EXCEPT deleteSourceClipsAfterMerge is forced false.
    let fromPreset = try ShortcutMergeRunner.resolveConfiguration(
      parameters: ShortcutMergeParameters(presetID: preset.id),
      hostConfiguration: hostConfig,
      savedPresets: [preset],
      presetAudioDirectoryURL: audioDir
    )
    #expect(fromPreset.defaultClipOrder == .chronological)
    #expect(fromPreset.transitionStyle == .crossDissolve)
    #expect(fromPreset.blurredBackgroundFillEnabled == false)
    #expect(fromPreset.dateAndLocationStampsEnabled == true)
    #expect(fromPreset.highlightMode == .fiveSeconds)
    #expect(fromPreset.backgroundMusic.displayName == "Preset Track")
    #expect(fromPreset.autoTrimEnabled == true)
    #expect(fromPreset.autoTrimInterval == .fifteenSeconds)
    #expect(fromPreset.deleteSourceClipsAfterMerge == false)

    // Selective overrides replace only the specified fields.
    let overridden = try ShortcutMergeRunner.resolveConfiguration(
      parameters: ShortcutMergeParameters(
        presetID: preset.id,
        transitionStyle: .slide,
        highlightMode: .threeSeconds,
        backgroundMusic: .gentlePiano,
        blurredBackgroundFill: .on,
        dateAndLocationStamps: .off,
        autoTrim: .off
      ),
      hostConfiguration: hostConfig,
      savedPresets: [preset],
      presetAudioDirectoryURL: audioDir
    )
    #expect(overridden.defaultClipOrder == .chronological)
    #expect(overridden.transitionStyle == .slide)
    #expect(overridden.highlightMode == .threeSeconds)
    #expect(overridden.backgroundMusic == .builtIn(.gentlePiano))
    #expect(overridden.blurredBackgroundFillEnabled == true)
    #expect(overridden.dateAndLocationStampsEnabled == false)
    #expect(overridden.autoTrimEnabled == false)
    #expect(overridden.deleteSourceClipsAfterMerge == false)

    // Missing preset throws presetNotFound.
    do {
      _ = try ShortcutMergeRunner.resolveConfiguration(
        parameters: ShortcutMergeParameters(presetID: UUID()),
        hostConfiguration: hostConfig,
        savedPresets: [preset],
        presetAudioDirectoryURL: audioDir
      )
      Issue.record("Expected presetNotFound error")
    } catch let error as ShortcutMergeError {
      #expect(error == .presetNotFound)
    }
  }

  @Test("Pure pipeline merges videos and photos, embeds QuickTime date and GPS metadata, cleans staging, and never touches Photo Library")
  func purePipelineMergesVideosAndPhotosEmbedsQuickTimeMetadataAndNeverTouchesPhotoLibrary()
    async throws
  {
    let suiteName = "com.sareshwala.faraaz.montage.tests.shortcut-e2e.\(UUID().uuidString)"
    let tempDir = FileManager.default.temporaryDirectory
      .appendingPathComponent("montage-shortcut-e2e-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    defer {
      UserDefaults(suiteName: suiteName)?.removePersistentDomain(forName: suiteName)
      try? FileManager.default.removeItem(at: tempDir)
    }

    let settings = await MainActor.run {
      let defaults = UserDefaults(suiteName: suiteName)!
      defaults.removePersistentDomain(forName: suiteName)
      let s = AppSettings(defaults: defaults)
      s.deleteSourceClipsAfterMerge = true
      return s
    }

    let expectedDate = Date(timeIntervalSince1970: 1_750_000_000)
    let expectedLocation = CLLocation(latitude: 37.7749, longitude: -122.4194)

    let videoURL = tempDir.appendingPathComponent("clip1.mov")
    let photoURL = tempDir.appendingPathComponent("photo2.png")
    try await Self.writeSyntheticVideo(
      to: videoURL,
      durationSeconds: 5.0,
      creationDate: expectedDate,
      location: expectedLocation
    )
    try Self.writeSyntheticPNG(to: photoURL, width: 160, height: 160)

    let spyLibrary = SpyPhotoLibraryController()
    let engine = VideoMergeEngine(photoLibrary: spyLibrary)
    let runner = ShortcutMergeRunner(
      settingsProvider: { return settings },
      engine: engine,
      highlightAnalyzer: StubShortcutHighlightAnalyzer()
    )

    let existingShortcutDirs = Self.shortcutInputDirectories()
    let output = try await runner.execute(
      media: [
        ShortcutMediaPayload(
          storage: .fileURL(videoURL),
          filename: "clip1.mov",
          typeIdentifier: UTType.movie.identifier
        ),
        ShortcutMediaPayload(
          storage: .fileURL(photoURL),
          filename: "photo2.png",
          typeIdentifier: UTType.png.identifier
        ),
      ],
      parameters: ShortcutMergeParameters(
        highlightMode: .threeSeconds,
        backgroundMusic: .warmAcoustic
      )
    )
    defer {
      try? FileManager.default.removeItem(at: output.outputURL)
    }

    #expect(output.clipCount == 2)
    #expect(output.staticPhotoCount == 1)
    #expect(output.preservedCreationDate == true)
    #expect(output.preservedLocation == true)
    // 3.0s highlight video + 3.0s shortened static photo = ~6.0s.
    #expect(abs(output.outputDuration - 6.0) <= 0.25)

    // Verify embedded QuickTime creation date and GPS location round-trip cleanly.
    let outputAsset = AVURLAsset(url: output.outputURL)
    let videoTracks = try await outputAsset.loadTracks(withMediaType: .video)
    let audioTracks = try await outputAsset.loadTracks(withMediaType: .audio)
    #expect(!videoTracks.isEmpty)
    #expect(!audioTracks.isEmpty)

    let embeddedDate = try? await outputAsset.load(.creationDate)?.load(.dateValue)
    #expect(embeddedDate != nil)
    if let embeddedDate {
      #expect(abs(embeddedDate.timeIntervalSince(expectedDate)) <= 1.0)
    }

    let commonMetadata = (try? await outputAsset.load(.commonMetadata)) ?? []
    let locationItems = AVMetadataItem.metadataItems(
      from: commonMetadata,
      filteredByIdentifier: .commonIdentifierLocation
    )
    let isoLocation = try? await locationItems.first?.load(.stringValue)
    #expect(isoLocation != nil)
    if let isoLocation, let parsedLocation = VideoMergeEngine.parseISO6709Location(isoLocation) {
      #expect(abs(parsedLocation.coordinate.latitude - expectedLocation.coordinate.latitude) < 0.001)
      #expect(abs(parsedLocation.coordinate.longitude - expectedLocation.coordinate.longitude) < 0.001)
    } else {
      Issue.record("Expected valid ISO 6709 location metadata in exported Shortcut .mov")
    }

    // Zero Photo Library side effects and zero leaked Shortcut staging directories.
    #expect(spyLibrary.saveVideoCalls() == 0)
    #expect(spyLibrary.deleteAssetsCalls() == 0)
    #expect(Self.shortcutInputDirectories() == existingShortcutDirs)

    // Verify ISO 6709 formatting round-trip helper directly.
    let formatted = VideoMergeEngine.formatISO6709Location(expectedLocation)
    #expect(formatted != nil)
    if let formatted, let roundTripped = VideoMergeEngine.parseISO6709Location(formatted) {
      #expect(abs(roundTripped.coordinate.latitude - 37.7749) < 0.0001)
      #expect(abs(roundTripped.coordinate.longitude - (-122.4194)) < 0.0001)
    }

    // Verify AppShortcutsProvider gallery registration (MontageTests targets iOS 17+).
    let shortcuts = MontageShortcutsProvider.appShortcuts
    #expect(shortcuts.count == 1)
  }

  // MARK: - Helpers

  private static func shortcutInputDirectories() -> Set<String> {
    let entries =
      (try? FileManager.default.contentsOfDirectory(
        at: VideoMergeEngine.inputStagingRootURL,
        includingPropertiesForKeys: nil,
        options: [.skipsHiddenFiles]
      )) ?? []
    return Set(
      entries
        .map(\.lastPathComponent)
        .filter { name in
          return name.hasPrefix("Shortcut")
        }
    )
  }

  private static func writeSyntheticPNG(to url: URL, width: Int, height: Int) throws {
    let renderer = UIGraphicsImageRenderer(size: CGSize(width: width, height: height))
    let image = renderer.image { context in
      UIColor.systemTeal.setFill()
      context.fill(CGRect(x: 0, y: 0, width: width, height: height))
      UIColor.systemYellow.setFill()
      context.cgContext.fillEllipse(in: CGRect(x: 30, y: 30, width: width - 60, height: height - 60))
    }
    guard let data = image.pngData() else {
      throw VideoMergeError.exportFailed("Could not encode synthetic PNG")
    }

    try data.write(to: url, options: [.atomic])
  }

  private static func writeSyntheticVideo(
    to outputURL: URL,
    durationSeconds: TimeInterval,
    creationDate: Date? = nil,
    location: CLLocation? = nil
  ) async throws {
    let width = 160
    let height = 160
    let fps: Int32 = 10
    let totalFrames = Int((durationSeconds * Double(fps)).rounded())

    let writer = try AVAssetWriter(outputURL: outputURL, fileType: .mov)
    writer.metadata = VideoMergeEngine.makeQuickTimeExportMetadata(
      creationDate: creationDate,
      location: location
    )

    let videoInput = AVAssetWriterInput(
      mediaType: .video,
      outputSettings: [
        AVVideoCodecKey: AVVideoCodecType.h264,
        AVVideoWidthKey: width,
        AVVideoHeightKey: height,
      ]
    )
    videoInput.expectsMediaDataInRealTime = false
    let adaptor = AVAssetWriterInputPixelBufferAdaptor(
      assetWriterInput: videoInput,
      sourcePixelBufferAttributes: [
        kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_32BGRA),
        kCVPixelBufferWidthKey as String: width,
        kCVPixelBufferHeightKey as String: height,
      ]
    )
    writer.add(videoInput)

    #expect(writer.startWriting())
    writer.startSession(atSourceTime: .zero)

    for frameIndex in 0..<totalFrames {
      while !videoInput.isReadyForMoreMediaData {
        try await Task.sleep(nanoseconds: 2_000_000)
      }

      var pixelBuffer: CVPixelBuffer?
      CVPixelBufferCreate(
        kCFAllocatorDefault,
        width,
        height,
        kCVPixelFormatType_32BGRA,
        nil,
        &pixelBuffer
      )
      if let pixelBuffer {
        CVPixelBufferLockBaseAddress(pixelBuffer, [])
        if let base = CVPixelBufferGetBaseAddress(pixelBuffer) {
          memset(base, 120, CVPixelBufferGetBytesPerRow(pixelBuffer) * height)
        }

        CVPixelBufferUnlockBaseAddress(pixelBuffer, [])
        adaptor.append(
          pixelBuffer,
          withPresentationTime: CMTime(value: Int64(frameIndex), timescale: fps)
        )
      }
    }

    videoInput.markAsFinished()
    await withCheckedContinuation { continuation in
      writer.finishWriting {
        continuation.resume()
      }
    }

    if writer.status != .completed {
      throw writer.error ?? VideoMergeError.exportFailed("Synthetic shortcut test video failed")
    }
  }
}

private nonisolated final class StubShortcutHighlightAnalyzer: HighlightWindowAnalyzing {
  func analyzeClipProfile(for clip: ClipItem) async -> ClipHighlightProfile {
    return ClipHighlightProfile.neutral(untrimmedDuration: clip.untrimmedDuration)
  }
}

private nonisolated final class SpyPhotoLibraryController: PhotoLibraryControlling,
  @unchecked Sendable
{
  private let lock = NSLock()
  private var saveCount = 0
  private var deleteCount = 0

  func authorizationStatus() -> PHAuthorizationStatus {
    return .notDetermined
  }

  func requestWriteAuthorization() async -> PHAuthorizationStatus {
    return .denied
  }

  func resolvePhotoAssets(
    for clips: [ClipItem],
    defaultResolver: ([ClipItem]) -> [ClipItem]
  ) -> [ClipItem] {
    return clips
  }

  func saveVideo(
    fileURL: URL,
    creationDate: Date?,
    location: CLLocation?
  ) async throws -> String? {
    lock.withLock {
      saveCount += 1
    }
    return "unexpected-save"
  }

  func deleteSourceAssets(
    localIdentifiers: [String]
  ) async throws -> SourceCleanupExecutionResult {
    lock.withLock {
      deleteCount += 1
    }
    return .deleted(count: localIdentifiers.count)
  }

  func loadSloMoSegments(
    forAssetLocalIdentifier localIdentifier: String
  ) async -> [TimeScaledSegment]? {
    return nil
  }

  func saveVideoCalls() -> Int {
    return lock.withLock {
      return saveCount
    }
  }

  func deleteAssetsCalls() -> Int {
    return lock.withLock {
      return deleteCount
    }
  }
}

private nonisolated final class ShortcutEventRecorder: AnalyticsLogging, @unchecked Sendable {
  private let lock = NSLock()
  private var recorded: [AnalyticsEvent] = []

  func log(_ event: AnalyticsEvent) {
    lock.withLock {
      recorded.append(event)
    }
  }

  func setUserProperty(_ property: AnalyticsUserProperty) {}

  func snapshot() -> [AnalyticsEvent] {
    return lock.withLock {
      return recorded
    }
  }
}
