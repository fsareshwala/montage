import CoreGraphics
import CoreLocation
import CoreMedia
import Foundation
import UIKit

/// Visual orientation derived from a clip's oriented (post-transform) dimensions.
public nonisolated enum ClipOrientation: String, Sendable, Equatable, CaseIterable {
  case portrait
  case landscape
  case square

  /// Title-cased label for badges and accessibility descriptions.
  public var displayName: String {
    switch self {
    case .portrait:
      "Portrait"
    case .landscape:
      "Landscape"
    case .square:
      "Square"
    }
  }

  /// Lowercase label for inline warning prose.
  public var proseName: String {
    switch self {
    case .portrait:
      "portrait"
    case .landscape:
      "landscape"
    case .square:
      "square"
    }
  }

  /// SF Symbol name representing this frame orientation.
  public var symbolName: String {
    switch self {
    case .portrait:
      "rectangle.portrait"
    case .landscape:
      "rectangle"
    case .square:
      "square"
    }
  }
}

/// Evaluates orientation consistency across an ordered list of clips using the first clip
/// as the reference orientation that defines the merged video's output canvas.
public nonisolated struct ClipOrientationAudit: Sendable, Equatable {
  public let referenceOrientation: ClipOrientation
  public let mismatchedClipIDs: Set<UUID>

  public var hasMismatches: Bool {
    if mismatchedClipIDs.isEmpty {
      return false
    } else {
      return true
    }
  }

  public var mismatchCount: Int {
    mismatchedClipIDs.count
  }

  /// User-facing explanation shown when one or more clips differ from the first clip's
  /// orientation, or `nil` when all clips match.
  public var warningMessage: String? {
    return warningMessage(blurredBackgroundFillEnabled: true)
  }

  /// User-facing explanation adapting the background fill description to the active setting,
  /// or `nil` when all clips match.
  public func warningMessage(blurredBackgroundFillEnabled: Bool) -> String? {
    guard hasMismatches else {
      return nil
    }

    let reference = referenceOrientation.proseName
    let fillDescription: String
    if blurredBackgroundFillEnabled {
      fillDescription = "a blurred background"
    } else {
      fillDescription = "black bars"
    }

    if mismatchCount == 1 {
      return
        "The first clip sets the output to \(reference). 1 clip has a different orientation and will appear with \(fillDescription)."
    } else {
      return
        "The first clip sets the output to \(reference). \(mismatchCount) clips have a different orientation and will appear with \(fillDescription)."
    }
  }

  public func isMismatched(_ clip: ClipItem) -> Bool {
    return mismatchedClipIDs.contains(clip.id)
  }

  public init?(clips: [ClipItem]) {
    guard clips.count >= 2, let referenceOrientation = clips[0].orientation else {
      return nil
    }

    var mismatched: Set<UUID> = []
    for clip in clips.dropFirst() {
      if let clipOrientation = clip.orientation, clipOrientation != referenceOrientation {
        mismatched.insert(clip.id)
      }
    }

    self.referenceOrientation = referenceOrientation
    self.mismatchedClipIDs = mismatched
  }
}

/// Describes how much of an individual clip will be cut by Auto-Trim in a single-clip or
/// multi-clip timeline.
public nonisolated struct ClipTrimImpact: Sendable, Equatable {
  public let clipID: UUID
  public let clipPosition: Int
  public let originalDuration: TimeInterval
  public let trimmedDuration: TimeInterval
  public let trimmedFraction: Double
  public let isCompletelyRemoved: Bool
  public let showsWarningHighlight: Bool

  public init(
    clipID: UUID,
    clipPosition: Int,
    originalDuration: TimeInterval,
    trimmedDuration: TimeInterval,
    trimmedFraction: Double,
    isCompletelyRemoved: Bool,
    showsWarningHighlight: Bool? = nil
  ) {
    self.clipID = clipID
    self.clipPosition = clipPosition
    self.originalDuration = originalDuration
    self.trimmedDuration = trimmedDuration
    self.trimmedFraction = trimmedFraction
    self.isCompletelyRemoved = isCompletelyRemoved
    if let showsWarningHighlight {
      self.showsWarningHighlight = showsWarningHighlight
    } else if isCompletelyRemoved || trimmedFraction > ClipTrimAudit.heavyTrimThreshold {
      self.showsWarningHighlight = true
    } else {
      self.showsWarningHighlight = false
    }
  }

  /// Whether this clip loses more than half of its duration (including complete removal).
  public var isHeavyTrim: Bool {
    if isCompletelyRemoved || trimmedFraction > ClipTrimAudit.heavyTrimThreshold {
      return true
    } else {
      return false
    }
  }

  /// Formatted duration removed from the end of this clip (e.g. `0:04` or `< 0:01`).
  public var formattedTrimmedDuration: String {
    DurationFormatter.formatTrimmed(trimmedDuration)
  }

  /// Compact status label shown on affected clip rows in the Share Sheet.
  public var rowBadgeText: String {
    if isCompletelyRemoved {
      return "Removed by Auto-Trim"
    } else {
      return "\(formattedTrimmedDuration) trimmed"
    }
  }

  /// Computes per-clip tail-trim impacts across one or more ordered clips when Auto-Trim
  /// shortens the output, accounting for transition overlaps on multi-clip timelines.
  public static func impacts(
    for clips: [ClipItem],
    configuration: MergeConfiguration
  ) -> [ClipTrimImpact] {
    guard configuration.autoTrimEnabled, !clips.isEmpty else {
      return []
    }

    if clips.count == 1 {
      let clip = clips[0]
      guard let plan = configuration.singleClipTrimPlan(for: clip.duration) else {
        return []
      }

      let fraction: Double
      if clip.duration > 0 {
        fraction = min(1.0, plan.trimmedDuration / clip.duration)
      } else {
        fraction = 0
      }

      return [
        ClipTrimImpact(
          clipID: clip.id,
          clipPosition: 1,
          originalDuration: clip.duration,
          trimmedDuration: plan.trimmedDuration,
          trimmedFraction: fraction,
          isCompletelyRemoved: false,
          showsWarningHighlight: true
        ),
      ]
    }

    let (spans, fullDuration) = configuration.timelineSpans(
      forMediaDurations: clips.map(\.mediaDuration)
    )
    guard
      let targetDuration = configuration.trimmedDuration(for: fullDuration),
      targetDuration > 0,
      targetDuration < fullDuration - MergeConfiguration.autoTrimTolerance
    else {
      return []
    }

    return multiClipImpacts(
      clips: clips,
      spans: spans,
      targetDuration: targetDuration
    )
  }

  fileprivate static func multiClipImpacts(
    clips: [ClipItem],
    spans: [ClipTimelineSpan],
    targetDuration: TimeInterval
  ) -> [ClipTrimImpact] {
    var impacts: [ClipTrimImpact] = []
    for span in spans {
      let duration = span.duration
      guard duration > 0 else {
        continue
      }

      let clip = clips[span.index]
      let keptEnd = min(span.end, targetDuration)
      let keptDuration = max(0, keptEnd - span.start)
      let trimmedDuration = max(0, duration - keptDuration)
      guard trimmedDuration > MergeConfiguration.autoTrimTolerance else {
        continue
      }

      let isCompletelyRemoved = keptDuration <= MergeConfiguration.autoTrimTolerance
      let fraction: Double
      if isCompletelyRemoved {
        fraction = 1.0
      } else {
        fraction = min(1.0, trimmedDuration / duration)
      }

      let isHeavy = isCompletelyRemoved || fraction > ClipTrimAudit.heavyTrimThreshold
      impacts.append(
        ClipTrimImpact(
          clipID: clip.id,
          clipPosition: span.index + 1,
          originalDuration: duration,
          trimmedDuration: trimmedDuration,
          trimmedFraction: fraction,
          isCompletelyRemoved: isCompletelyRemoved,
          showsWarningHighlight: isHeavy
        )
      )
    }

    return impacts
  }
}

/// Evaluates per-clip tail trimming caused by Auto-Trim across a multi-clip timeline,
/// warning when any clip loses more than 50% of its duration (including 100% removal).
public nonisolated struct ClipTrimAudit: Sendable, Equatable {
  /// Fraction threshold above which a clip's tail trim triggers a warning.
  public static let heavyTrimThreshold: Double = 0.5

  public let fullDuration: TimeInterval
  public let targetDuration: TimeInterval
  public let nextIntervalDuration: TimeInterval
  public let additionalDurationNeeded: TimeInterval
  public let interval: TrimInterval
  public let trimmedClips: [ClipTrimImpact]
  public let heavilyTrimmedClips: [ClipTrimImpact]

  public var totalTrimmedDuration: TimeInterval {
    max(0, fullDuration - targetDuration)
  }

  public var hasHeavyTrim: Bool {
    if heavilyTrimmedClips.isEmpty {
      return false
    } else {
      return true
    }
  }

  public var completelyRemovedCount: Int {
    heavilyTrimmedClips.filter(\.isCompletelyRemoved).count
  }

  public func impact(for clip: ClipItem) -> ClipTrimImpact? {
    trimmedClips.first(where: { $0.clipID == clip.id })
  }

  public var warningTitle: String {
    if completelyRemovedCount == 1 {
      return "Clip Will Be Cut Out"
    } else if completelyRemovedCount > 1 {
      return "Clips Will Be Cut Out"
    } else {
      return "Heavy Auto-Trim"
    }
  }

  public var warningMessage: String {
    let formattedFull = DurationFormatter.format(fullDuration)
    let formattedTarget = DurationFormatter.format(targetDuration)
    let formattedTotalTrimmed = DurationFormatter.formatTrimmed(totalTrimmedDuration)
    let formattedNeeded = DurationFormatter.format(max(1, ceil(additionalDurationNeeded)))
    let formattedNext = DurationFormatter.format(nextIntervalDuration)

    let completelyRemovedClips = trimmedClips.filter(\.isCompletelyRemoved)
    let partiallyTrimmedClips = trimmedClips.filter { impact in
      if impact.isCompletelyRemoved {
        return false
      } else {
        return true
      }
    }

    let leadIn: String
    if completelyRemovedClips.isEmpty {
      if partiallyTrimmedClips.count == 1, let impact = partiallyTrimmedClips.first {
        leadIn =
          "Auto-Trim (\(interval.displayName)) will trim \(impact.formattedTrimmedDuration) off Clip \(impact.clipPosition)"
      } else {
        leadIn =
          "Auto-Trim (\(interval.displayName)) will trim \(formattedTotalTrimmed) across \(partiallyTrimmedClips.count) clips"
      }
    } else if completelyRemovedClips.count == 1, let removed = completelyRemovedClips.first {
      if partiallyTrimmedClips.isEmpty {
        leadIn =
          "Auto-Trim (\(interval.displayName)) will cut out Clip \(removed.clipPosition) (\(formattedTotalTrimmed)) completely"
      } else if partiallyTrimmedClips.count == 1, let partial = partiallyTrimmedClips.first {
        leadIn =
          "Auto-Trim (\(interval.displayName)) will cut out Clip \(removed.clipPosition) completely and trim \(partial.formattedTrimmedDuration) off Clip \(partial.clipPosition)"
      } else {
        let partialSeconds = partiallyTrimmedClips.reduce(0) { $0 + $1.trimmedDuration }
        let formattedPartial = DurationFormatter.formatTrimmed(partialSeconds)
        leadIn =
          "Auto-Trim (\(interval.displayName)) will cut out Clip \(removed.clipPosition) completely and trim \(formattedPartial) more"
      }
    } else {
      if partiallyTrimmedClips.isEmpty {
        leadIn =
          "Auto-Trim (\(interval.displayName)) will cut out \(completelyRemovedClips.count) clips (\(formattedTotalTrimmed)) completely"
      } else if partiallyTrimmedClips.count == 1, let partial = partiallyTrimmedClips.first {
        leadIn =
          "Auto-Trim (\(interval.displayName)) will cut out \(completelyRemovedClips.count) clips completely and trim \(partial.formattedTrimmedDuration) off Clip \(partial.clipPosition)"
      } else {
        let partialSeconds = partiallyTrimmedClips.reduce(0) { $0 + $1.trimmedDuration }
        let formattedPartial = DurationFormatter.formatTrimmed(partialSeconds)
        leadIn =
          "Auto-Trim (\(interval.displayName)) will cut out \(completelyRemovedClips.count) clips completely and trim \(formattedPartial) more"
      }
    }

    return
      "\(leadIn), shortening the video from \(formattedFull) to \(formattedTarget). Add at least \(formattedNeeded) of video to reach \(formattedNext), or turn off Auto-Trim below."
  }

  public init?(clips: [ClipItem], configuration: MergeConfiguration) {
    guard configuration.autoTrimEnabled, clips.count >= 2 else {
      return nil
    }

    let (spans, fullDuration) = configuration.timelineSpans(
      forMediaDurations: clips.map(\.mediaDuration)
    )
    guard
      let targetDuration = configuration.trimmedDuration(for: fullDuration),
      targetDuration > 0,
      targetDuration < fullDuration - MergeConfiguration.autoTrimTolerance
    else {
      return nil
    }

    let trimmed = ClipTrimImpact.multiClipImpacts(
      clips: clips,
      spans: spans,
      targetDuration: targetDuration
    )
    let heavilyTrimmed = trimmed.filter(\.isHeavyTrim)
    guard !heavilyTrimmed.isEmpty else {
      return nil
    }

    let nextInterval = targetDuration + configuration.autoTrimInterval.seconds
    let transitionAllowance: TimeInterval
    if configuration.transitionStyle == .none {
      transitionAllowance = 0
    } else {
      transitionAllowance = MergeConfiguration.transitionDuration
    }

    self.fullDuration = fullDuration
    self.targetDuration = targetDuration
    self.nextIntervalDuration = nextInterval
    self.additionalDurationNeeded = max(0, nextInterval - fullDuration) + transitionAllowance
    self.interval = configuration.autoTrimInterval
    self.trimmedClips = trimmed
    self.heavilyTrimmedClips = heavilyTrimmed
  }
}

/// Non-blocking amber warning banner displayed above the clip list in the Share Extension.
public nonisolated struct ShareSheetWarningBanner: Sendable, Equatable, Identifiable {
  public enum Kind: String, Hashable, Sendable {
    case orientation
    case heavyTrim
    case singleClipTrim
  }

  public let kind: Kind
  public let title: String
  public let message: String

  public var id: Kind { kind }

  public init(kind: Kind, title: String, message: String) {
    self.kind = kind
    self.title = title
    self.message = message
  }
}

/// Manages the ordered list of clips in the Share Extension, tracking originally loaded clips
/// for temporary file cleanup and deriving live validation, orientation audit, and copy state.
public nonisolated struct ShareClipListState: Sendable, Equatable {
  public private(set) var clips: [ClipItem] = []
  public private(set) var allLoadedClips: [ClipItem] = []
  public var allowsUnresolvedHighFrameRateSingleClipTrim = false

  public init(
    clips: [ClipItem] = [],
    allowsUnresolvedHighFrameRateSingleClipTrim: Bool = false
  ) {
    self.clips = clips
    self.allLoadedClips = clips
    self.allowsUnresolvedHighFrameRateSingleClipTrim = allowsUnresolvedHighFrameRateSingleClipTrim
  }

  public var orientationAudit: ClipOrientationAudit? {
    ClipOrientationAudit(clips: clips)
  }

  public func trimAudit(for configuration: MergeConfiguration) -> ClipTrimAudit? {
    ClipTrimAudit(clips: clips, configuration: configuration)
  }

  public func trimImpacts(for configuration: MergeConfiguration) -> [ClipTrimImpact] {
    ClipTrimImpact.impacts(for: clips, configuration: configuration)
  }

  public func trimImpact(
    for clip: ClipItem,
    configuration: MergeConfiguration
  ) -> ClipTrimImpact? {
    trimImpacts(for: configuration).first(where: { $0.clipID == clip.id })
  }

  public var clipCountLabel: String {
    if clips.count == 1 {
      return "\(clips.count) clip"
    } else {
      return "\(clips.count) clips"
    }
  }

  public var sectionHeaderTitle: String {
    if clips.count == 1 {
      return "Selected Clip"
    } else {
      return "Video Clips"
    }
  }

  public var emptyStateTitle: String {
    if allLoadedClips.isEmpty {
      return "No Videos Found"
    } else {
      return "No Clips Remaining"
    }
  }

  public var emptyStateDescription: String {
    if allLoadedClips.isEmpty {
      return "Select 2 or more videos in Photos to merge, or 1 video with Auto-Trim enabled to trim it."
    } else {
      return "All clips were removed. Close and select videos in Photos to merge or trim."
    }
  }

  public func singleClipTrimPlan(for configuration: MergeConfiguration) -> SingleClipTrimPlan? {
    guard clips.count == 1 else {
      return nil
    }

    return configuration.singleClipTrimPlan(for: clips[0].duration)
  }

  /// Indicates whether a single unbaked high-frame-rate clip loaded while Photo Library access is
  /// `.notDetermined` could exceed the configured Auto-Trim interval once save-time PhotoKit access
  /// resolves its Slo-Mo speed ramp.
  public func hasUnresolvedHighFrameRateSingleClipTrimCandidate(
    for configuration: MergeConfiguration
  ) -> Bool {
    guard
      allowsUnresolvedHighFrameRateSingleClipTrim,
      configuration.autoTrimEnabled,
      clips.count == 1,
      singleClipTrimPlan(for: configuration) == nil
    else {
      return false
    }

    return Self.canUnresolvedHighFrameRateClipExceedTrimInterval(
      clips[0],
      configuration: configuration
    )
  }

  public static func canUnresolvedHighFrameRateClipExceedTrimInterval(
    _ clip: ClipItem,
    configuration: MergeConfiguration
  ) -> Bool {
    guard
      configuration.autoTrimEnabled,
      clip.isHighFrameRateSource,
      clip.scaledSegments == nil,
      !clip.hasResolvedPhotoAsset,
      !clip.hasAttemptedSloMoEnrichment,
      clip.duration > 0
    else {
      return false
    }

    let maxPotentialDuration = clip.duration * VideoMergeEngine.maxSloMoStretchFactor
    let minimumTrimmableDuration =
      configuration.autoTrimInterval.seconds + MergeConfiguration.autoTrimTolerance
    if maxPotentialDuration >= minimumTrimmableDuration {
      return true
    } else {
      return false
    }
  }

  public func canSave(with configuration: MergeConfiguration) -> Bool {
    if configuration.canProcess(clipDurations: clips.map(\.duration)) {
      return true
    }

    if hasUnresolvedHighFrameRateSingleClipTrimCandidate(for: configuration) {
      return true
    }

    return false
  }

  public func warningBanners(for configuration: MergeConfiguration) -> [ShareSheetWarningBanner] {
    var banners: [ShareSheetWarningBanner] = []

    if let orientationWarning = orientationAudit?.warningMessage(
      blurredBackgroundFillEnabled: configuration.blurredBackgroundFillEnabled
    ) {
      banners.append(
        ShareSheetWarningBanner(
          kind: .orientation,
          title: "Incompatible Orientations",
          message: orientationWarning
        )
      )
    }

    if let trimAudit = trimAudit(for: configuration) {
      banners.append(
        ShareSheetWarningBanner(
          kind: .heavyTrim,
          title: trimAudit.warningTitle,
          message: trimAudit.warningMessage
        )
      )
    }

    if let trimPlan = singleClipTrimPlan(for: configuration) {
      banners.append(
        ShareSheetWarningBanner(
          kind: .singleClipTrim,
          title: trimPlan.warningTitle,
          message: trimPlan.warningMessage
        )
      )
    }

    return banners
  }

  public func noticeMessage(for configuration: MergeConfiguration) -> String? {
    guard clips.count == 1 else {
      return nil
    }

    if singleClipTrimPlan(for: configuration) != nil
      || hasUnresolvedHighFrameRateSingleClipTrimCandidate(for: configuration)
    {
      return nil
    }

    if !configuration.autoTrimEnabled {
      return
        "Select at least 2 videos to merge, or turn on Auto-Trim below to trim a single clip."
    }

    if clips[0].duration + MergeConfiguration.autoTrimTolerance
      < configuration.autoTrimInterval.seconds
    {
      return
        "This clip is shorter than the \(configuration.autoTrimInterval.displayName) trim interval. Select at least 2 videos to merge."
    } else {
      return
        "This clip already matches the \(configuration.autoTrimInterval.markLabel) interval with no extra footage to trim. Select at least 2 videos to merge."
    }
  }

  public func actionButtonTitle(for configuration: MergeConfiguration) -> String {
    if singleClipTrimPlan(for: configuration) != nil
      || hasUnresolvedHighFrameRateSingleClipTrimCandidate(for: configuration)
    {
      return "Trim and Save"
    } else {
      return "Merge and Save"
    }
  }

  public func actionButtonSymbol(for configuration: MergeConfiguration) -> String {
    if singleClipTrimPlan(for: configuration) != nil
      || hasUnresolvedHighFrameRateSingleClipTrimCandidate(for: configuration)
    {
      return "scissors"
    } else {
      return SystemSymbolCompatibility.shared.videoStackFill
    }
  }

  public mutating func load(_ loadedClips: [ClipItem]) {
    clips = loadedClips
    allLoadedClips = loadedClips
  }

  /// Replaces matching clips in place with save-time PhotoKit metadata and Slo-Mo segments while
  /// preserving user ordering and per-clip mute selections.
  public mutating func updateResolvedClips(_ updatedClips: [ClipItem]) {
    var updatedByID: [UUID: ClipItem] = [:]
    updatedByID.reserveCapacity(updatedClips.count)
    for clip in updatedClips {
      updatedByID[clip.id] = clip
    }

    clips = clips.map { existing in
      guard let resolved = updatedByID[existing.id] else {
        return existing
      }

      if resolved.isMuted != existing.isMuted {
        return resolved.withMuted(existing.isMuted)
      } else {
        return resolved
      }
    }
    allLoadedClips = allLoadedClips.map { existing in
      guard let resolved = updatedByID[existing.id] else {
        return existing
      }

      if resolved.isMuted != existing.isMuted {
        return resolved.withMuted(existing.isMuted)
      } else {
        return resolved
      }
    }
  }

  public mutating func append(_ newClips: [ClipItem]) {
    guard !newClips.isEmpty else {
      return
    }

    clips.append(contentsOf: newClips)
    allLoadedClips.append(contentsOf: newClips)
  }

  public mutating func reorder(to orderedIDs: [UUID]) {
    var clipsByID: [UUID: ClipItem] = [:]
    clipsByID.reserveCapacity(clips.count)
    for clip in clips {
      clipsByID[clip.id] = clip
    }

    var reordered: [ClipItem] = []
    reordered.reserveCapacity(clips.count)
    for id in orderedIDs {
      if let clip = clipsByID.removeValue(forKey: id) {
        reordered.append(clip)
      }
    }

    if !clipsByID.isEmpty {
      for clip in clips where clipsByID[clip.id] != nil {
        reordered.append(clip)
      }
    }

    clips = reordered
  }

  @discardableResult
  public mutating func removeClip(withID id: UUID) -> ClipItem? {
    guard let index = clips.firstIndex(where: { $0.id == id }) else {
      return nil
    }

    return clips.remove(at: index)
  }

  /// Toggles the per-clip audio mute flag for `id`, returning the updated mute state or `nil`
  /// when no matching clip exists.
  @discardableResult
  public mutating func toggleMute(forClipWithID id: UUID) -> Bool? {
    guard let index = clips.firstIndex(where: { $0.id == id }) else {
      return nil
    }

    let nextMuted: Bool
    if clips[index].isMuted {
      nextMuted = false
    } else {
      nextMuted = true
    }

    clips[index] = clips[index].withMuted(nextMuted)
    return nextMuted
  }
}

/// Lightweight representation of a video clip selected for merging.
public nonisolated struct ClipItem: Identifiable, Sendable {
  public let id: UUID
  public let fileURL: URL
  public let assetLocalIdentifier: String?
  public let hasResolvedPhotoAsset: Bool
  public let duration: TimeInterval
  public let mediaDuration: CMTime
  public let sourceVideoTimeRange: CMTimeRange
  public let thumbnail: UIImage?
  public let naturalSize: CGSize
  public let preferredTransform: CGAffineTransform
  public let creationDate: Date?
  public let location: CLLocation?
  public let filename: String?
  public let nominalFrameRate: Float?
  public let isMuted: Bool
  public let scaledSegments: [TimeScaledSegment]?
  let hasAttemptedSloMoEnrichment: Bool

  public init(
    id: UUID = UUID(),
    fileURL: URL,
    assetLocalIdentifier: String? = nil,
    hasResolvedPhotoAsset: Bool = false,
    duration: TimeInterval,
    mediaDuration: CMTime? = nil,
    sourceVideoTimeRange: CMTimeRange? = nil,
    thumbnail: UIImage? = nil,
    naturalSize: CGSize,
    preferredTransform: CGAffineTransform = .identity,
    creationDate: Date? = nil,
    location: CLLocation? = nil,
    filename: String? = nil,
    nominalFrameRate: Float? = nil,
    isMuted: Bool = false,
    scaledSegments: [TimeScaledSegment]? = nil
  ) {
    self.init(
      id: id,
      fileURL: fileURL,
      assetLocalIdentifier: assetLocalIdentifier,
      hasResolvedPhotoAsset: hasResolvedPhotoAsset,
      duration: duration,
      mediaDuration: mediaDuration,
      sourceVideoTimeRange: sourceVideoTimeRange,
      thumbnail: thumbnail,
      naturalSize: naturalSize,
      preferredTransform: preferredTransform,
      creationDate: creationDate,
      location: location,
      filename: filename,
      nominalFrameRate: nominalFrameRate,
      isMuted: isMuted,
      scaledSegments: scaledSegments,
      hasAttemptedSloMoEnrichment: scaledSegments != nil
    )
  }

  init(
    id: UUID = UUID(),
    fileURL: URL,
    assetLocalIdentifier: String? = nil,
    hasResolvedPhotoAsset: Bool = false,
    duration: TimeInterval,
    mediaDuration: CMTime? = nil,
    sourceVideoTimeRange: CMTimeRange? = nil,
    thumbnail: UIImage? = nil,
    naturalSize: CGSize,
    preferredTransform: CGAffineTransform = .identity,
    creationDate: Date? = nil,
    location: CLLocation? = nil,
    filename: String? = nil,
    nominalFrameRate: Float? = nil,
    isMuted: Bool = false,
    scaledSegments: [TimeScaledSegment]? = nil,
    hasAttemptedSloMoEnrichment: Bool
  ) {
    self.id = id
    self.fileURL = fileURL
    self.assetLocalIdentifier = assetLocalIdentifier
    self.hasResolvedPhotoAsset = hasResolvedPhotoAsset
    let initialMediaDuration: CMTime
    if let mediaDuration, mediaDuration.isValid, mediaDuration.isNumeric {
      initialMediaDuration = mediaDuration
    } else {
      initialMediaDuration = CMTime(
        seconds: max(0, duration),
        preferredTimescale: MergeConfiguration.compositionTimescale
      )
    }

    let resolvedSourceRange: CMTimeRange
    if let sourceVideoTimeRange,
      sourceVideoTimeRange.isValid,
      sourceVideoTimeRange.duration.isNumeric,
      CMTimeCompare(sourceVideoTimeRange.duration, .zero) > 0
    {
      resolvedSourceRange = sourceVideoTimeRange
    } else if scaledSegments == nil, CMTimeCompare(initialMediaDuration, .zero) > 0 {
      resolvedSourceRange = CMTimeRange(start: .zero, duration: initialMediaDuration)
    } else {
      resolvedSourceRange = .invalid
    }

    self.sourceVideoTimeRange = resolvedSourceRange

    if let rawSegments = scaledSegments, resolvedSourceRange.isValid {
      let clamped = TimeScaledSegment.clampedSegments(
        rawSegments,
        to: resolvedSourceRange,
        timescale: MergeConfiguration.compositionTimescale
      )
      let hasScaledSegment = clamped.contains { segment in
        return segment.isTimeScaled
      }
      let clampedTotal = TimeScaledSegment.totalTargetDuration(of: clamped)
      if hasScaledSegment,
        clampedTotal.isValid,
        clampedTotal.isNumeric,
        clampedTotal.seconds > 0
      {
        self.scaledSegments = clamped
        self.mediaDuration = clampedTotal
        self.duration = clampedTotal.seconds
      } else {
        self.scaledSegments = nil
        self.mediaDuration = resolvedSourceRange.duration
        self.duration = resolvedSourceRange.duration.seconds
      }
    } else {
      self.scaledSegments = scaledSegments
      self.mediaDuration = initialMediaDuration
      self.duration = duration
    }

    self.thumbnail = thumbnail
    self.naturalSize = naturalSize
    self.preferredTransform = preferredTransform
    self.creationDate = creationDate
    self.location = location
    self.filename = filename
    self.nominalFrameRate = nominalFrameRate
    self.isMuted = isMuted
    self.hasAttemptedSloMoEnrichment = hasAttemptedSloMoEnrichment
  }

  /// Display dimensions after applying a video track's `preferredTransform`.
  public nonisolated static func orientedSize(
    naturalSize: CGSize,
    preferredTransform: CGAffineTransform
  ) -> CGSize {
    let rect = CGRect(origin: .zero, size: naturalSize).applying(preferredTransform)
    return CGSize(width: abs(rect.width), height: abs(rect.height))
  }

  /// Display dimensions after applying the video track's `preferredTransform`.
  public var orientedSize: CGSize {
    Self.orientedSize(naturalSize: naturalSize, preferredTransform: preferredTransform)
  }

  /// Visual orientation after applying the video track's `preferredTransform`, or `nil` for
  /// zero-dimension clips.
  public var orientation: ClipOrientation? {
    let size = orientedSize
    guard size.width > 0, size.height > 0 else {
      return nil
    }

    if abs(size.width - size.height) < 1 {
      return .square
    } else if size.width > size.height {
      return .landscape
    } else {
      return .portrait
    }
  }

  /// Human-readable duration string (e.g. `0:24`, `1:05`, `1:02:15`).
  public var formattedDuration: String {
    DurationFormatter.format(duration)
  }

  /// Short localized capture time string (e.g. `10:14 AM`), if available.
  public var formattedCaptureTime: String? {
    creationDate?.formatted(date: .omitted, time: .shortened)
  }

  /// Indicates whether `scaledSegments` carries at least one time-scaled playback segment.
  public var hasTimeScaling: Bool {
    guard let scaledSegments, !scaledSegments.isEmpty else {
      return false
    }

    return scaledSegments.contains { segment in
      return segment.isTimeScaled
    }
  }

  /// Indicates whether the clip's underlying video track was captured at a high frame rate
  /// (`>= 90` fps, such as 120 fps or 240 fps iPhone Slo-Mo recordings).
  public var isHighFrameRateSource: Bool {
    guard let nominalFrameRate else {
      return false
    }

    return nominalFrameRate >= 90
  }

  /// Returns a copy of this clip enriched with resolved PhotoKit asset metadata while preserving
  /// any existing creation date or location when PhotoKit values are absent.
  public func updatingPhotoAsset(
    localIdentifier: String,
    creationDate resolvedDate: Date?,
    location resolvedLocation: CLLocation?
  ) -> ClipItem {
    ClipItem(
      id: id,
      fileURL: fileURL,
      assetLocalIdentifier: localIdentifier,
      hasResolvedPhotoAsset: true,
      duration: duration,
      mediaDuration: mediaDuration,
      sourceVideoTimeRange: sourceVideoTimeRange,
      thumbnail: thumbnail,
      naturalSize: naturalSize,
      preferredTransform: preferredTransform,
      creationDate: resolvedDate ?? creationDate,
      location: resolvedLocation ?? location,
      filename: filename,
      nominalFrameRate: nominalFrameRate,
      isMuted: isMuted,
      scaledSegments: scaledSegments,
      hasAttemptedSloMoEnrichment: hasAttemptedSloMoEnrichment
    )
  }

  /// Returns a copy of this clip with `isMuted` updated while preserving its identity and metadata.
  public func withMuted(_ muted: Bool) -> ClipItem {
    ClipItem(
      id: id,
      fileURL: fileURL,
      assetLocalIdentifier: assetLocalIdentifier,
      hasResolvedPhotoAsset: hasResolvedPhotoAsset,
      duration: duration,
      mediaDuration: mediaDuration,
      sourceVideoTimeRange: sourceVideoTimeRange,
      thumbnail: thumbnail,
      naturalSize: naturalSize,
      preferredTransform: preferredTransform,
      creationDate: creationDate,
      location: location,
      filename: filename,
      nominalFrameRate: nominalFrameRate,
      isMuted: muted,
      scaledSegments: scaledSegments,
      hasAttemptedSloMoEnrichment: hasAttemptedSloMoEnrichment
    )
  }

  /// Returns a copy of this clip configured with PhotoKit Slo-Mo time-scaled segments clamped to
  /// the clip's active `sourceVideoTimeRange` and updated playback duration.
  public func updatingScaledSegments(_ segments: [TimeScaledSegment]) -> ClipItem {
    let clamped = TimeScaledSegment.clampedSegments(
      segments,
      to: sourceVideoTimeRange,
      timescale: MergeConfiguration.compositionTimescale
    )
    let hasScaledSegment = clamped.contains { segment in
      return segment.isTimeScaled
    }
    guard hasScaledSegment else {
      return markingSloMoEnrichmentAttempted()
    }

    let totalTarget = TimeScaledSegment.totalTargetDuration(of: clamped)
    guard totalTarget.isValid, totalTarget.isNumeric, totalTarget.seconds > 0 else {
      return markingSloMoEnrichmentAttempted()
    }

    return ClipItem(
      id: id,
      fileURL: fileURL,
      assetLocalIdentifier: assetLocalIdentifier,
      hasResolvedPhotoAsset: hasResolvedPhotoAsset,
      duration: totalTarget.seconds,
      mediaDuration: totalTarget,
      sourceVideoTimeRange: sourceVideoTimeRange,
      thumbnail: thumbnail,
      naturalSize: naturalSize,
      preferredTransform: preferredTransform,
      creationDate: creationDate,
      location: location,
      filename: filename,
      nominalFrameRate: nominalFrameRate,
      isMuted: isMuted,
      scaledSegments: clamped,
      hasAttemptedSloMoEnrichment: true
    )
  }

  func markingSloMoEnrichmentAttempted() -> ClipItem {
    if hasAttemptedSloMoEnrichment {
      return self
    }

    return ClipItem(
      id: id,
      fileURL: fileURL,
      assetLocalIdentifier: assetLocalIdentifier,
      hasResolvedPhotoAsset: hasResolvedPhotoAsset,
      duration: duration,
      mediaDuration: mediaDuration,
      sourceVideoTimeRange: sourceVideoTimeRange,
      thumbnail: thumbnail,
      naturalSize: naturalSize,
      preferredTransform: preferredTransform,
      creationDate: creationDate,
      location: location,
      filename: filename,
      nominalFrameRate: nominalFrameRate,
      isMuted: isMuted,
      scaledSegments: scaledSegments,
      hasAttemptedSloMoEnrichment: true
    )
  }
}

nonisolated extension ClipItem: Equatable {
  public static func == (lhs: ClipItem, rhs: ClipItem) -> Bool {
    return lhs.id == rhs.id
  }
}

/// Formats clip and montage durations consistently across the app and extension.
public nonisolated enum DurationFormatter {
  public static func format(_ seconds: TimeInterval) -> String {
    guard seconds.isFinite, seconds >= 0 else {
      return "0:00"
    }

    let totalSeconds = Int(seconds.rounded())
    let hours = totalSeconds / 3600
    let minutes = (totalSeconds % 3600) / 60
    let remainingSeconds = totalSeconds % 60

    if hours > 0 {
      return String(format: "%d:%02d:%02d", hours, minutes, remainingSeconds)
    } else {
      return String(format: "%d:%02d", minutes, remainingSeconds)
    }
  }

  /// Formats a positive trimmed duration, returning `"< 0:01"` when a sub-half-second cut
  /// would otherwise round down to `"0:00"`.
  public static func formatTrimmed(_ seconds: TimeInterval) -> String {
    guard seconds.isFinite, seconds > 0 else {
      return "0:00"
    }

    if Int(seconds.rounded()) == 0 {
      return "< 0:01"
    }

    return format(seconds)
  }
}
