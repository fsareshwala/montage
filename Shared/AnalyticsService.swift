import BackgroundTasks
import Foundation
import Photos

/// Export preset tier that succeeded during `VideoMergeEngine` composition export.
public nonisolated enum ExportPresetKind: String, Sendable, Codable, Equatable, CaseIterable {
  case passthrough = "passthrough"
  case highestQuality = "highest_quality"
  case hd1080p = "1080p"
}

// MARK: - Analytics Value Formatting Extensions

extension ClipOrder {
  /// Snake-case identifier sent in Google Analytics parameters and user properties.
  public nonisolated var analyticsValue: String {
    switch self {
    case .selectionOrder:
      return "selection_order"
    case .chronological:
      return "chronological"
    }
  }
}

extension TransitionStyle {
  /// Snake-case identifier sent in Google Analytics parameters and user properties.
  public nonisolated var analyticsValue: String {
    switch self {
    case .none:
      return "none"
    case .crossDissolve:
      return "cross_dissolve"
    case .dipToBlack:
      return "dip_to_black"
    case .slide:
      return "slide"
    }
  }
}

extension TrimInterval {
  /// Compact interval label sent in Google Analytics parameters and user properties.
  public nonisolated var analyticsValue: String {
    switch self {
    case .fiveSeconds:
      return "5s"
    case .fifteenSeconds:
      return "15s"
    case .thirtySeconds:
      return "30s"
    }
  }
}

extension HighlightMode {
  /// Compact highlight duration label sent in Google Analytics parameters and user properties.
  public nonisolated var analyticsValue: String {
    switch self {
    case .off:
      return "off"
    case .threeSeconds:
      return "3s"
    case .fiveSeconds:
      return "5s"
    case .tenSeconds:
      return "10s"
    }
  }
}

extension BackgroundMusicSelection {
  /// Low-cardinality identifier sent in Google Analytics parameters (never logs custom filenames).
  public nonisolated var analyticsValue: String {
    switch self {
    case .none:
      return "none"
    case .builtIn(let mood):
      return mood.rawValue
    case .customFile:
      return "custom_file"
    }
  }
}

extension ClipOrientation {
  /// Lowercase orientation identifier sent in Google Analytics parameters.
  public nonisolated var analyticsValue: String {
    return rawValue
  }
}

extension ShareSheetWarningBanner.Kind {
  /// Snake-case warning identifier sent in Google Analytics parameters.
  public nonisolated var analyticsValue: String {
    switch self {
    case .orientation:
      return "orientation"
    case .heavyTrim:
      return "heavy_trim"
    case .singleClipTrim:
      return "single_clip_trim"
    }
  }
}

extension PHAuthorizationStatus {
  /// Snake-case Photo Library authorization state sent in Google Analytics parameters.
  public nonisolated var analyticsValue: String {
    switch self {
    case .notDetermined:
      return "not_determined"
    case .restricted:
      return "restricted"
    case .denied:
      return "denied"
    case .authorized:
      return "authorized"
    case .limited:
      return "limited"
    @unknown default:
      return "unknown"
    }
  }
}

// MARK: - Privacy-Safe Bucketing & Error Classification

/// Buckets continuous counts and durations into low-cardinality GA4 dimension values.
public nonisolated enum AnalyticsBuckets {
  public static func clipCountBucket(for count: Int) -> String {
    if count <= 0 {
      return "0"
    } else if count == 1 {
      return "1"
    } else if count <= 3 {
      return "2_3"
    } else if count <= 6 {
      return "4_6"
    } else if count <= 10 {
      return "7_10"
    } else {
      return "11_plus"
    }
  }

  public static func durationBucket(for seconds: TimeInterval) -> String {
    if seconds < 15 {
      return "under_15s"
    } else if seconds < 30 {
      return "15_30s"
    } else if seconds < 60 {
      return "30_60s"
    } else if seconds < 180 {
      return "1_3m"
    } else if seconds < 300 {
      return "3_5m"
    } else {
      return "over_5m"
    }
  }
}

/// Maps runtime errors to sanitized, path-free error categories safe for analytics telemetry.
public nonisolated enum AnalyticsErrorClassifier {
  public static func category(for error: Error) -> String {
    if error is CancellationError {
      return "cancelled"
    }

    if let audioError = error as? AudioImportError {
      switch audioError {
      case .unreadableAudioFile:
        return "unreadable_audio"
      }
    }

    if let mergeError = error as? VideoMergeError {
      switch mergeError {
      case .insufficientClips:
        return "insufficient_clips"
      case .photoLibraryAccessDenied:
        return "photo_access_denied"
      case .unreadableVideo:
        return "unreadable_video"
      case .compositionFailed:
        return "composition_failed"
      case .exportFailed:
        return "export_failed"
      case .cancelled:
        return "cancelled"
      }
    }

    if let photosError = error as? PHPhotosError {
      return sanitizeIdentifier("photos_error_\(photosError.errorCode)")
    }

    let nsError = error as NSError
    let rawIdentifier = "\(nsError.domain.lowercased())_\(nsError.code)"
    return sanitizeIdentifier(rawIdentifier)
  }

  private static func sanitizeIdentifier(_ value: String) -> String {
    var result = ""
    result.reserveCapacity(min(value.count, 60))

    for scalar in value.unicodeScalars {
      let isLowerAlpha = scalar.value >= 97 && scalar.value <= 122
      let isDigit = scalar.value >= 48 && scalar.value <= 57
      let isHyphen = scalar.value == 45
      if isLowerAlpha || isDigit || isHyphen {
        result.unicodeScalars.append(scalar)
      } else {
        result.append("_")
      }
    }

    let trimmed = String(result.prefix(60))
    if trimmed.isEmpty {
      return "unknown_error"
    } else {
      return trimmed
    }
  }
}

// MARK: - Firebase Plist Validation

/// Validates `GoogleService-Info.plist` dictionaries before `FirebaseApp.configure()` runs
/// so template plists or unconfigured test environments never raise Objective-C exceptions.
public nonisolated enum FirebaseConfigurationValidator {
  public static let placeholderToken = "REPLACE_WITH"
  public static let placeholderSenderID = "000000000000"
  public static let placeholderAppID = "1:000000000000:ios:0000000000000000000000"

  public static func isValidConfigurationPlist(at url: URL) -> Bool {
    guard
      let data = try? Data(contentsOf: url),
      let plist = try? PropertyListSerialization.propertyList(from: data, format: nil)
        as? [String: Any]
    else {
      return false
    }

    return isValidConfigurationDictionary(plist)
  }

  public static func isValidConfigurationDictionary(_ dictionary: [String: Any]) -> Bool {
    guard
      let apiKey = dictionary["API_KEY"] as? String,
      let senderID = dictionary["GCM_SENDER_ID"] as? String,
      let projectID = dictionary["PROJECT_ID"] as? String,
      let googleAppID = dictionary["GOOGLE_APP_ID"] as? String
    else {
      return false
    }

    if apiKey.isEmpty || apiKey.contains(placeholderToken) {
      return false
    }

    if senderID.isEmpty || senderID == placeholderSenderID || senderID.contains(placeholderToken) {
      return false
    }

    if projectID.isEmpty || projectID.contains(placeholderToken) {
      return false
    }

    if googleAppID.isEmpty
      || googleAppID == placeholderAppID
      || googleAppID.contains(placeholderToken)
      || googleAppID.hasPrefix("1:\(placeholderSenderID):")
    {
      return false
    }

    if googleAppID.contains(":ios:") {
      return true
    } else {
      return false
    }
  }

  /// Enables Firebase Analytics in `DEBUG` builds only when explicitly opted into Firebase
  /// Console DebugView via Xcode scheme launch arguments.
  public static func shouldEnableCollectionInDebug(arguments: [String]) -> Bool {
    if arguments.contains("-FIRDebugEnabled") || arguments.contains("-FIRAnalyticsDebugEnabled") {
      return true
    } else {
      return false
    }
  }

  /// Determines whether Firebase Analytics collection should be enabled for the current build
  /// configuration and launch arguments.
  ///
  /// `Analytics.setAnalyticsCollectionEnabled(_:)` persists its flag across launches in
  /// `UserDefaults`, so `Release` builds must explicitly pass `true` to re-enable collection on
  /// devices that previously ran a `DEBUG` build without DebugView launch arguments.
  public static func shouldEnableCollection(
    isDebugBuild: Bool,
    arguments: [String]
  ) -> Bool {
    if isDebugBuild {
      return shouldEnableCollectionInDebug(arguments: arguments)
    } else {
      return true
    }
  }
}

// MARK: - Analytics Parameter & User Property Models

/// Strongly-typed, `Codable` GA4 parameter value safe for cross-process App Group serialization.
public nonisolated enum AnalyticsParameterValue: Sendable, Equatable, Codable {
  /// Maximum string parameter length accepted by Google Analytics 4.
  public static let maxStringLength = 100

  case string(String)
  case int(Int)
  case double(Double)
  case bool(Bool)

  /// Value passed into Firebase's `Analytics.logEvent(_:parameters:)` dictionary.
  public var firebaseValue: Any {
    switch self {
    case .string(let text):
      return String(text.prefix(Self.maxStringLength))
    case .int(let number):
      return number
    case .double(let number):
      return number
    case .bool(let flag):
      if flag {
        return "true"
      } else {
        return "false"
      }
    }
  }
}

/// Anonymous user-level preference dimensions synchronized to Google Analytics user properties.
public nonisolated enum AnalyticsUserProperty: Sendable, Equatable {
  /// Maximum user property name length accepted by Google Analytics 4.
  public static let maxNameLength = 24

  /// Maximum user property value length accepted by Google Analytics 4.
  public static let maxValueLength = 36

  case preferredClipOrder(ClipOrder)
  case preferredTransitionStyle(TransitionStyle)
  case preferredBlurredBackgroundFillEnabled(Bool)
  case preferredDateAndLocationStampsEnabled(Bool)
  case preferredAutoTrimEnabled(Bool)
  case preferredAutoTrimInterval(TrimInterval)
  case preferredHighlightMode(HighlightMode)
  case preferredSourceCleanupEnabled(Bool)
  case photoAuthorizationStatus(PHAuthorizationStatus)

  public var name: String {
    switch self {
    case .preferredClipOrder:
      return "pref_clip_order"
    case .preferredTransitionStyle:
      return "pref_transition_style"
    case .preferredBlurredBackgroundFillEnabled:
      return "pref_blurred_fill"
    case .preferredDateAndLocationStampsEnabled:
      return "pref_stamps_enabled"
    case .preferredAutoTrimEnabled:
      return "pref_auto_trim"
    case .preferredAutoTrimInterval:
      return "pref_trim_interval"
    case .preferredHighlightMode:
      return "pref_highlight_mode"
    case .preferredSourceCleanupEnabled:
      return "pref_source_cleanup"
    case .photoAuthorizationStatus:
      return "photo_auth_status"
    }
  }

  public var value: String {
    switch self {
    case .preferredClipOrder(let order):
      return order.analyticsValue
    case .preferredTransitionStyle(let style):
      return style.analyticsValue
    case .preferredBlurredBackgroundFillEnabled(let enabled):
      if enabled {
        return "true"
      } else {
        return "false"
      }
    case .preferredDateAndLocationStampsEnabled(let enabled):
      if enabled {
        return "true"
      } else {
        return "false"
      }
    case .preferredAutoTrimEnabled(let enabled):
      if enabled {
        return "true"
      } else {
        return "false"
      }
    case .preferredAutoTrimInterval(let interval):
      return interval.analyticsValue
    case .preferredHighlightMode(let mode):
      return mode.analyticsValue
    case .preferredSourceCleanupEnabled(let enabled):
      if enabled {
        return "true"
      } else {
        return "false"
      }
    case .photoAuthorizationStatus(let status):
      return status.analyticsValue
    }
  }
}

// MARK: - Event Domain Payloads

/// Host-app persistent settings tracked when modified by the user.
public nonisolated enum AnalyticsSettingName: String, Sendable, Equatable, CaseIterable {
  case defaultClipOrder = "default_clip_order"
  case transitionStyle = "transition_style"
  case blurredBackgroundFillEnabled = "blurred_background_fill"
  case dateAndLocationStampsEnabled = "date_and_location_stamps"
  case autoTrimEnabled = "auto_trim_enabled"
  case autoTrimInterval = "auto_trim_interval"
  case highlightMode = "highlight_mode"
  case sourceCleanupEnabled = "source_cleanup_enabled"
}

/// Surface where a clip-ordering and merge session was initiated.
public nonisolated enum MergeSessionOrigin: String, Sendable, Equatable, CaseIterable {
  case shareExtension = "share_extension"
  case hostApp = "host_app"
}

/// Actions available inside the Host App's "About" section.
public nonisolated enum AnalyticsAboutAction: String, Sendable, Equatable, CaseIterable {
  case privacyPolicy = "privacy_policy"
  case rateApp = "rate_app"
  case shareMontage = "share_montage"
  case bugsOrFeatureRequests = "bugs_or_feature_requests"
  case sourceCode = "source_code"
}

/// Host-app CRUD interactions on Saved Merge Presets.
public nonisolated enum PresetAnalyticsAction: String, Sendable, Equatable, CaseIterable {
  case created = "created"
  case updated = "updated"
  case deleted = "deleted"
}

/// Outcome of executing the Apple Shortcuts `Merge Media` App Intent.
public nonisolated enum ShortcutMergeOutcome: String, Sendable, Equatable, CaseIterable {
  case succeeded = "succeeded"
  case failed = "failed"
}

/// User interactions with the Host App's inline App Store rating prompt card.
public nonisolated enum RatingPromptAction: String, Sendable, Equatable, CaseIterable {
  case rateTapped = "rate_tapped"
  case dismissed = "dismissed"
}

/// High-level Share Sheet session mode determined after initial clips finish loading.
public nonisolated enum ShareSessionMode: String, Sendable, Equatable, CaseIterable {
  case multiClipMerge = "multi_clip_merge"
  case singleClipTrim = "single_clip_trim"
  case singleClipNoAutoTrim = "single_clip_no_autotrim"
  case singleClipTooShort = "single_clip_too_short"
  case singleClipExactMatch = "single_clip_exact_match"
  case empty = "empty"

  public static func classify(
    clipState: ShareClipListState,
    configuration: MergeConfiguration
  ) -> ShareSessionMode {
    let clips = clipState.clips
    if clips.isEmpty {
      return .empty
    }

    if clips.count >= 2 {
      return .multiClipMerge
    }

    if clipState.singleClipTrimPlan(for: configuration) != nil
      || clipState.hasUnresolvedHighFrameRateSingleClipTrimCandidate(for: configuration)
    {
      return .singleClipTrim
    }

    if !configuration.autoTrimEnabled {
      return .singleClipNoAutoTrim
    }

    if clips[0].duration + MergeConfiguration.autoTrimTolerance
      < configuration.autoTrimInterval.seconds
    {
      return .singleClipTooShort
    } else {
      return .singleClipExactMatch
    }
  }
}

/// Processing mode for an active merge or single-clip trim operation.
public nonisolated enum MergeAnalyticsMode: String, Sendable, Equatable, CaseIterable {
  case multiClipMerge = "multi_clip_merge"
  case singleClipTrim = "single_clip_trim"

  public static func classify(clipCount: Int) -> MergeAnalyticsMode {
    if clipCount == 1 {
      return .singleClipTrim
    } else {
      return .multiClipMerge
    }
  }
}

/// Entry point where clip loading failed in the Share Extension.
public nonisolated enum ShareClipLoadSource: String, Sendable, Equatable, CaseIterable {
  case initialShare = "initial_share"
  case addVideoPicker = "add_video_picker"
  case audioFilePicker = "audio_file_picker"
}

/// Outcome of the post-merge PhotoKit source clip deletion prompt.
public nonisolated enum SourceCleanupOutcome: String, Sendable, Equatable, CaseIterable {
  case confirmed = "confirmed"
  case declined = "declined"
  case error = "error"
}

/// Anonymous summary logged when the Montage Share Sheet finishes loading initial clips.
public nonisolated struct ShareSheetOpenedPayload: Sendable, Equatable {
  public let initialClipCount: Int
  public let mode: ShareSessionMode
  public let totalInputDuration: TimeInterval
  public let referenceOrientation: ClipOrientation?
  public let orientationMismatchCount: Int
  public let hasHeavyTrimWarning: Bool
  public let hasSingleClipTrimWarning: Bool
  public let configuration: MergeConfiguration
  public let loadDurationMilliseconds: Int
  public let origin: MergeSessionOrigin
  public let staticPhotoClipCount: Int

  public init(
    initialClipCount: Int,
    mode: ShareSessionMode,
    totalInputDuration: TimeInterval,
    referenceOrientation: ClipOrientation?,
    orientationMismatchCount: Int,
    hasHeavyTrimWarning: Bool,
    hasSingleClipTrimWarning: Bool,
    configuration: MergeConfiguration,
    loadDurationMilliseconds: Int,
    origin: MergeSessionOrigin = .shareExtension,
    staticPhotoClipCount: Int = 0
  ) {
    self.initialClipCount = initialClipCount
    self.mode = mode
    self.totalInputDuration = totalInputDuration
    self.referenceOrientation = referenceOrientation
    self.orientationMismatchCount = orientationMismatchCount
    self.hasHeavyTrimWarning = hasHeavyTrimWarning
    self.hasSingleClipTrimWarning = hasSingleClipTrimWarning
    self.configuration = configuration
    self.loadDurationMilliseconds = loadDurationMilliseconds
    self.origin = origin
    self.staticPhotoClipCount = max(0, staticPhotoClipCount)
  }
}

/// Anonymous summary logged when the user dismisses or cancels the Share Sheet without saving.
public nonisolated struct ShareDismissedPayload: Sendable, Equatable {
  public let clipCount: Int
  public let initialClipCount: Int
  public let wasMerging: Bool
  public let canSave: Bool
  public let hadOrientationWarning: Bool
  public let hadHeavyTrimWarning: Bool
  public let reorderedCount: Int
  public let removedCount: Int
  public let addedClipsCount: Int

  public init(
    clipCount: Int,
    initialClipCount: Int,
    wasMerging: Bool,
    canSave: Bool,
    hadOrientationWarning: Bool,
    hadHeavyTrimWarning: Bool,
    reorderedCount: Int,
    removedCount: Int,
    addedClipsCount: Int
  ) {
    self.clipCount = clipCount
    self.initialClipCount = initialClipCount
    self.wasMerging = wasMerging
    self.canSave = canSave
    self.hadOrientationWarning = hadOrientationWarning
    self.hadHeavyTrimWarning = hadHeavyTrimWarning
    self.reorderedCount = reorderedCount
    self.removedCount = removedCount
    self.addedClipsCount = addedClipsCount
  }
}

/// Anonymous summary logged when the user taps "Merge and Save" or "Trim and Save".
public nonisolated struct MergeStartedPayload: Sendable, Equatable {
  public let mode: MergeAnalyticsMode
  public let clipCount: Int
  public let estimatedOutputDuration: TimeInterval
  public let configuration: MergeConfiguration
  public let isAutoTrimSkippedOverride: Bool
  public let hasOrientationMismatch: Bool
  public let hasHeavyTrimWarning: Bool
  public let manuallyTrimmedClipCount: Int
  public let usedPreset: Bool

  public init(
    mode: MergeAnalyticsMode,
    clipCount: Int,
    estimatedOutputDuration: TimeInterval,
    configuration: MergeConfiguration,
    isAutoTrimSkippedOverride: Bool,
    hasOrientationMismatch: Bool,
    hasHeavyTrimWarning: Bool,
    manuallyTrimmedClipCount: Int = 0,
    usedPreset: Bool = false
  ) {
    self.mode = mode
    self.clipCount = clipCount
    self.estimatedOutputDuration = estimatedOutputDuration
    self.configuration = configuration
    self.isAutoTrimSkippedOverride = isAutoTrimSkippedOverride
    self.hasOrientationMismatch = hasOrientationMismatch
    self.hasHeavyTrimWarning = hasHeavyTrimWarning
    self.manuallyTrimmedClipCount = manuallyTrimmedClipCount
    self.usedPreset = usedPreset
  }
}

/// Anonymous summary logged after a merged or trimmed video is exported and saved to Photos.
public nonisolated struct MergeCompletedPayload: Sendable, Equatable {
  public let mode: MergeAnalyticsMode
  public let clipCount: Int
  public let outputDuration: TimeInterval
  public let trimmedDuration: TimeInterval
  public let configuration: MergeConfiguration
  public let isAutoTrimSkippedOverride: Bool
  public let exportPreset: ExportPresetKind
  public let wasPassthroughEligible: Bool
  public let usedFallbackPreset: Bool
  public let exportDurationMilliseconds: Int
  public let preservedCreationDate: Bool
  public let preservedLocation: Bool
  public let matchedPhotoAssetsCount: Int
  public let hadOrientationMismatch: Bool
  public let reorderedCount: Int
  public let removedCount: Int
  public let addedClipsCount: Int
  public let manuallyTrimmedClipCount: Int

  public init(
    mode: MergeAnalyticsMode,
    clipCount: Int,
    outputDuration: TimeInterval,
    trimmedDuration: TimeInterval,
    configuration: MergeConfiguration,
    isAutoTrimSkippedOverride: Bool,
    exportPreset: ExportPresetKind,
    wasPassthroughEligible: Bool,
    usedFallbackPreset: Bool,
    exportDurationMilliseconds: Int,
    preservedCreationDate: Bool,
    preservedLocation: Bool,
    matchedPhotoAssetsCount: Int,
    hadOrientationMismatch: Bool,
    reorderedCount: Int,
    removedCount: Int,
    addedClipsCount: Int,
    manuallyTrimmedClipCount: Int = 0
  ) {
    self.mode = mode
    self.clipCount = clipCount
    self.outputDuration = outputDuration
    self.trimmedDuration = trimmedDuration
    self.configuration = configuration
    self.isAutoTrimSkippedOverride = isAutoTrimSkippedOverride
    self.exportPreset = exportPreset
    self.wasPassthroughEligible = wasPassthroughEligible
    self.usedFallbackPreset = usedFallbackPreset
    self.exportDurationMilliseconds = exportDurationMilliseconds
    self.preservedCreationDate = preservedCreationDate
    self.preservedLocation = preservedLocation
    self.matchedPhotoAssetsCount = matchedPhotoAssetsCount
    self.hadOrientationMismatch = hadOrientationMismatch
    self.reorderedCount = reorderedCount
    self.removedCount = removedCount
    self.addedClipsCount = addedClipsCount
    self.manuallyTrimmedClipCount = manuallyTrimmedClipCount
  }
}

// MARK: - Strongly-Typed Analytics Events

/// All anonymous Google Analytics events emitted across the Montage host app and Share Extension.
public nonisolated enum AnalyticsEvent: Sendable, Equatable {
  /// Maximum event and parameter name length accepted by Google Analytics 4.
  public static let maxNameLength = 40

  /// Maximum number of parameters per event accepted by Google Analytics 4.
  public static let maxParameterCount = 25

  case screenView(screenName: String, screenClass: String)
  case settingChanged(setting: AnalyticsSettingName, value: String, previousValue: String)
  case photoAccessBannerShown(status: PHAuthorizationStatus)
  case openSystemSettingsTapped(status: PHAuthorizationStatus)
  case aboutActionTapped(AnalyticsAboutAction)
  case ratingPromptAction(action: RatingPromptAction, completedMergeCount: Int)
  case otherAppTapped(appName: String)
  case hostSelectVideosTapped
  case presetAction(action: PresetAnalyticsAction, presetCount: Int, hasCustomMusic: Bool)

  case shareSheetOpened(ShareSheetOpenedPayload)
  case shareLoadFailed(source: ShareClipLoadSource, errorCategory: String)
  case shareWarningShown(
    kind: ShareSheetWarningBanner.Kind,
    clipCount: Int,
    mismatchCount: Int,
    completelyRemovedCount: Int
  )
  case shareClipsReordered(
    clipCount: Int,
    resolvedOrientationMismatch: Bool,
    resolvedHeavyTrim: Bool
  )
  case shareClipRemoved(
    remainingClipCount: Int,
    wasOrientationMismatched: Bool,
    wasHeavilyTrimmed: Bool,
    resolvedOrientationMismatch: Bool
  )
  case shareAddVideoTapped(
    currentClipCount: Int,
    remainingCapacity: Int,
    autoTrimInterval: TrimInterval
  )
  case shareVideosAdded(
    addedClipCount: Int,
    totalClipCount: Int,
    resolvedHeavyTrim: Bool
  )
  case shareAutoTrimToggled(
    isEnabledForMerge: Bool,
    clipCount: Int,
    autoTrimInterval: TrimInterval
  )
  case shareHighlightModeChanged(
    mode: HighlightMode,
    clipCount: Int
  )
  case shareBackgroundMusicChanged(
    selection: String,
    clipCount: Int
  )
  case sharePresetSelected(
    isNone: Bool,
    clipCount: Int
  )
  case shareClipMuteToggled(
    isMuted: Bool,
    mutedClipCount: Int,
    clipCount: Int
  )
  case shareClipTrimmed(
    isReset: Bool,
    trimmedClipCount: Int,
    clipCount: Int
  )
  case sharePreviewOpened(
    clipCount: Int,
    estimatedDuration: TimeInterval
  )
  case shareDismissed(ShareDismissedPayload)

  case mergeStarted(MergeStartedPayload)
  case mergeCompleted(MergeCompletedPayload)
  case mergeFailed(
    mode: MergeAnalyticsMode,
    clipCount: Int,
    configuration: MergeConfiguration,
    errorCategory: String
  )
  case sourceCleanupPrompted(outcome: SourceCleanupOutcome, sourceClipCount: Int)
  case shortcutMergeExecuted(
    outcome: ShortcutMergeOutcome,
    clipCount: Int,
    usedPreset: Bool,
    highlightMode: HighlightMode,
    backgroundMusic: String,
    errorCategory: String? = nil
  )

  public var name: String {
    switch self {
    case .screenView:
      return "screen_view"
    case .settingChanged:
      return "setting_changed"
    case .photoAccessBannerShown:
      return "photo_access_banner_shown"
    case .openSystemSettingsTapped:
      return "open_system_settings_tapped"
    case .aboutActionTapped:
      return "about_action_tapped"
    case .ratingPromptAction:
      return "rating_prompt_action"
    case .otherAppTapped:
      return "tap_other_app"
    case .hostSelectVideosTapped:
      return "host_select_videos_tapped"
    case .presetAction:
      return "preset_action"
    case .shareSheetOpened:
      return "share_sheet_opened"
    case .shareLoadFailed:
      return "share_load_failed"
    case .shareWarningShown:
      return "share_warning_shown"
    case .shareClipsReordered:
      return "share_clips_reordered"
    case .shareClipRemoved:
      return "share_clip_removed"
    case .shareAddVideoTapped:
      return "share_add_video_tapped"
    case .shareVideosAdded:
      return "share_videos_added"
    case .shareAutoTrimToggled:
      return "share_auto_trim_toggled"
    case .shareHighlightModeChanged:
      return "share_highlight_mode_changed"
    case .shareBackgroundMusicChanged:
      return "share_background_music_changed"
    case .sharePresetSelected:
      return "share_preset_selected"
    case .shareClipMuteToggled:
      return "share_clip_mute_toggled"
    case .shareClipTrimmed:
      return "share_clip_trimmed"
    case .sharePreviewOpened:
      return "share_preview_opened"
    case .shareDismissed:
      return "share_dismissed"
    case .mergeStarted:
      return "merge_started"
    case .mergeCompleted:
      return "merge_completed"
    case .mergeFailed:
      return "merge_failed"
    case .sourceCleanupPrompted:
      return "source_cleanup_prompted"
    case .shortcutMergeExecuted:
      return "shortcut_merge_executed"
    }
  }

  public var typedParameters: [String: AnalyticsParameterValue] {
    switch self {
    case .screenView(let screenName, let screenClass):
      return [
        "screen_name": .string(screenName),
        "screen_class": .string(screenClass),
      ]

    case .settingChanged(let setting, let value, let previousValue):
      return [
        "setting_name": .string(setting.rawValue),
        "setting_value": .string(value),
        "previous_value": .string(previousValue),
      ]

    case .photoAccessBannerShown(let status):
      return [
        "auth_status": .string(status.analyticsValue),
      ]

    case .openSystemSettingsTapped(let status):
      return [
        "auth_status": .string(status.analyticsValue),
      ]

    case .aboutActionTapped(let action):
      return [
        "action": .string(action.rawValue),
      ]

    case .ratingPromptAction(let action, let completedMergeCount):
      return [
        "action": .string(action.rawValue),
        "completed_merge_count": .int(max(0, completedMergeCount)),
      ]

    case .otherAppTapped(let appName):
      return [
        "app_name": .string(appName),
      ]

    case .hostSelectVideosTapped:
      return [:]

    case .presetAction(let action, let presetCount, let hasCustomMusic):
      return [
        "action": .string(action.rawValue),
        "preset_count": .int(max(0, presetCount)),
        "has_custom_music": .bool(hasCustomMusic),
      ]

    case .shareSheetOpened(let payload):
      let roundedDuration = max(0, Int(payload.totalInputDuration.rounded()))
      let orientationValue = payload.referenceOrientation?.analyticsValue ?? "none"
      let hasMismatch = payload.orientationMismatchCount > 0
      return [
        "initial_clip_count": .int(payload.initialClipCount),
        "clip_count_bucket": .string(
          AnalyticsBuckets.clipCountBucket(for: payload.initialClipCount)
        ),
        "mode": .string(payload.mode.rawValue),
        "total_input_duration_sec": .int(roundedDuration),
        "duration_bucket": .string(
          AnalyticsBuckets.durationBucket(for: payload.totalInputDuration)
        ),
        "reference_orientation": .string(orientationValue),
        "has_orientation_mismatch": .bool(hasMismatch),
        "orientation_mismatch_count": .int(payload.orientationMismatchCount),
        "has_heavy_trim_warning": .bool(payload.hasHeavyTrimWarning),
        "has_single_clip_trim_warning": .bool(payload.hasSingleClipTrimWarning),
        "default_clip_order": .string(payload.configuration.defaultClipOrder.analyticsValue),
        "transition_style": .string(payload.configuration.transitionStyle.analyticsValue),
        "blurred_fill_enabled": .bool(payload.configuration.blurredBackgroundFillEnabled),
        "stamps_enabled": .bool(payload.configuration.dateAndLocationStampsEnabled),
        "auto_trim_enabled": .bool(payload.configuration.autoTrimEnabled),
        "auto_trim_interval": .string(payload.configuration.autoTrimInterval.analyticsValue),
        "highlight_mode": .string(payload.configuration.highlightMode.analyticsValue),
        "background_music": .string(payload.configuration.backgroundMusic.analyticsValue),
        "source_cleanup_enabled": .bool(payload.configuration.deleteSourceClipsAfterMerge),
        "load_duration_ms": .int(max(0, payload.loadDurationMilliseconds)),
        "origin": .string(payload.origin.rawValue),
        "static_photo_count": .int(max(0, payload.staticPhotoClipCount)),
      ]

    case .shareLoadFailed(let source, let errorCategory):
      return [
        "source": .string(source.rawValue),
        "error_category": .string(errorCategory),
      ]

    case .shareWarningShown(let kind, let clipCount, let mismatchCount, let completelyRemovedCount):
      return [
        "warning_kind": .string(kind.analyticsValue),
        "clip_count": .int(clipCount),
        "mismatch_count": .int(mismatchCount),
        "completely_removed_count": .int(completelyRemovedCount),
      ]

    case .shareClipsReordered(
      let clipCount,
      let resolvedOrientationMismatch,
      let resolvedHeavyTrim
    ):
      return [
        "clip_count": .int(clipCount),
        "resolved_orientation_mismatch": .bool(resolvedOrientationMismatch),
        "resolved_heavy_trim": .bool(resolvedHeavyTrim),
      ]

    case .shareClipRemoved(
      let remainingClipCount,
      let wasOrientationMismatched,
      let wasHeavilyTrimmed,
      let resolvedOrientationMismatch
    ):
      return [
        "remaining_clip_count": .int(remainingClipCount),
        "was_orientation_mismatched": .bool(wasOrientationMismatched),
        "was_heavily_trimmed": .bool(wasHeavilyTrimmed),
        "resolved_orientation_mismatch": .bool(resolvedOrientationMismatch),
      ]

    case .shareAddVideoTapped(let currentClipCount, let remainingCapacity, let autoTrimInterval):
      return [
        "current_clip_count": .int(currentClipCount),
        "remaining_capacity": .int(remainingCapacity),
        "auto_trim_interval": .string(autoTrimInterval.analyticsValue),
      ]

    case .shareVideosAdded(let addedClipCount, let totalClipCount, let resolvedHeavyTrim):
      return [
        "added_clip_count": .int(addedClipCount),
        "new_total_clip_count": .int(totalClipCount),
        "resolved_heavy_trim": .bool(resolvedHeavyTrim),
      ]

    case .shareAutoTrimToggled(let isEnabledForMerge, let clipCount, let autoTrimInterval):
      let action: String
      if isEnabledForMerge {
        action = "enabled_for_merge"
      } else {
        action = "disabled_for_merge"
      }

      return [
        "action": .string(action),
        "clip_count": .int(clipCount),
        "auto_trim_interval": .string(autoTrimInterval.analyticsValue),
      ]

    case .shareHighlightModeChanged(let mode, let clipCount):
      return [
        "highlight_mode": .string(mode.analyticsValue),
        "clip_count": .int(clipCount),
      ]

    case .shareBackgroundMusicChanged(let selection, let clipCount):
      return [
        "music_selection": .string(selection),
        "clip_count": .int(clipCount),
      ]

    case .sharePresetSelected(let isNone, let clipCount):
      return [
        "is_none": .bool(isNone),
        "clip_count": .int(clipCount),
      ]

    case .shareClipMuteToggled(let isMuted, let mutedClipCount, let clipCount):
      return [
        "is_muted": .bool(isMuted),
        "muted_clip_count": .int(mutedClipCount),
        "clip_count": .int(clipCount),
      ]

    case .shareClipTrimmed(let isReset, let trimmedClipCount, let clipCount):
      return [
        "is_reset": .bool(isReset),
        "trimmed_clip_count": .int(trimmedClipCount),
        "clip_count": .int(clipCount),
      ]

    case .sharePreviewOpened(let clipCount, let estimatedDuration):
      let roundedDuration = max(0, Int(estimatedDuration.rounded()))
      return [
        "clip_count": .int(clipCount),
        "estimated_output_duration_sec": .int(roundedDuration),
      ]

    case .shareDismissed(let payload):
      return [
        "clip_count": .int(payload.clipCount),
        "initial_clip_count": .int(payload.initialClipCount),
        "was_merging": .bool(payload.wasMerging),
        "can_save": .bool(payload.canSave),
        "had_orientation_warning": .bool(payload.hadOrientationWarning),
        "had_heavy_trim_warning": .bool(payload.hadHeavyTrimWarning),
        "reordered_count": .int(payload.reorderedCount),
        "removed_count": .int(payload.removedCount),
        "added_clips_count": .int(payload.addedClipsCount),
      ]

    case .mergeStarted(let payload):
      let roundedDuration = max(0, Int(payload.estimatedOutputDuration.rounded()))
      return [
        "mode": .string(payload.mode.rawValue),
        "clip_count": .int(payload.clipCount),
        "clip_count_bucket": .string(AnalyticsBuckets.clipCountBucket(for: payload.clipCount)),
        "estimated_output_duration_sec": .int(roundedDuration),
        "duration_bucket": .string(
          AnalyticsBuckets.durationBucket(for: payload.estimatedOutputDuration)
        ),
        "transition_style": .string(payload.configuration.transitionStyle.analyticsValue),
        "blurred_fill_enabled": .bool(payload.configuration.blurredBackgroundFillEnabled),
        "stamps_enabled": .bool(payload.configuration.dateAndLocationStampsEnabled),
        "auto_trim_active": .bool(payload.configuration.autoTrimEnabled),
        "auto_trim_skipped_override": .bool(payload.isAutoTrimSkippedOverride),
        "auto_trim_interval": .string(payload.configuration.autoTrimInterval.analyticsValue),
        "highlight_mode": .string(payload.configuration.highlightMode.analyticsValue),
        "background_music": .string(payload.configuration.backgroundMusic.analyticsValue),
        "source_cleanup_enabled": .bool(payload.configuration.deleteSourceClipsAfterMerge),
        "has_orientation_mismatch": .bool(payload.hasOrientationMismatch),
        "has_heavy_trim_warning": .bool(payload.hasHeavyTrimWarning),
        "manually_trimmed_count": .int(payload.manuallyTrimmedClipCount),
        "used_preset": .bool(payload.usedPreset),
      ]

    case .mergeCompleted(let payload):
      let roundedOutput = max(0, Int(payload.outputDuration.rounded()))
      let roundedTrimmed = max(0, Int(payload.trimmedDuration.rounded()))
      return [
        "mode": .string(payload.mode.rawValue),
        "clip_count": .int(payload.clipCount),
        "clip_count_bucket": .string(AnalyticsBuckets.clipCountBucket(for: payload.clipCount)),
        "output_duration_sec": .int(roundedOutput),
        "duration_bucket": .string(AnalyticsBuckets.durationBucket(for: payload.outputDuration)),
        "trimmed_duration_sec": .int(roundedTrimmed),
        "transition_style": .string(payload.configuration.transitionStyle.analyticsValue),
        "blurred_fill_enabled": .bool(payload.configuration.blurredBackgroundFillEnabled),
        "stamps_enabled": .bool(payload.configuration.dateAndLocationStampsEnabled),
        "auto_trim_active": .bool(payload.configuration.autoTrimEnabled),
        "auto_trim_skipped_override": .bool(payload.isAutoTrimSkippedOverride),
        "auto_trim_interval": .string(payload.configuration.autoTrimInterval.analyticsValue),
        "export_preset": .string(payload.exportPreset.rawValue),
        "passthrough_eligible": .bool(payload.wasPassthroughEligible),
        "used_fallback_preset": .bool(payload.usedFallbackPreset),
        "export_duration_ms": .int(max(0, payload.exportDurationMilliseconds)),
        "preserved_creation_date": .bool(payload.preservedCreationDate),
        "preserved_location": .bool(payload.preservedLocation),
        "matched_photo_assets_count": .int(payload.matchedPhotoAssetsCount),
        "had_orientation_mismatch": .bool(payload.hadOrientationMismatch),
        "reordered_count": .int(payload.reorderedCount),
        "removed_count": .int(payload.removedCount),
        "added_clips_count": .int(payload.addedClipsCount),
        "manually_trimmed_count": .int(payload.manuallyTrimmedClipCount),
      ]

    case .mergeFailed(let mode, let clipCount, let configuration, let errorCategory):
      return [
        "mode": .string(mode.rawValue),
        "clip_count": .int(clipCount),
        "transition_style": .string(configuration.transitionStyle.analyticsValue),
        "auto_trim_active": .bool(configuration.autoTrimEnabled),
        "error_category": .string(errorCategory),
      ]

    case .sourceCleanupPrompted(let outcome, let sourceClipCount):
      return [
        "outcome": .string(outcome.rawValue),
        "source_clip_count": .int(sourceClipCount),
      ]

    case .shortcutMergeExecuted(
      let outcome,
      let clipCount,
      let usedPreset,
      let highlightMode,
      let backgroundMusic,
      let errorCategory
    ):
      return [
        "outcome": .string(outcome.rawValue),
        "clip_count": .int(max(0, clipCount)),
        "used_preset": .bool(usedPreset),
        "highlight_mode": .string(highlightMode.analyticsValue),
        "background_music": .string(backgroundMusic),
        "error_category": .string(errorCategory ?? "none"),
      ]
    }
  }

  /// Converts typed parameters into the `[String: Any]` dictionary expected by Firebase Analytics.
  public var firebaseParameters: [String: Any] {
    return Self.makeFirebaseParameters(from: typedParameters)
  }

  public static func makeFirebaseParameters(
    from parameters: [String: AnalyticsParameterValue]
  ) -> [String: Any] {
    var converted: [String: Any] = [:]
    converted.reserveCapacity(parameters.count)

    for (key, value) in parameters {
      converted[key] = value.firebaseValue
    }

    return converted
  }
}

// MARK: - Analytics Logging Protocol

/// Protocol abstracting analytics event and user property delivery for deterministic testing.
public nonisolated protocol AnalyticsLogging: Sendable {
  func log(_ event: AnalyticsEvent)
  func setUserProperty(_ property: AnalyticsUserProperty)
}

extension AnalyticsLogging {
  /// Synchronizes all persistent Montage settings to anonymous Google Analytics user properties.
  public nonisolated func syncSettingsProperties(from configuration: MergeConfiguration) {
    setUserProperty(.preferredClipOrder(configuration.defaultClipOrder))
    setUserProperty(.preferredTransitionStyle(configuration.transitionStyle))
    setUserProperty(
      .preferredBlurredBackgroundFillEnabled(configuration.blurredBackgroundFillEnabled)
    )
    setUserProperty(
      .preferredDateAndLocationStampsEnabled(configuration.dateAndLocationStampsEnabled)
    )
    setUserProperty(.preferredAutoTrimEnabled(configuration.autoTrimEnabled))
    setUserProperty(.preferredAutoTrimInterval(configuration.autoTrimInterval))
    setUserProperty(.preferredHighlightMode(configuration.highlightMode))
    setUserProperty(.preferredSourceCleanupEnabled(configuration.deleteSourceClipsAfterMerge))
  }
}

/// No-op analytics logger used in SwiftUI Previews and isolated unit tests that do not inspect telemetry.
public nonisolated struct NoOpAnalyticsLogger: AnalyticsLogging {
  public init() {}

  public func log(_ event: AnalyticsEvent) {}

  public func setUserProperty(_ property: AnalyticsUserProperty) {}
}

// MARK: - Cross-Process App Group Spool Queue

/// Serializable record spooled by the Share Extension into the shared App Group container
/// and drained by the host app's `FirebaseAnalyticsCore` instance.
public nonisolated struct QueuedAnalyticsRecord: Sendable, Codable, Equatable {
  public enum Kind: String, Sendable, Codable, Equatable {
    case event
    case userProperty
  }

  public let kind: Kind
  public let name: String
  public let parameters: [String: AnalyticsParameterValue]?
  public let userPropertyValue: String?
  public let queuedAt: Date

  public static func event(
    _ event: AnalyticsEvent,
    queuedAt: Date = Date()
  ) -> QueuedAnalyticsRecord {
    QueuedAnalyticsRecord(
      kind: .event,
      name: event.name,
      parameters: event.typedParameters,
      userPropertyValue: nil,
      queuedAt: queuedAt
    )
  }

  public static func userProperty(
    _ property: AnalyticsUserProperty,
    queuedAt: Date = Date()
  ) -> QueuedAnalyticsRecord {
    QueuedAnalyticsRecord(
      kind: .userProperty,
      name: property.name,
      parameters: nil,
      userPropertyValue: property.value,
      queuedAt: queuedAt
    )
  }

  /// Indicates whether this record represents a `screen_view` event that GoogleAppMeasurement
  /// only accepts while the host application is in the foreground.
  public var isScreenViewEvent: Bool {
    return kind == .event && name == "screen_view"
  }
}

/// Lock-free, multi-process-safe analytics spool stored inside the shared App Group container.
///
/// Each spooled event writes its own atomic `<epochMillis>-<UUID>.json` file so the Share
/// Extension never contends with the host app on read-modify-write cycles, incurs zero Firebase
/// SDK memory overhead inside the ~120 MB extension limit, and never drops events when iOS
/// terminates the extension immediately after `completeRequest`.
public nonisolated struct AppGroupAnalyticsQueue: Sendable {
  public static let directoryName = "MontageAnalyticsQueue"
  public static let defaultMaxQueuedRecords = 500
  private static let drainLock = NSLock()

  public static var shared: AppGroupAnalyticsQueue {
    AppGroupAnalyticsQueue(
      directoryURL: AppSettings.sharedContainerURL.appendingPathComponent(
        directoryName,
        isDirectory: true
      )
    )
  }

  public let directoryURL: URL
  public let maxQueuedRecords: Int

  public init(
    directoryURL: URL,
    maxQueuedRecords: Int = defaultMaxQueuedRecords
  ) {
    self.directoryURL = directoryURL
    self.maxQueuedRecords = max(1, maxQueuedRecords)
  }

  public func enqueue(_ event: AnalyticsEvent, now: Date = Date()) {
    enqueueRecord(.event(event, queuedAt: now), now: now)
  }

  public func enqueueUserProperty(_ property: AnalyticsUserProperty, now: Date = Date()) {
    enqueueRecord(.userProperty(property, queuedAt: now), now: now)
  }

  public func enqueueRecord(_ record: QueuedAnalyticsRecord, now: Date = Date()) {
    do {
      try FileManager.default.createDirectory(
        at: directoryURL,
        withIntermediateDirectories: true
      )

      let encoder = JSONEncoder()
      encoder.dateEncodingStrategy = .millisecondsSince1970
      let data = try encoder.encode(record)

      let epochMillis = max(0, Int64((now.timeIntervalSince1970 * 1000.0).rounded()))
      let timestampPrefix = String(format: "%015lld", epochMillis)
      let filename = "\(timestampPrefix)-\(UUID().uuidString).json"
      let fileURL = directoryURL.appendingPathComponent(filename, isDirectory: false)

      try data.write(to: fileURL, options: .atomic)
      pruneOverflowIfNeeded()
    } catch {
      return
    }
  }

  /// Returns the number of spooled `.json` records currently waiting to be flushed.
  /// When `includeScreenViews` is `false`, `screen_view` records (which Firebase rejects while
  /// the app is backgrounded) are excluded from the count so background refreshes are not
  /// rescheduled solely for foreground-only screen views.
  public func pendingCount(includeScreenViews: Bool = true) -> Int {
    let files = sortedRecordFileURLs()
    if includeScreenViews {
      return files.count
    }

    guard !files.isEmpty else {
      return 0
    }

    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .millisecondsSince1970
    var count = 0
    for fileURL in files {
      guard let data = try? Data(contentsOf: fileURL) else {
        continue
      }

      if let record = try? decoder.decode(QueuedAnalyticsRecord.self, from: data) {
        if !record.isScreenViewEvent {
          count += 1
        }
      } else {
        count += 1
      }
    }

    return count
  }

  /// Reads spooled records in chronological order while `shouldContinue` returns `true`, invokes
  /// `consumer` for each valid record, and deletes processed (or corrupt) files individually.
  /// When `includeScreenViews` is `false`, valid `screen_view` records remain on disk for the
  /// next foreground launch or resume.
  /// Serialized across threads in the same process so concurrent foreground and background flushes
  /// cannot double-deliver the same spooled files.
  @discardableResult
  public func drain(
    includeScreenViews: Bool = true,
    while shouldContinue: () -> Bool = {
      return true
    },
    into consumer: (QueuedAnalyticsRecord) -> Void
  ) -> Int {
    Self.drainLock.lock()
    defer {
      Self.drainLock.unlock()
    }

    let files = sortedRecordFileURLs()
    guard !files.isEmpty else {
      return 0
    }

    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .millisecondsSince1970
    var drainedCount = 0

    for fileURL in files {
      guard shouldContinue() else {
        break
      }

      guard let data = try? Data(contentsOf: fileURL) else {
        continue
      }

      if let record = try? decoder.decode(QueuedAnalyticsRecord.self, from: data) {
        if !includeScreenViews, record.isScreenViewEvent {
          continue
        }

        consumer(record)
        drainedCount += 1
      }

      try? FileManager.default.removeItem(at: fileURL)
    }

    return drainedCount
  }

  private func sortedRecordFileURLs() -> [URL] {
    guard
      let entries = try? FileManager.default.contentsOfDirectory(
        at: directoryURL,
        includingPropertiesForKeys: nil,
        options: [.skipsHiddenFiles]
      )
    else {
      return []
    }

    let jsonFiles = entries.filter { $0.pathExtension == "json" }
    return jsonFiles.sorted { lhs, rhs in
      return lhs.lastPathComponent < rhs.lastPathComponent
    }
  }

  private func pruneOverflowIfNeeded() {
    let files = sortedRecordFileURLs()
    let overflow = files.count - maxQueuedRecords
    guard overflow > 0 else {
      return
    }

    for staleURL in files.prefix(overflow) {
      try? FileManager.default.removeItem(at: staleURL)
    }
  }
}

// MARK: - Background Flush Scheduling & Share Extension Logger

/// Schedules `BGAppRefreshTask` wakes so the host app can upload spooled Share Extension
/// analytics events in the background even when the user rarely opens the host app directly.
public nonisolated enum AnalyticsBackgroundFlushScheduler {
  public static let taskIdentifier = "com.sareshwala.faraaz.montage.analytics-flush"
  public static let minimumDelaySeconds: TimeInterval = 15 * 60

  public static func shouldScheduleFlush(
    for queue: AppGroupAnalyticsQueue = .shared
  ) -> Bool {
    if AppSettings.isRunningInPreviews {
      return false
    }

    if queue.pendingCount(includeScreenViews: false) > 0 {
      return true
    } else {
      return false
    }
  }

  public static func scheduleFlushIfNeeded(
    for queue: AppGroupAnalyticsQueue = .shared
  ) {
    scheduleFlushIfNeeded(for: queue) {
      scheduleFlushIfSupported()
    }
  }

  static func scheduleFlushIfNeeded(
    for queue: AppGroupAnalyticsQueue = .shared,
    submit: () -> Void
  ) {
    guard shouldScheduleFlush(for: queue) else {
      return
    }

    submit()
  }

  public static func scheduleFlushIfSupported() {
    guard !AppSettings.isRunningInPreviews else {
      return
    }

    let request = BGAppRefreshTaskRequest(identifier: taskIdentifier)
    request.earliestBeginDate = Date(timeIntervalSinceNow: minimumDelaySeconds)
    try? BGTaskScheduler.shared.submit(request)
  }
}

/// Share Extension `AnalyticsLogging` implementation that attempts real-time delivery via the App
/// Check-authenticated relay and falls back to the shared App Group spool directory whenever relay
/// delivery is unavailable, fails, times out, or expires.
public nonisolated struct ExtensionAnalyticsLogger: AnalyticsLogging {
  public static let shared = ExtensionAnalyticsLogger()

  private let queue: AppGroupAnalyticsQueue
  private let scheduleBackgroundFlush: Bool
  private let relayDispatcher: AnalyticsRelayDispatcher?
  private let submitBackgroundFlush: @Sendable () -> Void

  public init(
    queue: AppGroupAnalyticsQueue = .shared,
    scheduleBackgroundFlush: Bool = true
  ) {
    let defaultDispatcher: AnalyticsRelayDispatcher?
    if AppSettings.isRunningInTests || AppSettings.isRunningInPreviews {
      defaultDispatcher = nil
    } else {
      defaultDispatcher = AnalyticsRelayDispatcher.shared
    }

    self.init(
      queue: queue,
      scheduleBackgroundFlush: scheduleBackgroundFlush,
      relayDispatcher: defaultDispatcher,
      submitBackgroundFlush: {
        AnalyticsBackgroundFlushScheduler.scheduleFlushIfSupported()
      }
    )
  }

  init(
    queue: AppGroupAnalyticsQueue = .shared,
    scheduleBackgroundFlush: Bool = true,
    relayDispatcher: AnalyticsRelayDispatcher? = nil,
    submitBackgroundFlush: @escaping @Sendable () -> Void
  ) {
    self.queue = queue
    self.scheduleBackgroundFlush = scheduleBackgroundFlush
    self.relayDispatcher = relayDispatcher
    self.submitBackgroundFlush = submitBackgroundFlush
  }

  public func log(_ event: AnalyticsEvent) {
    guard !AppSettings.isRunningInPreviews else {
      return
    }

    let record = QueuedAnalyticsRecord.event(event)
    guard let relayDispatcher else {
      Self.enqueueFallbackRecords(
        [record],
        into: queue,
        scheduleBackgroundFlush: scheduleBackgroundFlush,
        submitBackgroundFlush: submitBackgroundFlush
      )
      return
    }

    relayDispatcher.dispatchEvent(record) {
      [queue, scheduleBackgroundFlush, submitBackgroundFlush] records in
      Self.enqueueFallbackRecords(
        records,
        into: queue,
        scheduleBackgroundFlush: scheduleBackgroundFlush,
        submitBackgroundFlush: submitBackgroundFlush
      )
    }
  }

  public func setUserProperty(_ property: AnalyticsUserProperty) {
    guard !AppSettings.isRunningInPreviews else {
      return
    }

    let record = QueuedAnalyticsRecord.userProperty(property)
    guard let relayDispatcher else {
      queue.enqueueRecord(record, now: record.queuedAt)
      return
    }

    relayDispatcher.stageUserProperty(record) {
      [queue, scheduleBackgroundFlush, submitBackgroundFlush] records in
      Self.enqueueFallbackRecords(
        records,
        into: queue,
        scheduleBackgroundFlush: scheduleBackgroundFlush,
        submitBackgroundFlush: submitBackgroundFlush
      )
    }
  }

  private static func enqueueFallbackRecords(
    _ records: [QueuedAnalyticsRecord],
    into queue: AppGroupAnalyticsQueue,
    scheduleBackgroundFlush: Bool,
    submitBackgroundFlush: @escaping @Sendable () -> Void
  ) {
    guard !records.isEmpty else {
      return
    }

    for record in records {
      queue.enqueueRecord(record, now: record.queuedAt)
    }

    if scheduleBackgroundFlush {
      AnalyticsBackgroundFlushScheduler.scheduleFlushIfNeeded(
        for: queue,
        submit: submitBackgroundFlush
      )
    }
  }
}
