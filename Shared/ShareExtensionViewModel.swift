import AVFoundation
import Combine
import Foundation
import Photos
import PhotosUI
import UICompatibility

/// Identifies an active or loading per-merge override chip shown above the Share Sheet action row.
enum ActiveMergeOptionChipKind: String, Hashable, Sendable {
  case highlightMode
  case backgroundMusic
  case autoTrim
}

/// Chip representation for an active or in-progress per-merge override in `ShareExtensionView`.
struct ActiveMergeOptionChip: Identifiable, Equatable, Sendable {
  let kind: ActiveMergeOptionChipKind
  let symbolName: String
  let title: String
  let isLoading: Bool
  let accessibilityRemoveLabel: String

  var id: ActiveMergeOptionChipKind {
    return kind
  }
}

/// Protocol abstracting `VideoMergeEngine` for `ShareExtensionViewModel` so Share Sheet
/// orchestration, progress gating, and cleanup can be unit tested deterministically.
public protocol VideoMerging: Actor {
  func loadClips(
    from extensionItems: [NSExtensionItem],
    maxCount: Int?,
    onProgress: (@Sendable (Int, Int) -> Void)?
  ) async throws -> [ClipItem]

  func loadClips(
    from providers: [NSItemProvider],
    assetIdentifiers: [String?],
    maxCount: Int?,
    onProgress: (@Sendable (Int, Int) -> Void)?
  ) async throws -> [ClipItem]

  func prepareClipsForMerge(
    clips: [ClipItem]
  ) async throws -> [ClipItem]

  func mergeAndSave(
    clips: [ClipItem],
    configuration: MergeConfiguration,
    onPhaseChange: (@Sendable (MergePhase) -> Void)?
  ) async throws -> MergeResult

  func makePreviewComposition(
    clips: [ClipItem],
    configuration: MergeConfiguration
  ) async throws -> PreviewCompositionSpec

  func deleteSourceAssets(localIdentifiers: [String]) async throws -> Bool
  func performSourceAssetCleanup(
    localIdentifiers: [String]
  ) async throws -> SourceCleanupExecutionResult
  nonisolated func photoLibraryAuthorizationStatus() -> PHAuthorizationStatus
  nonisolated func refreshTemporaryFilesHeartbeat(for clips: [ClipItem])
  nonisolated func cleanupTemporaryFile(for clip: ClipItem)
  nonisolated func cleanupTemporaryFiles(for clips: [ClipItem])
}

extension VideoMerging {
  public nonisolated func photoLibraryAuthorizationStatus() -> PHAuthorizationStatus {
    return .authorized
  }

  public nonisolated func refreshTemporaryFilesHeartbeat(for clips: [ClipItem]) {}

  public func prepareClipsForMerge(
    clips: [ClipItem]
  ) async throws -> [ClipItem] {
    return clips
  }
  public func loadClips(
    from extensionItems: [NSExtensionItem],
    onProgress: (@Sendable (Int, Int) -> Void)?
  ) async throws -> [ClipItem] {
    try await loadClips(from: extensionItems, maxCount: nil, onProgress: onProgress)
  }

  public func loadClips(
    from providers: [NSItemProvider],
    assetIdentifiers: [String?],
    onProgress: (@Sendable (Int, Int) -> Void)?
  ) async throws -> [ClipItem] {
    try await loadClips(
      from: providers,
      assetIdentifiers: assetIdentifiers,
      maxCount: nil,
      onProgress: onProgress
    )
  }

  public func makePreviewComposition(
    clips: [ClipItem],
    configuration: MergeConfiguration
  ) async throws -> PreviewCompositionSpec {
    guard let firstClip = clips.first else {
      throw VideoMergeError.insufficientClips
    }

    let composition = AVMutableComposition()
    return PreviewCompositionSpec(
      composition: composition,
      videoComposition: nil,
      audioMix: nil,
      playbackEndTime: nil,
      outputDuration: firstClip.duration
    )
  }

  public func performSourceAssetCleanup(
    localIdentifiers: [String]
  ) async throws -> SourceCleanupExecutionResult {
    let deleted = try await deleteSourceAssets(localIdentifiers: localIdentifiers)
    if deleted {
      return .deleted(count: localIdentifiers.count)
    } else {
      return .declined(count: localIdentifiers.count)
    }
  }
}

extension VideoMergeEngine: VideoMerging {}

/// Coordinates clip loading, reordering, removal, per-merge Auto-Trim overrides, adding extra
/// videos, and merge/save lifecycle for the Montage Share Extension.
@MainActor
final class ShareExtensionViewModel: ObservableObject {
  @Published var clipState = ShareClipListState() {
    didSet {
      if hasFinalizedSession {
        pendingCleanupClipsBox.value = []
      } else {
        pendingCleanupClipsBox.value = clipState.allLoadedClips
      }

      publishPreviewInputsIfNeeded()
    }
  }
  @Published var isLoadingClips = true
  @Published var isAddingClips = false
  @Published var isShowingVideoPicker = false
  @Published var isShowingMontagePreview = false
  @Published var trimmingClip: ClipItem?
  @Published var isAutoTrimEnabledForMerge: Bool {
    didSet {
      publishPreviewInputsIfNeeded()
    }
  }
  @Published private(set) var highlightModeForMerge: HighlightMode {
    didSet {
      publishPreviewInputsIfNeeded()
    }
  }
  @Published private(set) var isAnalyzingHighlights = false
  @Published private(set) var backgroundMusicForMerge: BackgroundMusicSelection = .none {
    didSet {
      publishPreviewInputsIfNeeded()
    }
  }
  @Published var isShowingAudioFilePicker = false
  @Published private(set) var isImportingAudioFile = false
  @Published private(set) var selectedPresetID: UUID? {
    didSet {
      publishPreviewInputsIfNeeded()
    }
  }
  @Published var loadedCount = 0
  @Published var totalToLoad = 0
  @Published var mergePhase: MergePhase?
  @Published var errorMessage: String?
  @Published var selectionFeedbackTrigger = 0
  @Published var completionFeedbackTrigger = 0

  private enum InitialInputSource {
    case extensionItems([NSExtensionItem])
    case itemProviders(providers: [NSItemProvider], assetIdentifiers: [String?])
  }

  private let initialInputSource: InitialInputSource
  private let sessionOrigin: MergeSessionOrigin
  private let settings: AppSettings
  private let engine: any VideoMerging
  private let highlightAnalyzer: any HighlightWindowAnalyzing
  private let audioImporter: any AudioFileImporting
  private let analytics: any AnalyticsLogging
  private let maxClipCount: Int
  private let completionDismissDelayMilliseconds: UInt64
  private let onCancel: () -> Void
  private let onComplete: () -> Void

  private var activeTask: Task<Void, Never>? {
    didSet {
      activeTaskBox.value = activeTask
    }
  }
  private var addClipsTask: Task<Void, Never>? {
    didSet {
      addClipsTaskBox.value = addClipsTask
    }
  }
  private var foregroundResolutionTask: Task<Void, Never>? {
    didSet {
      foregroundResolutionTaskBox.value = foregroundResolutionTask
    }
  }
  private var sessionHeartbeatTask: Task<Void, Never>? {
    didSet {
      sessionHeartbeatTaskBox.value = sessionHeartbeatTask
    }
  }
  private var highlightAnalysisTask: Task<Void, Never>? {
    didSet {
      highlightAnalysisTaskBox.value = highlightAnalysisTask
    }
  }
  private var audioImportTask: Task<Void, Never>? {
    didSet {
      audioImportTaskBox.value = audioImportTask
    }
  }
  private var stagedCustomMusicURL: URL? {
    didSet {
      pendingCustomMusicURLBox.value = stagedCustomMusicURL
    }
  }
  nonisolated private let activeTaskBox = LockedValue<Task<Void, Never>?>(nil)
  nonisolated private let addClipsTaskBox = LockedValue<Task<Void, Never>?>(nil)
  nonisolated private let foregroundResolutionTaskBox = LockedValue<Task<Void, Never>?>(nil)
  nonisolated private let sessionHeartbeatTaskBox = LockedValue<Task<Void, Never>?>(nil)
  nonisolated private let highlightAnalysisTaskBox = LockedValue<Task<Void, Never>?>(nil)
  nonisolated private let audioImportTaskBox = LockedValue<Task<Void, Never>?>(nil)
  nonisolated private let pendingCustomMusicURLBox = LockedValue<URL?>(nil)
  nonisolated private let pendingCleanupClipsBox = LockedValue<[ClipItem]>([])
  private static let sessionHeartbeatIntervalMilliseconds: UInt64 = 60_000
  private let heartbeatIntervalMilliseconds: UInt64
  private var activeLoadToken = 0
  private var activeMergeToken = 0
  private var activeAddClipsToken = 0
  private var activeForegroundResolutionToken = 0
  private var activeHighlightToken = 0
  private var activeAudioImportToken = 0
  private var highlightProfilesByClipID: [UUID: ClipHighlightProfile] = [:]
  private var selectionOrderRankByClipID: [UUID: Int] = [:]
  private var nextSelectionOrderRank = 0
  private var fullAccessCheckedClipIDs: Set<UUID> = []
  private var limitedAccessCheckedClipIDs: Set<UUID> = []
  private var limitedAccessGeneration: UInt64 = 0
  private var lastObservedPhotoAuthorizationStatus: PHAuthorizationStatus
  private var hasUserOverriddenAutoTrim = false
  private var hasUserOverriddenHighlightMode = false

  private var initialLoadedClipCount = 0
  private var reorderActionCount = 0
  private var removeActionCount = 0
  private var addedClipsTotalCount = 0
  private var loggedWarningKinds: Set<ShareSheetWarningBanner.Kind> = []
  private var everHadOrientationWarning = false
  private var everHadHeavyTrimWarning = false
  private var hasStartedInitialLoad = false
  private var hasFinalizedSession = false
  private var lastPublishedPreviewInputs: PreviewInputs?
  private let previewInputsSubject = PassthroughSubject<PreviewInputs, Never>()

  init(
    extensionItems: [NSExtensionItem],
    settings: AppSettings? = nil,
    engine: any VideoMerging = VideoMergeEngine(),
    highlightAnalyzer: any HighlightWindowAnalyzing = SmartHighlightAnalyzer.shared,
    audioImporter: any AudioFileImporting = StagedAudioFileImporter.shared,
    analytics: (any AnalyticsLogging)? = nil,
    maxClipCount: Int? = nil,
    completionDismissDelayMilliseconds: UInt64 = 1100,
    heartbeatIntervalMilliseconds: UInt64? = nil,
    onCancel: @escaping () -> Void,
    onComplete: @escaping () -> Void
  ) {
    self.initialInputSource = .extensionItems(extensionItems)
    self.sessionOrigin = .shareExtension
    let resolvedSettings = settings ?? AppSettings()
    self.settings = resolvedSettings
    self.isAutoTrimEnabledForMerge = resolvedSettings.autoTrimEnabled
    self.highlightModeForMerge = resolvedSettings.highlightMode

    self.engine = engine
    self.highlightAnalyzer = highlightAnalyzer
    self.audioImporter = audioImporter
    self.lastObservedPhotoAuthorizationStatus = engine.photoLibraryAuthorizationStatus()
    if let analytics {
      self.analytics = analytics
    } else if AppSettings.isRunningInTests || AppSettings.isRunningInPreviews {
      self.analytics = NoOpAnalyticsLogger()
    } else {
      self.analytics = ExtensionAnalyticsLogger.shared
    }

    self.maxClipCount = max(1, maxClipCount ?? ShareExtensionLimits.maxClipCount)
    self.completionDismissDelayMilliseconds = completionDismissDelayMilliseconds
    self.heartbeatIntervalMilliseconds =
      heartbeatIntervalMilliseconds ?? Self.sessionHeartbeatIntervalMilliseconds
    self.onCancel = onCancel
    self.onComplete = onComplete
    syncUnresolvedHighFrameRateSingleClipFlag()
  }

  init(
    providers: [NSItemProvider],
    assetIdentifiers: [String?] = [],
    sessionOrigin: MergeSessionOrigin = .hostApp,
    settings: AppSettings? = nil,
    engine: any VideoMerging = VideoMergeEngine(),
    highlightAnalyzer: any HighlightWindowAnalyzing = SmartHighlightAnalyzer.shared,
    audioImporter: any AudioFileImporting = StagedAudioFileImporter.shared,
    analytics: (any AnalyticsLogging)? = nil,
    maxClipCount: Int? = nil,
    completionDismissDelayMilliseconds: UInt64 = 1100,
    heartbeatIntervalMilliseconds: UInt64? = nil,
    onCancel: @escaping () -> Void,
    onComplete: @escaping () -> Void
  ) {
    self.initialInputSource = .itemProviders(
      providers: providers,
      assetIdentifiers: assetIdentifiers
    )
    self.sessionOrigin = sessionOrigin
    let resolvedSettings = settings ?? AppSettings()
    self.settings = resolvedSettings
    self.isAutoTrimEnabledForMerge = resolvedSettings.autoTrimEnabled
    self.highlightModeForMerge = resolvedSettings.highlightMode

    self.engine = engine
    self.highlightAnalyzer = highlightAnalyzer
    self.audioImporter = audioImporter
    self.lastObservedPhotoAuthorizationStatus = engine.photoLibraryAuthorizationStatus()
    if let analytics {
      self.analytics = analytics
    } else if AppSettings.isRunningInTests || AppSettings.isRunningInPreviews {
      self.analytics = NoOpAnalyticsLogger()
    } else {
      self.analytics = ExtensionAnalyticsLogger.shared
    }

    self.maxClipCount = max(1, maxClipCount ?? ShareExtensionLimits.maxClipCount)
    self.completionDismissDelayMilliseconds = completionDismissDelayMilliseconds
    self.heartbeatIntervalMilliseconds =
      heartbeatIntervalMilliseconds ?? Self.sessionHeartbeatIntervalMilliseconds
    self.onCancel = onCancel
    self.onComplete = onComplete
    syncUnresolvedHighFrameRateSingleClipFlag()
  }

  deinit {
    activeTaskBox.value?.cancel()
    addClipsTaskBox.value?.cancel()
    foregroundResolutionTaskBox.value?.cancel()
    sessionHeartbeatTaskBox.value?.cancel()
    highlightAnalysisTaskBox.value?.cancel()
    audioImportTaskBox.value?.cancel()
    if let customMusicURL = pendingCustomMusicURLBox.value {
      audioImporter.cleanupImportedAudioFile(at: customMusicURL)
    }

    let remainingClips = pendingCleanupClipsBox.value
    if !remainingClips.isEmpty {
      engine.cleanupTemporaryFiles(for: remainingClips)
    }
  }

  // MARK: - Derived Presentation State

  var isMerging: Bool {
    guard let mergePhase else {
      return false
    }

    if mergePhase == .completed {
      return false
    } else {
      return true
    }
  }

  var isCompleted: Bool {
    return mergePhase == .completed
  }

  var isInteractionDisabled: Bool {
    if isMerging
      || isCompleted
      || isAddingClips
      || isShowingVideoPicker
      || isShowingAudioFilePicker
      || isImportingAudioFile
      || isShowingMontagePreview
      || trimmingClip != nil
    {
      return true
    } else {
      return false
    }
  }

  var blocksInteractiveDismissal: Bool {
    if isMerging || isCompleted {
      return true
    } else {
      return false
    }
  }

  var configuration: MergeConfiguration {
    makeEffectiveConfiguration()
  }

  var autoTrimInterval: TrimInterval {
    return configuration.autoTrimInterval
  }

  var availablePresets: [MergePreset] {
    return settings.savedPresets
  }

  var showsPresetRow: Bool {
    if settings.savedPresets.isEmpty {
      return false
    } else {
      return true
    }
  }

  var selectedPreset: MergePreset? {
    guard let selectedPresetID else {
      return nil
    }

    return settings.savedPresets.first(where: { $0.id == selectedPresetID })
  }

  var remainingClipCapacity: Int {
    max(0, maxClipCount - clipState.clips.count)
  }

  var canAddMoreClips: Bool {
    return remainingClipCapacity > 0
  }

  var estimatedOutputDuration: TimeInterval {
    configuration.estimatedOutputDuration(
      forMediaDurations: clipState.clips.map(\.mediaDuration)
    )
  }

  var previewInputs: PreviewInputs {
    PreviewInputs(clips: clipState.clips, configuration: configuration)
  }

  var previewInputsPublisher: AnyPublisher<PreviewInputs, Never> {
    previewInputsSubject.eraseToAnyPublisher()
  }

  var displayedErrorMessage: String? {
    if let errorMessage {
      return errorMessage
    }

    if isAnalyzingHighlights {
      return nil
    }

    return clipState.noticeMessage(for: configuration)
  }

  var loadingProgressTitle: String {
    if totalToLoad > 0 {
      return "Loading Clip \(loadedCount) of \(totalToLoad)…"
    } else {
      return "Loading Clips…"
    }
  }

  var loadingProgressSubtitle: String {
    if totalToLoad == 1 {
      return "Preparing video…"
    } else {
      return "Preparing videos for quick reordering…"
    }
  }

  var canSave: Bool {
    if isInteractionDisabled || isAnalyzingHighlights {
      return false
    }

    return clipState.canSave(with: configuration)
  }

  var canInteractWithOptionChips: Bool {
    if isMerging
      || isCompleted
      || isAddingClips
      || isShowingVideoPicker
      || isShowingAudioFilePicker
      || isShowingMontagePreview
      || trimmingClip != nil
    {
      return false
    } else {
      return true
    }
  }

  var activeOptionsBadgeCount: Int {
    var count = 0

    if highlightModeForMerge.isEnabled || isAnalyzingHighlights {
      count += 1
    }

    if backgroundMusicForMerge.isEnabled || isImportingAudioFile {
      count += 1
    }

    if isAutoTrimEnabledForMerge {
      count += 1
    }

    return count
  }

  var activeOptionChips: [ActiveMergeOptionChip] {
    var chips: [ActiveMergeOptionChip] = []
    let activePreset = selectedPreset
    let presetMusic = activePreset?.backgroundMusic.resolvedSelection(
      in: settings.presetAudioDirectoryURL
    )

    if isAnalyzingHighlights {
      let loadingTitle: String
      if let seconds = highlightModeForMerge.targetDurationSeconds {
        loadingTitle = "Finding \(Int(seconds))s highlights…"
      } else {
        loadingTitle = "Finding highlights…"
      }

      chips.append(
        ActiveMergeOptionChip(
          kind: .highlightMode,
          symbolName: "bolt.fill",
          title: loadingTitle,
          isLoading: true,
          accessibilityRemoveLabel: "Turn off Highlight Mode"
        )
      )
    } else if let seconds = highlightModeForMerge.targetDurationSeconds {
      if activePreset == nil || activePreset?.highlightMode != highlightModeForMerge {
        chips.append(
          ActiveMergeOptionChip(
            kind: .highlightMode,
            symbolName: "bolt.fill",
            title: "Highlight \(Int(seconds))s",
            isLoading: false,
            accessibilityRemoveLabel: "Turn off Highlight Mode"
          )
        )
      }
    }

    if isImportingAudioFile {
      chips.append(
        ActiveMergeOptionChip(
          kind: .backgroundMusic,
          symbolName: "music.note",
          title: "Loading audio…",
          isLoading: true,
          accessibilityRemoveLabel: "Cancel audio import"
        )
      )
    } else if backgroundMusicForMerge.isEnabled {
      if activePreset == nil || presetMusic != backgroundMusicForMerge {
        let displayName = backgroundMusicForMerge.displayName
        chips.append(
          ActiveMergeOptionChip(
            kind: .backgroundMusic,
            symbolName: "music.note",
            title: displayName,
            isLoading: false,
            accessibilityRemoveLabel: "Remove Background Music, \(displayName)"
          )
        )
      }
    }

    if isAutoTrimEnabledForMerge {
      if activePreset == nil || activePreset?.autoTrimEnabled != true {
        chips.append(
          ActiveMergeOptionChip(
            kind: .autoTrim,
            symbolName: "scissors",
            title: "Auto-Trim \(autoTrimInterval.rawValue)s",
            isLoading: false,
            accessibilityRemoveLabel: "Turn off Auto-Trim"
          )
        )
      }
    }

    return chips
  }

  func clearOptionChip(_ kind: ActiveMergeOptionChipKind) {
    guard canInteractWithOptionChips, !hasFinalizedSession else {
      return
    }

    switch kind {
    case .highlightMode:
      _ = setHighlightModeForMerge(.off)

    case .backgroundMusic:
      if isImportingAudioFile {
        cancelAudioImport()
        refreshSessionHeartbeat()
        selectionFeedbackTrigger += 1
        return
      }

      setBackgroundMusicForMerge(.none)

    case .autoTrim:
      setAutoTrimForMerge(false)
    }
  }

  // MARK: - Lifecycle Actions

  @discardableResult
  func refreshSettingsFromForeground() -> Task<Void, Never>? {
    guard !isMerging, !isCompleted, !hasFinalizedSession else {
      return nil
    }

    settings.reload()
    if !hasUserOverriddenAutoTrim {
      isAutoTrimEnabledForMerge = settings.autoTrimEnabled
    }

    if let activeID = selectedPresetID,
      !settings.savedPresets.contains(where: { $0.id == activeID })
    {
      _ = selectPreset(withID: nil)
    } else if !hasUserOverriddenHighlightMode, highlightModeForMerge != settings.highlightMode {
      highlightModeForMerge = settings.highlightMode
      if hasStartedInitialLoad, !isLoadingClips {
        _ = scheduleHighlightAnalysisIfNeeded(for: settings.highlightMode)
      }
    }

    let currentAuthStatus = engine.photoLibraryAuthorizationStatus()
    let didAuthStatusChange = currentAuthStatus != lastObservedPhotoAuthorizationStatus
    lastObservedPhotoAuthorizationStatus = currentAuthStatus
    if currentAuthStatus.allowsPhotoAccess,
      errorMessage == VideoMergeError.photoLibraryAccessDenied.localizedDescription
    {
      errorMessage = nil
    }

    if currentAuthStatus == .limited || didAuthStatusChange {
      limitedAccessCheckedClipIDs.removeAll()
      limitedAccessGeneration += 1
      cancelForegroundPhotoResolution()
    }

    var resolutionTask: Task<Void, Never>?
    if hasStartedInitialLoad, !isLoadingClips {
      refreshSessionHeartbeat()
      startSessionHeartbeatLoopIfNeeded()
      resolutionTask = scheduleForegroundPhotoResolutionIfNeeded()
    }

    syncUnresolvedHighFrameRateSingleClipFlag()
    publishPreviewInputsIfNeeded()
    objectWillChange.send()
    if hasStartedInitialLoad, !isLoadingClips {
      analytics.syncSettingsProperties(from: settings.makeConfiguration())
      recordActiveWarningsIfNeeded()
    }

    return resolutionTask
  }

  func handleSceneDidEnterBackground() {
    guard !hasFinalizedSession, !isCompleted else {
      stopSessionHeartbeatLoop()
      return
    }

    refreshSessionHeartbeat()
    stopSessionHeartbeatLoop()
  }

  func loadSharedClips() async {
    guard !hasStartedInitialLoad, !hasFinalizedSession else {
      return
    }

    hasStartedInitialLoad = true
    let loadStartTime = ProcessInfo.processInfo.systemUptime
    settings.reload()
    if !hasUserOverriddenAutoTrim {
      isAutoTrimEnabledForMerge = settings.autoTrimEnabled
    }

    if !hasUserOverriddenHighlightMode {
      highlightModeForMerge = settings.highlightMode
    }

    activeLoadToken += 1
    let token = activeLoadToken

    objectWillChange.send()
    isLoadingClips = true
    errorMessage = nil

    let screenName: String
    if sessionOrigin == .hostApp {
      screenName = "host_merge_sheet"
    } else {
      screenName = "share_sheet"
    }

    analytics.log(.screenView(screenName: screenName, screenClass: "ShareExtensionView"))
    analytics.syncSettingsProperties(from: settings.makeConfiguration())

    do {
      let progressHandler: @Sendable (Int, Int) -> Void = { [weak self] current, total in
        Task { @MainActor [weak self] in
          guard let self, !self.hasFinalizedSession, self.activeLoadToken == token else {
            return
          }

          self.loadedCount = current
          self.totalToLoad = total
        }
      }

      let authBeforeLoad = engine.photoLibraryAuthorizationStatus()
      if authBeforeLoad != lastObservedPhotoAuthorizationStatus {
        lastObservedPhotoAuthorizationStatus = authBeforeLoad
        limitedAccessCheckedClipIDs.removeAll()
        limitedAccessGeneration += 1
      }

      let limitedGenerationBeforeLoad = limitedAccessGeneration
      let loadedClips: [ClipItem]
      switch initialInputSource {
      case .extensionItems(let extensionItems):
        loadedClips = try await engine.loadClips(
          from: extensionItems,
          maxCount: maxClipCount,
          onProgress: progressHandler
        )

      case .itemProviders(let providers, let assetIdentifiers):
        loadedClips = try await engine.loadClips(
          from: providers,
          assetIdentifiers: assetIdentifiers,
          maxCount: maxClipCount,
          onProgress: progressHandler
        )
      }

      guard !Task.isCancelled, !hasFinalizedSession, activeLoadToken == token else {
        engine.cleanupTemporaryFiles(for: loadedClips)
        return
      }

      let loaded = clampLoadedClips(loadedClips, limit: maxClipCount)
      recordSelectionOrderRanks(for: loaded)

      let orderedClips = settings.defaultClipOrder.sorted(loaded)
      recordCheckedClips(
        orderedClips,
        preOperationAuthStatus: authBeforeLoad,
        preOperationLimitedGeneration: limitedGenerationBeforeLoad
      )
      clipState.load(orderedClips)
      refreshSessionHeartbeat()
      startSessionHeartbeatLoopIfNeeded()
      _ = scheduleForegroundPhotoResolutionIfNeeded()
      syncUnresolvedHighFrameRateSingleClipFlag()
      if highlightModeForMerge.isEnabled {
        _ = scheduleHighlightAnalysisIfNeeded(for: highlightModeForMerge)
      }

      initialLoadedClipCount = orderedClips.count

      let elapsedMilliseconds = max(
        0,
        Int(((ProcessInfo.processInfo.systemUptime - loadStartTime) * 1000.0).rounded())
      )
      let currentConfig = configuration
      let orientationAudit = clipState.orientationAudit
      let totalInputDuration = orderedClips.reduce(0.0) { $0 + $1.duration }
      let staticPhotoClipCount = orderedClips.filter(\.isStaticPhoto).count

      analytics.log(
        .shareSheetOpened(
          ShareSheetOpenedPayload(
            initialClipCount: orderedClips.count,
            mode: ShareSessionMode.classify(clipState: clipState, configuration: currentConfig),
            totalInputDuration: totalInputDuration,
            referenceOrientation: orientationAudit?.referenceOrientation
              ?? orderedClips.first?.orientation,
            orientationMismatchCount: orientationAudit?.mismatchCount ?? 0,
            hasHeavyTrimWarning: clipState.trimAudit(for: currentConfig) != nil,
            hasSingleClipTrimWarning: clipState.singleClipTrimPlan(for: currentConfig) != nil,
            configuration: currentConfig,
            loadDurationMilliseconds: elapsedMilliseconds,
            origin: sessionOrigin,
            staticPhotoClipCount: staticPhotoClipCount
          )
        )
      )
      recordActiveWarningsIfNeeded()
    } catch is CancellationError {
      return
    } catch {
      guard !Task.isCancelled, !hasFinalizedSession, activeLoadToken == token else {
        return
      }

      errorMessage = error.localizedDescription
      analytics.log(
        .shareLoadFailed(
          source: .initialShare,
          errorCategory: AnalyticsErrorClassifier.category(for: error)
        )
      )
    }

    if activeLoadToken == token, !hasFinalizedSession {
      isLoadingClips = false
    }
  }

  func presentVideoPicker() {
    guard !isInteractionDisabled, canAddMoreClips else {
      return
    }

    analytics.log(
      .shareAddVideoTapped(
        currentClipCount: clipState.clips.count,
        remainingCapacity: remainingClipCapacity,
        autoTrimInterval: autoTrimInterval
      )
    )
    refreshSessionHeartbeat()
    isShowingVideoPicker = true
  }

  func presentMontagePreview() {
    guard !isInteractionDisabled, !clipState.clips.isEmpty, !hasFinalizedSession else {
      return
    }

    refreshSessionHeartbeat()
    selectionFeedbackTrigger += 1
    analytics.log(
      .sharePreviewOpened(
        clipCount: clipState.clips.count,
        estimatedDuration: estimatedOutputDuration
      )
    )
    lastPublishedPreviewInputs = previewInputs
    isShowingMontagePreview = true
  }

  func dismissMontagePreview() {
    isShowingMontagePreview = false
  }

  func makePreviewPlayerItem() async throws -> AVPlayerItem {
    let currentClips = clipState.clips
    let currentConfig = configuration
    let spec = try await engine.makePreviewComposition(
      clips: currentClips,
      configuration: currentConfig
    )
    return spec.makePlayerItem()
  }

  func setAutoTrimForMerge(_ isEnabled: Bool) {
    guard !isInteractionDisabled else {
      return
    }

    guard isAutoTrimEnabledForMerge != isEnabled else {
      return
    }

    hasUserOverriddenAutoTrim = true
    isAutoTrimEnabledForMerge = isEnabled
    errorMessage = nil
    refreshSessionHeartbeat()
    selectionFeedbackTrigger += 1

    analytics.log(
      .shareAutoTrimToggled(
        isEnabledForMerge: isEnabled,
        clipCount: clipState.clips.count,
        autoTrimInterval: autoTrimInterval
      )
    )
    recordActiveWarningsIfNeeded()
  }

  func toggleAutoTrimForMerge() {
    setAutoTrimForMerge(!isAutoTrimEnabledForMerge)
  }

  /// Selects a per-merge Smart Highlight Mode window (or `.off`) and schedules sequential
  /// on-device analysis for any video clips not yet scored in this session.
  @discardableResult
  func setHighlightModeForMerge(_ mode: HighlightMode) -> Task<Void, Never>? {
    guard !isInteractionDisabled, !hasFinalizedSession else {
      return nil
    }

    guard highlightModeForMerge != mode else {
      return nil
    }

    hasUserOverriddenHighlightMode = true
    highlightModeForMerge = mode
    errorMessage = nil
    refreshSessionHeartbeat()
    selectionFeedbackTrigger += 1

    analytics.log(
      .shareHighlightModeChanged(
        mode: mode,
        clipCount: clipState.clips.count
      )
    )

    guard mode.isEnabled else {
      cancelHighlightAnalysis()
      clipState.clearAllHighlightTrims()
      recordActiveWarningsIfNeeded()
      return nil
    }

    return scheduleHighlightAnalysisIfNeeded(for: mode)
  }

  /// Selects a per-merge background music bed (`.none` or a built-in mood) and cleans up any
  /// previously staged custom audio file that is no longer active.
  func setBackgroundMusicForMerge(_ selection: BackgroundMusicSelection) {
    guard !isInteractionDisabled, !hasFinalizedSession else {
      return
    }

    guard backgroundMusicForMerge != selection else {
      return
    }

    let retainedCustomURL: URL?
    if case .customFile(let url, _) = selection {
      retainedCustomURL = url
    } else {
      retainedCustomURL = nil
    }

    if let previousURL = stagedCustomMusicURL, previousURL != retainedCustomURL {
      audioImporter.cleanupImportedAudioFile(at: previousURL)
    }

    stagedCustomMusicURL = retainedCustomURL
    backgroundMusicForMerge = selection
    errorMessage = nil
    refreshSessionHeartbeat()
    selectionFeedbackTrigger += 1

    analytics.log(
      .shareBackgroundMusicChanged(
        selection: selection.analyticsValue,
        clipCount: clipState.clips.count
      )
    )
  }

  func presentAudioFilePicker() {
    guard !isInteractionDisabled, !hasFinalizedSession else {
      return
    }

    refreshSessionHeartbeat()
    isShowingAudioFilePicker = true
  }

  @discardableResult
  func handlePickedAudioFile(_ pickedURL: URL?) -> Task<Void, Never>? {
    isShowingAudioFilePicker = false
    guard
      let pickedURL,
      !isMerging,
      !isCompleted,
      !hasFinalizedSession
    else {
      return nil
    }

    cancelAudioImport()
    activeAudioImportToken += 1
    let token = activeAudioImportToken
    let importer = self.audioImporter

    isImportingAudioFile = true
    errorMessage = nil

    let task = Task { @MainActor [weak self] in
      do {
        let imported = try await importer.importAudioFile(from: pickedURL)
        guard
          let self,
          !Task.isCancelled,
          !self.hasFinalizedSession,
          !self.isMerging,
          !self.isCompleted,
          self.activeAudioImportToken == token
        else {
          importer.cleanupImportedAudioFile(at: imported.stagedURL)
          return
        }

        if let previousURL = self.stagedCustomMusicURL, previousURL != imported.stagedURL {
          importer.cleanupImportedAudioFile(at: previousURL)
        }

        self.audioImportTask = nil
        self.isImportingAudioFile = false
        self.stagedCustomMusicURL = imported.stagedURL
        self.backgroundMusicForMerge = .customFile(
          url: imported.stagedURL,
          displayName: imported.displayName
        )
        self.refreshSessionHeartbeat()
        self.selectionFeedbackTrigger += 1
        self.analytics.log(
          .shareBackgroundMusicChanged(
            selection: "custom_file",
            clipCount: self.clipState.clips.count
          )
        )
      } catch is CancellationError {
        if let self, self.activeAudioImportToken == token {
          self.audioImportTask = nil
          self.isImportingAudioFile = false
        }

        return
      } catch {
        if let self, !self.hasFinalizedSession, self.activeAudioImportToken == token {
          self.audioImportTask = nil
          self.isImportingAudioFile = false
          self.errorMessage = error.localizedDescription
          self.analytics.log(
            .shareLoadFailed(
              source: .audioFilePicker,
              errorCategory: AnalyticsErrorClassifier.category(for: error)
            )
          )
        }
      }
    }
    audioImportTask = task
    return task
  }

  /// Selects a saved `MergePreset` (applying all of its preferences) or resets every per-merge
  /// control back to the original Host App defaults when `presetID` is `nil`.
  @discardableResult
  func selectPreset(withID presetID: UUID?) -> Task<Void, Never>? {
    guard !isInteractionDisabled, !hasFinalizedSession else {
      return nil
    }

    guard let presetID else {
      let alreadyAtDefault =
        selectedPresetID == nil
        && !hasUserOverriddenAutoTrim
        && !hasUserOverriddenHighlightMode
        && backgroundMusicForMerge == .none
      if alreadyAtDefault {
        return nil
      }

      cancelAudioImport()
      cleanupStagedCustomMusicFile()

      selectedPresetID = nil
      hasUserOverriddenAutoTrim = false
      hasUserOverriddenHighlightMode = false
      isAutoTrimEnabledForMerge = settings.autoTrimEnabled
      backgroundMusicForMerge = .none
      applyClipOrder(settings.defaultClipOrder)
      highlightModeForMerge = settings.highlightMode
      errorMessage = nil
      refreshSessionHeartbeat()
      selectionFeedbackTrigger += 1

      analytics.log(
        .sharePresetSelected(
          isNone: true,
          clipCount: clipState.clips.count
        )
      )

      if settings.highlightMode.isEnabled {
        return scheduleHighlightAnalysisIfNeeded(for: settings.highlightMode)
      } else {
        cancelHighlightAnalysis()
        clipState.clearAllHighlightTrims()
        recordActiveWarningsIfNeeded()
        return nil
      }
    }

    guard let preset = settings.savedPresets.first(where: { $0.id == presetID }) else {
      return nil
    }

    cancelAudioImport()
    cleanupStagedCustomMusicFile()

    selectedPresetID = preset.id
    hasUserOverriddenAutoTrim = true
    hasUserOverriddenHighlightMode = true
    isAutoTrimEnabledForMerge = preset.autoTrimEnabled
    backgroundMusicForMerge = preset.backgroundMusic.resolvedSelection(
      in: settings.presetAudioDirectoryURL
    )
    applyClipOrder(preset.defaultClipOrder)
    highlightModeForMerge = preset.highlightMode
    errorMessage = nil
    refreshSessionHeartbeat()
    selectionFeedbackTrigger += 1

    analytics.log(
      .sharePresetSelected(
        isNone: false,
        clipCount: clipState.clips.count
      )
    )

    if preset.highlightMode.isEnabled {
      return scheduleHighlightAnalysisIfNeeded(for: preset.highlightMode)
    } else {
      cancelHighlightAnalysis()
      clipState.clearAllHighlightTrims()
      recordActiveWarningsIfNeeded()
      return nil
    }
  }

  func handlePickedVideos(_ results: [PHPickerResult]) {
    isShowingVideoPicker = false
    guard !isMerging, !isCompleted, !hasFinalizedSession, !results.isEmpty else {
      return
    }

    addClips(
      from: results.map(\.itemProvider),
      assetIdentifiers: results.map(\.assetIdentifier)
    )
  }

  @discardableResult
  func addClips(
    from providers: [NSItemProvider],
    assetIdentifiers: [String?] = []
  ) -> Task<Void, Never>? {
    isShowingVideoPicker = false
    guard !isMerging, !isCompleted, !hasFinalizedSession else {
      return nil
    }

    let capacity = remainingClipCapacity
    guard !providers.isEmpty, capacity > 0 else {
      return nil
    }

    addClipsTask?.cancel()
    activeAddClipsToken += 1
    let token = activeAddClipsToken

    isAddingClips = true
    errorMessage = nil

    let engine = self.engine
    let authBeforeAdd = engine.photoLibraryAuthorizationStatus()
    if authBeforeAdd != lastObservedPhotoAuthorizationStatus {
      lastObservedPhotoAuthorizationStatus = authBeforeAdd
      limitedAccessCheckedClipIDs.removeAll()
      limitedAccessGeneration += 1
    }

    let limitedGenerationBeforeAdd = limitedAccessGeneration
    let task = Task { @MainActor [weak self] in
      do {
        let loadedClips = try await engine.loadClips(
          from: providers,
          assetIdentifiers: assetIdentifiers,
          maxCount: capacity,
          onProgress: nil
        )
        guard
          let self,
          !Task.isCancelled,
          !self.hasFinalizedSession,
          !self.isMerging,
          !self.isCompleted,
          self.activeAddClipsToken == token
        else {
          engine.cleanupTemporaryFiles(for: loadedClips)
          return
        }

        let loaded = self.clampLoadedClips(loadedClips, limit: self.remainingClipCapacity)

        if !loaded.isEmpty {
          let hadHeavyTrimBefore = self.clipState.trimAudit(for: self.configuration) != nil
          self.recordSelectionOrderRanks(for: loaded)
          self.recordCheckedClips(
            loaded,
            preOperationAuthStatus: authBeforeAdd,
            preOperationLimitedGeneration: limitedGenerationBeforeAdd
          )
          self.clipState.append(loaded)
          self.refreshSessionHeartbeat()
          self.startSessionHeartbeatLoopIfNeeded()
          _ = self.scheduleForegroundPhotoResolutionIfNeeded()
          self.syncUnresolvedHighFrameRateSingleClipFlag()
          if self.highlightModeForMerge.isEnabled {
            _ = self.scheduleHighlightAnalysisIfNeeded(for: self.highlightModeForMerge)
          }

          self.addedClipsTotalCount += loaded.count
          self.selectionFeedbackTrigger += 1

          let hasHeavyTrimAfter = self.clipState.trimAudit(for: self.configuration) != nil
          let resolvedHeavyTrim = hadHeavyTrimBefore && !hasHeavyTrimAfter
          self.analytics.log(
            .shareVideosAdded(
              addedClipCount: loaded.count,
              totalClipCount: self.clipState.clips.count,
              resolvedHeavyTrim: resolvedHeavyTrim
            )
          )
          self.recordActiveWarningsIfNeeded()
        }
      } catch is CancellationError {
        if let self, self.activeAddClipsToken == token {
          self.isAddingClips = false
        }

        return
      } catch {
        if let self, !self.hasFinalizedSession, self.activeAddClipsToken == token {
          self.errorMessage = error.localizedDescription
          self.analytics.log(
            .shareLoadFailed(
              source: .addVideoPicker,
              errorCategory: AnalyticsErrorClassifier.category(for: error)
            )
          )
        }
      }

      if let self, self.activeAddClipsToken == token {
        self.isAddingClips = false
      }
    }
    addClipsTask = task
    return task
  }

  func reorderClips(orderedIDs: [UUID]) {
    guard !isInteractionDisabled, !hasFinalizedSession else {
      return
    }

    let previousIDs = clipState.clips.map(\.id)
    let preConfig = configuration
    let hadMismatchBefore = clipState.orientationAudit?.hasMismatches ?? false
    let hadHeavyTrimBefore = clipState.trimAudit(for: preConfig) != nil

    clipState.reorder(to: orderedIDs)
    errorMessage = nil
    refreshSessionHeartbeat()
    selectionFeedbackTrigger += 1

    if clipState.clips.map(\.id) != previousIDs {
      reorderActionCount += 1
      let postConfig = configuration
      let hasMismatchAfter = clipState.orientationAudit?.hasMismatches ?? false
      let hasHeavyTrimAfter = clipState.trimAudit(for: postConfig) != nil

      analytics.log(
        .shareClipsReordered(
          clipCount: clipState.clips.count,
          resolvedOrientationMismatch: hadMismatchBefore && !hasMismatchAfter,
          resolvedHeavyTrim: hadHeavyTrimBefore && !hasHeavyTrimAfter
        )
      )
      recordActiveWarningsIfNeeded()
    }
  }

  func removeClip(withID id: UUID) {
    guard !isInteractionDisabled, !hasFinalizedSession else {
      return
    }

    let preConfig = configuration
    let preOrientationAudit = clipState.orientationAudit
    let hadMismatchBefore = preOrientationAudit?.hasMismatches ?? false
    let wasOrientationMismatched = preOrientationAudit?.mismatchedClipIDs.contains(id) ?? false
    let wasHeavilyTrimmed =
      clipState.trimImpacts(for: preConfig).first(where: { $0.clipID == id })?.isHeavyTrim ?? false

    guard let removedClip = clipState.removeClip(withID: id) else {
      return
    }

    highlightProfilesByClipID.removeValue(forKey: id)
    selectionOrderRankByClipID.removeValue(forKey: id)
    removeActionCount += 1
    errorMessage = nil
    engine.cleanupTemporaryFile(for: removedClip)
    refreshSessionHeartbeat()
    selectionFeedbackTrigger += 1

    let hasMismatchAfter = clipState.orientationAudit?.hasMismatches ?? false
    analytics.log(
      .shareClipRemoved(
        remainingClipCount: clipState.clips.count,
        wasOrientationMismatched: wasOrientationMismatched,
        wasHeavilyTrimmed: wasHeavilyTrimmed,
        resolvedOrientationMismatch: hadMismatchBefore && !hasMismatchAfter
      )
    )
    recordActiveWarningsIfNeeded()
  }

  func toggleMuteClip(withID id: UUID) {
    guard !isInteractionDisabled, !hasFinalizedSession else {
      return
    }

    guard let isMuted = clipState.toggleMute(forClipWithID: id) else {
      return
    }

    errorMessage = nil
    refreshSessionHeartbeat()
    selectionFeedbackTrigger += 1

    let mutedCount = clipState.clips.filter(\.isMuted).count
    analytics.log(
      .shareClipMuteToggled(
        isMuted: isMuted,
        mutedClipCount: mutedCount,
        clipCount: clipState.clips.count
      )
    )
  }

  func presentClipTrim(forClipWithID id: UUID) {
    guard !isInteractionDisabled, !hasFinalizedSession else {
      return
    }

    guard let clip = clipState.clips.first(where: { $0.id == id }), clip.canManualTrim else {
      return
    }

    refreshSessionHeartbeat()
    selectionFeedbackTrigger += 1
    trimmingClip = clip
  }

  func dismissClipTrim() {
    trimmingClip = nil
  }

  func applyManualTrim(_ trimRange: ClipTrimRange?, forClipWithID id: UUID) {
    trimmingClip = nil
    guard !isInteractionDisabled, !hasFinalizedSession else {
      return
    }

    guard let previousClip = clipState.clips.first(where: { $0.id == id }) else {
      return
    }

    let previousTrim = previousClip.manualTrimRange
    guard let updatedClip = clipState.setManualTrim(trimRange, forClipWithID: id) else {
      return
    }

    guard updatedClip.manualTrimRange != previousTrim else {
      return
    }

    errorMessage = nil
    refreshSessionHeartbeat()
    selectionFeedbackTrigger += 1

    let isReset: Bool
    if updatedClip.manualTrimRange == nil {
      isReset = true
    } else {
      isReset = false
    }

    let trimmedCount = clipState.clips.filter(\.isManuallyTrimmed).count
    analytics.log(
      .shareClipTrimmed(
        isReset: isReset,
        trimmedClipCount: trimmedCount,
        clipCount: clipState.clips.count
      )
    )
    recordActiveWarningsIfNeeded()
  }

  func resetManualTrim(forClipWithID id: UUID) {
    applyManualTrim(nil, forClipWithID: id)
  }

  @discardableResult
  func startMerge() -> Task<Void, Never>? {
    guard !isInteractionDisabled, !isAnalyzingHighlights, !hasFinalizedSession else {
      return nil
    }

    syncUnresolvedHighFrameRateSingleClipFlag()
    let config = makeEffectiveConfiguration()
    guard clipState.canSave(with: config) else {
      return nil
    }

    cancelForegroundPhotoResolution()
    refreshSessionHeartbeat()
    let initialClips = clipState.clips
    let requiresSaveTimeSloMoPreparation = needsSaveTimeSloMoPreparation(for: initialClips)
    let preSingleClipTrimPlan = clipState.singleClipTrimPlan(for: config)
    let preTrimAudit = clipState.trimAudit(for: config)
    let preHeavyClipIDs = Set(preTrimAudit?.heavilyTrimmedClips.map(\.clipID) ?? [])
    let preRemovedClipIDs = Set(
      preTrimAudit?.heavilyTrimmedClips.filter(\.isCompletelyRemoved).map(\.clipID) ?? []
    )
    let baseAutoTrimEnabled = selectedPreset?.autoTrimEnabled ?? settings.autoTrimEnabled
    let isAutoTrimSkippedOverride = baseAutoTrimEnabled && !isAutoTrimEnabledForMerge

    errorMessage = nil
    mergePhase = .preparing

    if !requiresSaveTimeSloMoPreparation {
      logMergeStarted(
        for: initialClips,
        configuration: config,
        isAutoTrimSkippedOverride: isAutoTrimSkippedOverride
      )
    }

    activeMergeToken += 1
    let token = activeMergeToken

    let task = Task { @MainActor [weak self] in
      guard let self else {
        return
      }

      var mergeClips = initialClips
      if requiresSaveTimeSloMoPreparation {
        do {
          let authBeforePrepare = self.engine.photoLibraryAuthorizationStatus()
          if authBeforePrepare != self.lastObservedPhotoAuthorizationStatus {
            self.lastObservedPhotoAuthorizationStatus = authBeforePrepare
            self.limitedAccessCheckedClipIDs.removeAll()
            self.limitedAccessGeneration += 1
          }

          let limitedGenerationBeforePrepare = self.limitedAccessGeneration
          let preparedClips = try await self.engine.prepareClipsForMerge(clips: initialClips)
          guard
            !Task.isCancelled,
            !self.hasFinalizedSession,
            self.activeMergeToken == token
          else {
            return
          }

          let postAuthStatus = self.engine.photoLibraryAuthorizationStatus()
          let effectivePreAuthStatus: PHAuthorizationStatus
          if authBeforePrepare == .notDetermined,
            self.limitedAccessGeneration == limitedGenerationBeforePrepare
          {
            self.lastObservedPhotoAuthorizationStatus = postAuthStatus
            effectivePreAuthStatus = postAuthStatus
          } else {
            effectivePreAuthStatus = authBeforePrepare
          }

          self.recordCheckedClips(
            preparedClips,
            preOperationAuthStatus: effectivePreAuthStatus,
            preOperationLimitedGeneration: limitedGenerationBeforePrepare
          )
          self.clipState.updateResolvedClips(preparedClips)
          self.syncUnresolvedHighFrameRateSingleClipFlag()

          let didUnlockSloMoScaling = zip(initialClips, preparedClips).contains { pair in
            if !pair.0.hasTimeScaling, pair.1.hasTimeScaling {
              return true
            } else {
              return false
            }
          }

          if !self.clipState.canSave(with: config) {
            self.activeMergeToken += 1
            self.mergePhase = nil
            self.recordActiveWarningsIfNeeded()
            return
          }

          if didUnlockSloMoScaling, config.autoTrimEnabled {
            let postSingleClipTrimPlan = self.clipState.singleClipTrimPlan(for: config)
            let postTrimAudit = self.clipState.trimAudit(for: config)
            let postHeavyClipIDs = Set(postTrimAudit?.heavilyTrimmedClips.map(\.clipID) ?? [])
            let postRemovedClipIDs = Set(
              postTrimAudit?.heavilyTrimmedClips.filter(\.isCompletelyRemoved).map(\.clipID) ?? []
            )
            let surfacedSingleClipWarning =
              self.clipState.clips.count == 1
              && preSingleClipTrimPlan == nil
              && postSingleClipTrimPlan != nil
            let surfacedMultiClipHeavyWarning =
              !postHeavyClipIDs.subtracting(preHeavyClipIDs).isEmpty
              || !postRemovedClipIDs.subtracting(preRemovedClipIDs).isEmpty

            if surfacedSingleClipWarning || surfacedMultiClipHeavyWarning {
              self.activeMergeToken += 1
              self.mergePhase = nil
              self.recordActiveWarningsIfNeeded()
              return
            }
          }

          mergeClips = self.clipState.clips
          self.logMergeStarted(
            for: mergeClips,
            configuration: config,
            isAutoTrimSkippedOverride: isAutoTrimSkippedOverride
          )
        } catch is CancellationError {
          self.clearMergePhaseIfActive(for: token)
          return
        } catch VideoMergeError.cancelled {
          self.clearMergePhaseIfActive(for: token)
          return
        } catch {
          if self.activeMergeToken == token {
            self.activeMergeToken += 1
            self.syncUnresolvedHighFrameRateSingleClipFlag()
            self.mergePhase = nil
            self.errorMessage = error.localizedDescription
            self.logMergeStarted(
              for: initialClips,
              configuration: config,
              isAutoTrimSkippedOverride: isAutoTrimSkippedOverride
            )
            let failedMode = MergeAnalyticsMode.classify(clipCount: initialClips.count)
            self.analytics.log(
              .mergeFailed(
                mode: failedMode,
                clipCount: initialClips.count,
                configuration: config,
                errorCategory: AnalyticsErrorClassifier.category(for: error)
              )
            )
          }

          return
        }
      }

      let allLoadedClips = self.clipState.allLoadedClips
      let mergeMode = MergeAnalyticsMode.classify(clipCount: mergeClips.count)
      let hasOrientationMismatch = self.clipState.orientationAudit?.hasMismatches ?? false

      do {
        let result = try await self.engine.mergeAndSave(
          clips: mergeClips,
          configuration: config
        ) { [weak self] phase in
          Task { @MainActor [weak self] in
            self?.applyMergePhase(phase, for: token)
          }
        }

        // Invalidate the merge progress token immediately so any late export-progress callbacks
        // queued on MainActor cannot overwrite `.cleaningUp` or `.completed`.
        guard !Task.isCancelled, !self.hasFinalizedSession, self.activeMergeToken == token else {
          return
        }

        self.activeMergeToken += 1

        // Only prompt to delete unprotected source clips AFTER the exported video is safely saved.
        if config.deleteSourceClipsAfterMerge, !result.sourceAssetIdentifiers.isEmpty {
          self.mergePhase = .cleaningUp
          do {
            let cleanupResult = try await self.engine.performSourceAssetCleanup(
              localIdentifiers: result.sourceAssetIdentifiers
            )
            guard !Task.isCancelled, !self.hasFinalizedSession else {
              if self.mergePhase == .cleaningUp {
                self.mergePhase = nil
              }

              return
            }

            switch cleanupResult {
            case .deleted(let deletedCount):
              self.analytics.log(
                .sourceCleanupPrompted(
                  outcome: .confirmed,
                  sourceClipCount: deletedCount
                )
              )

            case .declined(let promptedCount):
              self.analytics.log(
                .sourceCleanupPrompted(
                  outcome: .declined,
                  sourceClipCount: promptedCount
                )
              )

            case .skippedNoDeletableAssets:
              break
            }
          } catch is CancellationError {
            if self.mergePhase == .cleaningUp {
              self.mergePhase = nil
            }

            return
          } catch {
            guard !Task.isCancelled, !self.hasFinalizedSession else {
              if self.mergePhase == .cleaningUp {
                self.mergePhase = nil
              }

              return
            }

            self.analytics.log(
              .sourceCleanupPrompted(
                outcome: .error,
                sourceClipCount: result.sourceAssetIdentifiers.count
              )
            )
          }
        }

        guard !Task.isCancelled, !self.hasFinalizedSession else {
          return
        }

        self.analytics.log(
          .mergeCompleted(
            MergeCompletedPayload(
              mode: mergeMode,
              clipCount: mergeClips.count,
              outputDuration: result.outputDuration,
              trimmedDuration: result.trimmedDuration,
              configuration: config,
              isAutoTrimSkippedOverride: isAutoTrimSkippedOverride,
              exportPreset: result.exportPreset,
              wasPassthroughEligible: result.wasPassthroughEligible,
              usedFallbackPreset: result.usedFallbackPreset,
              exportDurationMilliseconds: result.exportDurationMilliseconds,
              preservedCreationDate: result.preservedCreationDate,
              preservedLocation: result.preservedLocation,
              matchedPhotoAssetsCount: result.sourceAssetIdentifiers.count,
              hadOrientationMismatch: hasOrientationMismatch,
              reorderedCount: self.reorderActionCount,
              removedCount: self.removeActionCount,
              addedClipsCount: self.addedClipsTotalCount,
              manuallyTrimmedClipCount: mergeClips.filter(\.isManuallyTrimmed).count
            )
          )
        )

        self.settings.recordCompletedMerge()
        self.hasFinalizedSession = true
        self.stopSessionHeartbeatLoop()
        self.mergePhase = .completed
        self.completionFeedbackTrigger += 1

        if self.completionDismissDelayMilliseconds > 0 {
          do {
            try await TaskSleepCompatibility.shared.sleep(
              milliseconds: self.completionDismissDelayMilliseconds
            )
          } catch {
            self.pendingCleanupClipsBox.value = []
            self.cleanupStagedCustomMusicFile()
            self.engine.cleanupTemporaryFiles(for: allLoadedClips)
            return
          }
        }

        self.pendingCleanupClipsBox.value = []
        self.cleanupStagedCustomMusicFile()
        self.engine.cleanupTemporaryFiles(for: allLoadedClips)
        guard !Task.isCancelled else {
          return
        }

        self.onComplete()
      } catch is CancellationError {
        self.clearMergePhaseIfActive(for: token)
      } catch VideoMergeError.cancelled {
        self.clearMergePhaseIfActive(for: token)
      } catch {
        if self.activeMergeToken == token {
          self.activeMergeToken += 1
          self.mergePhase = nil
          self.errorMessage = error.localizedDescription
          self.analytics.log(
            .mergeFailed(
              mode: mergeMode,
              clipCount: mergeClips.count,
              configuration: config,
              errorCategory: AnalyticsErrorClassifier.category(for: error)
            )
          )
        }
      }
    }
    activeTask = task
    return task
  }

  func cancelAndDismiss() {
    if finalizeDismissedSessionIfNeeded() {
      onCancel()
    }
  }

  func handleExtensionDisappear() {
    guard
      !isShowingVideoPicker,
      !isShowingAudioFilePicker,
      !isShowingMontagePreview,
      trimmingClip == nil
    else {
      return
    }

    if finalizeDismissedSessionIfNeeded() {
      onCancel()
    }
  }

  func handleHostDismissal() {
    isShowingVideoPicker = false
    isShowingAudioFilePicker = false
    isShowingMontagePreview = false
    trimmingClip = nil
    if finalizeDismissedSessionIfNeeded() {
      onCancel()
    }
  }

  func cancelActiveTasks() {
    activeLoadToken += 1
    activeMergeToken += 1
    activeAddClipsToken += 1
    cancelForegroundPhotoResolution()
    cancelHighlightAnalysis()
    cancelAudioImport()
    stopSessionHeartbeatLoop()
    activeTask?.cancel()
    addClipsTask?.cancel()
    isAddingClips = false
  }

  // MARK: - Private Helpers

  private func refreshSessionHeartbeat() {
    guard !hasFinalizedSession else {
      return
    }

    if !clipState.allLoadedClips.isEmpty {
      engine.refreshTemporaryFilesHeartbeat(for: clipState.allLoadedClips)
    }

    if let customMusicURL = stagedCustomMusicURL {
      audioImporter.refreshHeartbeat(for: customMusicURL)
    }
  }

  private func startSessionHeartbeatLoopIfNeeded() {
    guard
      !hasFinalizedSession,
      !isCompleted,
      !clipState.allLoadedClips.isEmpty,
      heartbeatIntervalMilliseconds > 0,
      sessionHeartbeatTask == nil
    else {
      return
    }

    let intervalMilliseconds = heartbeatIntervalMilliseconds
    sessionHeartbeatTask = Task { @MainActor [weak self] in
      while !Task.isCancelled {
        do {
          try await TaskSleepCompatibility.shared.sleep(milliseconds: intervalMilliseconds)
        } catch {
          return
        }

        guard let self, !Task.isCancelled, !self.hasFinalizedSession, !self.isCompleted else {
          return
        }

        self.refreshSessionHeartbeat()
      }
    }
  }

  private func stopSessionHeartbeatLoop() {
    sessionHeartbeatTask?.cancel()
    sessionHeartbeatTask = nil
  }

  private func cancelForegroundPhotoResolution() {
    activeForegroundResolutionToken += 1
    foregroundResolutionTask?.cancel()
    foregroundResolutionTask = nil
  }

  private func recordCheckedClips(
    _ clips: [ClipItem],
    preOperationAuthStatus: PHAuthorizationStatus,
    preOperationLimitedGeneration: UInt64
  ) {
    let currentAuthStatus = engine.photoLibraryAuthorizationStatus()
    if currentAuthStatus != lastObservedPhotoAuthorizationStatus {
      lastObservedPhotoAuthorizationStatus = currentAuthStatus
      limitedAccessCheckedClipIDs.removeAll()
      limitedAccessGeneration += 1
    }

    switch (preOperationAuthStatus, currentAuthStatus) {
    case (.authorized, .authorized):
      for clip in clips {
        fullAccessCheckedClipIDs.insert(clip.id)
      }

    case (.limited, .limited):
      if limitedAccessGeneration == preOperationLimitedGeneration {
        for clip in clips {
          limitedAccessCheckedClipIDs.insert(clip.id)
        }
      }

    default:
      break
    }
  }

  private func needsPhotoResolution(
    for clip: ClipItem,
    under status: PHAuthorizationStatus
  ) -> Bool {
    if clip.hasResolvedPhotoAsset {
      if clip.isHighFrameRateSource,
        clip.scaledSegments == nil,
        !clip.hasAttemptedSloMoEnrichment
      {
        return true
      } else {
        return false
      }
    }

    switch status {
    case .authorized:
      if fullAccessCheckedClipIDs.contains(clip.id) {
        return false
      } else {
        return true
      }

    case .limited:
      if limitedAccessCheckedClipIDs.contains(clip.id) {
        return false
      } else {
        return true
      }

    case .notDetermined, .denied, .restricted:
      return false

    @unknown default:
      return false
    }
  }

  private func scheduleForegroundPhotoResolutionIfNeeded() -> Task<Void, Never>? {
    guard !isMerging, !isCompleted, !hasFinalizedSession else {
      return nil
    }

    let authStatus = engine.photoLibraryAuthorizationStatus()
    if authStatus != lastObservedPhotoAuthorizationStatus {
      lastObservedPhotoAuthorizationStatus = authStatus
      limitedAccessCheckedClipIDs.removeAll()
      limitedAccessGeneration += 1
    }

    guard authStatus.allowsPhotoAccess else {
      cancelForegroundPhotoResolution()
      return nil
    }

    let currentClips = clipState.clips
    let requiresResolution = currentClips.contains { clip in
      return needsPhotoResolution(for: clip, under: authStatus)
    }
    guard requiresResolution else {
      return foregroundResolutionTask
    }

    cancelForegroundPhotoResolution()
    activeForegroundResolutionToken += 1
    let token = activeForegroundResolutionToken
    let limitedGenerationBeforeResolution = limitedAccessGeneration
    let engine = self.engine

    let task = Task { @MainActor [weak self] in
      do {
        let preparedClips = try await engine.prepareClipsForMerge(clips: currentClips)
        guard
          let self,
          !Task.isCancelled,
          !self.hasFinalizedSession,
          !self.isMerging,
          !self.isCompleted,
          self.activeForegroundResolutionToken == token
        else {
          return
        }

        self.foregroundResolutionTask = nil
        let previousScalingByID = Dictionary(
          uniqueKeysWithValues: currentClips.map { ($0.id, $0.hasTimeScaling) }
        )
        self.clipState.updateResolvedClips(preparedClips)
        var didInvalidateHighlightProfile = false
        for clip in preparedClips {
          if let hadScaling = previousScalingByID[clip.id], !hadScaling, clip.hasTimeScaling {
            self.highlightProfilesByClipID.removeValue(forKey: clip.id)
            didInvalidateHighlightProfile = true
          }
        }

        self.recordCheckedClips(
          preparedClips,
          preOperationAuthStatus: authStatus,
          preOperationLimitedGeneration: limitedGenerationBeforeResolution
        )
        if self.limitedAccessGeneration != limitedGenerationBeforeResolution {
          _ = self.scheduleForegroundPhotoResolutionIfNeeded()
        }

        if didInvalidateHighlightProfile,
          self.highlightModeForMerge.isEnabled
        {
          _ = self.scheduleHighlightAnalysisIfNeeded(for: self.highlightModeForMerge)
        }

        self.syncUnresolvedHighFrameRateSingleClipFlag()
        self.recordActiveWarningsIfNeeded()
      } catch {
        guard let self, self.activeForegroundResolutionToken == token else {
          return
        }

        self.foregroundResolutionTask = nil
        self.syncUnresolvedHighFrameRateSingleClipFlag()
      }
    }
    foregroundResolutionTask = task
    return task
  }

  private func syncUnresolvedHighFrameRateSingleClipFlag() {
    let authStatus = engine.photoLibraryAuthorizationStatus()
    let allowsPendingSingleClip: Bool
    switch authStatus {
    case .notDetermined:
      allowsPendingSingleClip = true

    case .authorized, .limited:
      if foregroundResolutionTask != nil {
        allowsPendingSingleClip = true
      } else {
        allowsPendingSingleClip = clipState.clips.contains { clip in
          return needsPhotoResolution(for: clip, under: authStatus)
        }
      }

    case .denied, .restricted:
      allowsPendingSingleClip = false

    @unknown default:
      allowsPendingSingleClip = false
    }

    if clipState.allowsUnresolvedHighFrameRateSingleClipTrim != allowsPendingSingleClip {
      clipState.allowsUnresolvedHighFrameRateSingleClipTrim = allowsPendingSingleClip
    }
  }

  private func needsSaveTimeSloMoPreparation(for clips: [ClipItem]) -> Bool {
    let authStatus = engine.photoLibraryAuthorizationStatus()
    let canResolveAtSaveTime: Bool
    if authStatus == .notDetermined || authStatus.allowsPhotoAccess {
      canResolveAtSaveTime = true
    } else {
      canResolveAtSaveTime = false
    }

    guard canResolveAtSaveTime else {
      return false
    }

    return clips.contains { clip in
      guard
        clip.isHighFrameRateSource,
        clip.scaledSegments == nil,
        !clip.hasAttemptedSloMoEnrichment
      else {
        return false
      }

      if authStatus == .notDetermined {
        return true
      }

      return needsPhotoResolution(for: clip, under: authStatus)
    }
  }

  private func logMergeStarted(
    for clips: [ClipItem],
    configuration: MergeConfiguration,
    isAutoTrimSkippedOverride: Bool
  ) {
    let mergeMode = MergeAnalyticsMode.classify(clipCount: clips.count)
    let hasOrientationMismatch = clipState.orientationAudit?.hasMismatches ?? false
    let hasHeavyTrimWarning = clipState.trimAudit(for: configuration) != nil
    let estimatedDuration = configuration.estimatedOutputDuration(
      forMediaDurations: clips.map(\.mediaDuration)
    )
    analytics.log(
      .mergeStarted(
        MergeStartedPayload(
          mode: mergeMode,
          clipCount: clips.count,
          estimatedOutputDuration: estimatedDuration,
          configuration: configuration,
          isAutoTrimSkippedOverride: isAutoTrimSkippedOverride,
          hasOrientationMismatch: hasOrientationMismatch,
          hasHeavyTrimWarning: hasHeavyTrimWarning,
          manuallyTrimmedClipCount: clips.filter(\.isManuallyTrimmed).count,
          usedPreset: selectedPreset != nil
        )
      )
    )
  }

  @discardableResult
  private func finalizeDismissedSessionIfNeeded() -> Bool {
    let wasMerging = isMerging
    let currentCanSave = canSave
    var didFinalize = false
    if !hasFinalizedSession, !isCompleted {
      hasFinalizedSession = true
      didFinalize = true
      analytics.log(
        .shareDismissed(
          ShareDismissedPayload(
            clipCount: clipState.clips.count,
            initialClipCount: initialLoadedClipCount,
            wasMerging: wasMerging,
            canSave: currentCanSave,
            hadOrientationWarning: everHadOrientationWarning,
            hadHeavyTrimWarning: everHadHeavyTrimWarning,
            reorderedCount: reorderActionCount,
            removedCount: removeActionCount,
            addedClipsCount: addedClipsTotalCount
          )
        )
      )
    }

    cancelActiveTasks()
    pendingCleanupClipsBox.value = []
    cleanupStagedCustomMusicFile()
    engine.cleanupTemporaryFiles(for: clipState.allLoadedClips)
    return didFinalize
  }

  private func cancelAudioImport() {
    activeAudioImportToken += 1
    audioImportTask?.cancel()
    audioImportTask = nil
    if isImportingAudioFile {
      isImportingAudioFile = false
    }
  }

  private func cleanupStagedCustomMusicFile() {
    if let customMusicURL = stagedCustomMusicURL {
      stagedCustomMusicURL = nil
      audioImporter.cleanupImportedAudioFile(at: customMusicURL)
    }
  }

  private func cancelHighlightAnalysis() {
    activeHighlightToken += 1
    highlightAnalysisTask?.cancel()
    highlightAnalysisTask = nil
    if isAnalyzingHighlights {
      isAnalyzingHighlights = false
    }
  }

  private func scheduleHighlightAnalysisIfNeeded(
    for mode: HighlightMode
  ) -> Task<Void, Never>? {
    guard
      let targetDuration = mode.targetDurationSeconds,
      !isMerging,
      !isCompleted,
      !hasFinalizedSession
    else {
      cancelHighlightAnalysis()
      return nil
    }

    cancelHighlightAnalysis()
    let currentClips = clipState.clips
    guard !currentClips.isEmpty else {
      return nil
    }

    // Apply cached profiles and static photo durations immediately.
    var immediateTrims: [UUID: ClipTrimRange?] = [:]
    var clipsNeedingAnalysis: [ClipItem] = []

    for clip in currentClips {
      if clip.isStaticPhoto {
        if mode == .threeSeconds {
          immediateTrims[clip.id] = ClipTrimRange.normalized(
            start: 0,
            end: targetDuration,
            untrimmedDuration: clip.untrimmedDuration
          )
        } else {
          immediateTrims[clip.id] = .some(nil)
        }
      } else if clip.untrimmedDuration <= targetDuration + ClipTrimRange.boundaryTolerance {
        immediateTrims[clip.id] = .some(nil)
      } else if let cached = highlightProfilesByClipID[clip.id],
        abs(cached.untrimmedDuration - clip.untrimmedDuration) <= 0.1
      {
        immediateTrims[clip.id] = cached.bestWindow(targetDuration: targetDuration)
      } else {
        clipsNeedingAnalysis.append(clip)
      }
    }

    if !immediateTrims.isEmpty {
      clipState.applyHighlightTrims(immediateTrims)
      recordActiveWarningsIfNeeded()
    }

    guard !clipsNeedingAnalysis.isEmpty else {
      return nil
    }

    activeHighlightToken += 1
    let token = activeHighlightToken
    let analyzer = self.highlightAnalyzer
    isAnalyzingHighlights = true

    let task = Task { @MainActor [weak self] in
      var computedTrims: [UUID: ClipTrimRange?] = [:]
      for clip in clipsNeedingAnalysis {
        guard let self, !Task.isCancelled, !self.hasFinalizedSession, self.activeHighlightToken == token
        else {
          return
        }

        let profile = await analyzer.analyzeClipProfile(for: clip)
        guard !Task.isCancelled, !self.hasFinalizedSession, self.activeHighlightToken == token
        else {
          return
        }

        self.highlightProfilesByClipID[clip.id] = profile
        computedTrims[clip.id] = profile.bestWindow(targetDuration: targetDuration)
      }

      guard let self, !Task.isCancelled, !self.hasFinalizedSession, self.activeHighlightToken == token
      else {
        return
      }

      self.clipState.applyHighlightTrims(computedTrims)
      self.highlightAnalysisTask = nil
      self.isAnalyzingHighlights = false
      self.recordActiveWarningsIfNeeded()
    }
    highlightAnalysisTask = task
    return task
  }

  private func recordSelectionOrderRanks(for clips: [ClipItem]) {
    for clip in clips {
      if selectionOrderRankByClipID[clip.id] == nil {
        selectionOrderRankByClipID[clip.id] = nextSelectionOrderRank
        nextSelectionOrderRank += 1
      }
    }
  }

  private func applyClipOrder(_ order: ClipOrder) {
    guard clipState.clips.count >= 2 else {
      return
    }

    let currentIDs = clipState.clips.map(\.id)
    let bySelection = clipState.clips.sorted { lhs, rhs in
      let leftRank = selectionOrderRankByClipID[lhs.id] ?? Int.max
      let rightRank = selectionOrderRankByClipID[rhs.id] ?? Int.max
      return leftRank < rightRank
    }
    let ordered = order.sorted(bySelection)
    let orderedIDs = ordered.map(\.id)
    if orderedIDs != currentIDs {
      clipState.reorder(to: orderedIDs)
    }
  }

  private func makeEffectiveConfiguration() -> MergeConfiguration {
    let base: MergeConfiguration
    if let preset = selectedPreset {
      base = preset.makeBaseConfiguration(
        presetAudioDirectoryURL: settings.presetAudioDirectoryURL
      )
    } else {
      base = settings.makeConfiguration()
    }

    return base
      .withAutoTrimEnabled(isAutoTrimEnabledForMerge)
      .withHighlightMode(highlightModeForMerge)
      .withBackgroundMusic(backgroundMusicForMerge)
  }

  private func publishPreviewInputsIfNeeded() {
    guard !hasFinalizedSession else {
      return
    }

    let currentInputs = previewInputs
    if lastPublishedPreviewInputs == currentInputs {
      return
    }

    lastPublishedPreviewInputs = currentInputs
    previewInputsSubject.send(currentInputs)
  }

  private func clampLoadedClips(_ clips: [ClipItem], limit: Int) -> [ClipItem] {
    let clampedLimit = max(0, limit)
    guard clips.count > clampedLimit else {
      return clips
    }

    for extraClip in clips.dropFirst(clampedLimit) {
      engine.cleanupTemporaryFile(for: extraClip)
    }

    return Array(clips.prefix(clampedLimit))
  }

  private func applyMergePhase(_ phase: MergePhase, for token: Int) {
    guard activeMergeToken == token else {
      return
    }

    mergePhase = phase
  }

  private func clearMergePhaseIfActive(for token: Int) {
    guard activeMergeToken == token else {
      return
    }

    activeMergeToken += 1
    mergePhase = nil
  }

  private func recordActiveWarningsIfNeeded() {
    let currentConfig = configuration
    let activeBanners = clipState.warningBanners(for: currentConfig)
    let mismatchCount = clipState.orientationAudit?.mismatchCount ?? 0
    let completelyRemovedCount =
      clipState.trimAudit(for: currentConfig)?.completelyRemovedCount ?? 0

    for banner in activeBanners {
      if banner.kind == .orientation {
        everHadOrientationWarning = true
      } else if banner.kind == .heavyTrim {
        everHadHeavyTrimWarning = true
      }

      if !loggedWarningKinds.contains(banner.kind) {
        loggedWarningKinds.insert(banner.kind)
        analytics.log(
          .shareWarningShown(
            kind: banner.kind,
            clipCount: clipState.clips.count,
            mismatchCount: mismatchCount,
            completelyRemovedCount: completelyRemovedCount
          )
        )
      }
    }
  }
}
