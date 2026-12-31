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
      "\(leadIn), shortening the video from \(formattedFull) to \(formattedTarget). Add at least \(formattedNeeded) of video to reach \(formattedNext), or turn off Auto-Trim in Options below."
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

/// Non-blocking warning or info banner displayed above the clip list in the Share Extension.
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

  public var emptyStateSymbolName: String {
    return SystemSymbolCompatibility.shared.videoStack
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

  /// Indicates whether a single unbaked high-frame-rate clip loaded before PhotoKit resolution
  /// could exceed the configured Auto-Trim interval or Smart Highlight Mode target once PhotoKit
  /// resolves its Slo-Mo speed ramp.
  public func hasUnresolvedHighFrameRateSingleClipTrimCandidate(
    for configuration: MergeConfiguration
  ) -> Bool {
    guard
      allowsUnresolvedHighFrameRateSingleClipTrim,
      clips.count == 1,
      !hasSingleClipActiveTrim,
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
      clip.isHighFrameRateSource,
      clip.scaledSegments == nil,
      !clip.hasResolvedPhotoAsset,
      !clip.hasAttemptedSloMoEnrichment,
      clip.duration > 0,
      clip.untrimmedDuration > 0
    else {
      return false
    }

    if configuration.autoTrimEnabled {
      let maxPotentialDuration = clip.duration * VideoMergeEngine.maxSloMoStretchFactor
      let minimumTrimmableDuration =
        configuration.autoTrimInterval.seconds + MergeConfiguration.autoTrimTolerance
      if maxPotentialDuration >= minimumTrimmableDuration {
        return true
      }
    }

    if !clip.hasManualTrimOverride,
      let sourceTarget = configuration.highlightMode.sourceTargetDuration(for: clip.playbackSpeed)
    {
      let maxPotentialUntrimmedDuration =
        clip.untrimmedDuration * VideoMergeEngine.maxSloMoStretchFactor
      let minimumHighlightDuration = sourceTarget + ClipTrimRange.boundaryTolerance
      if maxPotentialUntrimmedDuration > minimumHighlightDuration {
        return true
      }
    }

    return false
  }

  private var hasSingleClipActiveTrim: Bool {
    if clips.count == 1, (clips[0].isManuallyTrimmed || clips[0].isHighlightTrimmed) {
      return true
    } else {
      return false
    }
  }

  /// Returns `true` when saving a single video clip solely because its playback speed was
  /// increased (with no manual, highlight, or Auto-Trim cut active).
  public func isSpeedOnlySingleClip(for configuration: MergeConfiguration) -> Bool {
    if clips.count == 1,
      clips[0].isSpedUp,
      !hasSingleClipActiveTrim,
      singleClipTrimPlan(for: configuration) == nil,
      !hasUnresolvedHighFrameRateSingleClipTrimCandidate(for: configuration)
    {
      return true
    } else {
      return false
    }
  }

  public func canSave(with configuration: MergeConfiguration) -> Bool {
    if configuration.canProcess(clips: clips) {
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

    if hasSingleClipActiveTrim
      || clips[0].isSpedUp
      || singleClipTrimPlan(for: configuration) != nil
      || hasUnresolvedHighFrameRateSingleClipTrimCandidate(for: configuration)
    {
      return nil
    }

    if !configuration.autoTrimEnabled {
      if clips[0].isStaticPhoto {
        return "Select at least 2 items to merge, or tap Add Video below to include another photo or video clip."
      } else {
        return
          "Select at least 2 videos to merge, press and hold the clip to trim or speed it up, or turn on Auto-Trim in Options below to trim a single clip."
      }
    }

    if clips[0].isStaticPhoto {
      return "Select at least 2 items to merge, or tap Add Video below to include another photo or video clip."
    }

    if clips[0].duration + MergeConfiguration.autoTrimTolerance
      < configuration.autoTrimInterval.seconds
    {
      return
        "This clip is shorter than the \(configuration.autoTrimInterval.displayName) trim interval. Select at least 2 videos to merge, or press and hold the clip to trim it."
    } else {
      return
        "This clip already matches the \(configuration.autoTrimInterval.markLabel) interval with no extra footage to trim. Select at least 2 videos to merge, or press and hold the clip to trim it."
    }
  }

  public func actionButtonTitle(for configuration: MergeConfiguration) -> String {
    if hasSingleClipActiveTrim
      || singleClipTrimPlan(for: configuration) != nil
      || hasUnresolvedHighFrameRateSingleClipTrimCandidate(for: configuration)
    {
      return "Trim and Save"
    } else if clips.count == 1, clips[0].isSpedUp {
      return "Save Video"
    } else {
      return "Merge and Save"
    }
  }

  public func actionButtonSymbol(for configuration: MergeConfiguration) -> String {
    if hasSingleClipActiveTrim
      || singleClipTrimPlan(for: configuration) != nil
      || hasUnresolvedHighFrameRateSingleClipTrimCandidate(for: configuration)
    {
      return "scissors"
    } else if clips.count == 1, clips[0].isSpedUp {
      return SystemSymbolCompatibility.shared.playbackSpeed
    } else {
      return SystemSymbolCompatibility.shared.videoStackFill
    }
  }

  public mutating func load(_ loadedClips: [ClipItem]) {
    clips = loadedClips
    allLoadedClips = loadedClips
  }

  /// Replaces matching clips in place with save-time PhotoKit metadata and Slo-Mo segments while
  /// preserving user ordering, per-clip mute selections, and manual trims.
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

      return Self.mergingUserEdits(from: existing, into: resolved)
    }
    allLoadedClips = allLoadedClips.map { existing in
      guard let resolved = updatedByID[existing.id] else {
        return existing
      }

      return Self.mergingUserEdits(from: existing, into: resolved)
    }
  }

  private static func mergingUserEdits(
    from existing: ClipItem,
    into resolved: ClipItem
  ) -> ClipItem {
    var merged = resolved
    if merged.isMuted != existing.isMuted {
      merged = merged.withMuted(existing.isMuted)
    }

    if merged.playbackSpeed != existing.playbackSpeed {
      merged = merged.withPlaybackSpeed(existing.playbackSpeed)
    }

    if existing.hasManualTrimOverride {
      if !merged.hasManualTrimOverride {
        if let existingTrim = existing.manualTrimRange {
          if !existing.hasTimeScaling,
            merged.hasTimeScaling,
            let segments = merged.scaledSegments
          {
            let mappedStart = TimeScaledSegment.targetOffset(
              forSourceOffset: existingTrim.start,
              in: segments
            )
            let mappedEnd = TimeScaledSegment.targetOffset(
              forSourceOffset: existingTrim.end,
              in: segments
            )
            let mappedTrim = ClipTrimRange.normalized(
              start: mappedStart,
              end: mappedEnd,
              untrimmedDuration: merged.untrimmedDuration,
              allowsFullSpan: existing.suppressesHighlightTrim
            )
            merged = merged.withManualTrim(
              mappedTrim,
              allowsFullSpanOverride: existing.suppressesHighlightTrim
            )
          } else {
            merged = merged.withManualTrim(
              existingTrim,
              allowsFullSpanOverride: existing.suppressesHighlightTrim
            )
          }
        } else if existing.suppressesHighlightTrim {
          merged = merged.withManualTrim(
            ClipTrimRange(start: 0, end: merged.untrimmedDuration),
            allowsFullSpanOverride: true
          )
        }
      }
    } else if merged.hasManualTrimOverride {
      merged = merged.withManualTrim(nil)
    }

    if existing.scaledSegments != merged.scaledSegments {
      if merged.highlightTrimRange != nil {
        merged = merged.withHighlightTrim(nil)
      }
    } else if let existingHighlight = existing.highlightTrimRange,
      merged.highlightTrimRange == nil
    {
      merged = merged.withHighlightTrim(existingHighlight)
    }

    return merged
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

  /// Updates the manual trim window for `id`, returning the updated clip or `nil` when missing.
  @discardableResult
  public mutating func setManualTrim(
    _ trimRange: ClipTrimRange?,
    allowsFullSpanOverride: Bool = false,
    forClipWithID id: UUID
  ) -> ClipItem? {
    guard let index = clips.firstIndex(where: { $0.id == id }) else {
      return nil
    }

    let updated = clips[index].withManualTrim(
      trimRange,
      allowsFullSpanOverride: allowsFullSpanOverride
    )
    clips[index] = updated
    return updated
  }

  /// Updates the per-clip playback speed for `id`, returning the updated clip or `nil` when
  /// missing or when the clip is a static photo.
  @discardableResult
  public mutating func setPlaybackSpeed(
    _ speed: ClipSpeed,
    forClipWithID id: UUID
  ) -> ClipItem? {
    guard let index = clips.firstIndex(where: { $0.id == id }), !clips[index].isStaticPhoto else {
      return nil
    }

    let updated = clips[index].withPlaybackSpeed(speed)
    clips[index] = updated
    return updated
  }

  /// Applies automatic highlight trim windows across matching clips without overwriting manual trims.
  public mutating func applyHighlightTrims(_ trimsByClipID: [UUID: ClipTrimRange?]) {
    guard !trimsByClipID.isEmpty else {
      return
    }

    for index in clips.indices {
      let clipID = clips[index].id
      guard let newTrim = trimsByClipID[clipID] else {
        continue
      }

      clips[index] = clips[index].withHighlightTrim(newTrim)
    }
  }

  /// Clears every automatic highlight trim window and explicit full-span Highlight override
  /// while preserving boundary-cutting manual trims.
  public mutating func clearAllHighlightTrims() {
    for index in clips.indices
    where clips[index].highlightTrimRange != nil || clips[index].suppressesHighlightTrim {
      clips[index] = clips[index].clearingHighlightTrimAndSuppression()
    }
  }
}

/// Non-destructive manual start/end trim range expressed in seconds within a clip's untrimmed
/// playback timeline.
public nonisolated struct ClipTrimRange: Sendable, Equatable {
  /// Minimum kept duration enforced by the manual trim scrubber.
  public static let minimumDuration: TimeInterval = 1.0

  /// Tolerance in seconds below which a boundary is treated as aligned to the untrimmed edge.
  public static let boundaryTolerance: TimeInterval = 0.01

  public let start: TimeInterval
  public let end: TimeInterval

  public var duration: TimeInterval {
    return max(0, end - start)
  }

  public init(start: TimeInterval, end: TimeInterval) {
    self.start = start
    self.end = end
  }

  /// Indicates whether this range trims frames off either boundary of `untrimmedDuration`
  /// beyond `boundaryTolerance`.
  public func trimsBoundaries(forUntrimmedDuration untrimmedDuration: TimeInterval) -> Bool {
    guard untrimmedDuration.isFinite, untrimmedDuration > 0 else {
      return false
    }

    let trimsStart = start > Self.boundaryTolerance
    let trimsEnd = end < untrimmedDuration - Self.boundaryTolerance
    if trimsStart || trimsEnd {
      return true
    } else {
      return false
    }
  }

  /// Clamps `start` and `end` against `untrimmedDuration` and `minimumDuration`, returning `nil`
  /// when the clip is too short to trim or when `allowsFullSpan` is `false` and the window matches
  /// the full untrimmed clip.
  public static func normalized(
    start: TimeInterval,
    end: TimeInterval,
    untrimmedDuration: TimeInterval,
    allowsFullSpan: Bool = false
  ) -> ClipTrimRange? {
    guard
      untrimmedDuration.isFinite,
      untrimmedDuration > minimumDuration + boundaryTolerance,
      start.isFinite,
      end.isFinite
    else {
      return nil
    }

    let clampedStart = max(0, min(start, untrimmedDuration - minimumDuration))
    let clampedEnd = max(clampedStart + minimumDuration, min(end, untrimmedDuration))

    let trimsStart = clampedStart > boundaryTolerance
    let trimsEnd = clampedEnd < untrimmedDuration - boundaryTolerance
    if trimsStart || trimsEnd {
      return ClipTrimRange(start: clampedStart, end: clampedEnd)
    } else if allowsFullSpan {
      return ClipTrimRange(start: 0, end: untrimmedDuration)
    } else {
      return nil
    }
  }

  /// Builds a normalized window of `targetDuration` centered around `center` within
  /// `0...untrimmedDuration`, shifting inward at clip edges so the requested window length is
  /// preserved and returning `nil` when `targetDuration` covers the full untrimmed clip.
  public static func centeredWindow(
    around center: TimeInterval,
    duration targetDuration: TimeInterval,
    untrimmedDuration: TimeInterval
  ) -> ClipTrimRange? {
    guard
      untrimmedDuration.isFinite,
      targetDuration.isFinite,
      center.isFinite,
      targetDuration > 0,
      targetDuration < untrimmedDuration - boundaryTolerance
    else {
      return nil
    }

    let effectiveDuration = max(minimumDuration, targetDuration)
    guard effectiveDuration < untrimmedDuration - boundaryTolerance else {
      return nil
    }

    let maxStart = max(0, untrimmedDuration - effectiveDuration)
    let clampedStart = max(0, min(center - (effectiveDuration * 0.5), maxStart))
    return normalized(
      start: clampedStart,
      end: clampedStart + effectiveDuration,
      untrimmedDuration: untrimmedDuration
    )
  }

  /// Compact kept-window label (e.g. `0:02–0:14`, falling back to tenths for sub-half-second cuts).
  public func formattedBadge(untrimmedDuration: TimeInterval) -> String {
    let wholeStart = DurationFormatter.format(start)
    let wholeEnd = DurationFormatter.format(end)
    let trimsStart = start > Self.boundaryTolerance
    let trimsEnd = end < untrimmedDuration - Self.boundaryTolerance
    let isPartialCutMatchingFullWholeSeconds =
      (trimsStart || trimsEnd)
      && wholeStart == "0:00"
      && wholeEnd == DurationFormatter.format(untrimmedDuration)
    if wholeStart == wholeEnd || isPartialCutMatchingFullWholeSeconds {
      return "\(DurationFormatter.formatTenths(start))–\(DurationFormatter.formatTenths(end))"
    } else {
      return "\(wholeStart)–\(wholeEnd)"
    }
  }
}

/// Normalized focal point in upright top-left image coordinates (`0.0...1.0`) guiding subtle
/// Ken Burns motion on static photo slides.
public nonisolated struct KenBurnsAnchor: Sendable, Equatable {
  public let x: CGFloat
  public let y: CGFloat

  public static let center = KenBurnsAnchor(x: 0.5, y: 0.5)

  public init(x: CGFloat, y: CGFloat) {
    if x.isFinite {
      self.x = max(0.0, min(1.0, x))
    } else {
      self.x = 0.5
    }

    if y.isFinite {
      self.y = max(0.0, min(1.0, y))
    } else {
      self.y = 0.5
    }
  }
}

/// Per-clip playback speed multiplier applied non-destructively during preview and export.
public nonisolated enum ClipSpeed: String, CaseIterable, Identifiable, Sendable, Equatable, Codable {
  case normal = "1x"
  case onePointFive = "1.5x"
  case double = "2x"

  public var id: String {
    return rawValue
  }

  public var multiplier: Double {
    switch self {
    case .normal:
      return 1.0
    case .onePointFive:
      return 1.5
    case .double:
      return 2.0
    }
  }

  public var displayName: String {
    switch self {
    case .normal:
      return "1×"
    case .onePointFive:
      return "1.5×"
    case .double:
      return "2×"
    }
  }

  public var isSpedUp: Bool {
    if self == .normal {
      return false
    } else {
      return true
    }
  }
}

/// Lightweight representation of a video clip or static photo slide selected for merging.
public nonisolated struct ClipItem: Identifiable, Sendable {
  /// Default playback duration applied to every static photo slide with Ken Burns motion.
  public static let defaultStaticPhotoDuration: TimeInterval = 4.0

  public let id: UUID
  public let fileURL: URL
  public let assetLocalIdentifier: String?
  public let hasResolvedPhotoAsset: Bool
  public let duration: TimeInterval
  public let mediaDuration: CMTime
  public let untrimmedDuration: TimeInterval
  public let untrimmedMediaDuration: CMTime
  public let manualTrimRange: ClipTrimRange?
  public let highlightTrimRange: ClipTrimRange?
  public let suppressesHighlightTrim: Bool
  public let sourceVideoTimeRange: CMTimeRange
  public let thumbnail: UIImage?
  public let naturalSize: CGSize
  public let preferredTransform: CGAffineTransform
  public let creationDate: Date?
  public let location: CLLocation?
  public let filename: String?
  public let nominalFrameRate: Float?
  public let isMuted: Bool
  public let playbackSpeed: ClipSpeed
  public let scaledSegments: [TimeScaledSegment]?
  public let isStaticPhoto: Bool
  public let kenBurnsAnchor: KenBurnsAnchor?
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
    playbackSpeed: ClipSpeed = .normal,
    scaledSegments: [TimeScaledSegment]? = nil,
    manualTrimRange: ClipTrimRange? = nil,
    highlightTrimRange: ClipTrimRange? = nil,
    suppressesHighlightTrim: Bool = false,
    isStaticPhoto: Bool = false,
    kenBurnsAnchor: KenBurnsAnchor? = nil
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
      playbackSpeed: playbackSpeed,
      scaledSegments: scaledSegments,
      manualTrimRange: manualTrimRange,
      highlightTrimRange: highlightTrimRange,
      suppressesHighlightTrim: suppressesHighlightTrim,
      isStaticPhoto: isStaticPhoto,
      kenBurnsAnchor: kenBurnsAnchor,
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
    playbackSpeed: ClipSpeed = .normal,
    scaledSegments: [TimeScaledSegment]? = nil,
    manualTrimRange: ClipTrimRange? = nil,
    highlightTrimRange: ClipTrimRange? = nil,
    suppressesHighlightTrim: Bool = false,
    isStaticPhoto: Bool = false,
    kenBurnsAnchor: KenBurnsAnchor? = nil,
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

    let baseUntrimmedDuration: TimeInterval
    let baseUntrimmedMediaDuration: CMTime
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
        baseUntrimmedMediaDuration = clampedTotal
        baseUntrimmedDuration = clampedTotal.seconds
      } else {
        self.scaledSegments = nil
        baseUntrimmedMediaDuration = resolvedSourceRange.duration
        baseUntrimmedDuration = resolvedSourceRange.duration.seconds
      }
    } else {
      self.scaledSegments = scaledSegments
      baseUntrimmedMediaDuration = initialMediaDuration
      baseUntrimmedDuration = duration
    }

    let normalizedHighlight = highlightTrimRange.flatMap { range in
      return ClipTrimRange.normalized(
        start: range.start,
        end: range.end,
        untrimmedDuration: baseUntrimmedDuration
      )
    }
    let partialManualTrim = manualTrimRange.flatMap { range in
      return ClipTrimRange.normalized(
        start: range.start,
        end: range.end,
        untrimmedDuration: baseUntrimmedDuration,
        allowsFullSpan: false
      )
    }
    let fullSpanManualCandidate = manualTrimRange.flatMap { range in
      return ClipTrimRange.normalized(
        start: range.start,
        end: range.end,
        untrimmedDuration: baseUntrimmedDuration,
        allowsFullSpan: true
      )
    }
    let resolvedSuppressesHighlightTrim: Bool
    let normalizedTrim: ClipTrimRange?
    if isStaticPhoto {
      resolvedSuppressesHighlightTrim = false
      normalizedTrim = nil
    } else if let partialManualTrim {
      resolvedSuppressesHighlightTrim = false
      normalizedTrim = partialManualTrim
    } else if suppressesHighlightTrim
      || (fullSpanManualCandidate != nil && normalizedHighlight != nil)
    {
      resolvedSuppressesHighlightTrim = true
      if let fullSpanManualCandidate {
        normalizedTrim = fullSpanManualCandidate
      } else {
        normalizedTrim = ClipTrimRange.normalized(
          start: 0,
          end: baseUntrimmedDuration,
          untrimmedDuration: baseUntrimmedDuration,
          allowsFullSpan: true
        )
      }
    } else {
      resolvedSuppressesHighlightTrim = false
      normalizedTrim = nil
    }

    self.untrimmedDuration = baseUntrimmedDuration
    self.untrimmedMediaDuration = baseUntrimmedMediaDuration
    self.manualTrimRange = normalizedTrim
    self.highlightTrimRange = normalizedHighlight
    self.suppressesHighlightTrim = resolvedSuppressesHighlightTrim

    let effectivePlaybackSpeed: ClipSpeed
    if isStaticPhoto {
      effectivePlaybackSpeed = .normal
    } else {
      effectivePlaybackSpeed = playbackSpeed
    }

    self.playbackSpeed = effectivePlaybackSpeed

    let effectiveTrim: ClipTrimRange?
    if let normalizedTrim {
      if normalizedTrim.trimsBoundaries(forUntrimmedDuration: baseUntrimmedDuration) {
        effectiveTrim = normalizedTrim
      } else {
        effectiveTrim = nil
      }
    } else if resolvedSuppressesHighlightTrim {
      effectiveTrim = nil
    } else {
      effectiveTrim = normalizedHighlight
    }

    if effectivePlaybackSpeed == .normal {
      if let effectiveTrim {
        self.duration = effectiveTrim.duration
        self.mediaDuration = CMTime(
          seconds: effectiveTrim.duration,
          preferredTimescale: MergeConfiguration.compositionTimescale
        )
      } else {
        self.duration = baseUntrimmedDuration
        self.mediaDuration = baseUntrimmedMediaDuration
      }
    } else {
      let keptNatural: TimeInterval
      if let effectiveTrim {
        keptNatural = effectiveTrim.duration
      } else {
        keptNatural = baseUntrimmedDuration
      }

      let scaledSeconds = max(0, keptNatural / effectivePlaybackSpeed.multiplier)
      self.duration = scaledSeconds
      self.mediaDuration = CMTime(
        seconds: scaledSeconds,
        preferredTimescale: MergeConfiguration.compositionTimescale
      )
    }

    self.thumbnail = thumbnail
    self.naturalSize = naturalSize
    self.preferredTransform = preferredTransform
    self.creationDate = creationDate
    self.location = location
    self.filename = filename
    self.nominalFrameRate = nominalFrameRate
    self.isMuted = isMuted
    self.isStaticPhoto = isStaticPhoto
    self.kenBurnsAnchor = kenBurnsAnchor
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
    if isStaticPhoto {
      return false
    }

    guard let nominalFrameRate else {
      return false
    }

    return nominalFrameRate >= 90
  }

  /// Effective sub-clip trim window that cuts frames from the untrimmed timeline, preferring
  /// an explicit manual trim over an automatic highlight trim and returning `nil` when a
  /// full-span manual override restores the full untrimmed clip.
  public var activeTrimRange: ClipTrimRange? {
    if let manualTrimRange {
      if manualTrimRange.trimsBoundaries(forUntrimmedDuration: untrimmedDuration) {
        return manualTrimRange
      } else {
        return nil
      }
    }

    if suppressesHighlightTrim {
      return nil
    }

    if let highlightTrimRange,
      highlightTrimRange.trimsBoundaries(forUntrimmedDuration: untrimmedDuration)
    {
      return highlightTrimRange
    } else {
      return nil
    }
  }

  /// Indicates whether either a manual trim or an automatic highlight trim actively cuts
  /// frames from this clip's untrimmed boundaries.
  public var hasActiveTrimRange: Bool {
    if activeTrimRange != nil {
      return true
    } else {
      return false
    }
  }

  /// Indicates whether the user has applied either a boundary-cutting manual trim or an
  /// explicit full-span Highlight Mode override to this clip.
  public var hasManualTrimOverride: Bool {
    if manualTrimRange != nil || suppressesHighlightTrim {
      return true
    } else {
      return false
    }
  }

  /// Indicates whether automatic Highlight Mode would trim this clip under `highlightMode`
  /// at its current playback speed in the absence of a manual override.
  public func canApplyHighlightTrim(for highlightMode: HighlightMode) -> Bool {
    if isStaticPhoto {
      return false
    }

    guard let sourceTarget = highlightMode.sourceTargetDuration(for: playbackSpeed) else {
      return false
    }

    return untrimmedDuration > sourceTarget + ClipTrimRange.boundaryTolerance
  }

  /// Indicates whether Reset Trim should be offered for this clip—either to clear a
  /// boundary-cutting manual trim or to lift an explicit full-span Highlight override when
  /// automatic Highlight Mode would otherwise trim the clip.
  public func canResetTrim(for highlightMode: HighlightMode = .off) -> Bool {
    if isManuallyTrimmed {
      return true
    }

    if suppressesHighlightTrim {
      if highlightTrimRange != nil || canApplyHighlightTrim(for: highlightMode) {
        return true
      }
    }

    return false
  }

  /// Indicates whether the user has applied a manual start/end trim range that cuts frames
  /// off this clip's untrimmed boundaries.
  public var isManuallyTrimmed: Bool {
    guard let manualTrimRange else {
      return false
    }

    return manualTrimRange.trimsBoundaries(forUntrimmedDuration: untrimmedDuration)
  }

  /// Indicates whether an automatic highlight trim is currently governing this video clip.
  public var isHighlightTrimmed: Bool {
    if isStaticPhoto {
      return false
    } else if hasManualTrimOverride {
      return false
    } else if let highlightTrimRange,
      highlightTrimRange.trimsBoundaries(forUntrimmedDuration: untrimmedDuration)
    {
      return true
    } else {
      return false
    }
  }

  /// Indicates whether the clip is long enough to support manual trimming (`> 1.0s`).
  public var canManualTrim: Bool {
    if isStaticPhoto {
      return false
    }

    return untrimmedDuration > ClipTrimRange.minimumDuration + ClipTrimRange.boundaryTolerance
  }

  /// Indicates whether the user has applied a playback speed faster than `1×`.
  public var isSpedUp: Bool {
    return playbackSpeed.isSpedUp
  }

  /// Total seconds removed from the clip by either a manual trim or an automatic highlight trim
  /// in the clip's natural `1×` timeline.
  public var subClipTrimmedDuration: TimeInterval {
    guard let activeTrimRange else {
      return 0
    }

    return max(0, untrimmedDuration - activeTrimRange.duration)
  }

  /// Total seconds shaved off the clip by manual trimming in the clip's natural `1×` timeline.
  public var manuallyTrimmedDuration: TimeInterval {
    guard isManuallyTrimmed, let manualTrimRange else {
      return 0
    }

    return max(0, untrimmedDuration - manualTrimRange.duration)
  }

  /// Compact badge describing the active manual trim window (e.g. `0:02–0:14`), if frames
  /// are manually trimmed off the clip.
  public var formattedManualTrimBadge: String? {
    guard isManuallyTrimmed, let manualTrimRange else {
      return nil
    }

    return manualTrimRange.formattedBadge(untrimmedDuration: untrimmedDuration)
  }

  /// Compact badge describing the active automatic highlight window (e.g. `0:04–0:09`), if active.
  public var formattedHighlightTrimBadge: String? {
    guard isHighlightTrimmed else {
      return nil
    }

    return highlightTrimRange?.formattedBadge(untrimmedDuration: untrimmedDuration)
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
      duration: untrimmedDuration,
      mediaDuration: untrimmedMediaDuration,
      sourceVideoTimeRange: sourceVideoTimeRange,
      thumbnail: thumbnail,
      naturalSize: naturalSize,
      preferredTransform: preferredTransform,
      creationDate: resolvedDate ?? creationDate,
      location: resolvedLocation ?? location,
      filename: filename,
      nominalFrameRate: nominalFrameRate,
      isMuted: isMuted,
      playbackSpeed: playbackSpeed,
      scaledSegments: scaledSegments,
      manualTrimRange: manualTrimRange,
      highlightTrimRange: highlightTrimRange,
      suppressesHighlightTrim: suppressesHighlightTrim,
      isStaticPhoto: isStaticPhoto,
      kenBurnsAnchor: kenBurnsAnchor,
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
      duration: untrimmedDuration,
      mediaDuration: untrimmedMediaDuration,
      sourceVideoTimeRange: sourceVideoTimeRange,
      thumbnail: thumbnail,
      naturalSize: naturalSize,
      preferredTransform: preferredTransform,
      creationDate: creationDate,
      location: location,
      filename: filename,
      nominalFrameRate: nominalFrameRate,
      isMuted: muted,
      playbackSpeed: playbackSpeed,
      scaledSegments: scaledSegments,
      manualTrimRange: manualTrimRange,
      highlightTrimRange: highlightTrimRange,
      suppressesHighlightTrim: suppressesHighlightTrim,
      isStaticPhoto: isStaticPhoto,
      kenBurnsAnchor: kenBurnsAnchor,
      hasAttemptedSloMoEnrichment: hasAttemptedSloMoEnrichment
    )
  }

  /// Returns a copy of this clip with `playbackSpeed` updated while preserving identity, trims,
  /// and metadata. Static photos remain fixed at `.normal`.
  public func withPlaybackSpeed(_ speed: ClipSpeed) -> ClipItem {
    let resolvedSpeed: ClipSpeed
    if isStaticPhoto {
      resolvedSpeed = .normal
    } else {
      resolvedSpeed = speed
    }

    if resolvedSpeed == playbackSpeed {
      return self
    }

    return ClipItem(
      id: id,
      fileURL: fileURL,
      assetLocalIdentifier: assetLocalIdentifier,
      hasResolvedPhotoAsset: hasResolvedPhotoAsset,
      duration: untrimmedDuration,
      mediaDuration: untrimmedMediaDuration,
      sourceVideoTimeRange: sourceVideoTimeRange,
      thumbnail: thumbnail,
      naturalSize: naturalSize,
      preferredTransform: preferredTransform,
      creationDate: creationDate,
      location: location,
      filename: filename,
      nominalFrameRate: nominalFrameRate,
      isMuted: isMuted,
      playbackSpeed: resolvedSpeed,
      scaledSegments: scaledSegments,
      manualTrimRange: manualTrimRange,
      highlightTrimRange: highlightTrimRange,
      suppressesHighlightTrim: suppressesHighlightTrim,
      isStaticPhoto: isStaticPhoto,
      kenBurnsAnchor: kenBurnsAnchor,
      hasAttemptedSloMoEnrichment: hasAttemptedSloMoEnrichment
    )
  }

  /// Returns a copy of this clip with `manualTrimRange` applied non-destructively against the
  /// clip's untrimmed duration while preserving identity and metadata.
  public func withManualTrim(
    _ trimRange: ClipTrimRange?,
    allowsFullSpanOverride: Bool = false
  ) -> ClipItem {
    let nextSuppressesHighlightTrim: Bool
    let nextManualTrimRange: ClipTrimRange?
    if isStaticPhoto {
      nextSuppressesHighlightTrim = false
      nextManualTrimRange = nil
    } else if let trimRange {
      let partial = ClipTrimRange.normalized(
        start: trimRange.start,
        end: trimRange.end,
        untrimmedDuration: untrimmedDuration,
        allowsFullSpan: false
      )
      if let partial {
        nextSuppressesHighlightTrim = false
        nextManualTrimRange = partial
      } else {
        let fullSpan = ClipTrimRange.normalized(
          start: trimRange.start,
          end: trimRange.end,
          untrimmedDuration: untrimmedDuration,
          allowsFullSpan: true
        )
        if let fullSpan,
          allowsFullSpanOverride || highlightTrimRange != nil || suppressesHighlightTrim
        {
          nextSuppressesHighlightTrim = true
          nextManualTrimRange = fullSpan
        } else {
          nextSuppressesHighlightTrim = false
          nextManualTrimRange = nil
        }
      }
    } else {
      nextSuppressesHighlightTrim = false
      nextManualTrimRange = nil
    }

    return ClipItem(
      id: id,
      fileURL: fileURL,
      assetLocalIdentifier: assetLocalIdentifier,
      hasResolvedPhotoAsset: hasResolvedPhotoAsset,
      duration: untrimmedDuration,
      mediaDuration: untrimmedMediaDuration,
      sourceVideoTimeRange: sourceVideoTimeRange,
      thumbnail: thumbnail,
      naturalSize: naturalSize,
      preferredTransform: preferredTransform,
      creationDate: creationDate,
      location: location,
      filename: filename,
      nominalFrameRate: nominalFrameRate,
      isMuted: isMuted,
      playbackSpeed: playbackSpeed,
      scaledSegments: scaledSegments,
      manualTrimRange: nextManualTrimRange,
      highlightTrimRange: highlightTrimRange,
      suppressesHighlightTrim: nextSuppressesHighlightTrim,
      isStaticPhoto: isStaticPhoto,
      kenBurnsAnchor: kenBurnsAnchor,
      hasAttemptedSloMoEnrichment: hasAttemptedSloMoEnrichment
    )
  }

  /// Returns a copy of this clip with `highlightTrimRange` applied non-destructively against the
  /// clip's untrimmed duration while preserving identity, metadata, and any manual trim.
  public func withHighlightTrim(_ trimRange: ClipTrimRange?) -> ClipItem {
    ClipItem(
      id: id,
      fileURL: fileURL,
      assetLocalIdentifier: assetLocalIdentifier,
      hasResolvedPhotoAsset: hasResolvedPhotoAsset,
      duration: untrimmedDuration,
      mediaDuration: untrimmedMediaDuration,
      sourceVideoTimeRange: sourceVideoTimeRange,
      thumbnail: thumbnail,
      naturalSize: naturalSize,
      preferredTransform: preferredTransform,
      creationDate: creationDate,
      location: location,
      filename: filename,
      nominalFrameRate: nominalFrameRate,
      isMuted: isMuted,
      playbackSpeed: playbackSpeed,
      scaledSegments: scaledSegments,
      manualTrimRange: manualTrimRange,
      highlightTrimRange: trimRange,
      suppressesHighlightTrim: suppressesHighlightTrim,
      isStaticPhoto: isStaticPhoto,
      kenBurnsAnchor: kenBurnsAnchor,
      hasAttemptedSloMoEnrichment: hasAttemptedSloMoEnrichment
    )
  }

  /// Returns a copy of this clip with both automatic `highlightTrimRange` and explicit full-span
  /// Highlight suppression cleared while preserving any boundary-cutting manual trim.
  public func clearingHighlightTrimAndSuppression() -> ClipItem {
    let retainedManualTrim: ClipTrimRange?
    if isManuallyTrimmed {
      retainedManualTrim = manualTrimRange
    } else {
      retainedManualTrim = nil
    }

    return ClipItem(
      id: id,
      fileURL: fileURL,
      assetLocalIdentifier: assetLocalIdentifier,
      hasResolvedPhotoAsset: hasResolvedPhotoAsset,
      duration: untrimmedDuration,
      mediaDuration: untrimmedMediaDuration,
      sourceVideoTimeRange: sourceVideoTimeRange,
      thumbnail: thumbnail,
      naturalSize: naturalSize,
      preferredTransform: preferredTransform,
      creationDate: creationDate,
      location: location,
      filename: filename,
      nominalFrameRate: nominalFrameRate,
      isMuted: isMuted,
      playbackSpeed: playbackSpeed,
      scaledSegments: scaledSegments,
      manualTrimRange: retainedManualTrim,
      highlightTrimRange: nil,
      suppressesHighlightTrim: false,
      isStaticPhoto: isStaticPhoto,
      kenBurnsAnchor: kenBurnsAnchor,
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

    let resolvedManualTrim: ClipTrimRange?
    if let existingTrim = manualTrimRange {
      if !hasTimeScaling {
        let mappedStart = TimeScaledSegment.targetOffset(
          forSourceOffset: existingTrim.start,
          in: clamped
        )
        let mappedEnd = TimeScaledSegment.targetOffset(
          forSourceOffset: existingTrim.end,
          in: clamped
        )
        resolvedManualTrim = ClipTrimRange.normalized(
          start: mappedStart,
          end: mappedEnd,
          untrimmedDuration: totalTarget.seconds,
          allowsFullSpan: suppressesHighlightTrim
        )
      } else {
        resolvedManualTrim = existingTrim
      }
    } else if suppressesHighlightTrim {
      resolvedManualTrim = ClipTrimRange.normalized(
        start: 0,
        end: totalTarget.seconds,
        untrimmedDuration: totalTarget.seconds,
        allowsFullSpan: true
      )
    } else {
      resolvedManualTrim = nil
    }

    let resolvedHighlightTrim: ClipTrimRange?
    if scaledSegments == clamped {
      resolvedHighlightTrim = highlightTrimRange
    } else {
      resolvedHighlightTrim = nil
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
      playbackSpeed: playbackSpeed,
      scaledSegments: clamped,
      manualTrimRange: resolvedManualTrim,
      highlightTrimRange: resolvedHighlightTrim,
      suppressesHighlightTrim: suppressesHighlightTrim,
      isStaticPhoto: isStaticPhoto,
      kenBurnsAnchor: kenBurnsAnchor,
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
      duration: untrimmedDuration,
      mediaDuration: untrimmedMediaDuration,
      sourceVideoTimeRange: sourceVideoTimeRange,
      thumbnail: thumbnail,
      naturalSize: naturalSize,
      preferredTransform: preferredTransform,
      creationDate: creationDate,
      location: location,
      filename: filename,
      nominalFrameRate: nominalFrameRate,
      isMuted: isMuted,
      playbackSpeed: playbackSpeed,
      scaledSegments: scaledSegments,
      manualTrimRange: manualTrimRange,
      highlightTrimRange: highlightTrimRange,
      suppressesHighlightTrim: suppressesHighlightTrim,
      isStaticPhoto: isStaticPhoto,
      kenBurnsAnchor: kenBurnsAnchor,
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

  /// Formats a duration with tenths of a second precision (e.g. `0:02.4`, `1:02:15.4`).
  public static func formatTenths(_ seconds: TimeInterval) -> String {
    guard seconds.isFinite, seconds >= 0 else {
      return "0:00.0"
    }

    let totalTenths = Int((seconds * 10.0).rounded())
    let tenths = totalTenths % 10
    let totalSeconds = totalTenths / 10
    let hours = totalSeconds / 3600
    let minutes = (totalSeconds % 3600) / 60
    let remainingSeconds = totalSeconds % 60

    if hours > 0 {
      return String(format: "%d:%02d:%02d.%d", hours, minutes, remainingSeconds, tenths)
    } else {
      return String(format: "%d:%02d.%d", minutes, remainingSeconds, tenths)
    }
  }
}
