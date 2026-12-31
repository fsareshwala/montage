import AVFoundation
import CoreGraphics
import CoreLocation
import CoreMedia
import Foundation
import Photos
import UIKit
import UniformTypeIdentifiers

/// Progress phases reported during a video merge and save operation.
public nonisolated enum MergePhase: Sendable, Equatable {
  case preparing
  case merging(Double)
  case saving
  case cleaningUp
  case completed

  public var statusText: String {
    switch self {
    case .preparing:
      "Preparing clips…"
    case .merging:
      "Merging clips…"
    case .saving:
      "Saving to Photos…"
    case .cleaningUp:
      "Cleaning up source clips…"
    case .completed:
      "Saved to Photos"
    }
  }

  public func statusText(forClipCount clipCount: Int) -> String {
    return statusText(forClipCount: clipCount, isSpeedOnlySingleClip: false)
  }

  public func statusText(forClipCount clipCount: Int, isSpeedOnlySingleClip: Bool) -> String {
    guard clipCount == 1 else {
      return statusText
    }

    switch self {
    case .preparing:
      return "Preparing clip…"
    case .merging:
      if isSpeedOnlySingleClip {
        return "Exporting clip…"
      } else {
        return "Trimming clip…"
      }
    case .saving:
      return "Saving to Photos…"
    case .cleaningUp:
      return "Cleaning up source clip…"
    case .completed:
      return "Saved to Photos"
    }
  }

  public var overallProgress: Double {
    switch self {
    case .preparing:
      0.05
    case .merging(let exportProgress):
      0.05 + (max(0, min(1, exportProgress)) * 0.85)
    case .saving:
      0.94
    case .cleaningUp:
      0.98
    case .completed:
      1.0
    }
  }
}

/// Result of evaluating and prompting for post-merge PhotoKit source clip deletion.
public nonisolated enum SourceCleanupExecutionResult: Sendable, Equatable {
  case deleted(count: Int)
  case declined(count: Int)
  case skippedNoDeletableAssets

  public var didDeleteAssets: Bool {
    if case .deleted = self {
      return true
    } else {
      return false
    }
  }
}

/// Protection metadata for a resolved PhotoKit source asset evaluated during post-merge cleanup.
public nonisolated struct SourceCleanupAssetCandidate: Sendable, Equatable {
  public let localIdentifier: String
  public let isFavorite: Bool
  public let isInUserAlbum: Bool

  public init(localIdentifier: String, isFavorite: Bool, isInUserAlbum: Bool) {
    self.localIdentifier = localIdentifier
    self.isFavorite = isFavorite
    self.isInUserAlbum = isInUserAlbum
  }

  /// Favorited items and items saved in user albums are never eligible for post-merge deletion.
  public var isProtectedFromCleanup: Bool {
    if isFavorite || isInUserAlbum {
      return true
    } else {
      return false
    }
  }
}

/// Sendable composition bundle produced off-main-actor for instant whole-montage preview playback.
public nonisolated struct PreviewCompositionSpec: @unchecked Sendable {
  public let composition: AVComposition
  public let videoComposition: AVVideoComposition?
  public let audioMix: AVAudioMix?
  public let playbackEndTime: CMTime?
  public let outputDuration: TimeInterval

  public init(
    composition: AVComposition,
    videoComposition: AVVideoComposition?,
    audioMix: AVAudioMix?,
    playbackEndTime: CMTime?,
    outputDuration: TimeInterval
  ) {
    self.composition = composition
    self.videoComposition = videoComposition
    self.audioMix = audioMix
    self.playbackEndTime = playbackEndTime
    self.outputDuration = outputDuration
  }

  /// Instantiates a configured `AVPlayerItem` on the main actor so `@MainActor`-isolated
  /// `AVPlayerItem` properties never cross actor boundaries.
  @MainActor
  public func makePlayerItem() -> AVPlayerItem {
    let playerItem = AVPlayerItem(asset: composition)
    playerItem.videoComposition = videoComposition
    playerItem.audioMix = audioMix
    playerItem.audioTimePitchAlgorithm = .timeDomain
    playerItem.preferredForwardBufferDuration = 1.5
    if let playbackEndTime {
      playerItem.forwardPlaybackEndTime = playbackEndTime
    }

    return playerItem
  }
}

/// Export preset tier that succeeded during `VideoMergeEngine` composition export.
public nonisolated enum ExportPresetKind: String, Sendable, Codable, Equatable, CaseIterable {
  case passthrough = "passthrough"
  case highestQuality = "highest_quality"
  case hd1080p = "1080p"
}

/// Output summary returned after a headless Apple Shortcuts merge finishes exporting.
public nonisolated struct HeadlessMergeOutput: Sendable {
  public let outputURL: URL
  public let outputDuration: TimeInterval
  public let clipCount: Int
  public let staticPhotoCount: Int
  public let trimmedDuration: TimeInterval
  public let exportPreset: ExportPresetKind
  public let wasPassthroughEligible: Bool
  public let usedFallbackPreset: Bool
  public let exportDurationMilliseconds: Int
  public let preservedCreationDate: Bool
  public let preservedLocation: Bool

  public init(
    outputURL: URL,
    outputDuration: TimeInterval,
    clipCount: Int,
    staticPhotoCount: Int,
    trimmedDuration: TimeInterval,
    exportPreset: ExportPresetKind,
    wasPassthroughEligible: Bool,
    usedFallbackPreset: Bool,
    exportDurationMilliseconds: Int,
    preservedCreationDate: Bool,
    preservedLocation: Bool
  ) {
    self.outputURL = outputURL
    self.outputDuration = outputDuration
    self.clipCount = clipCount
    self.staticPhotoCount = staticPhotoCount
    self.trimmedDuration = trimmedDuration
    self.exportPreset = exportPreset
    self.wasPassthroughEligible = wasPassthroughEligible
    self.usedFallbackPreset = usedFallbackPreset
    self.exportDurationMilliseconds = exportDurationMilliseconds
    self.preservedCreationDate = preservedCreationDate
    self.preservedLocation = preservedLocation
  }
}

/// File input passed to `VideoMergeEngine.runHeadlessShortcutMerge(...)`.
public nonisolated struct HeadlessShortcutInput: Sendable {
  public let fileURL: URL
  public let suggestedFilename: String?
  public let typeIdentifier: String?

  public init(
    fileURL: URL,
    suggestedFilename: String? = nil,
    typeIdentifier: String? = nil
  ) {
    self.fileURL = fileURL
    self.suggestedFilename = suggestedFilename
    self.typeIdentifier = typeIdentifier
  }
}

/// Output summary returned after a merge finishes saving to the Photo Library.
public nonisolated struct MergeResult: Sendable {
  public let savedAssetIdentifier: String?
  public let outputDuration: TimeInterval
  public let sourceAssetIdentifiers: [String]
  public let trimmedDuration: TimeInterval
  public let exportPreset: ExportPresetKind
  public let wasPassthroughEligible: Bool
  public let usedFallbackPreset: Bool
  public let exportDurationMilliseconds: Int
  public let preservedCreationDate: Bool
  public let preservedLocation: Bool

  public init(
    savedAssetIdentifier: String?,
    outputDuration: TimeInterval,
    sourceAssetIdentifiers: [String],
    trimmedDuration: TimeInterval = 0,
    exportPreset: ExportPresetKind = .highestQuality,
    wasPassthroughEligible: Bool = false,
    usedFallbackPreset: Bool = false,
    exportDurationMilliseconds: Int = 0,
    preservedCreationDate: Bool = false,
    preservedLocation: Bool = false
  ) {
    self.savedAssetIdentifier = savedAssetIdentifier
    self.outputDuration = outputDuration
    self.sourceAssetIdentifiers = sourceAssetIdentifiers
    self.trimmedDuration = trimmedDuration
    self.exportPreset = exportPreset
    self.wasPassthroughEligible = wasPassthroughEligible
    self.usedFallbackPreset = usedFallbackPreset
    self.exportDurationMilliseconds = exportDurationMilliseconds
    self.preservedCreationDate = preservedCreationDate
    self.preservedLocation = preservedLocation
  }
}

/// Errors produced by `VideoMergeEngine`.
public nonisolated enum VideoMergeError: LocalizedError, Sendable {
  case insufficientClips
  case photoLibraryAccessDenied
  case unreadableVideo
  case compositionFailed(String)
  case exportFailed(String)
  case cancelled

  public var errorDescription: String? {
    switch self {
    case .insufficientClips:
      "Select at least 2 videos to merge, or enable Auto-Trim to Fixed Intervals to trim a single clip."
    case .photoLibraryAccessDenied:
      "Photo Library access is needed to save your video. You can update access in Settings."
    case .unreadableVideo:
      "One of the selected videos could not be loaded."
    case .compositionFailed(let reason):
      "Could not build video composition: \(reason)"
    case .exportFailed(let reason):
      "Export failed: \(reason)"
    case .cancelled:
      "Export cancelled."
    }
  }
}

/// Handles loading shared videos, resolving PhotoKit metadata, normalizing mixed orientations,
/// applying transitions and auto-trimming, exporting safely within Share Extension memory limits,
/// saving to Photos, and optionally deleting source clips.
public actor VideoMergeEngine {
  /// Low-resolution thumbnail cap to keep Share Extension memory well under 120 MB.
  public nonisolated static let thumbnailMaxSize = CGSize(width: 240, height: 240)

  /// Subdirectory under the shared App Group container used to stage incoming Share Sheet clip copies.
  nonisolated static let inputDirectoryName = "MontageInput"

  /// Subdirectory under the shared App Group container used to stage temporary video exports.
  nonisolated static let exportDirectoryName = "MontageExports"

  /// Shared App Group directory where incoming Share Sheet and `PHPicker` clips are staged so
  /// orphaned files from terminated extension sessions can also be swept on host app launch.
  nonisolated static var inputStagingRootURL: URL {
    AppSettings.sharedContainerURL.appendingPathComponent(inputDirectoryName, isDirectory: true)
  }

  /// Shared App Group directory where temporary merged exports are written prior to PhotoKit save.
  nonisolated static var exportStagingRootURL: URL {
    AppSettings.sharedContainerURL.appendingPathComponent(exportDirectoryName, isDirectory: true)
  }

  /// Canonical session directories currently owned by live Share Sheet sessions in this process,
  /// protected from age-based sweeps if a session remains open longer than `staleTemporaryFileAge`.
  private nonisolated static let activeSessionDirectories = LockedValue<Set<URL>>([])

  /// Most recent heartbeat timestamp flushed to disk per canonical session directory so rapid
  /// back-to-back `@MainActor` UI interactions coalesce synchronous `.atomic` writes.
  private nonisolated static let lastHeartbeatWriteByDirectory = LockedValue<[URL: Date]>([:])

  /// Minimum delta between consecutive heartbeat disk writes for an existing session marker.
  nonisolated static let minimumHeartbeatWriteInterval: TimeInterval = 5.0

  /// Default age threshold (1 hour) after which abandoned temporary files are swept.
  public nonisolated static let staleTemporaryFileAge: TimeInterval = 3600

  /// Lock-free heartbeat marker written inside each active `MontageInput/<UUID>/` session
  /// directory so sibling processes (`Montage.app` vs. `ShareExtension.appex`) never sweep an open
  /// session while still avoiding shared-container file locks (`0xdead10cc`).
  nonisolated static let sessionHeartbeatFilename = ".montage-session-heartbeat"

  /// Standard 600 Hz timescale evenly divisible by 24, 25, 30, 50, and 60 fps.
  private static let compositionTimescale: CMTimeScale = MergeConfiguration.compositionTimescale

  /// Solid black letterbox/pillarbox fill for mismatched clip orientations and dip-to-black.
  private static let blackColor = CGColor(red: 0, green: 0, blue: 0, alpha: 1)

  /// Brief fade-out applied at the cut point when auto-trim shortens the output.
  private static let autoTrimFadeOutSeconds: TimeInterval = 0.3

  /// Compiled anchored ISO 6709 coordinate regex supporting decimal degrees, degrees-minutes,
  /// degrees-minutes-seconds, optional altitude, and optional CRS suffix (e.g. `CRSWGS_84`).
  private nonisolated static let iso6709Regex = try? NSRegularExpression(
    pattern: #"^([+-]\d+(?:\.\d+)?)([+-]\d+(?:\.\d+)?)([+-]\d+(?:\.\d+)?)?(?:CRS[A-Za-z0-9_.-]+)?$"#
  )

  nonisolated struct CachedBaseTrackMetadata: @unchecked Sendable {
    let asset: AVURLAsset
    let videoTrack: AVAssetTrack
    let rawAudioTrack: AVAssetTrack?
    let assetDuration: CMTime
    let rawVideoTimeRange: CMTimeRange
    let videoSegments: [AVAssetTrackSegment]
    let naturalSize: CGSize
    let preferredTransform: CGAffineTransform
    let nominalFrameRate: Float
    let videoCodecType: FourCharCode?
    let colorProfile: VideoColorProfile
    let audioCodecType: FourCharCode?
    let activeAudioTimeRange: CMTimeRange?
  }

  nonisolated struct LoudnessCacheKey: Hashable, Sendable {
    let fileStamp: StagedMediaFileStamp
    let startTick600: Int64
    let durationTick600: Int64
  }

  nonisolated struct CachedLoudnessValue: Sendable {
    let dbfs: Double?
  }

  nonisolated static let baseTrackMetadataCache = BoundedMediaAnalysisCache<
    StagedMediaFileStamp,
    CachedBaseTrackMetadata
  >(maxEntries: 64)

  nonisolated static let loudnessDBFSCache = BoundedMediaAnalysisCache<
    LoudnessCacheKey,
    CachedLoudnessValue
  >(maxEntries: 64)

  nonisolated static func evictCachedMediaAnalysis(for fileOrDirectoryURL: URL) {
    let targetCanonicalPath = StagedMediaFileStamp.canonicalPath(for: fileOrDirectoryURL)
    baseTrackMetadataCache.evictEntries { key in
      return key.matchesPathOrDirectory(targetCanonicalPath)
    }
    loudnessDBFSCache.evictEntries { key in
      return key.fileStamp.matchesPathOrDirectory(targetCanonicalPath)
    }
    BackgroundMusicVocalDetector.evictCachedAnalyses(matchingPath: targetCanonicalPath)
  }

  nonisolated static func baseTrackCacheStats(
    for fileOrDirectoryURL: URL
  ) -> BoundedMediaAnalysisCache<StagedMediaFileStamp, CachedBaseTrackMetadata>.ScopedCacheStats {
    let canonical = StagedMediaFileStamp.canonicalPath(for: fileOrDirectoryURL)
    return baseTrackMetadataCache.stats { key in
      return key.matchesPathOrDirectory(canonical)
    }
  }

  nonisolated static func loudnessCacheStats(
    for fileOrDirectoryURL: URL
  ) -> BoundedMediaAnalysisCache<LoudnessCacheKey, CachedLoudnessValue>.ScopedCacheStats {
    let canonical = StagedMediaFileStamp.canonicalPath(for: fileOrDirectoryURL)
    return loudnessDBFSCache.stats { key in
      return key.fileStamp.matchesPathOrDirectory(canonical)
    }
  }

  nonisolated static func clearMediaAnalysisCaches() {
    baseTrackMetadataCache.removeAll()
    loudnessDBFSCache.removeAll()
    BackgroundMusicVocalDetector.clearSourceAnalysisCache()
  }

  private let assetExporter: any VideoAssetExporting
  private let photoLibrary: any PhotoLibraryControlling
  private let livePhotoExtractor: any LivePhotoVideoExtracting
  private let staticPhotoExtractor: any StaticPhotoVideoExtracting
  private let locationPlaceResolver: any LocationPlaceResolving
  private let thumbnailGenerator = VideoThumbnailGenerator.shared
  private let compositionBuilder = VideoCompositionBuilder.shared
  private let resourceCompatibility = PhotoAssetResourceCompatibility.shared

  public init() {
    self.assetExporter = VideoAssetExporter.shared
    self.photoLibrary = SystemPhotoLibraryController.shared
    self.livePhotoExtractor = LivePhotoVideoExtractor.shared
    self.staticPhotoExtractor = StaticPhotoVideoExtractor.shared
    self.locationPlaceResolver = ReverseGeocoderCompatibility.shared
  }

  init(
    assetExporter: any VideoAssetExporting = VideoAssetExporter.shared,
    photoLibrary: any PhotoLibraryControlling = SystemPhotoLibraryController.shared,
    livePhotoExtractor: any LivePhotoVideoExtracting = LivePhotoVideoExtractor.shared,
    staticPhotoExtractor: any StaticPhotoVideoExtracting = StaticPhotoVideoExtractor.shared,
    locationPlaceResolver: any LocationPlaceResolving = ReverseGeocoderCompatibility.shared
  ) {
    self.assetExporter = assetExporter
    self.photoLibrary = photoLibrary
    self.livePhotoExtractor = livePhotoExtractor
    self.staticPhotoExtractor = staticPhotoExtractor
    self.locationPlaceResolver = locationPlaceResolver
  }

  // MARK: - Loading Shared Clips

  /// Extracts videos, Live Photos, and static photos from `NSExtensionItem`s, copies them to a
  /// temporary directory, generates low-memory thumbnails, and resolves matching `PHAsset`
  /// metadata when authorized.
  public func loadClips(
    from extensionItems: [NSExtensionItem],
    maxCount: Int? = nil,
    onProgress: (@Sendable (Int, Int) -> Void)? = nil
  ) async throws -> [ClipItem] {
    let mediaProviders = extractAllMediaProviders(from: extensionItems)
    return try await loadClips(
      from: mediaProviders,
      maxCount: maxCount,
      onProgress: onProgress
    )
  }

  /// Extracts video, Live Photo, and static photo attachments from item providers (such as Share
  /// Extension items or `PHPickerViewController` results), copies them to a temporary directory,
  /// generates low-memory thumbnails, and resolves matching `PHAsset` metadata when authorized.
  public func loadClips(
    from providers: [NSItemProvider],
    assetIdentifiers: [String?] = [],
    maxCount: Int? = nil,
    onProgress: (@Sendable (Int, Int) -> Void)? = nil
  ) async throws -> [ClipItem] {
    var mediaEntries: [(provider: NSItemProvider, assetIdentifier: String?)] = []
    mediaEntries.reserveCapacity(providers.count)

    for (index, provider) in providers.enumerated() {
      let assetIdentifier: String?
      if index < assetIdentifiers.count {
        assetIdentifier = assetIdentifiers[index]
      } else {
        assetIdentifier = nil
      }

      if isMovieOrVideoProvider(provider)
        || livePhotoExtractor.isLivePhotoProvider(provider)
        || staticPhotoExtractor.isStaticPhotoProvider(provider)
      {
        mediaEntries.append((provider: provider, assetIdentifier: assetIdentifier))
      }
    }

    Self.cleanupStaleTemporaryFiles()

    if let maxCount, maxCount <= 0 {
      return []
    }

    guard !mediaEntries.isEmpty else {
      return []
    }

    let targetTotal: Int
    if let maxCount {
      targetTotal = min(mediaEntries.count, maxCount)
    } else {
      targetTotal = mediaEntries.count
    }

    let inputRoot = Self.inputStagingRootURL
    try Self.ensureStagingDirectoryExists(at: inputRoot)
    let sessionDir = inputRoot.appendingPathComponent(UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: sessionDir, withIntermediateDirectories: true)
    Self.registerActiveSessionDirectory(sessionDir)

    var shouldRetainSessionDirectory = false
    defer {
      if !shouldRetainSessionDirectory {
        Self.evictCachedMediaAnalysis(for: sessionDir)
        Self.unregisterActiveSessionDirectory(sessionDir)
        try? FileManager.default.removeItem(at: sessionDir)
      }
    }

    var loadedClips: [ClipItem] = []
    loadedClips.reserveCapacity(targetTotal)

    for (index, entry) in mediaEntries.enumerated() {
      if let maxCount, loadedClips.count >= maxCount {
        break
      }

      try Task.checkCancellation()
      onProgress?(min(loadedClips.count + 1, targetTotal), targetTotal)

      if let clip = try await loadSingleClip(
        from: entry.provider,
        index: index,
        assetLocalIdentifier: entry.assetIdentifier,
        destinationDirectory: sessionDir
      ) {
        loadedClips.append(clip)
      }
    }

    try Task.checkCancellation()

    // Match back to PHAssets when Photo Library access is granted so we can preserve
    // exact dates/locations, Slo-Mo speed ramps, and post-merge cleanup eligibility.
    if photoLibrary.authorizationStatus().allowsPhotoAccess {
      try Task.checkCancellation()
      loadedClips = photoLibrary.resolvePhotoAssets(
        for: loadedClips,
        defaultResolver: { [self] clips in
          self.resolvePhotoAssets(for: clips)
        }
      )
      loadedClips = try await enrichSloMoSegmentsIfNeeded(for: loadedClips)
    }

    try Task.checkCancellation()
    shouldRetainSessionDirectory = !loadedClips.isEmpty
    if shouldRetainSessionDirectory {
      Self.writeSessionHeartbeat(in: sessionDir)
    }

    return loadedClips
  }

  /// Refreshes the lock-free cross-process heartbeat timestamp for every staged input session
  /// directory referenced by `clips`.
  public nonisolated func refreshTemporaryFilesHeartbeat(for clips: [ClipItem]) {
    Self.refreshSessionHeartbeats(for: clips)
  }

  /// Removes the temporary input video file for a single removed clip without touching
  /// sibling files in the session directory.
  public nonisolated func cleanupTemporaryFile(for clip: ClipItem) {
    Self.evictCachedMediaAnalysis(for: clip.fileURL)
    let parentDir = clip.fileURL.deletingLastPathComponent()
    guard parentDir.pathComponents.contains(Self.inputDirectoryName) else {
      return
    }

    try? FileManager.default.removeItem(at: clip.fileURL)
  }

  /// Removes temporary input video files copied for a Share Extension session.
  public nonisolated func cleanupTemporaryFiles(for clips: [ClipItem]) {
    var parentDirs: Set<URL> = []
    for clip in clips {
      Self.evictCachedMediaAnalysis(for: clip.fileURL)
      let parentDir = clip.fileURL.deletingLastPathComponent()
      guard parentDir.pathComponents.contains(Self.inputDirectoryName) else {
        continue
      }

      parentDirs.insert(parentDir)
      try? FileManager.default.removeItem(at: clip.fileURL)
    }

    for dir in parentDirs {
      Self.evictCachedMediaAnalysis(for: dir)
      Self.unregisterActiveSessionDirectory(dir)
      try? FileManager.default.removeItem(at: dir)
    }
  }

  /// Removes orphaned staging directories and temporary exports older than `olderThan` seconds
  /// (for example, files left behind if iOS terminates the Share Extension mid-export), while
  /// skipping any active in-process session directories, sibling-process sessions with a fresh
  /// lock-free heartbeat, and explicit `excluding` paths.
  public nonisolated static func cleanupStaleTemporaryFiles(
    olderThan age: TimeInterval = staleTemporaryFileAge,
    now: Date = Date(),
    directories: [URL]? = nil,
    excluding excludedDirectories: Set<URL> = []
  ) {
    let targetDirectories =
      directories ?? [
        inputStagingRootURL,
        FileManager.default.temporaryDirectory.appendingPathComponent(
          inputDirectoryName,
          isDirectory: true
        ),
        exportStagingRootURL,
      ]

    var protectedDirectories = activeSessionDirectories.value
    for excluded in excludedDirectories {
      protectedDirectories.insert(canonicalDirectoryURL(excluded))
    }

    let cutoff = now.addingTimeInterval(-max(0, age))
    let keys: Set<URLResourceKey> = [.contentModificationDateKey, .creationDateKey]

    for directory in targetDirectories {
      guard
        let entries = try? FileManager.default.contentsOfDirectory(
          at: directory,
          includingPropertiesForKeys: Array(keys),
          options: [.skipsHiddenFiles]
        )
      else {
        continue
      }

      for entry in entries {
        let canonicalEntry = canonicalDirectoryURL(entry)
        if protectedDirectories.contains(canonicalEntry) {
          continue
        }

        if let heartbeatDate = readSessionHeartbeatDate(in: entry, now: now) {
          if heartbeatDate >= cutoff {
            continue
          }

          evictCachedMediaAnalysis(for: entry)
          try? FileManager.default.removeItem(at: entry)
          lastHeartbeatWriteByDirectory.withLock { timestamps in
            _ = timestamps.removeValue(forKey: canonicalEntry)
          }
          continue
        }

        guard let values = try? entry.resourceValues(forKeys: keys) else {
          continue
        }

        let timestamp = values.contentModificationDate ?? values.creationDate
        if let timestamp, timestamp < cutoff {
          evictCachedMediaAnalysis(for: entry)
          try? FileManager.default.removeItem(at: entry)
          lastHeartbeatWriteByDirectory.withLock { timestamps in
            _ = timestamps.removeValue(forKey: canonicalEntry)
          }
        }
      }
    }
  }

  nonisolated static func refreshSessionHeartbeats(
    for clips: [ClipItem],
    at date: Date = Date()
  ) {
    var sessionDirectories: Set<URL> = []
    for clip in clips {
      let parentDir = clip.fileURL.deletingLastPathComponent()
      if parentDir.pathComponents.contains(inputDirectoryName) {
        sessionDirectories.insert(canonicalDirectoryURL(parentDir))
      }
    }

    for sessionDir in sessionDirectories {
      writeSessionHeartbeat(in: sessionDir, at: date)
    }
  }

  nonisolated static func writeSessionHeartbeat(
    in sessionDirectory: URL,
    at date: Date = Date()
  ) {
    var isDirectory: ObjCBool = false
    guard
      FileManager.default.fileExists(atPath: sessionDirectory.path, isDirectory: &isDirectory),
      isDirectory.boolValue
    else {
      return
    }

    let canonical = canonicalDirectoryURL(sessionDirectory)
    let heartbeatURL = canonical.appendingPathComponent(
      sessionHeartbeatFilename,
      isDirectory: false
    )
    let isWithinCoalesceWindow = lastHeartbeatWriteByDirectory.withLock { timestamps in
      guard let lastWritten = timestamps[canonical] else {
        return false
      }

      if abs(date.timeIntervalSince(lastWritten)) < minimumHeartbeatWriteInterval {
        return true
      } else {
        return false
      }
    }
    if isWithinCoalesceWindow, FileManager.default.fileExists(atPath: heartbeatURL.path) {
      return
    }

    let payload = Data(String(format: "%.6f", date.timeIntervalSince1970).utf8)
    do {
      try payload.write(to: heartbeatURL, options: .atomic)
      lastHeartbeatWriteByDirectory.withLock { timestamps in
        if timestamps.count >= 256, timestamps[canonical] == nil {
          timestamps.removeAll(keepingCapacity: true)
        }

        timestamps[canonical] = date
      }
    } catch {
      // Active in-process sessions remain protected by activeSessionDirectories.
    }
  }

  nonisolated static func readSessionHeartbeatDate(
    in sessionDirectory: URL,
    now: Date = Date()
  ) -> Date? {
    let heartbeatURL = sessionDirectory.appendingPathComponent(
      sessionHeartbeatFilename,
      isDirectory: false
    )
    guard FileManager.default.fileExists(atPath: heartbeatURL.path) else {
      return nil
    }

    let maxFutureSkewSeconds: TimeInterval = 300
    if let data = try? Data(contentsOf: heartbeatURL),
      let rawString = String(data: data, encoding: .utf8)?
        .trimmingCharacters(in: .whitespacesAndNewlines),
      let epochSeconds = TimeInterval(rawString),
      epochSeconds.isFinite,
      epochSeconds > 0
    {
      let parsedDate = Date(timeIntervalSince1970: epochSeconds)
      if parsedDate <= now.addingTimeInterval(maxFutureSkewSeconds) {
        return parsedDate
      }
    }

    let keys: Set<URLResourceKey> = [.contentModificationDateKey, .creationDateKey]
    if let values = try? heartbeatURL.resourceValues(forKeys: keys),
      let fallbackDate = values.contentModificationDate ?? values.creationDate,
      fallbackDate <= now.addingTimeInterval(maxFutureSkewSeconds)
    {
      return fallbackDate
    }

    return Date.distantPast
  }

  nonisolated static func ensureStagingDirectoryExists(at directoryURL: URL) throws {
    try FileManager.default.createDirectory(at: directoryURL, withIntermediateDirectories: true)
    var mutableURL = directoryURL
    var resourceValues = URLResourceValues()
    resourceValues.isExcludedFromBackup = true
    try? mutableURL.setResourceValues(resourceValues)
  }

  private nonisolated static func canonicalDirectoryURL(_ url: URL) -> URL {
    url.standardizedFileURL.resolvingSymlinksInPath()
  }

  nonisolated static func registerActiveSessionDirectory(_ url: URL) {
    let canonical = canonicalDirectoryURL(url)
    activeSessionDirectories.withLock { directories in
      _ = directories.insert(canonical)
    }
    writeSessionHeartbeat(in: canonical)
  }

  nonisolated static func unregisterActiveSessionDirectory(_ url: URL) {
    let canonical = canonicalDirectoryURL(url)
    activeSessionDirectories.withLock { directories in
      _ = directories.remove(canonical)
    }
    lastHeartbeatWriteByDirectory.withLock { timestamps in
      _ = timestamps.removeValue(forKey: canonical)
    }
    let heartbeatURL = canonical.appendingPathComponent(
      sessionHeartbeatFilename,
      isDirectory: false
    )
    try? FileManager.default.removeItem(at: heartbeatURL)
  }

  // MARK: - Merging and Saving

  /// Returns the current Photo Library read/write authorization status without prompting.
  public nonisolated func photoLibraryAuthorizationStatus() -> PHAuthorizationStatus {
    photoLibrary.authorizationStatus()
  }

  /// Prompts for Photo Library write access when `.notDetermined`, resolves matching `PHAsset`
  /// metadata, and enriches unbaked Slo-Mo speed ramps before export begins.
  public func prepareClipsForMerge(clips: [ClipItem]) async throws -> [ClipItem] {
    Self.refreshSessionHeartbeats(for: clips)
    let wasAuthorizedBeforePrompt = photoLibrary.authorizationStatus().allowsPhotoAccess
    let authorized = await ensurePhotoLibraryWriteAccess()
    if !authorized {
      try Task.checkCancellation()
      throw VideoMergeError.photoLibraryAccessDenied
    }

    try Task.checkCancellation()

    // Resolve PHAsset identifiers and metadata when authorization was just granted at save time
    // or when any clip (including PHPicker clips carrying an identifier loaded while
    // authorization was .notDetermined) has not yet been enriched from PhotoKit.
    let needsPhotoAssetResolution = clips.contains { clip in
      if clip.hasResolvedPhotoAsset {
        return false
      } else {
        return true
      }
    }

    var resolvedClips: [ClipItem]
    if !wasAuthorizedBeforePrompt || needsPhotoAssetResolution {
      resolvedClips = photoLibrary.resolvePhotoAssets(
        for: clips,
        defaultResolver: { [self] pendingClips in
          self.resolvePhotoAssets(for: pendingClips)
        }
      )
    } else {
      resolvedClips = clips
    }

    resolvedClips = try await enrichSloMoSegmentsIfNeeded(for: resolvedClips)
    try Task.checkCancellation()
    return resolvedClips
  }

  /// Composes, transitions, optionally auto-trims, exports, and saves the ordered clips to Photos.
  public func mergeAndSave(
    clips: [ClipItem],
    configuration: MergeConfiguration,
    onPhaseChange: (@Sendable (MergePhase) -> Void)? = nil
  ) async throws -> MergeResult {
    let currentAuthStatus = photoLibrary.authorizationStatus()
    let allowsPendingSingleClipSloMoTrim =
      clips.count == 1
      && (currentAuthStatus == .notDetermined || currentAuthStatus.allowsPhotoAccess)
      && ShareClipListState.canUnresolvedHighFrameRateClipExceedTrimInterval(
        clips[0],
        configuration: configuration
      )
    guard
      configuration.canProcess(clips: clips)
        || allowsPendingSingleClipSloMoTrim
    else {
      throw VideoMergeError.insufficientClips
    }

    onPhaseChange?(.preparing)
    Self.refreshSessionHeartbeats(for: clips)

    var resolvedClips = try await prepareClipsForMerge(clips: clips)
    try Task.checkCancellation()

    if let targetDuration = configuration.highlightMode.targetDurationSeconds {
      for index in resolvedClips.indices where index < clips.count {
        let updatedClip = resolvedClips[index]
        guard
          updatedClip.scaledSegments != clips[index].scaledSegments,
          !updatedClip.isStaticPhoto,
          !updatedClip.hasManualTrimOverride
        else {
          continue
        }

        let sourceTarget =
          configuration.highlightMode.sourceTargetDuration(for: updatedClip.playbackSpeed)
          ?? targetDuration
        if updatedClip.untrimmedDuration > sourceTarget + ClipTrimRange.boundaryTolerance {
          let profile = await SmartHighlightAnalyzer.shared.analyzeClipProfile(for: updatedClip)
          try Task.checkCancellation()
          resolvedClips[index] = updatedClip.withHighlightTrim(
            profile.bestWindow(targetDuration: sourceTarget)
          )
        } else if updatedClip.highlightTrimRange != nil {
          resolvedClips[index] = updatedClip.withHighlightTrim(nil)
        }
      }
    }

    guard configuration.canProcess(clips: resolvedClips) else {
      throw VideoMergeError.insufficientClips
    }

    // 1. Prepare temporary export destination inside the shared App Group container.
    let exportDir = Self.exportStagingRootURL
    try Self.ensureStagingDirectoryExists(at: exportDir)

    let outputURL = exportDir.appendingPathComponent("Montage-\(UUID().uuidString).mov")
    defer {
      try? FileManager.default.removeItem(at: outputURL)
    }

    // 2. Build composition and export using passthrough when eligible, falling back to re-encode.
    let processingStartTime = ProcessInfo.processInfo.systemUptime
    let exportSummary = try await exportMergedClips(
      clips: resolvedClips,
      configuration: configuration,
      outputURL: outputURL,
      onPhaseChange: onPhaseChange
    )

    try Task.checkCancellation()

    // 3. Save exported video to Photo Library and copy the first clip's original date and location.
    onPhaseChange?(.saving)
    let firstClip = resolvedClips.first
    let savedID = try await photoLibrary.saveVideo(
      fileURL: outputURL,
      creationDate: firstClip?.creationDate,
      location: firstClip?.location
    )

    let elapsedMilliseconds = max(
      0,
      Int(((ProcessInfo.processInfo.systemUptime - processingStartTime) * 1000.0).rounded())
    )
    var seenSourceIdentifiers: Set<String> = []
    var sourceAssetIdentifiers: [String] = []
    for (index, clip) in resolvedClips.enumerated() {
      if exportSummary.includedClipIndices.contains(index),
        clip.hasResolvedPhotoAsset,
        let identifier = clip.assetLocalIdentifier,
        seenSourceIdentifiers.insert(identifier).inserted
      {
        sourceAssetIdentifiers.append(identifier)
      }
    }

    return MergeResult(
      savedAssetIdentifier: savedID,
      outputDuration: exportSummary.outputDuration,
      sourceAssetIdentifiers: sourceAssetIdentifiers,
      trimmedDuration: exportSummary.trimmedDuration,
      exportPreset: exportSummary.exportPreset,
      wasPassthroughEligible: exportSummary.wasPassthroughEligible,
      usedFallbackPreset: exportSummary.usedFallbackPreset,
      exportDurationMilliseconds: elapsedMilliseconds,
      preservedCreationDate: firstClip?.creationDate != nil,
      preservedLocation: firstClip?.location != nil
    )
  }

  /// Composes, transitions, optionally auto-trims, exports, and returns a pure output `.mov`
  /// file for Apple Shortcuts without writing to or deleting from the Photo Library.
  public func runHeadlessShortcutMerge(
    inputs: [HeadlessShortcutInput],
    configuration: MergeConfiguration,
    highlightAnalyzer: any HighlightWindowAnalyzing = SmartHighlightAnalyzer.shared
  ) async throws -> HeadlessMergeOutput {
    guard !inputs.isEmpty else {
      throw VideoMergeError.insufficientClips
    }

    let inputRoot = Self.inputStagingRootURL
    try Self.ensureStagingDirectoryExists(at: inputRoot)
    let sessionDir = inputRoot.appendingPathComponent(
      "Shortcut-\(UUID().uuidString)",
      isDirectory: true
    )
    try FileManager.default.createDirectory(at: sessionDir, withIntermediateDirectories: true)
    Self.registerActiveSessionDirectory(sessionDir)
    defer {
      Self.evictCachedMediaAnalysis(for: sessionDir)
      Self.unregisterActiveSessionDirectory(sessionDir)
      try? FileManager.default.removeItem(at: sessionDir)
    }

    var loadedClips: [ClipItem] = []
    loadedClips.reserveCapacity(inputs.count)

    for (index, input) in inputs.enumerated() {
      try Task.checkCancellation()
      if let clip = try await loadHeadlessClip(
        from: input,
        index: index,
        destinationDirectory: sessionDir
      ) {
        loadedClips.append(clip)
      }
    }

    guard !loadedClips.isEmpty else {
      throw VideoMergeError.unreadableVideo
    }

    // Read-only enrichment when Photo Library access is already granted (never prompts or writes).
    if photoLibrary.authorizationStatus().allowsPhotoAccess {
      try Task.checkCancellation()
      loadedClips = photoLibrary.resolvePhotoAssets(
        for: loadedClips,
        defaultResolver: { [self] clips in
          self.resolvePhotoAssets(for: clips)
        }
      )
      loadedClips = try await enrichSloMoSegmentsIfNeeded(for: loadedClips)
    }

    let pureConfig = MergeConfiguration(
      defaultClipOrder: configuration.defaultClipOrder,
      transitionStyle: configuration.transitionStyle,
      deleteSourceClipsAfterMerge: false,
      autoTrimEnabled: configuration.autoTrimEnabled,
      autoTrimInterval: configuration.autoTrimInterval,
      blurredBackgroundFillEnabled: configuration.blurredBackgroundFillEnabled,
      dateAndLocationStampsEnabled: configuration.dateAndLocationStampsEnabled,
      highlightMode: configuration.highlightMode,
      backgroundMusic: configuration.backgroundMusic
    )

    var processedClips = pureConfig.defaultClipOrder.sorted(loadedClips)
    if pureConfig.highlightMode.isEnabled {
      for index in processedClips.indices {
        try Task.checkCancellation()
        let clip = processedClips[index]
        if clip.isStaticPhoto {
          if pureConfig.highlightMode == .threeSeconds,
            let photoTarget = pureConfig.highlightMode.targetDurationSeconds
          {
            let trim = ClipTrimRange.normalized(
              start: 0,
              end: photoTarget,
              untrimmedDuration: clip.untrimmedDuration
            )
            processedClips[index] = clip.withHighlightTrim(trim)
          }
        } else if let sourceTarget = pureConfig.highlightMode.sourceTargetDuration(
          for: clip.playbackSpeed
        ),
          clip.untrimmedDuration > sourceTarget + ClipTrimRange.boundaryTolerance
        {
          let profile = await highlightAnalyzer.analyzeClipProfile(for: clip)
          processedClips[index] = clip.withHighlightTrim(
            profile.bestWindow(targetDuration: sourceTarget)
          )
        }
      }
    }

    guard pureConfig.canProcess(clips: processedClips) else {
      throw VideoMergeError.insufficientClips
    }

    let exportRoot = Self.exportStagingRootURL
    try Self.ensureStagingDirectoryExists(at: exportRoot)
    let exportID = UUID().uuidString
    let shortcutExportDir = exportRoot.appendingPathComponent(
      "Shortcut-\(exportID)",
      isDirectory: true
    )
    try Self.ensureStagingDirectoryExists(at: shortcutExportDir)
    Self.registerActiveSessionDirectory(shortcutExportDir)
    let outputURL = shortcutExportDir.appendingPathComponent("Montage-\(exportID).mov")

    let processingStartTime = ProcessInfo.processInfo.systemUptime
    let exportSummary: ExportSummary
    do {
      exportSummary = try await exportMergedClips(
        clips: processedClips,
        configuration: pureConfig,
        outputURL: outputURL
      )
      Self.unregisterActiveSessionDirectory(shortcutExportDir)
      let exportCompletionDate = Date()
      try? FileManager.default.setAttributes(
        [
          .creationDate: exportCompletionDate,
          .modificationDate: exportCompletionDate,
        ],
        ofItemAtPath: shortcutExportDir.path
      )
    } catch {
      Self.unregisterActiveSessionDirectory(shortcutExportDir)
      try? FileManager.default.removeItem(at: shortcutExportDir)
      throw error
    }

    let elapsedMilliseconds = max(
      0,
      Int(((ProcessInfo.processInfo.systemUptime - processingStartTime) * 1000.0).rounded())
    )
    let firstClip = processedClips.first
    let staticPhotoCount = processedClips.filter(\.isStaticPhoto).count

    return HeadlessMergeOutput(
      outputURL: outputURL,
      outputDuration: exportSummary.outputDuration,
      clipCount: processedClips.count,
      staticPhotoCount: staticPhotoCount,
      trimmedDuration: exportSummary.trimmedDuration,
      exportPreset: exportSummary.exportPreset,
      wasPassthroughEligible: exportSummary.wasPassthroughEligible,
      usedFallbackPreset: exportSummary.usedFallbackPreset,
      exportDurationMilliseconds: elapsedMilliseconds,
      preservedCreationDate: firstClip?.creationDate != nil,
      preservedLocation: firstClip?.location != nil
    )
  }

  /// Composes, transitions, optionally auto-trims, and exports ordered clips directly to `outputURL`.
  /// Separated from Photo Library saving so the video processing pipeline can be verified end-to-end.
  func mergeToFile(
    clips: [ClipItem],
    configuration: MergeConfiguration,
    outputURL: URL,
    onPhaseChange: (@Sendable (MergePhase) -> Void)? = nil
  ) async throws -> TimeInterval {
    guard configuration.canProcess(clips: clips) else {
      throw VideoMergeError.insufficientClips
    }

    onPhaseChange?(.preparing)
    let summary = try await exportMergedClips(
      clips: clips,
      configuration: configuration,
      outputURL: outputURL,
      onPhaseChange: onPhaseChange
    )
    return summary.outputDuration
  }

  /// Builds a live `PreviewCompositionSpec` directly from staged clips with full orientation
  /// normalization, transitions, muted-clip audio omission, loud-outlier leveling, Slo-Mo speed
  /// ramps, and Auto-Trim playback bounds—requiring zero temporary file export.
  public func makePreviewComposition(
    clips: [ClipItem],
    configuration: MergeConfiguration
  ) async throws -> PreviewCompositionSpec {
    guard !clips.isEmpty else {
      throw VideoMergeError.insufficientClips
    }

    Self.refreshSessionHeartbeats(for: clips)
    let prepared = try await buildComposition(
      clips: clips,
      configuration: configuration,
      trimCompositionToExportRange: true
    )
    return PreviewCompositionSpec(
      composition: prepared.composition,
      videoComposition: prepared.videoComposition,
      audioMix: prepared.audioMix,
      playbackEndTime: prepared.exportTimeRange?.end,
      outputDuration: prepared.outputDuration
    )
  }

  /// Returns `true` when the clips and configuration qualify for lossless passthrough export.
  func canUsePassthroughExport(
    clips: [ClipItem],
    configuration: MergeConfiguration
  ) async throws -> Bool {
    guard configuration.canProcess(clips: clips) else {
      return false
    }

    let prepared = try await buildComposition(clips: clips, configuration: configuration)
    return prepared.canUsePassthrough
  }

  private func exportMergedClips(
    clips: [ClipItem],
    configuration: MergeConfiguration,
    outputURL: URL,
    onPhaseChange: (@Sendable (MergePhase) -> Void)? = nil
  ) async throws -> ExportSummary {
    let prepared = try await buildComposition(clips: clips, configuration: configuration)
    if clips.count == 1,
      !clips[0].hasActiveTrimRange,
      !clips[0].isSpedUp,
      prepared.exportTimeRange == nil
    {
      throw VideoMergeError.insufficientClips
    }

    try Task.checkCancellation()

    let exportMetadata = Self.makeQuickTimeExportMetadata(
      creationDate: clips.first?.creationDate,
      location: clips.first?.location
    )

    onPhaseChange?(.merging(0))
    let exportOutcome = try await exportComposition(
      prepared.composition,
      videoComposition: prepared.videoComposition,
      sdrFallbackVideoComposition: prepared.sdrFallbackVideoComposition,
      audioMix: prepared.audioMix,
      timeRange: prepared.exportTimeRange,
      metadata: exportMetadata,
      canUsePassthrough: prepared.canUsePassthrough,
      to: outputURL,
      onProgress: { progress in
        onPhaseChange?(.merging(progress))
      }
    )

    if let creationDate = clips.first?.creationDate {
      try? FileManager.default.setAttributes(
        [
          .creationDate: creationDate,
          .modificationDate: creationDate,
        ],
        ofItemAtPath: outputURL.path
      )
    }

    return ExportSummary(
      outputDuration: prepared.outputDuration,
      trimmedDuration: prepared.trimmedDuration,
      includedClipIndices: prepared.includedClipIndices,
      exportPreset: exportOutcome.presetKind,
      wasPassthroughEligible: prepared.canUsePassthrough,
      usedFallbackPreset: exportOutcome.usedFallback
    )
  }

  /// Prompts the user via PhotoKit to delete unprotected source clips after a merge is saved,
  /// skipping any items that are marked as Favorites or belong to user albums.
  public func performSourceAssetCleanup(
    localIdentifiers: [String]
  ) async throws -> SourceCleanupExecutionResult {
    guard !localIdentifiers.isEmpty else {
      return .skippedNoDeletableAssets
    }

    guard photoLibrary.authorizationStatus().allowsPhotoAccess else {
      return .skippedNoDeletableAssets
    }

    return try await photoLibrary.deleteSourceAssets(localIdentifiers: localIdentifiers)
  }

  /// Prompts the user via PhotoKit to delete unprotected source clips after a merge is saved.
  /// Returns `true` if deleted, or `false` if no unprotected assets were eligible or the user declined.
  public func deleteSourceAssets(localIdentifiers: [String]) async throws -> Bool {
    let result = try await performSourceAssetCleanup(localIdentifiers: localIdentifiers)
    return result.didDeleteAssets
  }

  /// Filters resolved source asset cleanup candidates down to unique, unprotected local identifiers
  /// eligible for PhotoKit deletion (excluding favorited items and items saved in user albums).
  nonisolated static func deletableSourceAssetIdentifiers(
    from candidates: [SourceCleanupAssetCandidate]
  ) -> [String] {
    var seen: Set<String> = []
    var deletable: [String] = []
    deletable.reserveCapacity(candidates.count)

    for candidate in candidates {
      if candidate.isProtectedFromCleanup {
        continue
      }

      if seen.insert(candidate.localIdentifier).inserted {
        deletable.append(candidate.localIdentifier)
      }
    }

    return deletable
  }

  // MARK: - Orientation and Transform Normalization

  /// Computes an affine transform that applies `preferredTransform`, normalizes the origin
  /// back to `(0, 0)`, scales aspect-to-fit inside `renderSize`, and centers the video frame
  /// so mixed portrait and landscape clips never appear sideways, stretched, or cropped.
  public nonisolated static func normalizedTransform(
    naturalSize: CGSize,
    preferredTransform: CGAffineTransform,
    renderSize: CGSize
  ) -> CGAffineTransform {
    let rawRect = CGRect(origin: .zero, size: naturalSize)
    let transformedRect = rawRect.applying(preferredTransform)
    let orientedWidth = abs(transformedRect.width)
    let orientedHeight = abs(transformedRect.height)

    guard orientedWidth > 0, orientedHeight > 0, renderSize.width > 0, renderSize.height > 0 else {
      return preferredTransform
    }

    let originFix = CGAffineTransform(
      translationX: -transformedRect.minX,
      y: -transformedRect.minY
    )

    let scale = min(renderSize.width / orientedWidth, renderSize.height / orientedHeight)
    let scaledWidth = orientedWidth * scale
    let scaledHeight = orientedHeight * scale

    let offsetX = (renderSize.width - scaledWidth) / 2.0
    let offsetY = (renderSize.height - scaledHeight) / 2.0

    return
      preferredTransform
      .concatenating(originFix)
      .concatenating(CGAffineTransform(scaleX: scale, y: scale))
      .concatenating(CGAffineTransform(translationX: offsetX, y: offsetY))
  }

  /// Computes an affine transform that applies `preferredTransform`, normalizes the origin back
  /// to `(0, 0)`, scales aspect-to-fill across `renderSize`, and centers the frame for blurred
  /// background rendering.
  public nonisolated static func aspectFillTransform(
    naturalSize: CGSize,
    preferredTransform: CGAffineTransform,
    renderSize: CGSize
  ) -> CGAffineTransform {
    let rawRect = CGRect(origin: .zero, size: naturalSize)
    let transformedRect = rawRect.applying(preferredTransform)
    let orientedWidth = abs(transformedRect.width)
    let orientedHeight = abs(transformedRect.height)

    guard orientedWidth > 0, orientedHeight > 0, renderSize.width > 0, renderSize.height > 0 else {
      return preferredTransform
    }

    let originFix = CGAffineTransform(
      translationX: -transformedRect.minX,
      y: -transformedRect.minY
    )

    let scale = max(renderSize.width / orientedWidth, renderSize.height / orientedHeight)
    let scaledWidth = orientedWidth * scale
    let scaledHeight = orientedHeight * scale

    let offsetX = (renderSize.width - scaledWidth) / 2.0
    let offsetY = (renderSize.height - scaledHeight) / 2.0

    return
      preferredTransform
      .concatenating(originFix)
      .concatenating(CGAffineTransform(scaleX: scale, y: scale))
      .concatenating(CGAffineTransform(translationX: offsetX, y: offsetY))
  }

  /// Returns `true` when an aspect-fitted foreground frame leaves uncovered letterbox or
  /// pillarbox bars inside `renderSize`.
  public nonisolated static func needsBackgroundFill(
    naturalSize: CGSize,
    foregroundTransform: CGAffineTransform,
    renderSize: CGSize
  ) -> Bool {
    guard renderSize.width > 0, renderSize.height > 0 else {
      return false
    }

    let fittedRect = CGRect(origin: .zero, size: naturalSize)
      .applying(foregroundTransform)
      .standardized
    let coversWidth = fittedRect.minX <= 1.0 && fittedRect.maxX >= renderSize.width - 1.0
    let coversHeight = fittedRect.minY <= 1.0 && fittedRect.maxY >= renderSize.height - 1.0
    if coversWidth && coversHeight {
      return false
    } else {
      return true
    }
  }

  // MARK: - Private Composition Builder

  private struct LoadedTrackInfo {
    let fileStamp: StagedMediaFileStamp?
    let asset: AVURLAsset
    let videoTrack: AVAssetTrack
    let audioTrack: AVAssetTrack?
    let activeAudioTimeRange: CMTimeRange?
    let videoTimeRange: CMTimeRange
    let scaledSegments: [TimeScaledSegment]?
    let hasTrimRange: Bool
    let isStaticPhoto: Bool
    let staticPhotoBackgroundCacheID: UUID?
    let kenBurnsAnchor: KenBurnsAnchor?
    let naturalSize: CGSize
    let preferredTransform: CGAffineTransform
    let nominalFrameRate: Float
    let videoCodecType: FourCharCode?
    let audioCodecType: FourCharCode?
    let colorProfile: VideoColorProfile

    var hasTimeScaling: Bool {
      guard let scaledSegments, !scaledSegments.isEmpty else {
        return false
      }

      return scaledSegments.contains { segment in
        return segment.isTimeScaled
      }
    }

    var duration: CMTime {
      if hasTimeScaling, let scaledSegments {
        let total = TimeScaledSegment.totalTargetDuration(of: scaledSegments)
        if total.isValid, total.isNumeric, CMTimeCompare(total, .zero) > 0 {
          return total
        }
      }

      return videoTimeRange.duration
    }
  }

  private struct PreparedComposition {
    let composition: AVMutableComposition
    let videoComposition: AVVideoComposition
    let sdrFallbackVideoComposition: AVVideoComposition?
    let audioMix: AVMutableAudioMix?
    let exportTimeRange: CMTimeRange?
    let outputDuration: TimeInterval
    let trimmedDuration: TimeInterval
    let includedClipIndices: Set<Int>
    let canUsePassthrough: Bool
  }

  private struct ExportAttempt {
    let preset: String
    let presetKind: ExportPresetKind
    let videoComposition: AVVideoComposition?
    let audioMix: AVAudioMix?
  }

  private struct ExportSummary {
    let outputDuration: TimeInterval
    let trimmedDuration: TimeInterval
    let includedClipIndices: Set<Int>
    let exportPreset: ExportPresetKind
    let wasPassthroughEligible: Bool
    let usedFallbackPreset: Bool
  }

  private struct AudioLaneVolumeSchedule {
    enum Event {
      case point(time: CMTime, volume: Float)
      case ramp(timeRange: CMTimeRange, startVolume: Float, endVolume: Float)
    }

    let track: AVMutableCompositionTrack
    private let initialVolume: Float
    private var events: [Event] = []

    init(track: AVMutableCompositionTrack, initialVolume: Float) {
      self.track = track
      self.initialVolume = initialVolume
    }

    mutating func setVolume(_ volume: Float, at time: CMTime) {
      events.append(.point(time: time, volume: volume))
    }

    mutating func addRamp(from startVolume: Float, to endVolume: Float, timeRange: CMTimeRange) {
      events.append(.ramp(timeRange: timeRange, startVolume: startVolume, endVolume: endVolume))
    }

    func volume(at queryTime: CMTime) -> Float {
      var currentVolume = initialVolume
      for event in events {
        switch event {
        case .point(let time, let volume):
          if CMTimeCompare(time, queryTime) <= 0 {
            currentVolume = volume
          }

        case .ramp(let range, let startVolume, let endVolume):
          if CMTimeCompare(queryTime, range.start) < 0 {
            continue
          }

          if CMTimeCompare(queryTime, range.end) >= 0 {
            currentVolume = endVolume
          } else {
            let durationSeconds = range.duration.seconds
            if durationSeconds > 0 {
              let elapsedSeconds = CMTimeSubtract(queryTime, range.start).seconds
              let fraction = Float(max(0.0, min(1.0, elapsedSeconds / durationSeconds)))
              currentVolume = startVolume + ((endVolume - startVolume) * fraction)
            } else {
              currentVolume = endVolume
            }
          }
        }
      }

      return currentVolume
    }

    mutating func applyFadeOut(over fadeRange: CMTimeRange) {
      let fadeStart = fadeRange.start
      let startVolume = volume(at: fadeStart)
      var trimmedEvents: [Event] = []
      trimmedEvents.reserveCapacity(events.count + 1)

      for event in events {
        switch event {
        case .point(let time, _):
          if CMTimeCompare(time, fadeStart) < 0 {
            trimmedEvents.append(event)
          }

        case .ramp(let range, let rampStartVolume, _):
          if CMTimeCompare(range.end, fadeStart) <= 0 {
            trimmedEvents.append(event)
          } else if CMTimeCompare(range.start, fadeStart) < 0 {
            let truncatedRange = CMTimeRange(start: range.start, end: fadeStart)
            if CMTimeCompare(truncatedRange.duration, .zero) > 0 {
              trimmedEvents.append(
                .ramp(
                  timeRange: truncatedRange,
                  startVolume: rampStartVolume,
                  endVolume: startVolume
                )
              )
            }
          }
        }
      }

      trimmedEvents.append(
        .ramp(
          timeRange: fadeRange,
          startVolume: startVolume,
          endVolume: 0.0
        )
      )
      events = trimmedEvents
    }

    func makeInputParameters() -> AVMutableAudioMixInputParameters {
      let parameters = AVMutableAudioMixInputParameters(track: track)
      for event in events {
        switch event {
        case .point(let time, let volume):
          parameters.setVolume(volume, at: time)

        case .ramp(let range, let startVolume, let endVolume):
          parameters.setVolumeRamp(
            fromStartVolume: startVolume,
            toEndVolume: endVolume,
            timeRange: range
          )
        }
      }

      return parameters
    }
  }

  private struct BuiltTrackTimeline {
    var videoInstructions: [AVVideoCompositionInstruction]
    var blurredFillInstructions: [BlurredFillVideoCompositionInstruction]
    var audioSchedules: [AudioLaneVolumeSchedule]
    let clipTimelineRanges: [CMTimeRange]
  }

  private func buildComposition(
    clips: [ClipItem],
    configuration: MergeConfiguration,
    trimCompositionToExportRange: Bool = false
  ) async throws -> PreparedComposition {
    let trackInfos = try await loadTrackInfos(for: clips)

    // Determine output canvas renderSize from the first clip's oriented dimensions.
    let renderSize = evenRenderSize(for: trackInfos[0])
    let transforms = trackInfos.map { info in
      Self.normalizedTransform(
        naturalSize: info.naturalSize,
        preferredTransform: info.preferredTransform,
        renderSize: renderSize
      )
    }
    let clipNeedsBackgroundFill = zip(trackInfos, transforms).map { info, transform in
      return Self.needsBackgroundFill(
        naturalSize: info.naturalSize,
        foregroundTransform: transform,
        renderSize: renderSize
      )
    }
    let effectiveClipBackgroundFill = clipNeedsBackgroundFill.map { needsFill in
      if configuration.blurredBackgroundFillEnabled {
        return needsFill
      } else {
        return false
      }
    }
    let clipStamps = try await resolveClipStamps(
      for: clips,
      enabled: configuration.dateAndLocationStampsEnabled
    )

    let clipGains = try Self.measureOutlierAttenuationGains(
      for: trackInfos,
      configuration: configuration
    )
    let hasCustomAudioGain = clipGains.contains { gain in
      return abs(gain - 1.0) > 0.001
    }

    let composition = AVMutableComposition()
    var builtTimeline: BuiltTrackTimeline
    if configuration.transitionStyle == .none || trackInfos.count == 1 {
      builtTimeline = try await buildSequentialTracks(
        in: composition,
        trackInfos: trackInfos,
        transforms: transforms,
        clipNeedsBackgroundFill: effectiveClipBackgroundFill,
        clipStamps: clipStamps,
        clipGains: clipGains
      )
    } else {
      builtTimeline = try await buildTransitionTracks(
        in: composition,
        trackInfos: trackInfos,
        transforms: transforms,
        clipNeedsBackgroundFill: effectiveClipBackgroundFill,
        clipStamps: clipStamps,
        renderSize: renderSize,
        configuration: configuration,
        clipGains: clipGains
      )
    }

    pruneEmptyAudioTracks(in: composition, audioSchedules: &builtTimeline.audioSchedules)

    let fullCompositionDuration = composition.duration
    let fullCompositionSeconds = max(0, fullCompositionDuration.seconds)

    // Apply optional auto-trim to fixed intervals with a smooth 0.3s audio fade-out at the cut.
    let trimResult = applyAutoTrim(
      fullDuration: fullCompositionDuration,
      configuration: configuration,
      audioSchedules: &builtTimeline.audioSchedules
    )

    if trimCompositionToExportRange, let exportTimeRange = trimResult.exportTimeRange {
      let exportEnd = exportTimeRange.end
      if CMTimeCompare(fullCompositionDuration, exportEnd) > 0 {
        composition.removeTimeRange(CMTimeRange(start: exportEnd, end: fullCompositionDuration))
        pruneEmptyAudioTracks(in: composition, audioSchedules: &builtTimeline.audioSchedules)
      }

      let trimmedCompositionEnd = composition.duration
      if CMTimeCompare(trimmedCompositionEnd, .zero) > 0 {
        builtTimeline.videoInstructions = clampVideoInstructions(
          builtTimeline.videoInstructions,
          to: trimmedCompositionEnd
        )
        builtTimeline.blurredFillInstructions = clampBlurredFillInstructions(
          builtTimeline.blurredFillInstructions,
          to: trimmedCompositionEnd
        )
      }
    }

    let includedClipIndices = Self.includedClipIndices(
      for: builtTimeline.clipTimelineRanges,
      exportTimeRange: trimResult.exportTimeRange
    )

    let effectiveOutputEnd: CMTime
    if let exportTimeRange = trimResult.exportTimeRange {
      if trimCompositionToExportRange {
        effectiveOutputEnd = composition.duration
      } else {
        effectiveOutputEnd = exportTimeRange.end
      }
    } else {
      effectiveOutputEnd = fullCompositionDuration
    }

    var attachedBackgroundMusic = false
    let effectiveMusic = configuration.backgroundMusic
    if effectiveMusic.isEnabled,
      CMTimeCompare(effectiveOutputEnd, .zero) > 0,
      trimResult.outputDuration > 0.05
    {
      if let musicSchedule = try await attachBackgroundMusicTrack(
        selection: effectiveMusic,
        to: composition,
        targetEnd: effectiveOutputEnd,
        trackInfos: trackInfos,
        clipTimelineRanges: builtTimeline.clipTimelineRanges,
        includedClipIndices: includedClipIndices,
        clipGains: clipGains
      ) {
        builtTimeline.audioSchedules.append(musicSchedule)
        attachedBackgroundMusic = true
      }
    }

    let needsAudioMix =
      (configuration.transitionStyle != .none
        && trackInfos.count > 1
        && !builtTimeline.audioSchedules.isEmpty)
      || (trimResult.appliedAudioFade && !builtTimeline.audioSchedules.isEmpty)
      || (hasCustomAudioGain && !builtTimeline.audioSchedules.isEmpty)
      || attachedBackgroundMusic
    var includedTrackInfos: [LoadedTrackInfo] = []
    includedTrackInfos.reserveCapacity(trackInfos.count)
    for (index, info) in trackInfos.enumerated() {
      if includedClipIndices.contains(index) {
        includedTrackInfos.append(info)
      }
    }

    let activeTrackInfos: [LoadedTrackInfo]
    if includedTrackInfos.isEmpty {
      activeTrackInfos = trackInfos
    } else {
      activeTrackInfos = includedTrackInfos
    }

    let frameDuration = bestFrameDuration(from: activeTrackInfos)
    let hasHDRClips = activeTrackInfos.contains { info in
      return info.colorProfile.isHDR
    }

    let primaryColorSpace: VideoColorSpaceConfiguration
    if hasHDRClips {
      primaryColorSpace = .hdrHLG
    } else {
      primaryColorSpace = .automatic
    }

    let usesBlurredFill =
      configuration.blurredBackgroundFillEnabled
      && includedClipIndices.contains { index in
        return clipNeedsBackgroundFill[index]
      }
    let usesStamps =
      configuration.dateAndLocationStampsEnabled
      && includedClipIndices.contains { index in
        return clipStamps[index] != nil
      }
    let usesStaticPhotoKenBurns = includedClipIndices.contains { index in
      return trackInfos[index].isStaticPhoto
    }
    let usesCustomCompositor = usesBlurredFill || usesStamps || usesStaticPhotoKenBurns

    let videoComposition: AVVideoComposition
    let sdrFallbackVideoComposition: AVVideoComposition?
    if usesCustomCompositor {
      let primaryInstructions = builtTimeline.blurredFillInstructions.map { instruction in
        return instruction.withColorSpace(primaryColorSpace)
      }
      videoComposition = compositionBuilder.makeVideoComposition(
        renderSize: renderSize,
        frameDuration: frameDuration,
        instructions: primaryInstructions,
        colorSpace: primaryColorSpace,
        customVideoCompositorClass: BlurredFillVideoCompositor.self
      )
      if hasHDRClips {
        let sdrInstructions = builtTimeline.blurredFillInstructions.map { instruction in
          return instruction.withColorSpace(.sdrBT709)
        }
        sdrFallbackVideoComposition = compositionBuilder.makeVideoComposition(
          renderSize: renderSize,
          frameDuration: frameDuration,
          instructions: sdrInstructions,
          colorSpace: .sdrBT709,
          customVideoCompositorClass: BlurredFillVideoCompositor.self
        )
      } else {
        sdrFallbackVideoComposition = nil
      }
    } else {
      videoComposition = compositionBuilder.makeVideoComposition(
        renderSize: renderSize,
        frameDuration: frameDuration,
        instructions: builtTimeline.videoInstructions,
        colorSpace: primaryColorSpace
      )
      if hasHDRClips {
        sdrFallbackVideoComposition = compositionBuilder.makeVideoComposition(
          renderSize: renderSize,
          frameDuration: frameDuration,
          instructions: builtTimeline.videoInstructions,
          colorSpace: .sdrBT709
        )
      } else {
        sdrFallbackVideoComposition = nil
      }
    }

    let audioMix: AVMutableAudioMix?
    if needsAudioMix {
      let mix = AVMutableAudioMix()
      mix.inputParameters = builtTimeline.audioSchedules.map { $0.makeInputParameters() }
      audioMix = mix
    } else {
      audioMix = nil
    }

    let canUsePassthrough = isPassthroughEligible(
      trackInfos: trackInfos,
      configuration: configuration,
      exportTimeRange: trimResult.exportTimeRange,
      needsAudioMix: needsAudioMix,
      usesCustomCompositor: usesCustomCompositor
    )

    let subClipTrimmedSeconds = clips.reduce(0.0) { partial, clip in
      return partial + clip.subClipTrimmedDuration
    }
    let trimmedDuration =
      subClipTrimmedSeconds + max(0, fullCompositionSeconds - trimResult.outputDuration)

    return PreparedComposition(
      composition: composition,
      videoComposition: videoComposition,
      sdrFallbackVideoComposition: sdrFallbackVideoComposition,
      audioMix: audioMix,
      exportTimeRange: trimResult.exportTimeRange,
      outputDuration: trimResult.outputDuration,
      trimmedDuration: trimmedDuration,
      includedClipIndices: includedClipIndices,
      canUsePassthrough: canUsePassthrough
    )
  }

  private enum BaseTrackMetadataLoadOutcome {
    case loaded(CachedBaseTrackMetadata)
    case missingVideoTrack
  }

  private func loadBaseTrackMetadata(
    for fileURL: URL,
    fileStamp: StagedMediaFileStamp?
  ) async throws -> CachedBaseTrackMetadata {
    let outcome = try await loadBaseTrackMetadataOutcome(
      for: fileURL,
      fileStamp: fileStamp,
      treatTrackLoadFailureAsMissingVideo: false
    )
    switch outcome {
    case .loaded(let metadata):
      return metadata

    case .missingVideoTrack:
      throw VideoMergeError.unreadableVideo
    }
  }

  private func loadBaseTrackMetadataOutcome(
    for fileURL: URL,
    fileStamp: StagedMediaFileStamp?,
    treatTrackLoadFailureAsMissingVideo: Bool
  ) async throws -> BaseTrackMetadataLoadOutcome {
    if let fileStamp, let cached = Self.baseTrackMetadataCache.value(for: fileStamp) {
      return .loaded(cached)
    }

    let asset = AVURLAsset(url: fileURL)
    let videoTracks: [AVAssetTrack]
    if treatTrackLoadFailureAsMissingVideo {
      do {
        videoTracks = try await asset.loadTracks(withMediaType: .video)
      } catch is CancellationError {
        throw CancellationError()
      } catch {
        try Task.checkCancellation()
        return .missingVideoTrack
      }
    } else {
      videoTracks = try await asset.loadTracks(withMediaType: .video)
    }

    guard let videoTrack = videoTracks.first else {
      return .missingVideoTrack
    }

    let rawAudioTrack = try await asset.loadTracks(withMediaType: .audio).first

    let (
      trackTimeRange,
      naturalSize,
      preferredTransform,
      frameRate,
      videoFormats
    ) = try await videoTrack.load(
      .timeRange,
      .naturalSize,
      .preferredTransform,
      .nominalFrameRate,
      .formatDescriptions
    )
    let trackSegments = (try? await videoTrack.load(.segments)) ?? []
    let assetDuration = try await asset.load(.duration)

    let audioCodecType: FourCharCode?
    let activeAudioTimeRange: CMTimeRange?
    if let rawAudioTrack {
      async let audioFormatsTask = rawAudioTrack.load(.formatDescriptions)
      async let rawAudioRangeTask = rawAudioTrack.load(.timeRange)
      async let audioSegmentsTask = rawAudioTrack.load(.segments)
      let audioFormats = (try? await audioFormatsTask) ?? []
      audioCodecType = singleMediaSubType(from: audioFormats)
      if let rawAudioRange = try? await rawAudioRangeTask {
        let audioSegments = (try? await audioSegmentsTask) ?? []
        activeAudioTimeRange = Self.activeTrackTimeRange(
          trackTimeRange: rawAudioRange,
          segments: audioSegments
        )
      } else {
        activeAudioTimeRange = nil
      }
    } else {
      audioCodecType = nil
      activeAudioTimeRange = nil
    }

    try Task.checkCancellation()
    let metadata = CachedBaseTrackMetadata(
      asset: asset,
      videoTrack: videoTrack,
      rawAudioTrack: rawAudioTrack,
      assetDuration: assetDuration,
      rawVideoTimeRange: trackTimeRange,
      videoSegments: trackSegments,
      naturalSize: naturalSize,
      preferredTransform: preferredTransform,
      nominalFrameRate: frameRate,
      videoCodecType: singleMediaSubType(from: videoFormats),
      colorProfile: VideoColorProfile.detect(from: videoFormats),
      audioCodecType: audioCodecType,
      activeAudioTimeRange: activeAudioTimeRange
    )
    if let fileStamp {
      Self.baseTrackMetadataCache.insert(metadata, for: fileStamp)
    }

    return .loaded(metadata)
  }

  private func loadTrackInfos(for clips: [ClipItem]) async throws -> [LoadedTrackInfo] {
    var trackInfos: [LoadedTrackInfo] = []
    trackInfos.reserveCapacity(clips.count)

    for clip in clips {
      try Task.checkCancellation()

      let fileStamp = StagedMediaFileStamp.resolve(for: clip.fileURL)
      let baseMetadata = try await loadBaseTrackMetadata(for: clip.fileURL, fileStamp: fileStamp)

      let effectiveAudioTrack: AVAssetTrack?
      let effectiveAudioCodecType: FourCharCode?
      let effectiveActiveAudioRange: CMTimeRange?
      if clip.isMuted {
        effectiveAudioTrack = nil
        effectiveAudioCodecType = nil
        effectiveActiveAudioRange = nil
      } else {
        effectiveAudioTrack = baseMetadata.rawAudioTrack
        effectiveAudioCodecType = baseMetadata.audioCodecType
        effectiveActiveAudioRange = baseMetadata.activeAudioTimeRange
      }

      // Prefer the video track's active non-empty presentation range to avoid leading/trailing blank frames.
      guard
        let videoTimeRange = Self.resolvedVideoTimeRange(
          for: clip,
          trackTimeRange: baseMetadata.rawVideoTimeRange,
          segments: baseMetadata.videoSegments,
          assetDuration: baseMetadata.assetDuration
        )
      else {
        throw VideoMergeError.unreadableVideo
      }

      let clampedScaledSegments: [TimeScaledSegment]?
      if let rawSegments = clip.scaledSegments {
        let clamped = TimeScaledSegment.clampedSegments(
          rawSegments,
          to: videoTimeRange,
          timescale: Self.compositionTimescale
        )
        let hasScaledSegment = clamped.contains { segment in
          return segment.isTimeScaled
        }
        if hasScaledSegment {
          clampedScaledSegments = clamped
        } else {
          clampedScaledSegments = nil
        }
      } else {
        clampedScaledSegments = nil
      }

      let finalVideoTimeRange: CMTimeRange
      var finalScaledSegments: [TimeScaledSegment]?
      if let activeTrim = clip.activeTrimRange {
        if let segments = clampedScaledSegments {
          let sliced = TimeScaledSegment.slicedSegments(
            segments,
            toTargetStart: activeTrim.start,
            targetEnd: activeTrim.end,
            timescale: Self.compositionTimescale
          )
          guard let firstSeg = sliced.first, let lastSeg = sliced.last else {
            throw VideoMergeError.unreadableVideo
          }

          finalVideoTimeRange = CMTimeRange(
            start: firstSeg.sourceRange.start,
            end: lastSeg.sourceRange.end
          )
          let hasScaled = sliced.contains { segment in
            return segment.isTimeScaled
          }
          if hasScaled {
            finalScaledSegments = sliced
          } else {
            finalScaledSegments = nil
          }
        } else {
          let trimOffset = CMTime(
            seconds: max(0, activeTrim.start),
            preferredTimescale: Self.compositionTimescale
          )
          let trimDuration = CMTime(
            seconds: max(0.001, activeTrim.duration),
            preferredTimescale: Self.compositionTimescale
          )
          let start = CMTimeMinimum(videoTimeRange.end, CMTimeAdd(videoTimeRange.start, trimOffset))
          let available = CMTimeMaximum(.zero, CMTimeSubtract(videoTimeRange.end, start))
          let duration = CMTimeMinimum(available, trimDuration)
          guard CMTimeCompare(duration, .zero) > 0 else {
            throw VideoMergeError.unreadableVideo
          }

          finalVideoTimeRange = CMTimeRange(start: start, duration: duration)
          finalScaledSegments = nil
        }
      } else {
        finalVideoTimeRange = videoTimeRange
        finalScaledSegments = clampedScaledSegments
      }

      if clip.isSpedUp {
        if let existingSegments = finalScaledSegments {
          finalScaledSegments = TimeScaledSegment.applyingPlaybackSpeed(
            clip.playbackSpeed,
            to: existingSegments,
            timescale: Self.compositionTimescale
          )
        } else {
          let scaledSeconds = max(
            0.001,
            finalVideoTimeRange.duration.seconds / clip.playbackSpeed.multiplier
          )
          let targetDuration = CMTime(
            seconds: scaledSeconds,
            preferredTimescale: Self.compositionTimescale
          )
          finalScaledSegments = [
            TimeScaledSegment(
              sourceRange: finalVideoTimeRange,
              targetDuration: targetDuration
            ),
          ]
        }
      }

      let staticPhotoBackgroundCacheID: UUID?
      if clip.isStaticPhoto {
        staticPhotoBackgroundCacheID = UUID()
      } else {
        staticPhotoBackgroundCacheID = nil
      }

      trackInfos.append(
        LoadedTrackInfo(
          fileStamp: fileStamp,
          asset: baseMetadata.asset,
          videoTrack: baseMetadata.videoTrack,
          audioTrack: effectiveAudioTrack,
          activeAudioTimeRange: effectiveActiveAudioRange,
          videoTimeRange: finalVideoTimeRange,
          scaledSegments: finalScaledSegments,
          hasTrimRange: clip.hasActiveTrimRange,
          isStaticPhoto: clip.isStaticPhoto,
          staticPhotoBackgroundCacheID: staticPhotoBackgroundCacheID,
          kenBurnsAnchor: clip.kenBurnsAnchor,
          naturalSize: baseMetadata.naturalSize,
          preferredTransform: baseMetadata.preferredTransform,
          nominalFrameRate: baseMetadata.nominalFrameRate,
          videoCodecType: baseMetadata.videoCodecType,
          audioCodecType: effectiveAudioCodecType,
          colorProfile: baseMetadata.colorProfile
        )
      )
    }

    return trackInfos
  }

  private func singleMediaSubType(from descriptions: [CMFormatDescription]) -> FourCharCode? {
    guard descriptions.count == 1, let description = descriptions.first else {
      return nil
    }

    return CMFormatDescriptionGetMediaSubType(description)
  }

  private func resolveClipStamps(
    for clips: [ClipItem],
    enabled: Bool
  ) async throws -> [ClipStampContent?] {
    guard enabled else {
      return Array(repeating: nil, count: clips.count)
    }

    var stamps: [ClipStampContent?] = []
    stamps.reserveCapacity(clips.count)
    for clip in clips {
      try Task.checkCancellation()
      let placeName: String?
      if let location = clip.location {
        placeName = await locationPlaceResolver.resolvePlaceName(for: location)
      } else {
        placeName = nil
      }

      stamps.append(ClipStampContent(creationDate: clip.creationDate, placeName: placeName))
    }

    return stamps
  }

  private func isPassthroughEligible(
    trackInfos: [LoadedTrackInfo],
    configuration: MergeConfiguration,
    exportTimeRange: CMTimeRange?,
    needsAudioMix: Bool,
    usesCustomCompositor: Bool
  ) -> Bool {
    let hasActiveTrim = trackInfos.contains { info in
      return info.hasTrimRange
    }
    let hasStaticPhoto = trackInfos.contains { info in
      return info.isStaticPhoto
    }
    guard
      !hasActiveTrim,
      !hasStaticPhoto,
      !usesCustomCompositor,
      !configuration.backgroundMusic.isEnabled,
      configuration.transitionStyle == .none,
      exportTimeRange == nil,
      !needsAudioMix,
      trackInfos.count >= 2,
      let first = trackInfos.first,
      !first.hasTimeScaling,
      let firstVideoCodec = first.videoCodecType
    else {
      return false
    }

    let roundedWidth = Int(first.naturalSize.width.rounded())
    let roundedHeight = Int(first.naturalSize.height.rounded())
    guard roundedWidth >= 2, roundedHeight >= 2, roundedWidth % 2 == 0, roundedHeight % 2 == 0
    else {
      return false
    }

    let firstHasAudio = first.audioTrack != nil
    if firstHasAudio, first.audioCodecType == nil {
      return false
    }

    for info in trackInfos.dropFirst() {
      if info.hasTimeScaling {
        return false
      }

      if info.colorProfile != first.colorProfile {
        return false
      }

      let widthMatches = abs(info.naturalSize.width - first.naturalSize.width) <= 1.0
      let heightMatches = abs(info.naturalSize.height - first.naturalSize.height) <= 1.0
      guard widthMatches, heightMatches else {
        return false
      }

      guard transformsApproximatelyEqual(info.preferredTransform, first.preferredTransform) else {
        return false
      }

      guard info.videoCodecType == firstVideoCodec else {
        return false
      }

      let hasAudio = info.audioTrack != nil
      guard hasAudio == firstHasAudio else {
        return false
      }

      if firstHasAudio, info.audioCodecType != first.audioCodecType {
        return false
      }
    }

    return true
  }

  private func transformsApproximatelyEqual(
    _ lhs: CGAffineTransform,
    _ rhs: CGAffineTransform
  ) -> Bool {
    let tolerance: CGFloat = 0.001
    let matches =
      abs(lhs.a - rhs.a) <= tolerance
      && abs(lhs.b - rhs.b) <= tolerance
      && abs(lhs.c - rhs.c) <= tolerance
      && abs(lhs.d - rhs.d) <= tolerance
      && abs(lhs.tx - rhs.tx) <= tolerance
      && abs(lhs.ty - rhs.ty) <= tolerance
    return matches
  }

  private func addTracks(
    to composition: AVMutableComposition,
    mediaType: AVMediaType,
    count: Int
  ) -> [AVMutableCompositionTrack] {
    var tracks: [AVMutableCompositionTrack] = []
    tracks.reserveCapacity(count)
    for _ in 0..<count {
      guard
        let track = composition.addMutableTrack(
          withMediaType: mediaType,
          preferredTrackID: kCMPersistentTrackID_Invalid
        )
      else {
        return []
      }

      tracks.append(track)
    }

    return tracks
  }

  private func attachBackgroundMusicTrack(
    selection: BackgroundMusicSelection,
    to composition: AVMutableComposition,
    targetEnd: CMTime,
    trackInfos: [LoadedTrackInfo],
    clipTimelineRanges: [CMTimeRange],
    includedClipIndices: Set<Int>,
    clipGains: [Float]
  ) async throws -> AudioLaneVolumeSchedule? {
    let musicURL: URL
    switch selection {
    case .none:
      return nil

    case .builtIn(let mood):
      do {
        musicURL = try BackgroundMusicLibrary.shared.audioFileURL(for: mood)
      } catch {
        throw VideoMergeError.compositionFailed(
          "The selected background music could not be prepared."
        )
      }

    case .customFile(let url, _):
      musicURL = url
    }

    try Task.checkCancellation()
    let musicAsset = AVURLAsset(url: musicURL)
    guard let sourceAudioTrack = try? await musicAsset.loadTracks(withMediaType: .audio).first else {
      throw VideoMergeError.compositionFailed(
        "The selected background music could not be loaded."
      )
    }

    let rawRange = try? await sourceAudioTrack.load(.timeRange)
    let rawSegments = (try? await sourceAudioTrack.load(.segments)) ?? []
    let activeMusicRange: CMTimeRange
    if let rawRange {
      let resolvedRange = Self.activeTrackTimeRange(
        trackTimeRange: rawRange,
        segments: rawSegments
      )
      if resolvedRange.isValid,
        resolvedRange.duration.isNumeric,
        CMTimeCompare(resolvedRange.duration, .zero) > 0
      {
        activeMusicRange = resolvedRange
      } else if let assetDuration = try? await musicAsset.load(.duration),
        assetDuration.isValid,
        assetDuration.isNumeric,
        CMTimeCompare(assetDuration, .zero) > 0
      {
        activeMusicRange = CMTimeRange(start: .zero, duration: assetDuration)
      } else {
        throw VideoMergeError.compositionFailed(
          "The selected background music could not be loaded."
        )
      }
    } else if let assetDuration = try? await musicAsset.load(.duration),
      assetDuration.isValid,
      assetDuration.isNumeric,
      CMTimeCompare(assetDuration, .zero) > 0
    {
      activeMusicRange = CMTimeRange(start: .zero, duration: assetDuration)
    } else {
      throw VideoMergeError.compositionFailed(
        "The selected background music could not be loaded."
      )
    }

    guard
      let destinationTrack = composition.addMutableTrack(
        withMediaType: .audio,
        preferredTrackID: kCMPersistentTrackID_Invalid
      )
    else {
      throw VideoMergeError.compositionFailed(
        "Could not add a background music track to the composition."
      )
    }

    var cursor = CMTime.zero
    while CMTimeCompare(cursor, targetEnd) < 0 {
      try Task.checkCancellation()
      let remaining = CMTimeSubtract(targetEnd, cursor)
      let sliceDuration = CMTimeMinimum(activeMusicRange.duration, remaining)
      guard CMTimeCompare(sliceDuration, .zero) > 0 else {
        break
      }

      let sliceRange = CMTimeRange(start: activeMusicRange.start, duration: sliceDuration)
      do {
        try destinationTrack.insertTimeRange(sliceRange, of: sourceAudioTrack, at: cursor)
      } catch {
        composition.removeTrack(destinationTrack)
        throw VideoMergeError.compositionFailed(
          "The selected background music could not be inserted."
        )
      }

      cursor = CMTimeAdd(cursor, sliceDuration)
    }

    let totalSeconds = max(0, targetEnd.seconds)
    var foregroundAudioInputs: [BackgroundMusicVocalDetector.ClipAudioInput] = []
    for index in trackInfos.indices where includedClipIndices.contains(index) {
      let info = trackInfos[index]
      guard let audioTrack = info.audioTrack, index < clipTimelineRanges.count else {
        continue
      }

      let rawTimelineRange = clipTimelineRanges[index]
      let spanStart = max(0, rawTimelineRange.start.seconds)
      let spanEnd = max(spanStart, rawTimelineRange.end.seconds)
      let spanDuration = spanEnd - spanStart
      let keptTargetSeconds = max(0, min(spanEnd, totalSeconds) - spanStart)
      guard keptTargetSeconds > MergeConfiguration.autoTrimTolerance else {
        continue
      }

      let clampedSourceRange: CMTimeRange
      let clampedTimelineRange: CMTimeRange
      if keptTargetSeconds >= spanDuration - MergeConfiguration.autoTrimTolerance {
        clampedSourceRange = info.videoTimeRange
        clampedTimelineRange = rawTimelineRange
      } else if let partialSourceRange = Self.keptSourceTimeRange(
        for: info,
        keptTargetSeconds: keptTargetSeconds
      ) {
        clampedSourceRange = partialSourceRange
        clampedTimelineRange = CMTimeRange(
          start: rawTimelineRange.start,
          end: CMTimeMinimum(rawTimelineRange.end, targetEnd)
        )
      } else {
        continue
      }

      let gain: Float
      if index < clipGains.count {
        gain = clipGains[index]
      } else {
        gain = 1.0
      }

      foregroundAudioInputs.append(
        BackgroundMusicVocalDetector.ClipAudioInput(
          asset: info.asset,
          audioTrack: audioTrack,
          sourceTimeRange: clampedSourceRange,
          scaledSegments: info.scaledSegments,
          timelineRange: clampedTimelineRange,
          linearGain: gain,
          fileStamp: info.fileStamp
        )
      )
    }

    let rawVocalBins: [Bool]
    if foregroundAudioInputs.isEmpty {
      rawVocalBins = []
    } else {
      rawVocalBins = try await BackgroundMusicVocalDetector.detectVocalActiveBins(
        for: foregroundAudioInputs,
        totalDuration: totalSeconds
      )
    }

    let envelope = BackgroundMusicDuckingPlanner.buildVolumeRamps(
      totalDuration: totalSeconds,
      rawVocalActiveBins: rawVocalBins,
      hasForegroundAudioTracks: !foregroundAudioInputs.isEmpty,
      timescale: Self.compositionTimescale
    )
    var schedule = AudioLaneVolumeSchedule(
      track: destinationTrack,
      initialVolume: envelope.initialVolume
    )
    for ramp in envelope.ramps {
      schedule.addRamp(
        from: ramp.startVolume,
        to: ramp.endVolume,
        timeRange: ramp.timeRange
      )
    }

    return schedule
  }

  private func pruneEmptyAudioTracks(
    in composition: AVMutableComposition,
    audioSchedules: inout [AudioLaneVolumeSchedule]
  ) {
    var activeSchedules: [AudioLaneVolumeSchedule] = []
    activeSchedules.reserveCapacity(audioSchedules.count)

    for schedule in audioSchedules {
      let hasNonEmptySegment = schedule.track.segments.contains { segment in
        if segment.isEmpty {
          return false
        } else {
          return true
        }
      }

      if hasNonEmptySegment {
        activeSchedules.append(schedule)
      } else {
        composition.removeTrack(schedule.track)
      }
    }

    audioSchedules = activeSchedules
  }

  private func insertClampedAudio(
    from sourceAudio: AVAssetTrack?,
    preloadedActiveAudioRange: CMTimeRange?,
    matchingVideoRange videoRange: CMTimeRange,
    into destinationTrack: AVMutableCompositionTrack?,
    at insertionTime: CMTime
  ) async throws {
    guard let sourceAudio, let destinationTrack else {
      return
    }

    guard
      let placement = try await clampedAudioPlacement(
        for: sourceAudio,
        preloadedActiveAudioRange: preloadedActiveAudioRange,
        matchingVideoRange: videoRange,
        at: insertionTime
      )
    else {
      return
    }

    try? destinationTrack.insertTimeRange(
      placement.sourceRange,
      of: sourceAudio,
      at: placement.destinationStart
    )
  }

  private func insertTrackMedia(
    for info: LoadedTrackInfo,
    maxTargetDuration: CMTime?,
    intoVideoTrack destinationVideoTrack: AVMutableCompositionTrack,
    intoAudioTrack destinationAudioTrack: AVMutableCompositionTrack?,
    at insertionStart: CMTime
  ) async throws -> CMTime {
    if !info.hasTimeScaling {
      let sourceRange: CMTimeRange
      if let maxTargetDuration {
        sourceRange = CMTimeRange(start: info.videoTimeRange.start, duration: maxTargetDuration)
      } else {
        sourceRange = info.videoTimeRange
      }

      try destinationVideoTrack.insertTimeRange(
        sourceRange,
        of: info.videoTrack,
        at: insertionStart
      )
      let videoEnd = CMTimeAdd(insertionStart, sourceRange.duration)
      try await insertClampedAudio(
        from: info.audioTrack,
        preloadedActiveAudioRange: info.activeAudioTimeRange,
        matchingVideoRange: sourceRange,
        into: destinationAudioTrack,
        at: insertionStart
      )
      return videoEnd
    }

    guard let segments = info.scaledSegments, !segments.isEmpty else {
      throw VideoMergeError.unreadableVideo
    }

    var segmentCursor = insertionStart
    var remainingTarget = maxTargetDuration
    var didInsertVideoSegment = false

    for segment in segments {
      if let currentRemaining = remainingTarget, CMTimeCompare(currentRemaining, .zero) <= 0 {
        break
      }

      var effectiveSource = segment.sourceRange
      var effectiveTargetDuration = segment.targetDuration

      if let currentRemaining = remainingTarget,
        CMTimeCompare(effectiveTargetDuration, currentRemaining) > 0
      {
        let ratio = currentRemaining.seconds / max(0.0001, effectiveTargetDuration.seconds)
        let clampedSourceSeconds = max(0.001, effectiveSource.duration.seconds * ratio)
        let candidateSourceDuration = CMTime(
          seconds: clampedSourceSeconds,
          preferredTimescale: Self.compositionTimescale
        )
        let clampedSourceDuration = CMTimeMinimum(effectiveSource.duration, candidateSourceDuration)
        guard CMTimeCompare(clampedSourceDuration, .zero) > 0 else {
          break
        }

        effectiveSource = CMTimeRange(start: effectiveSource.start, duration: clampedSourceDuration)
        effectiveTargetDuration = currentRemaining
      }

      try destinationVideoTrack.insertTimeRange(
        effectiveSource,
        of: info.videoTrack,
        at: segmentCursor
      )
      didInsertVideoSegment = true
      if CMTimeCompare(effectiveSource.duration, effectiveTargetDuration) != 0 {
        destinationVideoTrack.scaleTimeRange(
          CMTimeRange(start: segmentCursor, duration: effectiveSource.duration),
          toDuration: effectiveTargetDuration
        )
      }

      let segmentEnd = CMTimeAdd(segmentCursor, effectiveTargetDuration)

      if let sourceAudio = info.audioTrack, let destinationAudioTrack {
        if let placement = try await clampedAudioPlacement(
          for: sourceAudio,
          preloadedActiveAudioRange: info.activeAudioTimeRange,
          matchingVideoRange: effectiveSource,
          targetVideoDuration: effectiveTargetDuration,
          at: segmentCursor
        ) {
          let maxAvailableAudioDuration = CMTimeSubtract(segmentEnd, placement.destinationStart)
          if CMTimeCompare(maxAvailableAudioDuration, .zero) > 0 {
            let unclampedAudioDuration: CMTime
            if CMTimeCompare(placement.sourceRange.duration, effectiveSource.duration) == 0 {
              unclampedAudioDuration = effectiveTargetDuration
            } else {
              let sourceFraction =
                placement.sourceRange.duration.seconds
                / max(0.0001, effectiveSource.duration.seconds)
              unclampedAudioDuration = CMTime(
                seconds: max(0.001, effectiveTargetDuration.seconds * sourceFraction),
                preferredTimescale: Self.compositionTimescale
              )
            }

            let scaledAudioDuration = CMTimeMinimum(
              unclampedAudioDuration,
              maxAvailableAudioDuration
            )
            if (try? destinationAudioTrack.insertTimeRange(
              placement.sourceRange,
              of: sourceAudio,
              at: placement.destinationStart
            )) != nil {
              if CMTimeCompare(placement.sourceRange.duration, scaledAudioDuration) != 0 {
                destinationAudioTrack.scaleTimeRange(
                  CMTimeRange(
                    start: placement.destinationStart,
                    duration: placement.sourceRange.duration
                  ),
                  toDuration: scaledAudioDuration
                )
              }
            }
          }
        }
      }

      segmentCursor = segmentEnd
      if let currentRemaining = remainingTarget {
        remainingTarget = CMTimeSubtract(currentRemaining, effectiveTargetDuration)
      }
    }

    if !didInsertVideoSegment {
      if let maxTargetDuration, CMTimeCompare(maxTargetDuration, .zero) <= 0 {
        return segmentCursor
      }

      throw VideoMergeError.unreadableVideo
    }

    return segmentCursor
  }

  private func buildSequentialTracks(
    in composition: AVMutableComposition,
    trackInfos: [LoadedTrackInfo],
    transforms: [CGAffineTransform],
    clipNeedsBackgroundFill: [Bool],
    clipStamps: [ClipStampContent?],
    clipGains: [Float]
  ) async throws -> BuiltTrackTimeline {
    guard let compVideoTrack = addTracks(to: composition, mediaType: .video, count: 1).first else {
      throw VideoMergeError.compositionFailed("Unable to create video track.")
    }

    // Preserve the source track transform so passthrough export keeps portrait/rotated clips upright.
    if let firstTransform = trackInfos.first?.preferredTransform {
      compVideoTrack.preferredTransform = firstTransform
    }

    let hasAnyAudio = trackInfos.contains { $0.audioTrack != nil }
    let compAudioTrack: AVMutableCompositionTrack?
    if hasAnyAudio {
      compAudioTrack = addTracks(to: composition, mediaType: .audio, count: 1).first
    } else {
      compAudioTrack = nil
    }

    var segmentRanges: [CMTimeRange] = []
    segmentRanges.reserveCapacity(trackInfos.count)
    var cursor = CMTime.zero

    for info in trackInfos {
      let insertedEnd = try await insertTrackMedia(
        for: info,
        maxTargetDuration: nil,
        intoVideoTrack: compVideoTrack,
        intoAudioTrack: compAudioTrack,
        at: cursor
      )
      let nextCursor = CMTimeMaximum(insertedEnd, compVideoTrack.timeRange.end)
      segmentRanges.append(CMTimeRange(start: cursor, end: nextCursor))
      cursor = nextCursor
    }

    if let lastRange = segmentRanges.last {
      let fullEnd = CMTimeMaximum(lastRange.end, composition.duration)
      segmentRanges[segmentRanges.count - 1] = CMTimeRange(start: lastRange.start, end: fullEnd)
    }

    var videoInstructions: [AVVideoCompositionInstruction] = []
    videoInstructions.reserveCapacity(segmentRanges.count)
    var blurredFillInstructions: [BlurredFillVideoCompositionInstruction] = []
    blurredFillInstructions.reserveCapacity(segmentRanges.count)
    var staticPhotoIndex = 0
    for (index, segmentRange) in segmentRanges.enumerated() {
      let layerInstruction = compositionBuilder.makeLayerInstruction(
        track: compVideoTrack,
        transform: transforms[index],
        at: segmentRange.start
      )
      videoInstructions.append(
        compositionBuilder.makeVideoInstruction(
          timeRange: segmentRange,
          backgroundColor: Self.blackColor,
          layerInstructions: [layerInstruction]
        )
      )
      let kenBurnsSpec: KenBurnsMotionSpec?
      if trackInfos[index].isStaticPhoto {
        kenBurnsSpec = KenBurnsMotionSpec.make(
          clipTimeRange: segmentRange,
          anchor: trackInfos[index].kenBurnsAnchor ?? .center,
          photoSequenceIndex: staticPhotoIndex
        )
        staticPhotoIndex += 1
      } else {
        kenBurnsSpec = nil
      }

      let layerSpec = BlurredFillLayerSpec(
        trackID: compVideoTrack.trackID,
        naturalSize: trackInfos[index].naturalSize,
        preferredTransform: trackInfos[index].preferredTransform,
        needsBackgroundFill: clipNeedsBackgroundFill[index],
        stamp: clipStamps[index],
        kenBurns: kenBurnsSpec,
        backgroundCacheID: trackInfos[index].staticPhotoBackgroundCacheID
      )
      blurredFillInstructions.append(
        BlurredFillVideoCompositionInstruction(
          timeRange: segmentRange,
          effect: .single(layer: layerSpec)
        )
      )
    }

    let audioSchedules: [AudioLaneVolumeSchedule]
    if let compAudioTrack {
      let firstGain = clipGains.first ?? 1.0
      var schedule = AudioLaneVolumeSchedule(track: compAudioTrack, initialVolume: firstGain)
      let hasCustomGains = clipGains.contains { gain in
        return abs(gain - 1.0) > 0.001
      }

      if hasCustomGains {
        for (index, segmentRange) in segmentRanges.enumerated() {
          let gain: Float
          if index < clipGains.count {
            gain = clipGains[index]
          } else {
            gain = 1.0
          }

          if index == 0 {
            schedule.setVolume(gain, at: .zero)
          } else {
            let previousGain = clipGains[index - 1]
            let microRampSeconds = min(0.015, max(0, segmentRange.duration.seconds * 0.25))
            if abs(gain - previousGain) > 0.001, microRampSeconds > 0.001 {
              let rampDuration = CMTime(
                seconds: microRampSeconds,
                preferredTimescale: Self.compositionTimescale
              )
              let rampRange = CMTimeRange(start: segmentRange.start, duration: rampDuration)
              schedule.addRamp(from: previousGain, to: gain, timeRange: rampRange)
            } else {
              schedule.setVolume(gain, at: segmentRange.start)
            }
          }
        }
      }

      audioSchedules = [schedule]
    } else {
      audioSchedules = []
    }

    return BuiltTrackTimeline(
      videoInstructions: videoInstructions,
      blurredFillInstructions: blurredFillInstructions,
      audioSchedules: audioSchedules,
      clipTimelineRanges: segmentRanges
    )
  }

  private func buildTransitionTracks(
    in composition: AVMutableComposition,
    trackInfos: [LoadedTrackInfo],
    transforms: [CGAffineTransform],
    clipNeedsBackgroundFill: [Bool],
    clipStamps: [ClipStampContent?],
    renderSize: CGSize,
    configuration: MergeConfiguration,
    clipGains: [Float]
  ) async throws -> BuiltTrackTimeline {
    let videoTracks = addTracks(to: composition, mediaType: .video, count: 2)
    guard videoTracks.count == 2 else {
      throw VideoMergeError.compositionFailed("Unable to create A/B video tracks.")
    }

    let hasAnyAudio = trackInfos.contains { $0.audioTrack != nil }
    let audioTracks: [AVMutableCompositionTrack]
    if hasAnyAudio {
      audioTracks = addTracks(to: composition, mediaType: .audio, count: 2)
    } else {
      audioTracks = []
    }

    let firstGain = clipGains.first ?? 1.0
    var audioSchedules: [AudioLaneVolumeSchedule] = []
    if audioTracks.count == 2 {
      var laneZero = AudioLaneVolumeSchedule(track: audioTracks[0], initialVolume: firstGain)
      laneZero.setVolume(firstGain, at: .zero)
      var laneOne = AudioLaneVolumeSchedule(track: audioTracks[1], initialVolume: 0.0)
      laneOne.setVolume(0.0, at: .zero)
      audioSchedules = [laneZero, laneOne]
    }

    // Quantize clip and transition durations into `compositionTimescale` so all timeline
    // boundaries stay exact integer ticks without LCM timescale overflow across instructions.
    var timelineDurations: [CMTime] = []
    timelineDurations.reserveCapacity(trackInfos.count)
    for info in trackInfos {
      let quantized = CMTimeConvertScale(
        info.duration,
        timescale: Self.compositionTimescale,
        method: .roundTowardZero
      )
      guard quantized.isValid, quantized.value > 0 else {
        throw VideoMergeError.unreadableVideo
      }

      timelineDurations.append(quantized)
    }

    let transitionDurations: [CMTime] = (0..<max(0, timelineDurations.count - 1)).map { index in
      let seconds = configuration.effectiveTransitionDuration(
        between: timelineDurations[index].seconds,
        and: timelineDurations[index + 1].seconds
      )
      return CMTime(seconds: seconds, preferredTimescale: Self.compositionTimescale)
    }

    // Compute timeline start/end for every clip and insert onto alternating A/B lanes.
    var clipStarts: [CMTime] = []
    var clipEnds: [CMTime] = []
    clipStarts.reserveCapacity(trackInfos.count)
    clipEnds.reserveCapacity(trackInfos.count)

    for (index, info) in trackInfos.enumerated() {
      let clipDuration = timelineDurations[index]
      let start: CMTime
      if index == 0 {
        start = CMTime(value: 0, timescale: Self.compositionTimescale)
      } else {
        start = CMTimeSubtract(clipEnds[index - 1], transitionDurations[index - 1])
      }

      let end = CMTimeAdd(start, clipDuration)
      clipStarts.append(start)
      clipEnds.append(end)

      let lane = index % 2
      let destinationAudioTrack: AVMutableCompositionTrack?
      if audioTracks.count == 2 {
        destinationAudioTrack = audioTracks[lane]
      } else {
        destinationAudioTrack = nil
      }

      _ = try await insertTrackMedia(
        for: info,
        maxTargetDuration: clipDuration,
        intoVideoTrack: videoTracks[lane],
        intoAudioTrack: destinationAudioTrack,
        at: start
      )
    }

    // Precompute Ken Burns spans across each static photo's full timeline range so motion
    // continues seamlessly through transition overlaps.
    var clipKenBurnsSpecs: [KenBurnsMotionSpec?] = []
    clipKenBurnsSpecs.reserveCapacity(trackInfos.count)
    var staticPhotoIndex = 0
    for index in 0..<trackInfos.count {
      if trackInfos[index].isStaticPhoto {
        let span = CMTimeRange(start: clipStarts[index], end: clipEnds[index])
        clipKenBurnsSpecs.append(
          KenBurnsMotionSpec.make(
            clipTimeRange: span,
            anchor: trackInfos[index].kenBurnsAnchor ?? .center,
            photoSequenceIndex: staticPhotoIndex
          )
        )
        staticPhotoIndex += 1
      } else {
        clipKenBurnsSpecs.append(nil)
      }
    }

    // Build contiguous pass-through and transition video instructions + audio crossfades.
    var videoInstructions: [AVVideoCompositionInstruction] = []
    var blurredFillInstructions: [BlurredFillVideoCompositionInstruction] = []
    for index in 0..<trackInfos.count {
      let lane = index % 2
      let currentGain: Float
      if index < clipGains.count {
        currentGain = clipGains[index]
      } else {
        currentGain = 1.0
      }

      let passStart: CMTime
      if index == 0 {
        passStart = CMTime(value: 0, timescale: Self.compositionTimescale)
      } else {
        passStart = clipEnds[index - 1]
      }

      let passEnd: CMTime
      if index == trackInfos.count - 1 {
        passEnd = CMTimeMaximum(clipEnds[index], composition.duration)
      } else {
        passEnd = clipStarts[index + 1]
      }

      let currentLayerSpec = BlurredFillLayerSpec(
        trackID: videoTracks[lane].trackID,
        naturalSize: trackInfos[index].naturalSize,
        preferredTransform: trackInfos[index].preferredTransform,
        needsBackgroundFill: clipNeedsBackgroundFill[index],
        stamp: clipStamps[index],
        kenBurns: clipKenBurnsSpecs[index],
        backgroundCacheID: trackInfos[index].staticPhotoBackgroundCacheID
      )

      if CMTimeCompare(passEnd, passStart) > 0 {
        let passRange = CMTimeRange(start: passStart, end: passEnd)
        let layer = compositionBuilder.makeLayerInstruction(
          track: videoTracks[lane],
          transform: transforms[index],
          at: passStart,
          opacity: 1.0
        )
        videoInstructions.append(
          compositionBuilder.makeVideoInstruction(
            timeRange: passRange,
            backgroundColor: Self.blackColor,
            layerInstructions: [layer]
          )
        )
        blurredFillInstructions.append(
          BlurredFillVideoCompositionInstruction(
            timeRange: passRange,
            effect: .single(layer: currentLayerSpec)
          )
        )
      }

      // Reset audio volume at the start of a clip if no incoming ramp handled it.
      if audioSchedules.count == 2 {
        if index > 0, CMTimeCompare(transitionDurations[index - 1], .zero) <= 0 {
          let previousLane = (index - 1) % 2
          audioSchedules[previousLane].setVolume(0.0, at: clipStarts[index])
          audioSchedules[lane].setVolume(currentGain, at: clipStarts[index])
        }
      }

      // Transition between clip `index` and clip `index + 1`.
      guard index < trackInfos.count - 1 else {
        continue
      }

      let transDuration = transitionDurations[index]
      guard CMTimeCompare(transDuration, .zero) > 0 else {
        continue
      }

      let transRange = CMTimeRange(start: clipStarts[index + 1], end: clipEnds[index])
      let nextLane = (index + 1) % 2
      let nextGain: Float
      if index + 1 < clipGains.count {
        nextGain = clipGains[index + 1]
      } else {
        nextGain = 1.0
      }

      let nextLayerSpec = BlurredFillLayerSpec(
        trackID: videoTracks[nextLane].trackID,
        naturalSize: trackInfos[index + 1].naturalSize,
        preferredTransform: trackInfos[index + 1].preferredTransform,
        needsBackgroundFill: clipNeedsBackgroundFill[index + 1],
        stamp: clipStamps[index + 1],
        kenBurns: clipKenBurnsSpecs[index + 1],
        backgroundCacheID: trackInfos[index + 1].staticPhotoBackgroundCacheID
      )

      videoInstructions.append(
        contentsOf: makeTransitionInstructions(
          style: configuration.transitionStyle,
          fromTrack: videoTracks[lane],
          toTrack: videoTracks[nextLane],
          fromNaturalSize: trackInfos[index].naturalSize,
          toNaturalSize: trackInfos[index + 1].naturalSize,
          fromTransform: transforms[index],
          toTransform: transforms[index + 1],
          renderSize: renderSize,
          timeRange: transRange
        )
      )
      blurredFillInstructions.append(
        contentsOf: makeBlurredFillTransitionInstructions(
          style: configuration.transitionStyle,
          fromLayer: currentLayerSpec,
          toLayer: nextLayerSpec,
          timeRange: transRange
        )
      )

      // Audio crossfade across the transition window.
      if audioSchedules.count == 2 {
        audioSchedules[lane].addRamp(
          from: currentGain,
          to: 0.0,
          timeRange: transRange
        )
        audioSchedules[nextLane].addRamp(
          from: 0.0,
          to: nextGain,
          timeRange: transRange
        )
      }
    }

    let clipTimelineRanges = (0..<trackInfos.count).map { index in
      CMTimeRange(start: clipStarts[index], end: clipEnds[index])
    }

    return BuiltTrackTimeline(
      videoInstructions: videoInstructions,
      blurredFillInstructions: blurredFillInstructions,
      audioSchedules: audioSchedules,
      clipTimelineRanges: clipTimelineRanges
    )
  }

  private func makeBlurredFillTransitionInstructions(
    style: TransitionStyle,
    fromLayer: BlurredFillLayerSpec,
    toLayer: BlurredFillLayerSpec,
    timeRange: CMTimeRange
  ) -> [BlurredFillVideoCompositionInstruction] {
    switch style {
    case .none:
      return []

    case .crossDissolve:
      return [
        BlurredFillVideoCompositionInstruction(
          timeRange: timeRange,
          effect: .crossDissolve(fromLayer: fromLayer, toLayer: toLayer)
        ),
      ]

    case .dipToBlack:
      let firstHalfDuration = CMTime(
        value: timeRange.duration.value / 2,
        timescale: timeRange.duration.timescale
      )
      let midTime = CMTimeAdd(timeRange.start, firstHalfDuration)
      let halves: [(BlurredFillLayerSpec, Float, Float, CMTimeRange)] = [
        (fromLayer, 1.0, 0.0, CMTimeRange(start: timeRange.start, end: midTime)),
        (toLayer, 0.0, 1.0, CMTimeRange(start: midTime, end: timeRange.end)),
      ]
      return halves.compactMap { layer, startOpacity, endOpacity, range in
        guard CMTimeCompare(range.duration, .zero) > 0 else {
          return nil
        }

        return BlurredFillVideoCompositionInstruction(
          timeRange: range,
          effect: .dipToBlack(
            layer: layer,
            startOpacity: startOpacity,
            endOpacity: endOpacity
          )
        )
      }

    case .slide:
      return [
        BlurredFillVideoCompositionInstruction(
          timeRange: timeRange,
          effect: .slide(fromLayer: fromLayer, toLayer: toLayer)
        ),
      ]
    }
  }

  private func makeTransitionInstructions(
    style: TransitionStyle,
    fromTrack: AVMutableCompositionTrack,
    toTrack: AVMutableCompositionTrack,
    fromNaturalSize: CGSize,
    toNaturalSize: CGSize,
    fromTransform: CGAffineTransform,
    toTransform: CGAffineTransform,
    renderSize: CGSize,
    timeRange: CMTimeRange
  ) -> [AVVideoCompositionInstruction] {
    switch style {
    case .none:
      return []

    case .crossDissolve:
      let fromLayer = compositionBuilder.makeLayerInstruction(
        track: fromTrack,
        transform: fromTransform,
        at: timeRange.start,
        opacityRamp: (1.0, 0.0, timeRange)
      )
      let outgoingRect = CGRect(origin: .zero, size: fromNaturalSize)
        .applying(fromTransform)
        .standardized
      let incomingRect = CGRect(origin: .zero, size: toNaturalSize)
        .applying(toTransform)
        .standardized
      let outgoingCoversIncoming = outgoingRect.insetBy(dx: -1.0, dy: -1.0).contains(incomingRect)

      let toLayer: AVVideoCompositionLayerInstruction
      if outgoingCoversIncoming {
        toLayer = compositionBuilder.makeLayerInstruction(
          track: toTrack,
          transform: toTransform,
          at: timeRange.start,
          opacity: 1.0
        )
      } else {
        toLayer = compositionBuilder.makeLayerInstruction(
          track: toTrack,
          transform: toTransform,
          at: timeRange.start,
          opacityRamp: (0.0, 1.0, timeRange)
        )
      }

      return [
        compositionBuilder.makeVideoInstruction(
          timeRange: timeRange,
          backgroundColor: Self.blackColor,
          layerInstructions: [fromLayer, toLayer]
        )
      ]

    case .dipToBlack:
      let firstHalfDuration = CMTime(
        value: timeRange.duration.value / 2,
        timescale: timeRange.duration.timescale
      )
      let midTime = CMTimeAdd(timeRange.start, firstHalfDuration)
      let halves: [(AVMutableCompositionTrack, CGAffineTransform, Float, Float, CMTimeRange)] = [
        (fromTrack, fromTransform, 1.0, 0.0, CMTimeRange(start: timeRange.start, end: midTime)),
        (toTrack, toTransform, 0.0, 1.0, CMTimeRange(start: midTime, end: timeRange.end)),
      ]
      return halves.compactMap { track, transform, startOpacity, endOpacity, range in
        guard CMTimeCompare(range.duration, .zero) > 0 else {
          return nil
        }

        let layer = compositionBuilder.makeLayerInstruction(
          track: track,
          transform: transform,
          at: range.start,
          opacityRamp: (startOpacity, endOpacity, range)
        )
        return compositionBuilder.makeVideoInstruction(
          timeRange: range,
          backgroundColor: Self.blackColor,
          layerInstructions: [layer]
        )
      }

    case .slide:
      let fromEndTransform = fromTransform.concatenating(
        CGAffineTransform(translationX: -renderSize.width, y: 0)
      )
      let toStartTransform = toTransform.concatenating(
        CGAffineTransform(translationX: renderSize.width, y: 0)
      )
      let fromLayer = compositionBuilder.makeLayerInstruction(
        track: fromTrack,
        transformRamp: (fromTransform, fromEndTransform, timeRange)
      )
      let toLayer = compositionBuilder.makeLayerInstruction(
        track: toTrack,
        transformRamp: (toStartTransform, toTransform, timeRange)
      )
      return [
        compositionBuilder.makeVideoInstruction(
          timeRange: timeRange,
          backgroundColor: Self.blackColor,
          layerInstructions: [toLayer, fromLayer]
        )
      ]
    }
  }

  private func applyAutoTrim(
    fullDuration: CMTime,
    configuration: MergeConfiguration,
    audioSchedules: inout [AudioLaneVolumeSchedule]
  ) -> (exportTimeRange: CMTimeRange?, outputDuration: TimeInterval, appliedAudioFade: Bool) {
    guard
      let targetSeconds = configuration.trimmedDuration(for: fullDuration.seconds),
      targetSeconds > 0,
      targetSeconds < fullDuration.seconds - MergeConfiguration.autoTrimTolerance
    else {
      return (nil, fullDuration.seconds, false)
    }

    let targetTime = CMTime(seconds: targetSeconds, preferredTimescale: Self.compositionTimescale)
    let exportTimeRange = CMTimeRange(start: .zero, duration: targetTime)
    var appliedAudioFade = false

    if !audioSchedules.isEmpty {
      let fadeLength = min(Self.autoTrimFadeOutSeconds, targetSeconds)
      let fadeStart = CMTime(
        seconds: targetSeconds - fadeLength,
        preferredTimescale: Self.compositionTimescale
      )
      let fadeRange = CMTimeRange(start: fadeStart, end: targetTime)
      for index in audioSchedules.indices {
        audioSchedules[index].applyFadeOut(over: fadeRange)
      }

      appliedAudioFade = true
    }

    return (exportTimeRange, targetSeconds, appliedAudioFade)
  }

  private func clampVideoInstructions(
    _ instructions: [AVVideoCompositionInstruction],
    to maxEndTime: CMTime
  ) -> [AVVideoCompositionInstruction] {
    var clamped: [AVVideoCompositionInstruction] = []
    clamped.reserveCapacity(instructions.count)

    for instruction in instructions {
      let range = instruction.timeRange
      if CMTimeCompare(range.start, maxEndTime) >= 0 {
        continue
      }

      if CMTimeCompare(range.end, maxEndTime) <= 0 {
        clamped.append(instruction)
      } else {
        let truncatedRange = CMTimeRange(start: range.start, end: maxEndTime)
        let backgroundColor = instruction.backgroundColor ?? Self.blackColor
        clamped.append(
          compositionBuilder.makeVideoInstruction(
            timeRange: truncatedRange,
            backgroundColor: backgroundColor,
            layerInstructions: instruction.layerInstructions
          )
        )
      }
    }

    if let last = clamped.last, CMTimeCompare(last.timeRange.end, maxEndTime) < 0 {
      let extendedRange = CMTimeRange(start: last.timeRange.start, end: maxEndTime)
      let backgroundColor = last.backgroundColor ?? Self.blackColor
      clamped[clamped.count - 1] = compositionBuilder.makeVideoInstruction(
        timeRange: extendedRange,
        backgroundColor: backgroundColor,
        layerInstructions: last.layerInstructions
      )
    }

    return clamped
  }

  private func clampBlurredFillInstructions(
    _ instructions: [BlurredFillVideoCompositionInstruction],
    to maxEndTime: CMTime
  ) -> [BlurredFillVideoCompositionInstruction] {
    var clamped: [BlurredFillVideoCompositionInstruction] = []
    clamped.reserveCapacity(instructions.count)

    for instruction in instructions {
      let range = instruction.timeRange
      if CMTimeCompare(range.start, maxEndTime) >= 0 {
        continue
      }

      if CMTimeCompare(range.end, maxEndTime) <= 0 {
        clamped.append(instruction)
      } else {
        let truncatedRange = CMTimeRange(start: range.start, end: maxEndTime)
        clamped.append(instruction.withTimeRange(truncatedRange))
      }
    }

    if let last = clamped.last, CMTimeCompare(last.timeRange.end, maxEndTime) < 0 {
      let extendedRange = CMTimeRange(start: last.timeRange.start, end: maxEndTime)
      clamped[clamped.count - 1] = last.withTimeRange(extendedRange)
    }

    return clamped
  }

  private nonisolated static func includedClipIndices(
    for clipTimelineRanges: [CMTimeRange],
    exportTimeRange: CMTimeRange?
  ) -> Set<Int> {
    guard let exportTimeRange else {
      return Set(clipTimelineRanges.indices)
    }

    var included: Set<Int> = []
    for (index, clipRange) in clipTimelineRanges.enumerated() {
      let overlap = clipRange.intersection(exportTimeRange)
      if overlap.duration.isValid,
        overlap.duration.isNumeric,
        overlap.duration.seconds > MergeConfiguration.autoTrimTolerance
      {
        included.insert(index)
      }
    }

    return included
  }

  // MARK: - Exporting with Memory Safety

  private func exportComposition(
    _ composition: AVComposition,
    videoComposition: AVVideoComposition,
    sdrFallbackVideoComposition: AVVideoComposition?,
    audioMix: AVAudioMix?,
    timeRange: CMTimeRange?,
    metadata: [AVMetadataItem] = [],
    canUsePassthrough: Bool,
    to outputURL: URL,
    onProgress: @escaping @Sendable (Double) -> Void
  ) async throws -> (presetKind: ExportPresetKind, usedFallback: Bool) {
    var attempts: [ExportAttempt] = []
    if canUsePassthrough {
      attempts.append(
        ExportAttempt(
          preset: AVAssetExportPresetPassthrough,
          presetKind: .passthrough,
          videoComposition: nil,
          audioMix: nil
        )
      )
    }

    if let sdrFallbackVideoComposition {
      attempts.append(
        ExportAttempt(
          preset: AVAssetExportPresetHEVCHighestQuality,
          presetKind: .highestQuality,
          videoComposition: videoComposition,
          audioMix: audioMix
        )
      )
      attempts.append(
        ExportAttempt(
          preset: AVAssetExportPresetHighestQuality,
          presetKind: .highestQuality,
          videoComposition: sdrFallbackVideoComposition,
          audioMix: audioMix
        )
      )
      attempts.append(
        ExportAttempt(
          preset: AVAssetExportPreset1920x1080,
          presetKind: .hd1080p,
          videoComposition: sdrFallbackVideoComposition,
          audioMix: audioMix
        )
      )
    } else {
      attempts.append(
        ExportAttempt(
          preset: AVAssetExportPresetHighestQuality,
          presetKind: .highestQuality,
          videoComposition: videoComposition,
          audioMix: audioMix
        )
      )
      attempts.append(
        ExportAttempt(
          preset: AVAssetExportPreset1920x1080,
          presetKind: .hd1080p,
          videoComposition: videoComposition,
          audioMix: audioMix
        )
      )
    }

    var lastError: Error?

    for (attemptIndex, attempt) in attempts.enumerated() {
      try Task.checkCancellation()
      try? FileManager.default.removeItem(at: outputURL)

      do {
        try await assetExporter.export(
          composition: composition,
          presetName: attempt.preset,
          videoComposition: attempt.videoComposition,
          audioMix: attempt.audioMix,
          timeRange: timeRange,
          metadata: metadata,
          outputURL: outputURL,
          fileType: .mov,
          onProgress: onProgress
        )
        return (presetKind: attempt.presetKind, usedFallback: attemptIndex > 0)
      } catch is CancellationError {
        throw VideoMergeError.cancelled
      } catch {
        lastError = error
        // Fall through to the next preset (passthrough -> highest quality -> 1080p).
        if attemptIndex == attempts.count - 1 {
          break
        }
      }
    }

    throw VideoMergeError.exportFailed(lastError?.localizedDescription ?? "Unknown export error.")
  }

  // MARK: - Loud-Outlier Audio Leveling

  /// Minimum loudness spread across active clips (in dB) required before any automatic outlier
  /// attenuation engages, keeping normal same-session clips on the lossless Passthrough path.
  public nonisolated static let outlierLoudnessSpreadThresholdDB: Double = 6.0

  /// Minimum excess above the lower-median baseline (in dB) before an individual clip is attenuated.
  public nonisolated static let outlierClipExcessTriggerDB: Double = 3.0

  /// Maximum gain reduction (in dB) applied to any loud outlier clip so audio is never crushed.
  public nonisolated static let maxOutlierAttenuationDB: Double = 6.0

  /// Computes linear `AVAudioMix` volume multipliers (`0.5...1.0`) across clips from their gated
  /// RMS loudness measurements in dBFS (`nil` for muted, audio-less, or silent clips).
  public nonisolated static func computeOutlierAttenuationGains(
    loudnessDBFS: [Double?]
  ) -> [Float] {
    let activeLevels = loudnessDBFS.compactMap { $0 }
    guard activeLevels.count >= 2 else {
      return Array(repeating: 1.0, count: loudnessDBFS.count)
    }

    let sortedLevels = activeLevels.sorted()
    let minDB = sortedLevels[0]
    let maxDB = sortedLevels[sortedLevels.count - 1]
    let spreadDB = maxDB - minDB
    guard spreadDB > outlierLoudnessSpreadThresholdDB else {
      return Array(repeating: 1.0, count: loudnessDBFS.count)
    }

    let baselineDB = sortedLevels[(sortedLevels.count - 1) / 2]
    var gains: [Float] = []
    gains.reserveCapacity(loudnessDBFS.count)

    for maybeLevel in loudnessDBFS {
      guard let level = maybeLevel else {
        gains.append(1.0)
        continue
      }

      let excessDB = level - baselineDB
      if excessDB > outlierClipExcessTriggerDB {
        let reductionDB = min(maxOutlierAttenuationDB, excessDB)
        let linearGain = Float(pow(10.0, -reductionDB / 20.0))
        gains.append(max(0.0, min(1.0, linearGain)))
      } else {
        gains.append(1.0)
      }
    }

    return gains
  }

  private nonisolated static func measureOutlierAttenuationGains(
    for trackInfos: [LoadedTrackInfo],
    configuration: MergeConfiguration,
    isCancelled: () -> Bool = { return Task.isCancelled }
  ) throws -> [Float] {
    if isCancelled() {
      throw CancellationError()
    }

    let (spans, fullDuration) = configuration.timelineSpans(
      forMediaDurations: trackInfos.map(\.duration)
    )
    let autoTrimTargetSeconds: TimeInterval?
    if let targetSeconds = configuration.trimmedDuration(for: fullDuration),
      targetSeconds > 0,
      targetSeconds < fullDuration - MergeConfiguration.autoTrimTolerance
    {
      autoTrimTargetSeconds = targetSeconds
    } else {
      autoTrimTargetSeconds = nil
    }

    var measurementRanges: [CMTimeRange?] = []
    measurementRanges.reserveCapacity(trackInfos.count)

    for (index, info) in trackInfos.enumerated() {
      guard info.audioTrack != nil else {
        measurementRanges.append(nil)
        continue
      }

      if let autoTrimTargetSeconds, index < spans.count {
        let span = spans[index]
        let keptTargetSeconds = max(0, min(span.end, autoTrimTargetSeconds) - span.start)
        if keptTargetSeconds <= MergeConfiguration.autoTrimTolerance {
          measurementRanges.append(nil)
        } else if keptTargetSeconds >= span.duration - MergeConfiguration.autoTrimTolerance {
          measurementRanges.append(info.videoTimeRange)
        } else {
          measurementRanges.append(
            keptSourceTimeRange(for: info, keptTargetSeconds: keptTargetSeconds)
          )
        }
      } else {
        measurementRanges.append(info.videoTimeRange)
      }
    }

    let activeAudioCount = measurementRanges.compactMap { $0 }.count
    guard activeAudioCount >= 2 else {
      return Array(repeating: 1.0, count: trackInfos.count)
    }

    var levels: [Double?] = []
    levels.reserveCapacity(trackInfos.count)
    for (index, info) in trackInfos.enumerated() {
      if isCancelled() {
        throw CancellationError()
      }

      guard let audioTrack = info.audioTrack, let measurementRange = measurementRanges[index] else {
        levels.append(nil)
        continue
      }

      let level = try measureClipLoudnessDBFS(
        asset: info.asset,
        audioTrack: audioTrack,
        timeRange: measurementRange,
        fileStamp: info.fileStamp,
        isCancelled: isCancelled
      )
      levels.append(level)
    }

    return computeOutlierAttenuationGains(loudnessDBFS: levels)
  }

  private nonisolated static func keptSourceTimeRange(
    for info: LoadedTrackInfo,
    keptTargetSeconds: TimeInterval
  ) -> CMTimeRange? {
    guard keptTargetSeconds > MergeConfiguration.autoTrimTolerance else {
      return nil
    }

    if info.hasTimeScaling, let segments = info.scaledSegments, !segments.isEmpty {
      let sourceStart = segments[0].sourceRange.start
      var sourceEnd = sourceStart
      var remainingTarget = keptTargetSeconds

      for segment in segments {
        if remainingTarget <= 0 {
          break
        }

        let segmentTarget = max(0, segment.targetDuration.seconds)
        guard segmentTarget > 0 else {
          continue
        }

        if remainingTarget >= segmentTarget {
          if CMTimeCompare(segment.sourceRange.end, sourceEnd) > 0 {
            sourceEnd = segment.sourceRange.end
          }

          remainingTarget -= segmentTarget
        } else {
          let fraction = remainingTarget / segmentTarget
          let partialDuration = CMTime(
            seconds: max(0.001, segment.sourceRange.duration.seconds * fraction),
            preferredTimescale: compositionTimescale
          )
          let candidateEnd = CMTimeAdd(segment.sourceRange.start, partialDuration)
          if CMTimeCompare(candidateEnd, sourceEnd) > 0 {
            sourceEnd = candidateEnd
          }

          remainingTarget = 0
          break
        }
      }

      let range = CMTimeRange(start: sourceStart, end: sourceEnd)
      if range.isValid, range.duration.isNumeric, CMTimeCompare(range.duration, .zero) > 0 {
        return range
      }
    }

    let requestedDuration = CMTime(
      seconds: keptTargetSeconds,
      preferredTimescale: compositionTimescale
    )
    let clampedDuration = CMTimeMinimum(info.videoTimeRange.duration, requestedDuration)
    guard clampedDuration.isValid,
      clampedDuration.isNumeric,
      CMTimeCompare(clampedDuration, .zero) > 0
    else {
      return nil
    }

    return CMTimeRange(start: info.videoTimeRange.start, duration: clampedDuration)
  }

  /// Streams mono 16 kHz Float32 PCM chunks in small fixed-size buffers to compute gated 400 ms
  /// window RMS loudness in dBFS without buffering full audio tracks in Share Extension memory.
  nonisolated static func measureClipLoudnessDBFS(
    asset: AVAsset,
    audioTrack: AVAssetTrack,
    timeRange: CMTimeRange,
    fileStamp: StagedMediaFileStamp? = nil,
    useCache: Bool = true,
    isCancelled: () -> Bool = { return Task.isCancelled }
  ) throws -> Double? {
    if isCancelled() {
      throw CancellationError()
    }

    guard
      timeRange.isValid,
      timeRange.duration.isNumeric,
      CMTimeCompare(timeRange.duration, .zero) > 0
    else {
      return nil
    }

    let maxSampledDuration = CMTime(seconds: 60.0, preferredTimescale: compositionTimescale)
    let sampledDuration = CMTimeMinimum(timeRange.duration, maxSampledDuration)

    let resolvedStamp: StagedMediaFileStamp?
    if let fileStamp {
      resolvedStamp = fileStamp
    } else if let urlAsset = asset as? AVURLAsset {
      resolvedStamp = StagedMediaFileStamp.resolve(for: urlAsset.url)
    } else {
      resolvedStamp = nil
    }

    var cacheKey: LoudnessCacheKey?
    if let resolvedStamp {
      let start600 = CMTimeConvertScale(
        timeRange.start,
        timescale: compositionTimescale,
        method: .roundHalfAwayFromZero
      )
      let duration600 = CMTimeConvertScale(
        sampledDuration,
        timescale: compositionTimescale,
        method: .roundHalfAwayFromZero
      )
      if start600.isValid, duration600.isValid {
        cacheKey = LoudnessCacheKey(
          fileStamp: resolvedStamp,
          startTick600: start600.value,
          durationTick600: duration600.value
        )
      }
    }

    if useCache, let cacheKey, let cached = loudnessDBFSCache.value(for: cacheKey) {
      return cached.dbfs
    }

    guard let reader = try? AVAssetReader(asset: asset) else {
      return nil
    }

    reader.timeRange = CMTimeRange(start: timeRange.start, duration: sampledDuration)

    let outputSettings: [String: Any] = [
      AVFormatIDKey: kAudioFormatLinearPCM,
      AVSampleRateKey: 16_000,
      AVNumberOfChannelsKey: 1,
      AVLinearPCMBitDepthKey: 32,
      AVLinearPCMIsFloatKey: true,
      AVLinearPCMIsBigEndianKey: false,
      AVLinearPCMIsNonInterleaved: false,
    ]
    let output = AVAssetReaderTrackOutput(track: audioTrack, outputSettings: outputSettings)
    output.alwaysCopiesSampleData = false
    guard reader.canAdd(output) else {
      return nil
    }

    reader.add(output)
    guard reader.startReading() else {
      return nil
    }

    let windowTargetSamples = 6_400
    let minimumPartialWindowSamples = 800
    let silenceGateMeanSquare = 1.0e-6

    var windowSumSquares: Double = 0
    var windowSampleCount = 0
    var gatedWindowMeanSquares: [Double] = []
    let scratchCapacity = 4_096
    var scratch = [Float](repeating: 0, count: scratchCapacity)
    let floatSize = MemoryLayout<Float>.size

    while reader.status == .reading {
      if isCancelled() {
        reader.cancelReading()
        throw CancellationError()
      }

      var didFinishStream = false
      var wasCancelled = false
      autoreleasepool {
        guard let sampleBuffer = output.copyNextSampleBuffer() else {
          didFinishStream = true
          return
        }

        if isCancelled() {
          wasCancelled = true
          return
        }

        guard let blockBuffer = CMSampleBufferGetDataBuffer(sampleBuffer) else {
          return
        }

        let totalBytes = CMBlockBufferGetDataLength(blockBuffer)
        let totalFloats = totalBytes / floatSize
        guard totalFloats > 0 else {
          return
        }

        var floatOffset = 0
        while floatOffset < totalFloats {
          if isCancelled() {
            wasCancelled = true
            return
          }

          let chunkFloats = min(scratchCapacity, totalFloats - floatOffset)
          let byteOffset = floatOffset * floatSize
          let byteCount = chunkFloats * floatSize
          let status = scratch.withUnsafeMutableBytes { rawBuffer -> OSStatus in
            guard let baseAddress = rawBuffer.baseAddress else {
              return -1
            }

            return CMBlockBufferCopyDataBytes(
              blockBuffer,
              atOffset: byteOffset,
              dataLength: byteCount,
              destination: baseAddress
            )
          }

          if status != kCMBlockBufferNoErr {
            break
          }

          for sampleIndex in 0..<chunkFloats {
            let sample = Double(scratch[sampleIndex])
            if sample.isFinite {
              windowSumSquares += sample * sample
              windowSampleCount += 1
              if windowSampleCount >= windowTargetSamples {
                let meanSquare = windowSumSquares / Double(windowSampleCount)
                if meanSquare >= silenceGateMeanSquare {
                  gatedWindowMeanSquares.append(meanSquare)
                }

                windowSumSquares = 0
                windowSampleCount = 0
              }
            }
          }

          floatOffset += chunkFloats
        }
      }

      if wasCancelled || isCancelled() {
        if reader.status == .reading {
          reader.cancelReading()
        }

        throw CancellationError()
      }

      if didFinishStream {
        break
      }
    }

    if reader.status == .reading {
      reader.cancelReading()
    }

    if windowSampleCount >= minimumPartialWindowSamples {
      let meanSquare = windowSumSquares / Double(windowSampleCount)
      if meanSquare >= silenceGateMeanSquare {
        gatedWindowMeanSquares.append(meanSquare)
      }
    }

    if isCancelled() {
      throw CancellationError()
    }

    guard !gatedWindowMeanSquares.isEmpty else {
      if useCache, let cacheKey {
        loudnessDBFSCache.insert(CachedLoudnessValue(dbfs: nil), for: cacheKey)
      }

      return nil
    }

    let overallMeanSquare =
      gatedWindowMeanSquares.reduce(0.0, +) / Double(gatedWindowMeanSquares.count)
    guard overallMeanSquare > 0 else {
      if useCache, let cacheKey {
        loudnessDBFSCache.insert(CachedLoudnessValue(dbfs: nil), for: cacheKey)
      }

      return nil
    }

    let rms = sqrt(overallMeanSquare)
    let dbFS = 20.0 * log10(rms)
    let clampedDBFS = max(-60.0, min(0.0, dbFS))
    if useCache, let cacheKey {
      loudnessDBFSCache.insert(CachedLoudnessValue(dbfs: clampedDBFS), for: cacheKey)
    }

    return clampedDBFS
  }

  // MARK: - PhotoKit Saving and Metadata Matching

  nonisolated static let maxSloMoStretchFactor: Double = 9.0

  nonisolated struct PhotoAssetCandidate: Sendable {
    let localIdentifier: String
    let duration: TimeInterval
    let pixelWidth: Int
    let pixelHeight: Int
    let creationDate: Date?
    let location: CLLocation?
    let isLivePhoto: Bool
    let isStaticPhoto: Bool
    let isHighFrameRateVideo: Bool
    private let resourceFilenamesProvider: @Sendable () -> [String]

    init(
      localIdentifier: String,
      duration: TimeInterval,
      pixelWidth: Int,
      pixelHeight: Int,
      creationDate: Date?,
      location: CLLocation?,
      isLivePhoto: Bool = false,
      isStaticPhoto: Bool = false,
      isHighFrameRateVideo: Bool = false,
      resourceFilenamesProvider: @escaping @Sendable () -> [String]
    ) {
      self.localIdentifier = localIdentifier
      self.duration = duration
      self.pixelWidth = pixelWidth
      self.pixelHeight = pixelHeight
      self.creationDate = creationDate
      self.location = location
      self.isLivePhoto = isLivePhoto
      self.isStaticPhoto = isStaticPhoto
      self.isHighFrameRateVideo = isHighFrameRateVideo
      self.resourceFilenamesProvider = resourceFilenamesProvider
    }

    func resourceFilenames() -> [String] {
      resourceFilenamesProvider()
    }
  }

  private func ensurePhotoLibraryWriteAccess() async -> Bool {
    let current = photoLibrary.authorizationStatus()
    if current.allowsPhotoAccess {
      return true
    }

    guard current == .notDetermined else {
      return false
    }

    return await photoLibrary.requestWriteAuthorization().allowsPhotoAccess
  }

  /// Matches shared video files back to their `PHAsset`s in the Photo Library using capture timestamp,
  /// duration, pixel dimensions, and original filename when available.
  private func resolvePhotoAssets(for clips: [ClipItem]) -> [ClipItem] {
    guard !clips.isEmpty else {
      return clips
    }

    // Batch-fetch assets whose local identifiers are already known (e.g. from PHPickerViewController).
    let knownIdentifiers = clips.compactMap(\.assetLocalIdentifier)
    var directCandidatesByID: [String: PhotoAssetCandidate] = [:]
    if !knownIdentifiers.isEmpty {
      let directResult = PHAsset.fetchAssets(withLocalIdentifiers: knownIdentifiers, options: nil)
      directCandidatesByID.reserveCapacity(directResult.count)
      directResult.enumerateObjects { asset, _, _ in
        directCandidatesByID[asset.localIdentifier] = self.makePhotoAssetCandidate(from: asset)
      }
    }

    // Phase 1: Query narrow ±30s date windows for every unresolved clip that carries a timestamp,
    // even when other clips in the same selection lack embedded creation dates.
    let unresolvedClips = clips.filter { $0.assetLocalIdentifier == nil }
    let clipDates = unresolvedClips.compactMap(\.creationDate)
    var timestampedCandidates: [PhotoAssetCandidate] = []
    if !clipDates.isEmpty {
      let fetchOptions = PHFetchOptions()
      fetchOptions.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: true)]

      let datePredicates = clipDates.map { date in
        NSPredicate(
          format: "creationDate >= %@ AND creationDate <= %@",
          date.addingTimeInterval(-30) as NSDate,
          date.addingTimeInterval(30) as NSDate
        )
      }
      let videoPredicate = NSPredicate(
        format: "mediaType == %d",
        PHAssetMediaType.video.rawValue
      )
      let hasUnresolvedStaticPhoto = unresolvedClips.contains { clip in
        return clip.isStaticPhoto
      }
      var mediaSubpredicates: [NSPredicate] = [videoPredicate]
      if hasUnresolvedStaticPhoto {
        mediaSubpredicates.append(
          NSPredicate(
            format: "mediaType == %d",
            PHAssetMediaType.image.rawValue
          )
        )
      } else {
        mediaSubpredicates.append(
          NSPredicate(
            format: "mediaType == %d AND ((mediaSubtype & %d) != 0)",
            PHAssetMediaType.image.rawValue,
            PHAssetMediaSubtype.photoLive.rawValue
          )
        )
      }

      let mediaPredicate = NSCompoundPredicate(
        orPredicateWithSubpredicates: mediaSubpredicates
      )
      let compoundDatePredicate = NSCompoundPredicate(orPredicateWithSubpredicates: datePredicates)
      fetchOptions.predicate = NSCompoundPredicate(
        andPredicateWithSubpredicates: [mediaPredicate, compoundDatePredicate]
      )

      let fetchResult = PHAsset.fetchAssets(with: fetchOptions)
      timestampedCandidates.reserveCapacity(fetchResult.count)
      fetchResult.enumerateObjects { asset, _, _ in
        timestampedCandidates.append(self.makePhotoAssetCandidate(from: asset))
      }
    }

    return Self.matchClipsToCandidates(
      clips: clips,
      directCandidatesByID: directCandidatesByID,
      timestampedCandidates: timestampedCandidates,
      authorizationStatus: photoLibrary.authorizationStatus(),
      fallbackCandidatesLoader: { remainingUnresolved in
        self.fetchDurationScopedFallbackCandidates(for: remainingUnresolved)
      }
    )
  }

  private func enrichSloMoSegmentsIfNeeded(for clips: [ClipItem]) async throws -> [ClipItem] {
    try Task.checkCancellation()
    var enriched: [ClipItem] = []
    enriched.reserveCapacity(clips.count)

    for clip in clips {
      try Task.checkCancellation()

      guard
        !clip.isStaticPhoto,
        clip.scaledSegments == nil,
        !clip.hasAttemptedSloMoEnrichment,
        clip.hasResolvedPhotoAsset,
        let localID = clip.assetLocalIdentifier
      else {
        enriched.append(clip)
        continue
      }

      let loadedSegments = await photoLibrary.loadSloMoSegments(forAssetLocalIdentifier: localID)
      try Task.checkCancellation()

      guard let segments = loadedSegments else {
        enriched.append(clip.markingSloMoEnrichmentAttempted())
        continue
      }

      let rawSourceSeconds: TimeInterval
      if clip.sourceVideoTimeRange.isValid, clip.sourceVideoTimeRange.duration.isNumeric {
        rawSourceSeconds = clip.sourceVideoTimeRange.duration.seconds
      } else {
        rawSourceSeconds = clip.untrimmedDuration
      }

      let totalSourceSeconds = segments.reduce(0.0) { $0 + $1.sourceRange.duration.seconds }
      if abs(rawSourceSeconds - totalSourceSeconds) <= 0.4 {
        enriched.append(clip.updatingScaledSegments(segments))
      } else {
        enriched.append(clip.markingSloMoEnrichmentAttempted())
      }
    }

    return enriched
  }

  private nonisolated func makePhotoAssetCandidate(from asset: PHAsset) -> PhotoAssetCandidate {
    let compatibility = resourceCompatibility
    let assetBox = UncheckedSendableBox(asset)
    let isLivePhoto = asset.mediaType == .image && asset.mediaSubtypes.contains(.photoLive)
    let isStaticPhoto = asset.mediaType == .image && !asset.mediaSubtypes.contains(.photoLive)
    let isHighFrameRateVideo =
      asset.mediaType == .video && asset.mediaSubtypes.contains(.videoHighFrameRate)
    return PhotoAssetCandidate(
      localIdentifier: asset.localIdentifier,
      duration: asset.duration,
      pixelWidth: asset.pixelWidth,
      pixelHeight: asset.pixelHeight,
      creationDate: asset.creationDate,
      location: asset.location,
      isLivePhoto: isLivePhoto,
      isStaticPhoto: isStaticPhoto,
      isHighFrameRateVideo: isHighFrameRateVideo
    ) {
      let resources = PHAssetResource.assetResources(for: assetBox.value)
      return resources.compactMap { resource in
        compatibility.filename(for: resource)
      }
    }
  }

  nonisolated static let fallbackCandidateFetchLimit = 250

  private nonisolated func fetchDurationScopedFallbackCandidates(
    for unresolvedClips: [ClipItem]
  ) -> [PhotoAssetCandidate] {
    return Self.loadDurationScopedFallbackCandidates(
      for: unresolvedClips,
      fetchLimit: Self.fallbackCandidateFetchLimit
    ) { fetchOptions in
      let fetchResult = PHAsset.fetchAssets(with: fetchOptions)
      var batch: [PhotoAssetCandidate] = []
      batch.reserveCapacity(fetchResult.count)
      fetchResult.enumerateObjects { asset, _, _ in
        batch.append(self.makePhotoAssetCandidate(from: asset))
      }

      return batch
    }
  }

  nonisolated static func loadDurationScopedFallbackCandidates(
    for unresolvedClips: [ClipItem],
    fetchLimit: Int = fallbackCandidateFetchLimit,
    fetcher: (PHFetchOptions) -> [PhotoAssetCandidate]
  ) -> [PhotoAssetCandidate] {
    var candidates: [PhotoAssetCandidate] = []
    var seenIdentifiers: Set<String> = []

    if let videoFetchOptions = makeVideoFallbackFetchOptions(
      for: unresolvedClips,
      fetchLimit: fetchLimit
    ) {
      for candidate in fetcher(videoFetchOptions) {
        if seenIdentifiers.insert(candidate.localIdentifier).inserted {
          candidates.append(candidate)
        }
      }
    }

    if let livePhotoFetchOptions = makeLivePhotoFallbackFetchOptions(
      for: unresolvedClips,
      fetchLimit: fetchLimit
    ) {
      for candidate in fetcher(livePhotoFetchOptions) {
        if seenIdentifiers.insert(candidate.localIdentifier).inserted {
          candidates.append(candidate)
        }
      }
    }

    if let staticPhotoFetchOptions = makeStaticPhotoFallbackFetchOptions(
      for: unresolvedClips,
      fetchLimit: fetchLimit
    ) {
      for candidate in fetcher(staticPhotoFetchOptions) {
        if seenIdentifiers.insert(candidate.localIdentifier).inserted {
          candidates.append(candidate)
        }
      }
    }

    return candidates
  }

  private nonisolated static func makeVideoFallbackFetchOptions(
    for unresolvedClips: [ClipItem],
    fetchLimit: Int
  ) -> PHFetchOptions? {
    let videoClips = unresolvedClips.filter { clip in
      if clip.isStaticPhoto {
        return false
      } else {
        return true
      }
    }
    guard !videoClips.isEmpty else {
      return nil
    }

    let fetchOptions = PHFetchOptions()
    fetchOptions.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
    fetchOptions.fetchLimit = max(1, fetchLimit)

    let durationPredicates = videoClips.map { clip in
      NSPredicate(
        format: "duration >= %f AND duration <= %f",
        max(0, clip.untrimmedDuration - 0.6),
        clip.untrimmedDuration + 0.6
      )
    }
    let videoMediaPredicate = NSPredicate(
      format: "mediaType == %d",
      PHAssetMediaType.video.rawValue
    )
    let compoundDurationPredicate = NSCompoundPredicate(
      orPredicateWithSubpredicates: durationPredicates
    )
    var videoClauses: [NSPredicate] = [
      NSCompoundPredicate(
        andPredicateWithSubpredicates: [videoMediaPredicate, compoundDurationPredicate]
      ),
    ]

    let highFrameRateClips = videoClips.filter { clip in
      return clip.isHighFrameRateSource && clip.untrimmedDuration > 0
    }

    if !highFrameRateClips.isEmpty {
      let hfrMediaPredicate = NSPredicate(
        format: "mediaType == %d AND ((mediaSubtype & %d) != 0)",
        PHAssetMediaType.video.rawValue,
        PHAssetMediaSubtype.videoHighFrameRate.rawValue
      )
      let hfrDurationPredicates = highFrameRateClips.map { clip in
        NSPredicate(
          format: "duration >= %f AND duration <= %f",
          max(0, clip.untrimmedDuration - 0.6),
          clip.untrimmedDuration * Self.maxSloMoStretchFactor + 0.6
        )
      }
      let hfrDurationClause = NSCompoundPredicate(
        orPredicateWithSubpredicates: hfrDurationPredicates
      )
      videoClauses.append(
        NSCompoundPredicate(
          andPredicateWithSubpredicates: [hfrMediaPredicate, hfrDurationClause]
        )
      )
    }

    if videoClauses.count == 1 {
      fetchOptions.predicate = videoClauses[0]
    } else {
      fetchOptions.predicate = NSCompoundPredicate(orPredicateWithSubpredicates: videoClauses)
    }

    return fetchOptions
  }

  private nonisolated static func makeLivePhotoFallbackFetchOptions(
    for unresolvedClips: [ClipItem],
    fetchLimit: Int
  ) -> PHFetchOptions? {
    let hasShortLivePhotoSizedClip = unresolvedClips.contains { clip in
      if clip.isStaticPhoto {
        return false
      }

      return clip.untrimmedDuration > 0 && clip.untrimmedDuration <= 6.0
    }
    guard hasShortLivePhotoSizedClip else {
      return nil
    }

    let fetchOptions = PHFetchOptions()
    fetchOptions.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
    fetchOptions.fetchLimit = max(1, fetchLimit)
    fetchOptions.predicate = NSPredicate(
      format: "mediaType == %d AND ((mediaSubtype & %d) != 0)",
      PHAssetMediaType.image.rawValue,
      PHAssetMediaSubtype.photoLive.rawValue
    )
    return fetchOptions
  }

  private nonisolated static func makeStaticPhotoFallbackFetchOptions(
    for unresolvedClips: [ClipItem],
    fetchLimit: Int
  ) -> PHFetchOptions? {
    let hasStaticPhotoClip = unresolvedClips.contains { clip in
      return clip.isStaticPhoto
    }
    guard hasStaticPhotoClip else {
      return nil
    }

    let fetchOptions = PHFetchOptions()
    fetchOptions.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
    fetchOptions.fetchLimit = max(1, fetchLimit)
    fetchOptions.predicate = NSPredicate(
      format: "mediaType == %d AND ((mediaSubtype & %d) == 0)",
      PHAssetMediaType.image.rawValue,
      PHAssetMediaSubtype.photoLive.rawValue
    )
    return fetchOptions
  }

  nonisolated static func matchClipsToCandidates(
    clips: [ClipItem],
    directCandidatesByID: [String: PhotoAssetCandidate],
    timestampedCandidates: [PhotoAssetCandidate],
    authorizationStatus: PHAuthorizationStatus = .authorized,
    fallbackCandidatesLoader: ([ClipItem]) -> [PhotoAssetCandidate]
  ) -> [ClipItem] {
    var claimedIdentifiers = Set(clips.compactMap(\.assetLocalIdentifier))
    var resolvedClips: [ClipItem] = []
    resolvedClips.reserveCapacity(clips.count)
    var unmatchedClipIndices: [Int] = []
    var cachedCandidateStems: [String: [String]] = [:]

    // First pass: resolve known asset IDs directly, then match remaining clips against narrow ±30s
    // timestamp candidates in descending match confidence order so filename-verified and
    // exact-timestamp siblings always claim their PHAsset before looser unnamed neighbors can.
    for (index, clip) in clips.enumerated() {
      if let existingID = clip.assetLocalIdentifier {
        if let directCandidate = directCandidatesByID[existingID] {
          resolvedClips.append(
            clip.updatingPhotoAsset(
              localIdentifier: existingID,
              creationDate: directCandidate.creationDate,
              location: directCandidate.location
            )
          )
        } else {
          resolvedClips.append(clip)
        }

        continue
      }

      resolvedClips.append(clip)
      unmatchedClipIndices.append(index)
    }

    let fallbackIndices = assignBestUnclaimedMatches(
      clipIndices: unmatchedClipIndices,
      resolvedClips: &resolvedClips,
      candidates: timestampedCandidates,
      claimedIdentifiers: &claimedIdentifiers,
      authorizationStatus: authorizationStatus,
      cachedCandidateStems: &cachedCandidateStems
    )

    // Second pass: run duration-scoped fallback only for clips still unmatched (such as clips
    // without container timestamps or clips whose date was adjusted in Apple Photos).
    guard !fallbackIndices.isEmpty else {
      return resolvedClips
    }

    let remainingClips = fallbackIndices.map { resolvedClips[$0] }
    let fallbackCandidates = fallbackCandidatesLoader(remainingClips)

    var combinedCandidates = timestampedCandidates
    var seenCandidateIDs = Set(timestampedCandidates.map(\.localIdentifier))

    let sortedDirectCandidates = directCandidatesByID.values.sorted { lhs, rhs in
      return lhs.localIdentifier < rhs.localIdentifier
    }

    for candidate in sortedDirectCandidates
    where !seenCandidateIDs.contains(candidate.localIdentifier) {
      seenCandidateIDs.insert(candidate.localIdentifier)
      combinedCandidates.append(candidate)
    }

    for candidate in fallbackCandidates
    where !seenCandidateIDs.contains(candidate.localIdentifier) {
      seenCandidateIDs.insert(candidate.localIdentifier)
      combinedCandidates.append(candidate)
    }

    guard !combinedCandidates.isEmpty else {
      return resolvedClips
    }

    let duplicateFallbackIndices = assignBestUnclaimedMatches(
      clipIndices: fallbackIndices,
      resolvedClips: &resolvedClips,
      candidates: combinedCandidates,
      claimedIdentifiers: &claimedIdentifiers,
      authorizationStatus: authorizationStatus,
      cachedCandidateStems: &cachedCandidateStems
    )

    for index in duplicateFallbackIndices {
      let clip = resolvedClips[index]
      guard
        let matched = bestMatchingCandidate(
          for: clip,
          candidates: combinedCandidates,
          claimed: claimedIdentifiers,
          allowClaimedDuplicates: true,
          authorizationStatus: authorizationStatus,
          cachedCandidateStems: &cachedCandidateStems
        )
      else {
        continue
      }

      claimedIdentifiers.insert(matched.localIdentifier)
      resolvedClips[index] = clip.updatingPhotoAsset(
        localIdentifier: matched.localIdentifier,
        creationDate: matched.creationDate,
        location: matched.location
      )
    }

    return resolvedClips
  }

  nonisolated static func normalizedMediaStem(for rawFilename: String) -> String {
    guard let lastComponent = PhotoAssetResourceCompatibility.sanitizedFilename(rawFilename) else {
      return ""
    }

    let leadingDotStripped = String(
      lastComponent.drop { character in
        return character == "."
      }
    )
    if leadingDotStripped.isEmpty {
      return ""
    }

    if !leadingDotStripped.contains("."),
      lastComponent.hasPrefix("."),
      PhotoAssetResourceCompatibility.isRecognizedMediaStemExtension(leadingDotStripped)
    {
      return ""
    }

    let nsComponent = lastComponent as NSString
    let ext = nsComponent.pathExtension
    if !ext.isEmpty, PhotoAssetResourceCompatibility.isRecognizedMediaStemExtension(ext) {
      let stripped = nsComponent.deletingPathExtension
      let strippedWithoutDots = stripped.trimmingCharacters(in: CharacterSet(charactersIn: "."))
      if !strippedWithoutDots.isEmpty {
        return stripped.lowercased()
      }

      return ""
    }

    return lastComponent.lowercased()
  }

  private nonisolated struct CandidateMatchEvaluation {
    let score: Int
    let hasNameMatch: Bool
    let dateDelta: TimeInterval
    let comparableDurationDelta: TimeInterval
    let aspectRatioDelta: Double
  }

  private nonisolated struct UnclaimedCandidateAssignment {
    let clipIndex: Int
    let candidateIndex: Int
    let evaluation: CandidateMatchEvaluation
  }

  private nonisolated static func sanitizedMatchDelta(_ value: Double) -> Double {
    if value.isNaN || value < 0 {
      return .greatestFiniteMagnitude
    }

    return value
  }

  private nonisolated static func isBetterMatchEvaluation(
    _ lhs: CandidateMatchEvaluation,
    than rhs: CandidateMatchEvaluation
  ) -> Bool {
    if lhs.hasNameMatch != rhs.hasNameMatch {
      return lhs.hasNameMatch
    }

    if lhs.score != rhs.score {
      return lhs.score > rhs.score
    }

    if lhs.dateDelta != rhs.dateDelta {
      return lhs.dateDelta < rhs.dateDelta
    }

    if lhs.comparableDurationDelta != rhs.comparableDurationDelta {
      return lhs.comparableDurationDelta < rhs.comparableDurationDelta
    }

    if lhs.aspectRatioDelta != rhs.aspectRatioDelta {
      return lhs.aspectRatioDelta < rhs.aspectRatioDelta
    }

    return false
  }

  private nonisolated static func assignBestUnclaimedMatches(
    clipIndices: [Int],
    resolvedClips: inout [ClipItem],
    candidates: [PhotoAssetCandidate],
    claimedIdentifiers: inout Set<String>,
    authorizationStatus: PHAuthorizationStatus,
    cachedCandidateStems: inout [String: [String]]
  ) -> [Int] {
    guard !clipIndices.isEmpty, !candidates.isEmpty else {
      return clipIndices
    }

    var candidatePairs: [UnclaimedCandidateAssignment] = []
    for clipIndex in clipIndices {
      let clip = resolvedClips[clipIndex]
      let clipBaseName = clip.filename.map { Self.normalizedMediaStem(for: $0) }
      for (candidateIndex, candidate) in candidates.enumerated() {
        if claimedIdentifiers.contains(candidate.localIdentifier) {
          continue
        }

        guard
          let evaluation = evaluateCandidateMatch(
            for: clip,
            clipBaseName: clipBaseName,
            candidate: candidate,
            isClaimed: false,
            allowClaimedDuplicates: false,
            authorizationStatus: authorizationStatus,
            cachedCandidateStems: &cachedCandidateStems
          )
        else {
          continue
        }

        candidatePairs.append(
          UnclaimedCandidateAssignment(
            clipIndex: clipIndex,
            candidateIndex: candidateIndex,
            evaluation: evaluation
          )
        )
      }
    }

    candidatePairs.sort { lhs, rhs in
      if isBetterMatchEvaluation(lhs.evaluation, than: rhs.evaluation) {
        return true
      }

      if isBetterMatchEvaluation(rhs.evaluation, than: lhs.evaluation) {
        return false
      }

      if lhs.clipIndex != rhs.clipIndex {
        return lhs.clipIndex < rhs.clipIndex
      }

      return lhs.candidateIndex < rhs.candidateIndex
    }

    var matchedClipIndices: Set<Int> = []
    for pair in candidatePairs {
      if matchedClipIndices.contains(pair.clipIndex) {
        continue
      }

      let candidate = candidates[pair.candidateIndex]
      if claimedIdentifiers.contains(candidate.localIdentifier) {
        continue
      }

      matchedClipIndices.insert(pair.clipIndex)
      claimedIdentifiers.insert(candidate.localIdentifier)
      resolvedClips[pair.clipIndex] = resolvedClips[pair.clipIndex].updatingPhotoAsset(
        localIdentifier: candidate.localIdentifier,
        creationDate: candidate.creationDate,
        location: candidate.location
      )
    }

    var remainingIndices: [Int] = []
    for clipIndex in clipIndices {
      if !matchedClipIndices.contains(clipIndex) {
        remainingIndices.append(clipIndex)
      }
    }

    return remainingIndices
  }

  private nonisolated static func normalizedCandidateStems(
    for candidate: PhotoAssetCandidate,
    cache: inout [String: [String]]
  ) -> [String] {
    if let cached = cache[candidate.localIdentifier] {
      return cached
    }

    var stems: [String] = []
    for rawFilename in candidate.resourceFilenames() {
      let stem = Self.normalizedMediaStem(for: rawFilename)
      if !stem.isEmpty {
        stems.append(stem)
      }
    }

    cache[candidate.localIdentifier] = stems
    return stems
  }

  private nonisolated static func evaluateCandidateMatch(
    for clip: ClipItem,
    clipBaseName: String?,
    candidate: PhotoAssetCandidate,
    isClaimed: Bool,
    allowClaimedDuplicates: Bool,
    authorizationStatus: PHAuthorizationStatus,
    cachedCandidateStems: inout [String: [String]]
  ) -> CandidateMatchEvaluation? {
    if isClaimed, !allowClaimedDuplicates {
      return nil
    }

    if clip.isStaticPhoto != candidate.isStaticPhoto {
      return nil
    }

    let comparableClipDuration = clip.untrimmedDuration
    let durationDelta = abs(candidate.duration - comparableClipDuration)
    var isUnbakedSloMoCandidate = false
    if candidate.isStaticPhoto {
      // Static photos have synthetic slide durations rather than camera durations.
    } else if candidate.isLivePhoto {
      guard comparableClipDuration > 0, comparableClipDuration <= 6.0 else {
        return nil
      }
    } else if durationDelta > 0.6 {
      let allowsUnbakedSloMoStretch =
        candidate.isHighFrameRateVideo
        && clip.isHighFrameRateSource
        && comparableClipDuration > 0
        && candidate.duration >= comparableClipDuration - 0.6
        && candidate.duration <= comparableClipDuration * Self.maxSloMoStretchFactor + 0.6
      guard allowsUnbakedSloMoStretch else {
        return nil
      }

      isUnbakedSloMoCandidate = true
    }

    var score = 0
    var hasDateMatch = false
    var hasExactDateMatch = false
    var hasLargeDateMismatch = false
    var dateDelta = TimeInterval.greatestFiniteMagnitude

    // Strongest signal: matching creation timestamp within 2 seconds.
    // If the user adjusted the clip's date in Apple Photos (> 10s delta) or either side lacks a
    // timestamp, require an original filename match so duration + dimensions alone cannot
    // false-match an unrelated video.
    if let clipDate = clip.creationDate, let assetDate = candidate.creationDate {
      dateDelta = sanitizedMatchDelta(abs(assetDate.timeIntervalSince(clipDate)))
      if dateDelta <= 2.0 {
        score += 60
        hasDateMatch = true
        hasExactDateMatch = true
      } else if dateDelta <= 10.0 {
        score += 20
        hasDateMatch = true
      } else {
        hasLargeDateMismatch = true
      }
    }

    // Duration closeness bonus.
    if candidate.isLivePhoto || candidate.isStaticPhoto {
      score += 20
    } else if isUnbakedSloMoCandidate {
      score += 15
    } else if durationDelta <= 0.15 {
      score += 25
    } else if durationDelta <= 0.35 {
      score += 15
    } else {
      score += 5
    }

    // Pixel dimension match (accounting for orientation swap, or aspect ratio for Live Photos
    // whose still image dimensions are higher-resolution than their paired .mov track).
    let oriented = clip.orientedSize
    let hasValidDimensions =
      candidate.pixelWidth > 0
      && candidate.pixelHeight > 0
      && oriented.width > 0
      && oriented.height > 0
    let aspectRatioDelta: Double
    if hasValidDimensions {
      let candidateAspect = Double(candidate.pixelWidth) / Double(candidate.pixelHeight)
      let clipAspect = Double(oriented.width) / Double(oriented.height)
      let swappedClipAspect = Double(oriented.height) / Double(oriented.width)
      let directAspectDelta = abs(candidateAspect - clipAspect)
      let swappedAspectDelta = abs(candidateAspect - swappedClipAspect)
      aspectRatioDelta = sanitizedMatchDelta(min(directAspectDelta, swappedAspectDelta))
    } else {
      aspectRatioDelta = .greatestFiniteMagnitude
    }

    let matchesDims: Bool
    if (candidate.isLivePhoto || candidate.isStaticPhoto), hasValidDimensions {
      if aspectRatioDelta <= 0.05 {
        matchesDims = true
      } else {
        matchesDims = false
      }
    } else {
      let exactOrSwapped =
        (abs(CGFloat(candidate.pixelWidth) - oriented.width) <= 2
          && abs(CGFloat(candidate.pixelHeight) - oriented.height) <= 2)
        || (abs(CGFloat(candidate.pixelWidth) - oriented.height) <= 2
          && abs(CGFloat(candidate.pixelHeight) - oriented.width) <= 2)
      matchesDims = exactOrSwapped
    }

    if matchesDims {
      score += 15
    } else if hasLargeDateMismatch {
      return nil
    }

    // Filename match when provided by the Share Sheet or staged source URL. When both sides
    // carry non-empty filenames and none of the asset's resource stems match the clip's stem,
    // reject the candidate so adjacent camera clips cannot cross-match under Limited Access.
    var hasNameMatch = false
    if let clipBaseName, !clipBaseName.isEmpty {
      let candidateStems = normalizedCandidateStems(
        for: candidate,
        cache: &cachedCandidateStems
      )
      if !candidateStems.isEmpty {
        if candidateStems.contains(clipBaseName) {
          hasNameMatch = true
          score += 50
        } else {
          return nil
        }
      }
    }

    if !hasDateMatch, !hasNameMatch {
      return nil
    }

    if isUnbakedSloMoCandidate, !hasNameMatch, !(hasExactDateMatch && matchesDims) {
      return nil
    }

    // Reusing an already-claimed PHAsset is reserved for true duplicate selections (such as the
    // same clip shared initially and picked again via Add Video). Under Limited Photo Access,
    // out-of-scope burst siblings are hidden by PhotoKit, so unnamed clips without a verified
    // filename match must never duplicate-claim an already-claimed PHAsset.
    if isClaimed, !hasNameMatch {
      guard authorizationStatus == .authorized else {
        return nil
      }

      let closeDuration: Bool
      if candidate.isStaticPhoto {
        closeDuration = true
      } else if candidate.isLivePhoto {
        if candidate.duration > 0 {
          closeDuration = durationDelta <= 0.15
        } else {
          closeDuration = true
        }
      } else if isUnbakedSloMoCandidate {
        closeDuration = true
      } else {
        closeDuration = durationDelta <= 0.15
      }

      let hasTightUnnamedDuplicateDate = dateDelta <= 1.0
      let hasExactUnnamedDuplicateMatch =
        hasTightUnnamedDuplicateDate && closeDuration && matchesDims
      if !hasExactUnnamedDuplicateMatch {
        return nil
      }
    }

    // Require a reasonable confidence threshold to avoid mis-matching unrelated clips.
    guard score >= 40 else {
      return nil
    }

    let comparableDurationDelta: TimeInterval
    if candidate.isStaticPhoto || (candidate.isLivePhoto && candidate.duration <= 0) {
      comparableDurationDelta = .greatestFiniteMagnitude
    } else {
      comparableDurationDelta = sanitizedMatchDelta(durationDelta)
    }

    return CandidateMatchEvaluation(
      score: score,
      hasNameMatch: hasNameMatch,
      dateDelta: dateDelta,
      comparableDurationDelta: comparableDurationDelta,
      aspectRatioDelta: aspectRatioDelta
    )
  }

  private nonisolated static func bestMatchingCandidate(
    for clip: ClipItem,
    candidates: [PhotoAssetCandidate],
    claimed: Set<String>,
    allowClaimedDuplicates: Bool,
    authorizationStatus: PHAuthorizationStatus,
    cachedCandidateStems: inout [String: [String]]
  ) -> PhotoAssetCandidate? {
    let clipBaseName = clip.filename.map { Self.normalizedMediaStem(for: $0) }

    var bestCandidate: PhotoAssetCandidate?
    var bestEvaluation: CandidateMatchEvaluation?

    for candidate in candidates {
      let isClaimed = claimed.contains(candidate.localIdentifier)
      guard
        let evaluation = evaluateCandidateMatch(
          for: clip,
          clipBaseName: clipBaseName,
          candidate: candidate,
          isClaimed: isClaimed,
          allowClaimedDuplicates: allowClaimedDuplicates,
          authorizationStatus: authorizationStatus,
          cachedCandidateStems: &cachedCandidateStems
        )
      else {
        continue
      }

      if let currentBest = bestEvaluation {
        if isBetterMatchEvaluation(evaluation, than: currentBest) {
          bestEvaluation = evaluation
          bestCandidate = candidate
        }
      } else {
        bestEvaluation = evaluation
        bestCandidate = candidate
      }
    }

    return bestCandidate
  }

  // MARK: - NSItemProvider Extraction Helpers

  private nonisolated func isMovieOrVideoProvider(_ provider: NSItemProvider) -> Bool {
    if provider.hasItemConformingToTypeIdentifier(UTType.movie.identifier) {
      return true
    }

    if provider.hasItemConformingToTypeIdentifier(UTType.video.identifier) {
      return true
    } else {
      return false
    }
  }

  private nonisolated func isSupportedMediaProvider(_ provider: NSItemProvider) -> Bool {
    if isMovieOrVideoProvider(provider) {
      return true
    }

    if livePhotoExtractor.isLivePhotoProvider(provider) {
      return true
    }

    return staticPhotoExtractor.isStaticPhotoProvider(provider)
  }

  private func extractAllMediaProviders(
    from extensionItems: [NSExtensionItem]
  ) -> [NSItemProvider] {
    var providers: [NSItemProvider] = []
    for item in extensionItems {
      guard let attachments = item.attachments else {
        continue
      }

      for provider in attachments {
        if isSupportedMediaProvider(provider) {
          providers.append(provider)
        }
      }
    }

    return providers
  }

  private func loadSingleClip(
    from provider: NSItemProvider,
    index: Int,
    assetLocalIdentifier: String?,
    destinationDirectory: URL
  ) async throws -> ClipItem? {
    let copiedURL: URL
    let originalFilename: String

    if isMovieOrVideoProvider(provider) {
      let typeIdentifier: String
      if provider.hasItemConformingToTypeIdentifier(UTType.movie.identifier) {
        typeIdentifier = UTType.movie.identifier
      } else {
        typeIdentifier = UTType.video.identifier
      }

      let copied = try await copyFileRepresentation(
        from: provider,
        typeIdentifier: typeIdentifier,
        index: index,
        destinationDirectory: destinationDirectory
      )
      copiedURL = copied.copiedURL
      originalFilename = copied.originalFilename
    } else if livePhotoExtractor.isLivePhotoProvider(provider) {
      let extracted = try await livePhotoExtractor.extractPairedVideo(
        from: provider,
        assetLocalIdentifier: assetLocalIdentifier,
        allowPhotoLibraryFallback: photoLibrary.authorizationStatus().allowsPhotoAccess,
        index: index,
        destinationDirectory: destinationDirectory
      )
      copiedURL = extracted.copiedURL
      originalFilename = extracted.originalFilename
    } else if staticPhotoExtractor.isStaticPhotoProvider(provider) {
      guard
        let extracted = try await staticPhotoExtractor.extractStaticPhoto(
          from: provider,
          index: index,
          destinationDirectory: destinationDirectory
        )
      else {
        return nil
      }

      if let carrierStamp = StagedMediaFileStamp.resolve(for: extracted.videoFileURL) {
        _ = try? await loadBaseTrackMetadata(
          for: extracted.videoFileURL,
          fileStamp: carrierStamp
        )
        try Task.checkCancellation()
      }

      let slideDuration = CMTime(
        seconds: ClipItem.defaultStaticPhotoDuration,
        preferredTimescale: Self.compositionTimescale
      )
      let resolvedFilename: String?
      if let meaningfulSuggestedName = Self.meaningfulClipFilename(provider.suggestedName) {
        resolvedFilename = meaningfulSuggestedName
      } else if let meaningfulOriginalFilename = Self.meaningfulClipFilename(
        extracted.originalFilename
      ) {
        resolvedFilename = meaningfulOriginalFilename
      } else {
        resolvedFilename = nil
      }

      return ClipItem(
        fileURL: extracted.videoFileURL,
        assetLocalIdentifier: assetLocalIdentifier,
        duration: ClipItem.defaultStaticPhotoDuration,
        mediaDuration: slideDuration,
        sourceVideoTimeRange: CMTimeRange(start: .zero, duration: slideDuration),
        thumbnail: extracted.thumbnail,
        naturalSize: extracted.carrierSize,
        preferredTransform: .identity,
        creationDate: extracted.creationDate,
        location: extracted.location,
        filename: resolvedFilename,
        nominalFrameRate: 1.0,
        isMuted: false,
        isStaticPhoto: true,
        kenBurnsAnchor: extracted.kenBurnsAnchor
      )
    } else {
      return nil
    }

    let fileStamp = StagedMediaFileStamp.resolve(for: copiedURL)
    let baseMetadataOutcome: BaseTrackMetadataLoadOutcome
    do {
      baseMetadataOutcome = try await loadBaseTrackMetadataOutcome(
        for: copiedURL,
        fileStamp: fileStamp,
        treatTrackLoadFailureAsMissingVideo: false
      )
    } catch {
      Self.evictCachedMediaAnalysis(for: copiedURL)
      try? FileManager.default.removeItem(at: copiedURL)
      throw error
    }

    let baseMetadata: CachedBaseTrackMetadata
    switch baseMetadataOutcome {
    case .loaded(let metadata):
      baseMetadata = metadata

    case .missingVideoTrack:
      try? FileManager.default.removeItem(at: copiedURL)
      return nil
    }

    guard
      let effectiveRange = Self.effectiveVideoTimeRange(
        trackTimeRange: baseMetadata.rawVideoTimeRange,
        segments: baseMetadata.videoSegments,
        assetDuration: baseMetadata.assetDuration
      )
    else {
      Self.evictCachedMediaAnalysis(for: copiedURL)
      try? FileManager.default.removeItem(at: copiedURL)
      throw VideoMergeError.unreadableVideo
    }

    let creationDate = await loadCreationDate(from: baseMetadata.asset)
    let location = await extractLocation(from: baseMetadata.asset)
    let thumbnail = await generateThumbnail(for: baseMetadata.asset, at: effectiveRange.start)

    let resolvedFilename: String?
    if let meaningfulSuggestedName = Self.meaningfulClipFilename(provider.suggestedName) {
      resolvedFilename = meaningfulSuggestedName
    } else if let meaningfulOriginalFilename = Self.meaningfulClipFilename(originalFilename) {
      resolvedFilename = meaningfulOriginalFilename
    } else {
      resolvedFilename = nil
    }

    return ClipItem(
      fileURL: copiedURL,
      assetLocalIdentifier: assetLocalIdentifier,
      duration: effectiveRange.duration.seconds,
      mediaDuration: effectiveRange.duration,
      sourceVideoTimeRange: effectiveRange,
      thumbnail: thumbnail,
      naturalSize: baseMetadata.naturalSize,
      preferredTransform: baseMetadata.preferredTransform,
      creationDate: creationDate,
      location: location,
      filename: resolvedFilename,
      nominalFrameRate: baseMetadata.nominalFrameRate
    )
  }

  private func loadHeadlessClip(
    from input: HeadlessShortcutInput,
    index: Int,
    destinationDirectory: URL
  ) async throws -> ClipItem? {
    let sourceURL = input.fileURL
    let didStartAccess = sourceURL.startAccessingSecurityScopedResource()
    defer {
      if didStartAccess {
        sourceURL.stopAccessingSecurityScopedResource()
      }
    }

    var isDirectory: ObjCBool = false
    guard FileManager.default.fileExists(atPath: sourceURL.path, isDirectory: &isDirectory) else {
      return nil
    }

    let resolvedSourceURL: URL
    if isDirectory.boolValue {
      guard let videoChild = Self.findPairedVideoURL(inBundleDirectory: sourceURL) else {
        return nil
      }

      resolvedSourceURL = videoChild
    } else {
      resolvedSourceURL = sourceURL
    }

    let candidateName = input.suggestedFilename ?? resolvedSourceURL.lastPathComponent
    let rawType: UTType?
    if let typeIdentifier = input.typeIdentifier, let explicitType = UTType(typeIdentifier) {
      rawType = explicitType
    } else if !resolvedSourceURL.pathExtension.isEmpty {
      rawType = UTType(filenameExtension: resolvedSourceURL.pathExtension)
    } else {
      rawType = nil
    }

    let isKnownVideoType: Bool
    if let rawType {
      if rawType.conforms(to: .movie) || rawType.conforms(to: .video) {
        isKnownVideoType = true
      } else {
        isKnownVideoType = false
      }
    } else {
      isKnownVideoType = false
    }

    let isKnownImageType: Bool
    if let rawType, !isKnownVideoType {
      if rawType.conforms(to: .image) {
        isKnownImageType = true
      } else {
        isKnownImageType = false
      }
    } else {
      isKnownImageType = false
    }

    if isKnownImageType {
      return try await makeHeadlessStaticPhotoClip(
        from: resolvedSourceURL,
        suggestedFilename: candidateName,
        index: index,
        destinationDirectory: destinationDirectory
      )
    }

    let sanitizedFilename = PhotoAssetResourceCompatibility.sanitizedFilename(candidateName)
    let stagedComponents = PhotoAssetResourceCompatibility.stagedFileComponents(
      for: sanitizedFilename,
      fallbackBaseName: "Clip"
    )
    let destinationFilename = String(
      format: "%02d_%@.%@",
      index,
      stagedComponents.baseName,
      stagedComponents.fileExtension
    )
    let copiedURL = destinationDirectory.appendingPathComponent(destinationFilename)
    if FileManager.default.fileExists(atPath: copiedURL.path) {
      try? FileManager.default.removeItem(at: copiedURL)
    }

    try FileManager.default.copyItem(at: resolvedSourceURL, to: copiedURL)

    let fileStamp = StagedMediaFileStamp.resolve(for: copiedURL)
    let baseMetadataOutcome: BaseTrackMetadataLoadOutcome
    do {
      baseMetadataOutcome = try await loadBaseTrackMetadataOutcome(
        for: copiedURL,
        fileStamp: fileStamp,
        treatTrackLoadFailureAsMissingVideo: true
      )
    } catch {
      Self.evictCachedMediaAnalysis(for: copiedURL)
      try? FileManager.default.removeItem(at: copiedURL)
      throw error
    }

    let baseMetadata: CachedBaseTrackMetadata
    switch baseMetadataOutcome {
    case .loaded(let metadata):
      baseMetadata = metadata

    case .missingVideoTrack:
      try? FileManager.default.removeItem(at: copiedURL)
      return try await makeHeadlessStaticPhotoClip(
        from: resolvedSourceURL,
        suggestedFilename: candidateName,
        index: index,
        destinationDirectory: destinationDirectory
      )
    }

    guard
      let effectiveRange = Self.effectiveVideoTimeRange(
        trackTimeRange: baseMetadata.rawVideoTimeRange,
        segments: baseMetadata.videoSegments,
        assetDuration: baseMetadata.assetDuration
      )
    else {
      Self.evictCachedMediaAnalysis(for: copiedURL)
      try? FileManager.default.removeItem(at: copiedURL)
      throw VideoMergeError.unreadableVideo
    }

    let creationDate = await loadCreationDate(from: baseMetadata.asset)
    let location = await extractLocation(from: baseMetadata.asset)
    let resolvedFilename = Self.meaningfulClipFilename(sanitizedFilename)

    return ClipItem(
      fileURL: copiedURL,
      duration: effectiveRange.duration.seconds,
      mediaDuration: effectiveRange.duration,
      sourceVideoTimeRange: effectiveRange,
      thumbnail: nil,
      naturalSize: baseMetadata.naturalSize,
      preferredTransform: baseMetadata.preferredTransform,
      creationDate: creationDate,
      location: location,
      filename: resolvedFilename,
      nominalFrameRate: baseMetadata.nominalFrameRate
    )
  }

  private func makeHeadlessStaticPhotoClip(
    from imageURL: URL,
    suggestedFilename: String,
    index: Int,
    destinationDirectory: URL
  ) async throws -> ClipItem? {
    guard
      let extracted = try await staticPhotoExtractor.extractStaticPhoto(
        fromImageFileURL: imageURL,
        originalFilename: suggestedFilename,
        index: index,
        destinationDirectory: destinationDirectory
      )
    else {
      return nil
    }

    if let carrierStamp = StagedMediaFileStamp.resolve(for: extracted.videoFileURL) {
      _ = try? await loadBaseTrackMetadata(
        for: extracted.videoFileURL,
        fileStamp: carrierStamp
      )
      try Task.checkCancellation()
    }

    let slideDuration = CMTime(
      seconds: ClipItem.defaultStaticPhotoDuration,
      preferredTimescale: Self.compositionTimescale
    )
    let resolvedFilename = Self.meaningfulClipFilename(extracted.originalFilename)
    return ClipItem(
      fileURL: extracted.videoFileURL,
      duration: ClipItem.defaultStaticPhotoDuration,
      mediaDuration: slideDuration,
      sourceVideoTimeRange: CMTimeRange(start: .zero, duration: slideDuration),
      thumbnail: nil,
      naturalSize: extracted.carrierSize,
      preferredTransform: .identity,
      creationDate: extracted.creationDate,
      location: extracted.location,
      filename: resolvedFilename,
      nominalFrameRate: 1.0,
      isMuted: false,
      isStaticPhoto: true,
      kenBurnsAnchor: extracted.kenBurnsAnchor
    )
  }

  private nonisolated static func findPairedVideoURL(inBundleDirectory directoryURL: URL) -> URL? {
    guard
      let entries = try? FileManager.default.contentsOfDirectory(
        at: directoryURL,
        includingPropertiesForKeys: nil,
        options: [.skipsHiddenFiles]
      )
    else {
      return nil
    }

    for entry in entries {
      if let type = UTType(filenameExtension: entry.pathExtension),
        type.conforms(to: .movie) || type.conforms(to: .video)
      {
        return entry
      }
    }

    return nil
  }

  /// Formats a `CLLocation` as a QuickTime ISO 6709 coordinate string compatible with
  /// `parseISO6709Location(_:)`.
  nonisolated static func formatISO6709Location(_ location: CLLocation) -> String? {
    let lat = location.coordinate.latitude
    let lon = location.coordinate.longitude
    guard
      CLLocationCoordinate2DIsValid(location.coordinate),
      lat.isFinite,
      lon.isFinite,
      abs(lat) <= 90.0,
      abs(lon) <= 180.0
    else {
      return nil
    }

    let posix = Locale(identifier: "en_US_POSIX")
    if location.verticalAccuracy >= 0, location.altitude.isFinite {
      return String(
        format: "%+09.5f%+010.5f%+08.2f/",
        locale: posix,
        lat,
        lon,
        location.altitude
      )
    } else {
      return String(
        format: "%+09.5f%+010.5f/",
        locale: posix,
        lat,
        lon
      )
    }
  }

  /// Builds QuickTime metadata items embedding original capture date and ISO 6709 GPS location
  /// directly inside exported `.mov` files.
  nonisolated static func makeQuickTimeExportMetadata(
    creationDate: Date?,
    location: CLLocation?
  ) -> [AVMetadataItem] {
    var items: [AVMetadataItem] = []

    if let creationDate {
      let item = AVMutableMetadataItem()
      item.identifier = .quickTimeMetadataCreationDate
      item.dataType = kCMMetadataBaseDataType_UTF8 as String
      item.value = ISO8601DateFormatter().string(from: creationDate) as NSString
      items.append(item)
    }

    if let location, let isoString = formatISO6709Location(location) {
      let item = AVMutableMetadataItem()
      item.identifier = .quickTimeMetadataLocationISO6709
      item.dataType = kCMMetadataBaseDataType_UTF8 as String
      item.value = isoString as NSString
      items.append(item)
    }

    return items
  }

  private nonisolated static func meaningfulClipFilename(_ rawFilename: String?) -> String? {
    guard let sanitized = PhotoAssetResourceCompatibility.sanitizedFilename(rawFilename) else {
      return nil
    }

    if normalizedMediaStem(for: sanitized).isEmpty {
      return nil
    }

    return sanitized
  }

  func copyFileRepresentation(
    from provider: NSItemProvider,
    typeIdentifier: String,
    index: Int,
    destinationDirectory: URL
  ) async throws -> (copiedURL: URL, originalFilename: String) {
    try Task.checkCancellation()
    let progressBox = CancellableProgressBox()
    let continuationBox = LockedValue<
      OnceThrowingContinuation<(copiedURL: URL, originalFilename: String)>?
    >(nil)

    return try await withTaskCancellationHandler {
      try await withCheckedThrowingContinuation { continuation in
        let once = OnceThrowingContinuation(continuation)
        continuationBox.value = once
        if progressBox.hasCancelled || Task.isCancelled {
          once.resume(throwing: CancellationError())
          return
        }

        let progress = provider.loadFileRepresentation(forTypeIdentifier: typeIdentifier) {
          sourceURL,
          error in
          if progressBox.hasCancelled {
            once.resume(throwing: CancellationError())
            return
          }

          if let error {
            let nsError = error as NSError
            if nsError.domain == NSCocoaErrorDomain, nsError.code == NSUserCancelledError {
              once.resume(throwing: CancellationError())
            } else {
              once.resume(throwing: error)
            }

            return
          }

          guard let sourceURL else {
            once.resume(throwing: VideoMergeError.unreadableVideo)
            return
          }

          if progressBox.hasCancelled {
            once.resume(throwing: CancellationError())
            return
          }

          let sanitizedFilename = PhotoAssetResourceCompatibility.sanitizedFilename(
            sourceURL.lastPathComponent
          )
          let originalFilename = sanitizedFilename ?? ""
          let stagedComponents = PhotoAssetResourceCompatibility.stagedFileComponents(
            for: sanitizedFilename,
            fallbackBaseName: "Video"
          )
          let destinationFilename = String(
            format: "%02d_%@.%@",
            index,
            stagedComponents.baseName,
            stagedComponents.fileExtension
          )
          let destinationURL = destinationDirectory.appendingPathComponent(destinationFilename)

          do {
            if FileManager.default.fileExists(atPath: destinationURL.path) {
              try FileManager.default.removeItem(at: destinationURL)
            }

            try FileManager.default.copyItem(at: sourceURL, to: destinationURL)
            if progressBox.hasCancelled {
              try? FileManager.default.removeItem(at: destinationURL)
              once.resume(throwing: CancellationError())
              return
            }

            once.resume(
              returning: (copiedURL: destinationURL, originalFilename: originalFilename)
            )
          } catch {
            once.resume(throwing: error)
          }
        }
        progressBox.bind(progress)
      }
    } onCancel: {
      progressBox.cancel()
      continuationBox.value?.resume(throwing: CancellationError())
    }
  }

  private func generateThumbnail(for asset: AVURLAsset, at time: CMTime = .zero) async -> UIImage? {
    await thumbnailGenerator.generateThumbnail(
      for: asset,
      at: time,
      maximumSize: Self.thumbnailMaxSize
    )
  }

  private func loadCreationDate(from asset: AVURLAsset) async -> Date? {
    try? await asset.load(.creationDate)?.load(.dateValue)
  }

  private func extractLocation(from asset: AVURLAsset) async -> CLLocation? {
    guard let metadata = try? await asset.load(.commonMetadata) else {
      return nil
    }

    let locationItems = AVMetadataItem.metadataItems(
      from: metadata,
      filteredByIdentifier: .commonIdentifierLocation
    )
    guard let isoString = try? await locationItems.first?.load(.stringValue) else {
      return nil
    }

    return Self.parseISO6709Location(isoString)
  }

  /// Parses QuickTime ISO 6709 GPS coordinates in decimal degrees (`+37.7749-122.4194+015.000/`),
  /// degrees-minutes (`+3746.494-12225.164/`), or degrees-minutes-seconds (`+374629.64-1222509.84/`),
  /// returning `nil` for malformed or out-of-range coordinates.
  nonisolated static func parseISO6709Location(_ isoString: String) -> CLLocation? {
    let trimmed = isoString.trimmingCharacters(in: CharacterSet(charactersIn: "/ \n\t"))
    guard let regex = Self.iso6709Regex,
      let match = regex.firstMatch(
        in: trimmed,
        range: NSRange(trimmed.startIndex..., in: trimmed)
      ),
      let latRange = Range(match.range(at: 1), in: trimmed),
      let lonRange = Range(match.range(at: 2), in: trimmed),
      let latitude = parseISO6709Angle(
        trimmed[latRange],
        maxDegreeDigits: 2,
        maxAbsDegrees: 90.0
      ),
      let longitude = parseISO6709Angle(
        trimmed[lonRange],
        maxDegreeDigits: 3,
        maxAbsDegrees: 180.0
      )
    else {
      return nil
    }

    let coordinate = CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    guard CLLocationCoordinate2DIsValid(coordinate) else {
      return nil
    }

    if match.range(at: 3).location != NSNotFound {
      guard
        let altRange = Range(match.range(at: 3), in: trimmed),
        let altitude = Double(trimmed[altRange]),
        altitude.isFinite
      else {
        return nil
      }

      return CLLocation(
        coordinate: coordinate,
        altitude: altitude,
        horizontalAccuracy: kCLLocationAccuracyBest,
        verticalAccuracy: kCLLocationAccuracyBest,
        timestamp: Date()
      )
    }

    return CLLocation(latitude: latitude, longitude: longitude)
  }

  private nonisolated static func parseISO6709Angle(
    _ token: Substring,
    maxDegreeDigits: Int,
    maxAbsDegrees: Double
  ) -> Double? {
    guard let signChar = token.first else {
      return nil
    }

    let sign: Double
    if signChar == "-" {
      sign = -1.0
    } else if signChar == "+" {
      sign = 1.0
    } else {
      return nil
    }

    let unsigned = token.dropFirst()
    let integerDigits: Substring
    let fractionSuffix: String
    if let dotIndex = unsigned.firstIndex(of: ".") {
      integerDigits = unsigned[..<dotIndex]
      fractionSuffix = String(unsigned[dotIndex...])
    } else {
      integerDigits = unsigned
      fractionSuffix = ""
    }

    let digitCount = integerDigits.count
    if digitCount >= 1 && digitCount <= maxDegreeDigits {
      guard let degrees = Double(unsigned), degrees >= 0, degrees <= maxAbsDegrees else {
        return nil
      }

      return sign * degrees
    }

    if digitCount == maxDegreeDigits + 2 {
      let degreesText = integerDigits.prefix(maxDegreeDigits)
      let minutesText = String(integerDigits.suffix(2)) + fractionSuffix
      guard
        let degrees = Double(degreesText),
        let minutes = Double(minutesText),
        minutes >= 0,
        minutes < 60
      else {
        return nil
      }

      let totalDegrees = degrees + (minutes / 60.0)
      guard totalDegrees <= maxAbsDegrees else {
        return nil
      }

      return sign * totalDegrees
    }

    if digitCount == maxDegreeDigits + 4 {
      let degreesText = integerDigits.prefix(maxDegreeDigits)
      let afterDegrees = integerDigits.dropFirst(maxDegreeDigits)
      let minutesText = afterDegrees.prefix(2)
      let secondsText = String(afterDegrees.suffix(2)) + fractionSuffix
      guard
        let degrees = Double(degreesText),
        let minutes = Double(minutesText),
        let seconds = Double(secondsText),
        minutes >= 0,
        minutes < 60,
        seconds >= 0,
        seconds < 60
      else {
        return nil
      }

      let totalDegrees = degrees + (minutes / 60.0) + (seconds / 3600.0)
      guard totalDegrees <= maxAbsDegrees else {
        return nil
      }

      return sign * totalDegrees
    }

    return nil
  }

  // MARK: - Composition Utility Helpers

  nonisolated static func activeTrackTimeRange(
    trackTimeRange: CMTimeRange,
    segments: [AVAssetTrackSegment]
  ) -> CMTimeRange {
    var firstNonEmptyStart: CMTime?
    var lastNonEmptyEnd: CMTime?

    for segment in segments where !segment.isEmpty {
      let target = segment.timeMapping.target
      guard
        target.isValid,
        target.start.isNumeric,
        target.duration.isNumeric,
        CMTimeCompare(target.duration, .zero) > 0
      else {
        continue
      }

      if let currentStart = firstNonEmptyStart {
        firstNonEmptyStart = CMTimeMinimum(currentStart, target.start)
      } else {
        firstNonEmptyStart = target.start
      }

      if let currentEnd = lastNonEmptyEnd {
        lastNonEmptyEnd = CMTimeMaximum(currentEnd, target.end)
      } else {
        lastNonEmptyEnd = target.end
      }
    }

    if let firstNonEmptyStart, let lastNonEmptyEnd, CMTimeCompare(lastNonEmptyEnd, firstNonEmptyStart) > 0 {
      return CMTimeRange(start: firstNonEmptyStart, end: lastNonEmptyEnd)
    }

    return trackTimeRange
  }

  nonisolated static func effectiveVideoTimeRange(
    trackTimeRange: CMTimeRange,
    segments: [AVAssetTrackSegment] = [],
    assetDuration: CMTime
  ) -> CMTimeRange? {
    let activeRange = activeTrackTimeRange(trackTimeRange: trackTimeRange, segments: segments)

    let start: CMTime
    if activeRange.start.isValid,
      activeRange.start.isNumeric,
      CMTimeCompare(activeRange.start, .zero) > 0
    {
      start = activeRange.start
    } else {
      start = .zero
    }

    let remainingAssetDuration: CMTime?
    if assetDuration.isValid, assetDuration.isNumeric {
      let remaining = CMTimeSubtract(assetDuration, start)
      if CMTimeCompare(remaining, .zero) > 0 {
        remainingAssetDuration = remaining
      } else {
        return nil
      }
    } else {
      remainingAssetDuration = nil
    }

    let duration: CMTime
    if activeRange.duration.isValid,
      activeRange.duration.isNumeric,
      activeRange.duration.seconds > 0.05
    {
      if let remainingAssetDuration {
        duration = CMTimeMinimum(activeRange.duration, remainingAssetDuration)
      } else {
        duration = activeRange.duration
      }
    } else if let remainingAssetDuration {
      duration = remainingAssetDuration
    } else {
      return nil
    }

    guard duration.isValid, duration.isNumeric, duration.seconds > 0 else {
      return nil
    }

    return CMTimeRange(start: start, duration: duration)
  }

  nonisolated static func resolvedVideoTimeRange(
    for clip: ClipItem,
    trackTimeRange: CMTimeRange,
    segments: [AVAssetTrackSegment] = [],
    assetDuration: CMTime
  ) -> CMTimeRange? {
    guard
      let effectiveRange = effectiveVideoTimeRange(
        trackTimeRange: trackTimeRange,
        segments: segments,
        assetDuration: assetDuration
      )
    else {
      return nil
    }

    let explicitRange = clip.sourceVideoTimeRange
    guard
      explicitRange.isValid,
      explicitRange.start.isNumeric,
      explicitRange.duration.isNumeric,
      CMTimeCompare(explicitRange.duration, .zero) > 0,
      CMTimeCompare(explicitRange.start, .zero) > 0
    else {
      return effectiveRange
    }

    let intersection = effectiveRange.intersection(explicitRange)
    if intersection.isValid,
      intersection.duration.isNumeric,
      CMTimeCompare(intersection.duration, .zero) > 0
    {
      return intersection
    } else {
      return effectiveRange
    }
  }

  private func evenRenderSize(for firstTrack: LoadedTrackInfo) -> CGSize {
    let oriented = ClipItem.orientedSize(
      naturalSize: firstTrack.naturalSize,
      preferredTransform: firstTrack.preferredTransform
    )

    guard oriented.width >= 2, oriented.height >= 2 else {
      return CGSize(width: 1080, height: 1920)
    }

    // Video encoders require even pixel dimensions.
    let evenWidth = max(2, Int(oriented.width.rounded()) & ~1)
    let evenHeight = max(2, Int(oriented.height.rounded()) & ~1)
    return CGSize(width: evenWidth, height: evenHeight)
  }

  private func bestFrameDuration(from tracks: [LoadedTrackInfo]) -> CMTime {
    let maxFPS = tracks.map(\.nominalFrameRate).max() ?? 30
    return Self.frameDuration(forMaxNominalFrameRate: maxFPS)
  }

  nonisolated static func frameDuration(forMaxNominalFrameRate maxFPS: Float) -> CMTime {
    let clampedFPS: Int32
    if maxFPS >= 55 {
      clampedFPS = 60
    } else if maxFPS >= 45 {
      clampedFPS = 50
    } else if maxFPS >= 28 {
      clampedFPS = 30
    } else if maxFPS >= 24.5 {
      clampedFPS = 25
    } else if maxFPS >= 22 {
      clampedFPS = 24
    } else {
      clampedFPS = 30
    }

    return CMTime(value: 1, timescale: clampedFPS)
  }

  private func clampedAudioPlacement(
    for audioTrack: AVAssetTrack,
    preloadedActiveAudioRange: CMTimeRange? = nil,
    matchingVideoRange videoRange: CMTimeRange,
    targetVideoDuration: CMTime? = nil,
    at insertionTime: CMTime
  ) async throws -> (sourceRange: CMTimeRange, destinationStart: CMTime)? {
    let trackRange: CMTimeRange
    if let preloadedActiveAudioRange {
      trackRange = preloadedActiveAudioRange
    } else {
      async let trackRangeTask = audioTrack.load(.timeRange)
      async let segmentsTask = audioTrack.load(.segments)
      let rawTrackRange = try await trackRangeTask
      let segments = (try? await segmentsTask) ?? []
      trackRange = Self.activeTrackTimeRange(trackTimeRange: rawTrackRange, segments: segments)
    }

    guard trackRange.isValid, videoRange.isValid else {
      return nil
    }

    let overlap = CMTimeRangeGetIntersection(trackRange, otherRange: videoRange)
    guard
      overlap.isValid,
      !overlap.isEmpty,
      overlap.duration.isNumeric,
      CMTimeCompare(overlap.duration, .zero) > 0
    else {
      return nil
    }

    let relativeOffset = CMTimeMaximum(.zero, CMTimeSubtract(overlap.start, videoRange.start))
    let effectiveOffset: CMTime
    if let targetVideoDuration,
      CMTimeCompare(relativeOffset, .zero) > 0,
      videoRange.duration.isNumeric,
      videoRange.duration.seconds > 0
    {
      let scaleRatio = targetVideoDuration.seconds / videoRange.duration.seconds
      effectiveOffset = CMTime(
        seconds: relativeOffset.seconds * scaleRatio,
        preferredTimescale: Self.compositionTimescale
      )
    } else {
      effectiveOffset = relativeOffset
    }

    let destinationStart = CMTimeAdd(insertionTime, effectiveOffset)
    return (sourceRange: overlap, destinationStart: destinationStart)
  }
}

extension PHAuthorizationStatus {
  nonisolated var allowsPhotoAccess: Bool {
    return self == .authorized || self == .limited
  }
}

/// Abstracts PhotoKit authorization, asset resolution, and video creation so `mergeAndSave`
/// can be verified deterministically across first-time permission grants and denials.
nonisolated protocol PhotoLibraryControlling: Sendable {
  func authorizationStatus() -> PHAuthorizationStatus
  func requestWriteAuthorization() async -> PHAuthorizationStatus
  func resolvePhotoAssets(
    for clips: [ClipItem],
    defaultResolver: ([ClipItem]) -> [ClipItem]
  ) -> [ClipItem]
  func saveVideo(
    fileURL: URL,
    creationDate: Date?,
    location: CLLocation?
  ) async throws -> String?
  func deleteSourceAssets(
    localIdentifiers: [String]
  ) async throws -> SourceCleanupExecutionResult
  func loadSloMoSegments(
    forAssetLocalIdentifier localIdentifier: String
  ) async -> [TimeScaledSegment]?
}

extension PhotoLibraryControlling {
  func deleteSourceAssets(
    localIdentifiers: [String]
  ) async throws -> SourceCleanupExecutionResult {
    return .skippedNoDeletableAssets
  }

  func loadSloMoSegments(
    forAssetLocalIdentifier localIdentifier: String
  ) async -> [TimeScaledSegment]? {
    return nil
  }
}

nonisolated final class SystemPhotoLibraryController: PhotoLibraryControlling {
  static let shared = SystemPhotoLibraryController()

  init() {}

  func authorizationStatus() -> PHAuthorizationStatus {
    PHPhotoLibrary.authorizationStatus(for: .readWrite)
  }

  func requestWriteAuthorization() async -> PHAuthorizationStatus {
    await PHPhotoLibrary.requestAuthorization(for: .readWrite)
  }

  func resolvePhotoAssets(
    for clips: [ClipItem],
    defaultResolver: ([ClipItem]) -> [ClipItem]
  ) -> [ClipItem] {
    defaultResolver(clips)
  }

  func saveVideo(
    fileURL: URL,
    creationDate: Date?,
    location: CLLocation?
  ) async throws -> String? {
    let savedIdentifier = LockedValue<String?>(nil)

    try await PHPhotoLibrary.shared().performChanges {
      let creationRequest = PHAssetCreationRequest.forAsset()
      let resourceOptions = PHAssetResourceCreationOptions()
      resourceOptions.shouldMoveFile = false
      creationRequest.addResource(with: .video, fileURL: fileURL, options: resourceOptions)

      if let creationDate {
        creationRequest.creationDate = creationDate
      }

      if let location, CLLocationCoordinate2DIsValid(location.coordinate) {
        creationRequest.location = location
      }

      savedIdentifier.value = creationRequest.placeholderForCreatedAsset?.localIdentifier
    }

    return savedIdentifier.value
  }

  func deleteSourceAssets(
    localIdentifiers: [String]
  ) async throws -> SourceCleanupExecutionResult {
    let fetchResult = PHAsset.fetchAssets(withLocalIdentifiers: localIdentifiers, options: nil)
    guard fetchResult.count > 0 else {
      return .skippedNoDeletableAssets
    }

    var assetsByIdentifier: [String: PHAsset] = [:]
    var candidates: [SourceCleanupAssetCandidate] = []
    assetsByIdentifier.reserveCapacity(fetchResult.count)
    candidates.reserveCapacity(fetchResult.count)

    fetchResult.enumerateObjects { asset, _, _ in
      let albumCollections = PHAssetCollection.fetchAssetCollectionsContaining(
        asset,
        with: .album,
        options: nil
      )
      let isInUserAlbum = albumCollections.count > 0
      assetsByIdentifier[asset.localIdentifier] = asset
      candidates.append(
        SourceCleanupAssetCandidate(
          localIdentifier: asset.localIdentifier,
          isFavorite: asset.isFavorite,
          isInUserAlbum: isInUserAlbum
        )
      )
    }

    let deletableIDs = VideoMergeEngine.deletableSourceAssetIdentifiers(from: candidates)
    let deletableAssets = deletableIDs.compactMap { assetsByIdentifier[$0] }
    guard !deletableAssets.isEmpty else {
      return .skippedNoDeletableAssets
    }

    let deletableBox = UncheckedSendableBox(deletableAssets as NSArray)
    do {
      try await PHPhotoLibrary.shared().performChanges {
        PHAssetChangeRequest.deleteAssets(deletableBox.value)
      }
      return .deleted(count: deletableAssets.count)
    } catch let error as PHPhotosError where error.code == .userCancelled {
      return .declined(count: deletableAssets.count)
    }
  }

  func loadSloMoSegments(
    forAssetLocalIdentifier localIdentifier: String
  ) async -> [TimeScaledSegment]? {
    if Task.isCancelled {
      return nil
    }

    let fetchResult = PHAsset.fetchAssets(withLocalIdentifiers: [localIdentifier], options: nil)
    guard let asset = fetchResult.firstObject, asset.mediaSubtypes.contains(.videoHighFrameRate)
    else {
      return nil
    }

    let assetHandle = UncheckedSendableBox(asset)
    let assetBox = await Self.requestVideoAssetWithCancellation(
      requestStarter: { completion in
        let options = PHVideoRequestOptions()
        options.version = .current
        options.deliveryMode = .highQualityFormat
        options.isNetworkAccessAllowed = true
        return PHImageManager.default().requestAVAsset(
          forVideo: assetHandle.value,
          options: options
        ) { avAsset, _, info in
          let wasCancelled = (info?[PHImageCancelledKey] as? Bool) ?? false
          let isDegraded = (info?[PHImageResultIsDegradedKey] as? Bool) ?? false
          if wasCancelled {
            completion(nil, true)
          } else if isDegraded, avAsset == nil {
            return
          } else if let avAsset {
            completion(UncheckedSendableBox(avAsset), true)
          } else {
            completion(nil, true)
          }
        }
      },
      cancelHandler: { requestID in
        PHImageManager.default().cancelImageRequest(requestID)
      }
    )

    guard let assetBox, !Task.isCancelled else {
      return nil
    }

    let extractedSegments = await TimeScaledSegment.extractScaledSegments(from: assetBox.value)
    if Task.isCancelled {
      return nil
    }

    return extractedSegments
  }

  static func requestVideoAssetWithCancellation(
    requestStarter:
      @escaping @Sendable (
        @escaping @Sendable (UncheckedSendableBox<AVAsset>?, Bool) -> Void
      ) -> PHImageRequestID,
    cancelHandler: @escaping @Sendable (PHImageRequestID) -> Void
  ) async -> UncheckedSendableBox<AVAsset>? {
    if Task.isCancelled {
      return nil
    }

    let requestBox = CancellableRequestIDBox<PHImageRequestID>(cancelHandler: cancelHandler)
    let continuationBox = LockedValue<OnceContinuation<UncheckedSendableBox<AVAsset>?>?>(nil)

    return await withTaskCancellationHandler {
      await withCheckedContinuation { continuation in
        let once = OnceContinuation(continuation)
        continuationBox.value = once
        if requestBox.hasCancelled || Task.isCancelled {
          once.resume(returning: nil)
          return
        }

        let requestID = requestStarter { resolvedAssetBox, isFinal in
          if requestBox.hasCancelled {
            once.resume(returning: nil)
            return
          }

          if isFinal {
            once.resume(returning: resolvedAssetBox)
          }
        }
        requestBox.bind(requestID)
      }
    } onCancel: {
      requestBox.cancel()
      continuationBox.value?.resume(returning: nil)
    }
  }
}
