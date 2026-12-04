import Foundation
import Testing

@testable import Montage

@Suite("ShareExtensionViewModel")
@MainActor
struct ShareExtensionViewModelTests {

  private func makeIsolatedSettings(
    autoTrimEnabled: Bool = false,
    autoTrimInterval: TrimInterval = .thirtySeconds,
    deleteSourceClipsAfterMerge: Bool = false
  ) -> (settings: AppSettings, cleanup: () -> Void) {
    let suiteName = "com.sareshwala.faraaz.montage.tests.vm.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suiteName)!
    defaults.removePersistentDomain(forName: suiteName)

    let settings = AppSettings(defaults: defaults)
    settings.autoTrimEnabled = autoTrimEnabled
    settings.autoTrimInterval = autoTrimInterval
    settings.deleteSourceClipsAfterMerge = deleteSourceClipsAfterMerge

    return (
      settings,
      {
        defaults.removePersistentDomain(forName: suiteName)
      }
    )
  }

  private func makeClip(
    name: String,
    duration: TimeInterval = 5.0,
    assetID: String? = nil
  ) -> ClipItem {
    ClipItem(
      fileURL: URL(fileURLWithPath: "/tmp/MontageInput/session/\(name).mov"),
      assetLocalIdentifier: assetID,
      duration: duration,
      naturalSize: CGSize(width: 1080, height: 1920)
    )
  }

  @Test("loadSharedClips populates clips, reports progress, and clears loading state")
  func loadSharedClipsSuccess() async {
    let (settings, cleanup) = makeIsolatedSettings()
    defer { cleanup() }

    let clip1 = makeClip(name: "clip1", duration: 6.0)
    let clip2 = makeClip(name: "clip2", duration: 8.0)
    let mockEngine = MockVideoMergeEngine(initialClips: [clip1, clip2])

    let viewModel = ShareExtensionViewModel(
      extensionItems: [NSExtensionItem()],
      settings: settings,
      engine: mockEngine,
      completionDismissDelayMilliseconds: 0,
      onCancel: {},
      onComplete: {}
    )

    #expect(viewModel.isLoadingClips == true)
    await viewModel.loadSharedClips()
    await Task.yield()

    #expect(viewModel.isLoadingClips == false)
    #expect(viewModel.clipState.clips == [clip1, clip2])
    #expect(viewModel.loadedCount == 2)
    #expect(viewModel.totalToLoad == 2)
    #expect(viewModel.errorMessage == nil)
  }

  @Test("reorderClips and removeClip update state and clean up only removed clip file")
  func reorderAndRemoveClip() async {
    let (settings, cleanup) = makeIsolatedSettings()
    defer { cleanup() }

    let clip1 = makeClip(name: "clip1", duration: 5.0)
    let clip2 = makeClip(name: "clip2", duration: 7.0)
    let mockEngine = MockVideoMergeEngine(initialClips: [clip1, clip2])

    let viewModel = ShareExtensionViewModel(
      extensionItems: [],
      settings: settings,
      engine: mockEngine,
      completionDismissDelayMilliseconds: 0,
      onCancel: {},
      onComplete: {}
    )

    await viewModel.loadSharedClips()
    viewModel.errorMessage = "Previous error"

    viewModel.reorderClips(orderedIDs: [clip2.id, clip1.id])
    #expect(viewModel.clipState.clips.map(\.id) == [clip2.id, clip1.id])
    #expect(viewModel.errorMessage == nil)
    #expect(viewModel.selectionFeedbackTrigger == 1)

    viewModel.removeClip(withID: clip2.id)
    #expect(viewModel.clipState.clips.map(\.id) == [clip1.id])
    #expect(viewModel.selectionFeedbackTrigger == 2)
    #expect(mockEngine.cleanedSingleClipIDs == [clip2.id])
    #expect(viewModel.clipState.allLoadedClips.map(\.id) == [clip1.id, clip2.id])
  }

  @Test("toggleAutoTrimForMerge overrides effective configuration without mutating AppSettings")
  func perMergeAutoTrimOverrideDoesNotMutateSettings() async {
    let (settings, cleanup) = makeIsolatedSettings(
      autoTrimEnabled: true,
      autoTrimInterval: .fifteenSeconds
    )
    defer { cleanup() }

    let mockEngine = MockVideoMergeEngine(initialClips: [
      makeClip(name: "c1", duration: 10.0),
      makeClip(name: "c2", duration: 10.0),
    ])
    let viewModel = ShareExtensionViewModel(
      extensionItems: [],
      settings: settings,
      engine: mockEngine,
      completionDismissDelayMilliseconds: 0,
      onCancel: {},
      onComplete: {}
    )

    await viewModel.loadSharedClips()
    #expect(viewModel.configuration.autoTrimEnabled == true)
    #expect(viewModel.autoTrimOverrideInterval == nil)

    viewModel.toggleAutoTrimForMerge()
    #expect(viewModel.configuration.autoTrimEnabled == false)
    #expect(viewModel.autoTrimOverrideInterval == .fifteenSeconds)
    #expect(settings.autoTrimEnabled == true)

    viewModel.toggleAutoTrimForMerge()
    #expect(viewModel.configuration.autoTrimEnabled == true)
    #expect(viewModel.autoTrimOverrideInterval == nil)
    #expect(settings.autoTrimEnabled == true)
  }

  @Test("addClips clamps incoming providers to remaining clip capacity and appends loaded clips")
  func addClipsRespectsMaxClipCapacity() async {
    let (settings, cleanup) = makeIsolatedSettings()
    defer { cleanup() }

    let existing1 = makeClip(name: "e1", duration: 5.0)
    let existing2 = makeClip(name: "e2", duration: 5.0)
    let added = makeClip(name: "added", duration: 6.0)
    let mockEngine = MockVideoMergeEngine(
      initialClips: [existing1, existing2],
      addedClips: [added]
    )

    let viewModel = ShareExtensionViewModel(
      extensionItems: [],
      settings: settings,
      engine: mockEngine,
      maxClipCount: 3,
      completionDismissDelayMilliseconds: 0,
      onCancel: {},
      onComplete: {}
    )

    await viewModel.loadSharedClips()
    #expect(viewModel.remainingClipCapacity == 1)
    #expect(viewModel.canAddMoreClips == true)

    let task = viewModel.addClips(
      from: [NSItemProvider(), NSItemProvider()],
      assetIdentifiers: ["ID-1", "ID-2"]
    )
    await task?.value

    #expect(await mockEngine.lastAddedProviderCount == 1)
    #expect(await mockEngine.lastAddedAssetIdentifiers == ["ID-1"])
    #expect(viewModel.clipState.clips.count == 3)
    #expect(viewModel.remainingClipCapacity == 0)
    #expect(viewModel.canAddMoreClips == false)
    #expect(viewModel.isAddingClips == false)
  }

  @Test("startMerge completes, deletes source assets when enabled, cleans temp files, and ignores late phase updates")
  func mergeSuccessAndLatePhaseCallbackGuard() async {
    let (settings, cleanup) = makeIsolatedSettings(
      autoTrimEnabled: true,
      autoTrimInterval: .thirtySeconds,
      deleteSourceClipsAfterMerge: true
    )
    defer { cleanup() }

    let clip1 = makeClip(name: "c1", duration: 10.0, assetID: "ASSET-1")
    let clip2 = makeClip(name: "c2", duration: 10.0, assetID: "ASSET-2")
    let clip3 = makeClip(name: "c3", duration: 5.0, assetID: "ASSET-3")
    let mockEngine = MockVideoMergeEngine(initialClips: [clip1, clip2, clip3])

    var didComplete = false
    let viewModel = ShareExtensionViewModel(
      extensionItems: [],
      settings: settings,
      engine: mockEngine,
      completionDismissDelayMilliseconds: 0,
      onCancel: {},
      onComplete: {
        didComplete = true
      }
    )

    await viewModel.loadSharedClips()
    // Remove clip3 before merge to verify full session cleanup still covers allLoadedClips.
    viewModel.removeClip(withID: clip3.id)
    // Skip Auto-Trim for this merge to verify effective configuration is forwarded.
    viewModel.toggleAutoTrimForMerge()

    let mergeTask = viewModel.startMerge()
    await mergeTask?.value

    #expect(didComplete == true)
    #expect(viewModel.mergePhase == .completed)
    #expect(viewModel.completionFeedbackTrigger == 1)
    #expect(await mockEngine.lastMergeConfiguration?.autoTrimEnabled == false)
    #expect(await mockEngine.deletedSourceAssetIdentifiers == ["ASSET-1", "ASSET-2"])
    #expect(mockEngine.cleanedAllClipIDs == [clip1.id, clip2.id, clip3.id])

    // Fire a stale export-progress callback AFTER completion and verify `.completed` is preserved.
    let staleCallback = await mockEngine.capturedPhaseCallback
    staleCallback?(.merging(0.75))
    await Task.yield()
    await Task.yield()

    #expect(viewModel.mergePhase == .completed)
  }

  @Test("startMerge surfaces errors cleanly and cancelAndDismiss cleans up and ignores late callbacks")
  func mergeErrorAndCancelHandling() async {
    let (settings, cleanup) = makeIsolatedSettings()
    defer { cleanup() }

    let clip1 = makeClip(name: "c1", duration: 5.0)
    let clip2 = makeClip(name: "c2", duration: 5.0)
    let mockEngine = MockVideoMergeEngine(
      initialClips: [clip1, clip2],
      mergeError: VideoMergeError.exportFailed("Disk full")
    )

    var cancelCount = 0
    var completeCount = 0
    let viewModel = ShareExtensionViewModel(
      extensionItems: [],
      settings: settings,
      engine: mockEngine,
      completionDismissDelayMilliseconds: 0,
      onCancel: {
        cancelCount += 1
      },
      onComplete: {
        completeCount += 1
      }
    )

    await viewModel.loadSharedClips()
    let failedTask = viewModel.startMerge()
    await failedTask?.value

    #expect(viewModel.mergePhase == nil)
    #expect(viewModel.errorMessage == VideoMergeError.exportFailed("Disk full").errorDescription)
    #expect(completeCount == 0)

    viewModel.cancelAndDismiss()
    #expect(cancelCount == 1)
    #expect(mockEngine.cleanedAllClipIDs == [clip1.id, clip2.id])

    // Firing a late callback after cancel must not resurrect mergePhase.
    let staleCallback = await mockEngine.capturedPhaseCallback
    staleCallback?(.merging(0.5))
    await Task.yield()
    await Task.yield()

    #expect(viewModel.mergePhase == nil)
  }
}

// MARK: - Deterministic Mock Engine

private actor MockVideoMergeEngine: VideoMerging {
  private let initialClips: [ClipItem]
  private let addedClips: [ClipItem]
  private let mergeError: Error?

  private let singleCleanupRecorder = LockedRecorder<UUID>()
  private let allCleanupRecorder = LockedRecorder<[UUID]>()

  private(set) var lastAddedProviderCount: Int?
  private(set) var lastAddedAssetIdentifiers: [String?]?
  private(set) var lastMergeConfiguration: MergeConfiguration?
  private(set) var deletedSourceAssetIdentifiers: [String] = []
  private(set) var capturedPhaseCallback: (@Sendable (MergePhase) -> Void)?

  init(
    initialClips: [ClipItem],
    addedClips: [ClipItem] = [],
    mergeError: Error? = nil
  ) {
    self.initialClips = initialClips
    self.addedClips = addedClips
    self.mergeError = mergeError
  }

  nonisolated var cleanedSingleClipIDs: [UUID] {
    singleCleanupRecorder.snapshot()
  }

  nonisolated var cleanedAllClipIDs: [UUID] {
    allCleanupRecorder.snapshot().last ?? []
  }

  func loadClips(
    from extensionItems: [NSExtensionItem],
    onProgress: (@Sendable (Int, Int) -> Void)?
  ) async throws -> [ClipItem] {
    for index in initialClips.indices {
      onProgress?(index + 1, initialClips.count)
    }

    return initialClips
  }

  func loadClips(
    from providers: [NSItemProvider],
    assetIdentifiers: [String?],
    onProgress: (@Sendable (Int, Int) -> Void)?
  ) async throws -> [ClipItem] {
    lastAddedProviderCount = providers.count
    lastAddedAssetIdentifiers = assetIdentifiers
    return addedClips
  }

  func mergeAndSave(
    clips: [ClipItem],
    configuration: MergeConfiguration,
    onPhaseChange: (@Sendable (MergePhase) -> Void)?
  ) async throws -> MergeResult {
    lastMergeConfiguration = configuration
    capturedPhaseCallback = onPhaseChange
    onPhaseChange?(.preparing)
    onPhaseChange?(.merging(0.5))

    if let mergeError {
      throw mergeError
    }

    onPhaseChange?(.merging(1.0))
    onPhaseChange?(.saving)
    return MergeResult(
      savedAssetIdentifier: "SAVED-MONTAGE-ID",
      outputDuration: clips.reduce(0) { $0 + $1.duration },
      sourceAssetIdentifiers: clips.compactMap(\.assetLocalIdentifier)
    )
  }

  func deleteSourceAssets(localIdentifiers: [String]) async throws -> Bool {
    deletedSourceAssetIdentifiers = localIdentifiers
    return true
  }

  nonisolated func cleanupTemporaryFile(for clip: ClipItem) {
    singleCleanupRecorder.record(clip.id)
  }

  nonisolated func cleanupTemporaryFiles(for clips: [ClipItem]) {
    allCleanupRecorder.record(clips.map(\.id))
  }
}
