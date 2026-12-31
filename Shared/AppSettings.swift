import AppRating
import Combine
import CoreMedia
import Foundation

/// Common interface for enumerable host-app picker options.
public nonisolated protocol SettingOption: CaseIterable, Identifiable, Hashable, Sendable {
  var displayName: String { get }
}

/// Transition styles available between merged video clips.
public nonisolated enum TransitionStyle: String, SettingOption, Codable {
  case none
  case crossDissolve
  case dipToBlack
  case slide

  public var id: String { rawValue }

  public var displayName: String {
    switch self {
    case .none:
      "None"
    case .crossDissolve:
      "Cross Dissolve"
    case .dipToBlack:
      "Dip to Black"
    case .slide:
      "Slide"
    }
  }
}

/// Initial ordering applied to loaded clips before any manual drag reordering.
public nonisolated enum ClipOrder: String, SettingOption, Codable {
  case selectionOrder
  case chronological

  public var id: String { rawValue }

  public var displayName: String {
    switch self {
    case .selectionOrder:
      "Selection Order"
    case .chronological:
      "Chronological"
    }
  }

  /// Returns `clips` ordered according to this preference.
  /// Chronological ordering sorts timestamped clips from oldest to newest (breaking ties by
  /// original selection position) and places any untimestamped clips afterward in their relative
  /// selection order.
  public func sorted(_ clips: [ClipItem]) -> [ClipItem] {
    guard self == .chronological, clips.count >= 2 else {
      return clips
    }

    let indexedClips = Array(clips.enumerated())
    let sortedIndexed = indexedClips.sorted { lhs, rhs in
      switch (lhs.element.creationDate, rhs.element.creationDate) {
      case (let lhsDate?, let rhsDate?):
        if lhsDate != rhsDate {
          return lhsDate < rhsDate
        } else {
          return lhs.offset < rhs.offset
        }

      case (_?, nil):
        return true

      case (nil, _?):
        return false

      case (nil, nil):
        return lhs.offset < rhs.offset
      }
    }

    return sortedIndexed.map(\.element)
  }
}

/// Target per-clip highlight duration for on-device Smart Highlight Mode.
public nonisolated enum HighlightMode: Int, SettingOption, Codable {
  case off = 0
  case threeSeconds = 3
  case fiveSeconds = 5
  case tenSeconds = 10

  public var id: Int { rawValue }

  public var isEnabled: Bool {
    if self == .off {
      return false
    } else {
      return true
    }
  }

  public var targetDurationSeconds: TimeInterval? {
    if self == .off {
      return nil
    } else {
      return TimeInterval(rawValue)
    }
  }

  /// Returns the natural `1×` source window duration needed so the highlight plays for the full
  /// configured output duration at `speed`.
  public func sourceTargetDuration(for speed: ClipSpeed) -> TimeInterval? {
    guard let baseTarget = targetDurationSeconds else {
      return nil
    }

    return baseTarget * speed.multiplier
  }

  public var displayName: String {
    switch self {
    case .off:
      "Off"
    case .threeSeconds:
      "3 seconds"
    case .fiveSeconds:
      "5 seconds"
    case .tenSeconds:
      "10 seconds"
    }
  }

  public var shortLabel: String {
    switch self {
    case .off:
      "Off"
    case .threeSeconds:
      "3s"
    case .fiveSeconds:
      "5s"
    case .tenSeconds:
      "10s"
    }
  }
}

/// Fixed duration intervals for optional uniform video length trimming.
public nonisolated enum TrimInterval: Int, SettingOption, Codable {
  case fiveSeconds = 5
  case fifteenSeconds = 15
  case thirtySeconds = 30

  public var id: Int { rawValue }

  public var seconds: TimeInterval {
    TimeInterval(rawValue)
  }

  public var displayName: String {
    switch self {
    case .fiveSeconds:
      "5 seconds"
    case .fifteenSeconds:
      "15 seconds"
    case .thirtySeconds:
      "30 seconds"
    }
  }

  public var markLabel: String {
    switch self {
    case .fiveSeconds:
      "5-second"
    case .fifteenSeconds:
      "15-second"
    case .thirtySeconds:
      "30-second"
    }
  }
}

/// Describes how a single shared clip will be trimmed to the configured auto-trim interval.
public nonisolated struct SingleClipTrimPlan: Sendable, Equatable {
  public let originalDuration: TimeInterval
  public let targetDuration: TimeInterval
  public let interval: TrimInterval

  /// Exact duration in seconds that will be trimmed from the end of the clip.
  public var trimmedDuration: TimeInterval {
    max(0, originalDuration - targetDuration)
  }

  /// Human-readable trimmed duration (e.g. `0:12` or `< 0:01`).
  public var formattedTrimmedDuration: String {
    DurationFormatter.formatTrimmed(trimmedDuration)
  }

  public var warningTitle: String {
    "Single Clip Trim"
  }

  /// User-facing warning explaining how much extra footage past the configured interval
  /// will be trimmed off when saving a single clip.
  public var warningMessage: String {
    let formattedOriginal = DurationFormatter.format(originalDuration)
    let formattedTarget = DurationFormatter.format(targetDuration)

    if formattedOriginal == formattedTarget {
      return
        "Only 1 clip is selected. Montage will trim off \(formattedTrimmedDuration) of extra footage past the last \(interval.markLabel) interval to \(formattedTarget)."
    } else {
      return
        "Only 1 clip is selected. Montage will trim off \(formattedTrimmedDuration) of extra footage past the last \(interval.markLabel) interval, shortening this clip from \(formattedOriginal) to \(formattedTarget)."
    }
  }
}

/// Start and end timestamps for a single clip within a merged timeline before auto-trimming.
public nonisolated struct ClipTimelineSpan: Sendable, Equatable {
  public let index: Int
  public let start: TimeInterval
  public let end: TimeInterval

  public var duration: TimeInterval {
    max(0, end - start)
  }
}

/// Built-in procedural royalty-free ambient music moods.
public nonisolated enum BuiltInMusicMood: String, SettingOption, Codable {
  case warmAcoustic = "warm_acoustic"
  case sunnyUpbeat = "sunny_upbeat"
  case gentlePiano = "gentle_piano"
  case calmAmbient = "calm_ambient"

  public var id: String { rawValue }

  public var displayName: String {
    switch self {
    case .warmAcoustic:
      "Warm Acoustic"
    case .sunnyUpbeat:
      "Sunny Upbeat"
    case .gentlePiano:
      "Gentle Piano"
    case .calmAmbient:
      "Calm Ambient"
    }
  }
}

/// Per-merge background music bed selection.
public nonisolated enum BackgroundMusicSelection: Sendable, Equatable {
  case none
  case builtIn(BuiltInMusicMood)
  case customFile(url: URL, displayName: String)

  public var isEnabled: Bool {
    if case .none = self {
      return false
    } else {
      return true
    }
  }

  public var displayName: String {
    switch self {
    case .none:
      "None"
    case .builtIn(let mood):
      mood.displayName
    case .customFile(_, let name):
      name
    }
  }
}

/// Immutable, Sendable snapshot of merge preferences for off-main-actor video processing.
public nonisolated struct MergeConfiguration: Sendable, Equatable {
  /// Fixed duration in seconds used for all animated transitions between clips.
  public static let transitionDuration: TimeInterval = 0.5

  /// Minimum excess duration in seconds required before auto-trim cuts trailing footage.
  public static let autoTrimTolerance: TimeInterval = 0.01

  /// Standard 600 Hz composition timescale evenly divisible by 24, 25, 30, 50, and 60 fps.
  public static let compositionTimescale: CMTimeScale = 600

  public let defaultClipOrder: ClipOrder
  public let transitionStyle: TransitionStyle
  public let deleteSourceClipsAfterMerge: Bool
  public let autoTrimEnabled: Bool
  public let autoTrimInterval: TrimInterval
  public let blurredBackgroundFillEnabled: Bool
  public let dateAndLocationStampsEnabled: Bool
  public let highlightMode: HighlightMode
  public let backgroundMusic: BackgroundMusicSelection

  public init(
    defaultClipOrder: ClipOrder = .selectionOrder,
    transitionStyle: TransitionStyle = .none,
    deleteSourceClipsAfterMerge: Bool = false,
    autoTrimEnabled: Bool = false,
    autoTrimInterval: TrimInterval = .thirtySeconds,
    blurredBackgroundFillEnabled: Bool = true,
    dateAndLocationStampsEnabled: Bool = false,
    highlightMode: HighlightMode = .off,
    backgroundMusic: BackgroundMusicSelection = .none
  ) {
    self.defaultClipOrder = defaultClipOrder
    self.transitionStyle = transitionStyle
    self.deleteSourceClipsAfterMerge = deleteSourceClipsAfterMerge
    self.autoTrimEnabled = autoTrimEnabled
    self.autoTrimInterval = autoTrimInterval
    self.blurredBackgroundFillEnabled = blurredBackgroundFillEnabled
    self.dateAndLocationStampsEnabled = dateAndLocationStampsEnabled
    self.highlightMode = highlightMode
    self.backgroundMusic = backgroundMusic
  }

  /// Computes the effective overlap duration for a boundary between two adjacent clips,
  /// guarding against transitions longer than half of either clip's duration.
  public func effectiveTransitionDuration(
    between firstDuration: TimeInterval,
    and secondDuration: TimeInterval
  ) -> TimeInterval {
    guard transitionStyle != .none else {
      return 0
    }

    let maxAllowed = min(firstDuration, secondDuration) * 0.45
    return max(0, min(Self.transitionDuration, maxAllowed))
  }

  /// Returns the floored auto-trim target duration when auto-trim is enabled and
  /// `duration` reaches at least one completed interval (within `autoTrimTolerance`),
  /// or `nil` otherwise.
  public func trimmedDuration(for duration: TimeInterval) -> TimeInterval? {
    guard autoTrimEnabled else {
      return nil
    }

    let interval = autoTrimInterval.seconds
    guard interval > 0 else {
      return nil
    }

    let completedIntervals = floor((duration + Self.autoTrimTolerance) / interval)
    guard completedIntervals >= 1 else {
      return nil
    }

    return min(duration, completedIntervals * interval)
  }

  /// Returns a single-clip trim plan when auto-trim is enabled and a single clip has
  /// excess footage past a completed trim interval, or `nil` otherwise.
  public func singleClipTrimPlan(for duration: TimeInterval) -> SingleClipTrimPlan? {
    guard
      let targetDuration = trimmedDuration(for: duration),
      targetDuration > 0,
      targetDuration < duration - Self.autoTrimTolerance
    else {
      return nil
    }

    return SingleClipTrimPlan(
      originalDuration: duration,
      targetDuration: targetDuration,
      interval: autoTrimInterval
    )
  }

  /// Returns `true` when the provided clip durations can be processed: either 2 or more clips
  /// to merge, or 1 clip eligible for auto-trimming.
  public func canProcess(clipDurations: [TimeInterval]) -> Bool {
    if clipDurations.count >= 2 {
      return true
    }

    if clipDurations.count == 1, singleClipTrimPlan(for: clipDurations[0]) != nil {
      return true
    } else {
      return false
    }
  }

  /// Returns `true` when the provided clips can be processed: 2 or more clips to merge, or
  /// 1 clip eligible for Auto-Trim, carrying a boundary-cutting manual or highlight trim,
  /// or sped up.
  public func canProcess(clips: [ClipItem]) -> Bool {
    if clips.count >= 2 {
      return true
    }

    if clips.count == 1 {
      if clips[0].isManuallyTrimmed || clips[0].isHighlightTrimmed || clips[0].isSpedUp {
        return true
      }

      if singleClipTrimPlan(for: clips[0].duration) != nil {
        return true
      }
    }

    return false
  }

  /// Returns a copy of this configuration with `autoTrimEnabled` overridden while preserving
  /// all other preferences.
  public func withAutoTrimEnabled(_ enabled: Bool) -> MergeConfiguration {
    MergeConfiguration(
      defaultClipOrder: defaultClipOrder,
      transitionStyle: transitionStyle,
      deleteSourceClipsAfterMerge: deleteSourceClipsAfterMerge,
      autoTrimEnabled: enabled,
      autoTrimInterval: autoTrimInterval,
      blurredBackgroundFillEnabled: blurredBackgroundFillEnabled,
      dateAndLocationStampsEnabled: dateAndLocationStampsEnabled,
      highlightMode: highlightMode,
      backgroundMusic: backgroundMusic
    )
  }

  /// Returns a copy of this configuration with `dateAndLocationStampsEnabled` overridden while
  /// preserving all other preferences.
  public func withDateAndLocationStampsEnabled(_ enabled: Bool) -> MergeConfiguration {
    MergeConfiguration(
      defaultClipOrder: defaultClipOrder,
      transitionStyle: transitionStyle,
      deleteSourceClipsAfterMerge: deleteSourceClipsAfterMerge,
      autoTrimEnabled: autoTrimEnabled,
      autoTrimInterval: autoTrimInterval,
      blurredBackgroundFillEnabled: blurredBackgroundFillEnabled,
      dateAndLocationStampsEnabled: enabled,
      highlightMode: highlightMode,
      backgroundMusic: backgroundMusic
    )
  }

  /// Returns a copy of this configuration with `highlightMode` overridden while preserving
  /// all other preferences.
  public func withHighlightMode(_ mode: HighlightMode) -> MergeConfiguration {
    MergeConfiguration(
      defaultClipOrder: defaultClipOrder,
      transitionStyle: transitionStyle,
      deleteSourceClipsAfterMerge: deleteSourceClipsAfterMerge,
      autoTrimEnabled: autoTrimEnabled,
      autoTrimInterval: autoTrimInterval,
      blurredBackgroundFillEnabled: blurredBackgroundFillEnabled,
      dateAndLocationStampsEnabled: dateAndLocationStampsEnabled,
      highlightMode: mode,
      backgroundMusic: backgroundMusic
    )
  }

  /// Returns a copy of this configuration with `backgroundMusic` overridden while preserving
  /// all other preferences.
  public func withBackgroundMusic(_ selection: BackgroundMusicSelection) -> MergeConfiguration {
    MergeConfiguration(
      defaultClipOrder: defaultClipOrder,
      transitionStyle: transitionStyle,
      deleteSourceClipsAfterMerge: deleteSourceClipsAfterMerge,
      autoTrimEnabled: autoTrimEnabled,
      autoTrimInterval: autoTrimInterval,
      blurredBackgroundFillEnabled: blurredBackgroundFillEnabled,
      dateAndLocationStampsEnabled: dateAndLocationStampsEnabled,
      highlightMode: highlightMode,
      backgroundMusic: selection
    )
  }

  /// Computes contiguous timeline start/end spans for each clip after accounting for transition
  /// overlaps, along with the pre-trim total duration.
  public func timelineSpans(
    for clipDurations: [TimeInterval]
  ) -> (spans: [ClipTimelineSpan], fullDuration: TimeInterval) {
    guard !clipDurations.isEmpty else {
      return ([], 0)
    }

    var spans: [ClipTimelineSpan] = []
    spans.reserveCapacity(clipDurations.count)
    var cursor: TimeInterval = 0

    for (index, rawDuration) in clipDurations.enumerated() {
      let clipDuration = max(0, rawDuration)
      if index > 0 {
        cursor -= effectiveTransitionDuration(
          between: max(0, clipDurations[index - 1]),
          and: clipDuration
        )
        cursor = max(0, cursor)
      }

      let start = cursor
      let end = start + clipDuration
      spans.append(ClipTimelineSpan(index: index, start: start, end: end))
      cursor = end
    }

    return (spans, max(0, cursor))
  }

  /// Estimates the final output video duration given an ordered list of clip durations.
  public func estimatedOutputDuration(for clipDurations: [TimeInterval]) -> TimeInterval {
    let (_, fullDuration) = timelineSpans(for: clipDurations)
    if let trimmed = trimmedDuration(for: fullDuration) {
      return trimmed
    }

    return fullDuration
  }

  /// Computes contiguous timeline start/end spans from exact `CMTime` clip durations, applying
  /// the same 600 Hz `.roundTowardZero` transition quantization as `VideoMergeEngine`.
  public func timelineSpans(
    forMediaDurations mediaDurations: [CMTime]
  ) -> (spans: [ClipTimelineSpan], fullDuration: TimeInterval) {
    guard !mediaDurations.isEmpty else {
      return ([], 0)
    }

    if transitionStyle == .none || mediaDurations.count == 1 {
      return timelineSpans(for: mediaDurations.map { max(0, $0.seconds) })
    }

    var quantizedDurations: [CMTime] = []
    quantizedDurations.reserveCapacity(mediaDurations.count)
    for rawDuration in mediaDurations {
      if rawDuration.isValid, rawDuration.isNumeric, CMTimeCompare(rawDuration, .zero) > 0 {
        let quantized = CMTimeConvertScale(
          rawDuration,
          timescale: Self.compositionTimescale,
          method: .roundTowardZero
        )
        quantizedDurations.append(quantized)
      } else {
        quantizedDurations.append(CMTime(value: 0, timescale: Self.compositionTimescale))
      }
    }

    var spans: [ClipTimelineSpan] = []
    spans.reserveCapacity(quantizedDurations.count)
    var previousEnd = CMTime(value: 0, timescale: Self.compositionTimescale)

    for (index, clipDuration) in quantizedDurations.enumerated() {
      let start: CMTime
      if index == 0 {
        start = CMTime(value: 0, timescale: Self.compositionTimescale)
      } else {
        let overlapSeconds = effectiveTransitionDuration(
          between: max(0, quantizedDurations[index - 1].seconds),
          and: max(0, clipDuration.seconds)
        )
        let overlapTime = CMTime(
          seconds: overlapSeconds,
          preferredTimescale: Self.compositionTimescale
        )
        let candidateStart = CMTimeSubtract(previousEnd, overlapTime)
        start = CMTimeMaximum(
          CMTime(value: 0, timescale: Self.compositionTimescale),
          candidateStart
        )
      }

      let end = CMTimeAdd(start, clipDuration)
      spans.append(
        ClipTimelineSpan(
          index: index,
          start: max(0, start.seconds),
          end: max(0, end.seconds)
        )
      )
      previousEnd = end
    }

    return (spans, max(0, previousEnd.seconds))
  }

  /// Estimates the final output video duration from exact `CMTime` clip durations.
  public func estimatedOutputDuration(forMediaDurations mediaDurations: [CMTime]) -> TimeInterval {
    let (_, fullDuration) = timelineSpans(forMediaDurations: mediaDurations)
    if let trimmed = trimmedDuration(for: fullDuration) {
      return trimmed
    }

    return fullDuration
  }
}

/// Shared observable preferences synchronized between the host app and Share Extension
/// via the shared App Group UserDefaults suite.
@MainActor
public final class AppSettings: ObservableObject {
  /// App Group identifier matching both targets' entitlements.
  public nonisolated static let appGroupIdentifier = "group.com.sareshwala.faraaz.montage"

  /// Minimum completed merges or single-clip trims required before showing the rating card.
  public nonisolated static let requiredMergesForRatingPrompt = 3

  /// Indicates whether the current process is running inside Xcode SwiftUI Previews.
  public nonisolated static var isRunningInPreviews: Bool {
    return ProcessInfo.processInfo.environment["XCODE_RUNNING_FOR_PREVIEWS"] == "1"
  }

  /// Indicates whether the current process is hosted inside an XCTest or Swift Testing runner.
  public nonisolated static var isRunningInTests: Bool {
    let environment = ProcessInfo.processInfo.environment
    if environment["XCTestConfigurationFilePath"] != nil || environment["XCTestBundlePath"] != nil {
      return true
    } else {
      return false
    }
  }

  /// Shared container directory for temporary exports, falling back to temporaryDirectory.
  public nonisolated static var sharedContainerURL: URL {
    FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroupIdentifier)
      ?? FileManager.default.temporaryDirectory
  }

  private nonisolated enum Keys {
    static let defaultClipOrder = "defaultClipOrder"
    static let transitionStyle = "transitionStyle"
    static let deleteSourceClipsAfterMerge = "deleteSourceClipsAfterMerge"
    static let autoTrimEnabled = "autoTrimEnabled"
    static let autoTrimInterval = "autoTrimInterval"
    static let blurredBackgroundFillEnabled = "blurredBackgroundFillEnabled"
    static let dateAndLocationStampsEnabled = "dateAndLocationStampsEnabled"
    static let highlightMode = "highlightMode"
    static let savedPresets = "savedPresets"
  }

  private let defaults: UserDefaults
  private let ratingPromptStore: RatingPromptStore
  let presetAudioStore: any PresetAudioStoring

  /// Persistent App Group directory where custom preset audio tracks live.
  public var presetAudioDirectoryURL: URL {
    return presetAudioStore.directoryURL
  }

  @Published public var defaultClipOrder: ClipOrder {
    didSet {
      defaults.set(defaultClipOrder.rawValue, forKey: Keys.defaultClipOrder)
    }
  }

  @Published public var transitionStyle: TransitionStyle {
    didSet {
      defaults.set(transitionStyle.rawValue, forKey: Keys.transitionStyle)
    }
  }

  @Published public var deleteSourceClipsAfterMerge: Bool {
    didSet {
      defaults.set(deleteSourceClipsAfterMerge, forKey: Keys.deleteSourceClipsAfterMerge)
    }
  }

  @Published public var autoTrimEnabled: Bool {
    didSet {
      defaults.set(autoTrimEnabled, forKey: Keys.autoTrimEnabled)
    }
  }

  @Published public var autoTrimInterval: TrimInterval {
    didSet {
      defaults.set(autoTrimInterval.rawValue, forKey: Keys.autoTrimInterval)
    }
  }

  @Published public var blurredBackgroundFillEnabled: Bool {
    didSet {
      defaults.set(blurredBackgroundFillEnabled, forKey: Keys.blurredBackgroundFillEnabled)
    }
  }

  @Published public var dateAndLocationStampsEnabled: Bool {
    didSet {
      defaults.set(dateAndLocationStampsEnabled, forKey: Keys.dateAndLocationStampsEnabled)
    }
  }

  @Published public var highlightMode: HighlightMode {
    didSet {
      defaults.set(highlightMode.rawValue, forKey: Keys.highlightMode)
    }
  }

  @Published public private(set) var savedPresets: [MergePreset]
  @Published public private(set) var completedMergeCount: Int
  @Published public private(set) var isRatingPromptDismissed: Bool

  /// Whether the user has completed enough merges to see the inline App Store rating card
  /// and has not permanently dismissed or acted on it.
  public var shouldShowRatingPrompt: Bool {
    if isRatingPromptDismissed {
      return false
    }

    return completedMergeCount >= Self.requiredMergesForRatingPrompt
  }

  private struct StoredValues {
    let defaultClipOrder: ClipOrder
    let transitionStyle: TransitionStyle
    let deleteSourceClipsAfterMerge: Bool
    let autoTrimEnabled: Bool
    let autoTrimInterval: TrimInterval
    let blurredBackgroundFillEnabled: Bool
    let dateAndLocationStampsEnabled: Bool
    let highlightMode: HighlightMode
    let savedPresets: [MergePreset]
  }

  private static func loadStoredValues(from defaults: UserDefaults) -> StoredValues {
    let defaultClipOrder =
      defaults.string(forKey: Keys.defaultClipOrder).flatMap(ClipOrder.init(rawValue:))
      ?? .selectionOrder

    let transitionStyle =
      defaults.string(forKey: Keys.transitionStyle).flatMap(TransitionStyle.init(rawValue:))
      ?? .none

    let deleteSourceClipsAfterMerge = defaults.bool(forKey: Keys.deleteSourceClipsAfterMerge)
    let autoTrimEnabled = defaults.bool(forKey: Keys.autoTrimEnabled)
    let autoTrimInterval =
      TrimInterval(rawValue: defaults.integer(forKey: Keys.autoTrimInterval)) ?? .thirtySeconds

    let blurredBackgroundFillEnabled: Bool
    if let storedBool = defaults.object(forKey: Keys.blurredBackgroundFillEnabled) as? Bool {
      blurredBackgroundFillEnabled = storedBool
    } else {
      blurredBackgroundFillEnabled = true
    }

    let dateAndLocationStampsEnabled = defaults.bool(forKey: Keys.dateAndLocationStampsEnabled)
    let highlightMode =
      HighlightMode(rawValue: defaults.integer(forKey: Keys.highlightMode)) ?? .off
    let savedPresets: [MergePreset]
    if let presetData = defaults.data(forKey: Keys.savedPresets),
      let decoded = try? JSONDecoder().decode([MergePreset].self, from: presetData)
    {
      savedPresets = decoded
    } else {
      savedPresets = []
    }

    return StoredValues(
      defaultClipOrder: defaultClipOrder,
      transitionStyle: transitionStyle,
      deleteSourceClipsAfterMerge: deleteSourceClipsAfterMerge,
      autoTrimEnabled: autoTrimEnabled,
      autoTrimInterval: autoTrimInterval,
      blurredBackgroundFillEnabled: blurredBackgroundFillEnabled,
      dateAndLocationStampsEnabled: dateAndLocationStampsEnabled,
      highlightMode: highlightMode,
      savedPresets: savedPresets
    )
  }

  public init(
    defaults: UserDefaults? = nil,
    presetAudioStore: (any PresetAudioStoring)? = nil
  ) {
    let suite: UserDefaults
    if let defaults {
      suite = defaults
    } else if Self.isRunningInPreviews {
      suite = .standard
    } else {
      suite = UserDefaults(suiteName: Self.appGroupIdentifier) ?? .standard
    }

    self.defaults = suite
    self.presetAudioStore = presetAudioStore ?? PresetAudioStore.shared
    let ratingStore = RatingPromptStore(
      userDefaults: suite,
      minimumEventCount: Self.requiredMergesForRatingPrompt
    )
    self.ratingPromptStore = ratingStore

    let stored = Self.loadStoredValues(from: suite)
    self.defaultClipOrder = stored.defaultClipOrder
    self.transitionStyle = stored.transitionStyle
    self.deleteSourceClipsAfterMerge = stored.deleteSourceClipsAfterMerge
    self.autoTrimEnabled = stored.autoTrimEnabled
    self.autoTrimInterval = stored.autoTrimInterval
    self.blurredBackgroundFillEnabled = stored.blurredBackgroundFillEnabled
    self.dateAndLocationStampsEnabled = stored.dateAndLocationStampsEnabled
    self.highlightMode = stored.highlightMode
    self.savedPresets = stored.savedPresets
    self.completedMergeCount = ratingStore.eventCount
    self.isRatingPromptDismissed = ratingStore.isDismissed
  }

  /// Re-reads all values from the shared App Group UserDefaults store.
  public func reload() {
    let stored = Self.loadStoredValues(from: defaults)
    if defaultClipOrder != stored.defaultClipOrder {
      defaultClipOrder = stored.defaultClipOrder
    }

    if transitionStyle != stored.transitionStyle {
      transitionStyle = stored.transitionStyle
    }

    if deleteSourceClipsAfterMerge != stored.deleteSourceClipsAfterMerge {
      deleteSourceClipsAfterMerge = stored.deleteSourceClipsAfterMerge
    }

    if autoTrimEnabled != stored.autoTrimEnabled {
      autoTrimEnabled = stored.autoTrimEnabled
    }

    if autoTrimInterval != stored.autoTrimInterval {
      autoTrimInterval = stored.autoTrimInterval
    }

    if blurredBackgroundFillEnabled != stored.blurredBackgroundFillEnabled {
      blurredBackgroundFillEnabled = stored.blurredBackgroundFillEnabled
    }

    if dateAndLocationStampsEnabled != stored.dateAndLocationStampsEnabled {
      dateAndLocationStampsEnabled = stored.dateAndLocationStampsEnabled
    }

    if highlightMode != stored.highlightMode {
      highlightMode = stored.highlightMode
    }

    if savedPresets != stored.savedPresets {
      savedPresets = stored.savedPresets
    }

    let latestMergeCount = ratingPromptStore.eventCount
    if completedMergeCount != latestMergeCount {
      completedMergeCount = latestMergeCount
    }

    let latestDismissed = ratingPromptStore.isDismissed
    if isRatingPromptDismissed != latestDismissed {
      isRatingPromptDismissed = latestDismissed
    }
  }

  /// Saves a new preset or updates an existing preset with matching `id`, persisting JSON to
  /// App Group UserDefaults and pruning any unreferenced custom preset audio files.
  @discardableResult
  public func savePreset(_ preset: MergePreset) -> Bool {
    let sanitizedName = MergePreset.sanitizedName(preset.name)
    guard !sanitizedName.isEmpty else {
      return false
    }

    var normalized = preset
    normalized.name = sanitizedName

    var updated = savedPresets
    if let existingIndex = updated.firstIndex(where: { $0.id == normalized.id }) {
      updated[existingIndex] = normalized
    } else {
      updated.append(normalized)
    }

    savedPresets = updated
    persistSavedPresets()
    pruneUnreferencedPresetAudio()
    return true
  }

  /// Deletes the saved preset with matching `id` and prunes any unreferenced custom preset audio.
  public func deletePreset(withID id: UUID) {
    let updated = savedPresets.filter { preset in
      if preset.id == id {
        return false
      } else {
        return true
      }
    }
    guard updated.count != savedPresets.count else {
      return
    }

    savedPresets = updated
    persistSavedPresets()
    pruneUnreferencedPresetAudio()
  }

  /// Deletes saved presets at `offsets` and prunes any unreferenced custom preset audio.
  public func deletePresets(at offsets: IndexSet) {
    var updated = savedPresets
    for index in offsets.sorted(by: >) {
      if updated.indices.contains(index) {
        updated.remove(at: index)
      }
    }

    guard updated.count != savedPresets.count else {
      return
    }

    savedPresets = updated
    persistSavedPresets()
    pruneUnreferencedPresetAudio()
  }

  private func persistSavedPresets() {
    if let data = try? JSONEncoder().encode(savedPresets) {
      defaults.set(data, forKey: Keys.savedPresets)
    }
  }

  /// Prunes any files in `MontagePresetAudio/` not referenced by `savedPresets`.
  public func pruneUnreferencedPresetAudio() {
    var referenced: Set<String> = []
    for preset in savedPresets {
      if let filename = preset.backgroundMusic.customRelativeFilename {
        referenced.insert(filename)
      }
    }

    presetAudioStore.pruneUnreferencedFiles(referencedFilenames: referenced)
  }

  /// Prunes unreferenced files from the shared App Group `PresetAudioStore` off the main actor
  /// during app launch cleanup.
  public nonisolated static func pruneUnreferencedSharedPresetAudio() {
    let suite = UserDefaults(suiteName: appGroupIdentifier) ?? .standard
    var referenced: Set<String> = []
    if let presetData = suite.data(forKey: Keys.savedPresets),
      let decoded = try? JSONDecoder().decode([MergePreset].self, from: presetData)
    {
      for preset in decoded {
        if let filename = preset.backgroundMusic.customRelativeFilename {
          referenced.insert(filename)
        }
      }
    }

    PresetAudioStore.shared.pruneUnreferencedFiles(referencedFilenames: referenced)
  }

  /// Increments the persisted completed-merge count in the shared App Group store.
  @discardableResult
  public func recordCompletedMerge() -> Int {
    let updatedCount = ratingPromptStore.recordCompletedEvent()
    if completedMergeCount != updatedCount {
      completedMergeCount = updatedCount
    }

    return updatedCount
  }

  /// Permanently marks the inline App Store rating prompt as dismissed.
  public func dismissRatingPrompt() {
    ratingPromptStore.markDismissed()
    if !isRatingPromptDismissed {
      isRatingPromptDismissed = true
    }
  }

  /// Captures an immutable, Sendable configuration snapshot for the video merge engine.
  public func makeConfiguration() -> MergeConfiguration {
    MergeConfiguration(
      defaultClipOrder: defaultClipOrder,
      transitionStyle: transitionStyle,
      deleteSourceClipsAfterMerge: deleteSourceClipsAfterMerge,
      autoTrimEnabled: autoTrimEnabled,
      autoTrimInterval: autoTrimInterval,
      blurredBackgroundFillEnabled: blurredBackgroundFillEnabled,
      dateAndLocationStampsEnabled: dateAndLocationStampsEnabled,
      highlightMode: highlightMode
    )
  }
}
