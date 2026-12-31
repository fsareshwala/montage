import Combine
import CoreGraphics
import CoreMedia
import Foundation
import Photos
import PhotosUI
import SwiftUI
import Testing
import UIKit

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
    size: CGSize = CGSize(width: 1080, height: 1920),
    assetID: String? = nil
  ) -> ClipItem {
    ClipItem(
      fileURL: URL(fileURLWithPath: "/tmp/MontageInput/session/\(name).mov"),
      assetLocalIdentifier: assetID,
      duration: duration,
      naturalSize: size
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
    #expect(viewModel.loadingProgressTitle == "Loading Clips…")
    #expect(viewModel.loadingProgressSubtitle == "Preparing videos for quick reordering…")

    await viewModel.loadSharedClips()
    await Task.yield()

    #expect(viewModel.isLoadingClips == false)
    #expect(viewModel.clipState.clips == [clip1, clip2])
    #expect(viewModel.loadedCount == 2)
    #expect(viewModel.totalToLoad == 2)
    #expect(viewModel.loadingProgressTitle == "Loading Clip 2 of 2…")
    #expect(viewModel.loadingProgressSubtitle == "Preparing videos for quick reordering…")
    #expect(viewModel.errorMessage == nil)
    #expect(viewModel.displayedErrorMessage == nil)
    #expect(viewModel.estimatedOutputDuration == 14.0)
    #expect(viewModel.canSave == true)

    viewModel.totalToLoad = 1
    #expect(viewModel.loadingProgressSubtitle == "Preparing video…")
  }

  @Test("loadSharedClips runs at most once across view reappearances, preserving user edits and telemetry")
  func loadSharedClipsIgnoresDuplicateAppearances() async {
    let (settings, cleanup) = makeIsolatedSettings()
    defer {
      cleanup()
    }

    let clip1 = makeClip(name: "clip1", duration: 6.0)
    let clip2 = makeClip(name: "clip2", duration: 8.0)
    let addedClip = makeClip(name: "clip3", duration: 5.0)
    let mockEngine = MockVideoMergeEngine(initialClips: [clip1, clip2], addedClips: [addedClip])

    let viewModel = ShareExtensionViewModel(
      extensionItems: [NSExtensionItem()],
      settings: settings,
      engine: mockEngine,
      completionDismissDelayMilliseconds: 0,
      onCancel: {},
      onComplete: {}
    )

    await viewModel.loadSharedClips()
    viewModel.removeClip(withID: clip1.id)
    await viewModel.addClips(from: [NSItemProvider()], assetIdentifiers: ["ASSET-3"])?.value
    viewModel.reorderClips(orderedIDs: [addedClip.id, clip2.id])

    // Simulate SwiftUI `.task` re-firing after an adaptive full-screen picker presentation dismisses.
    await viewModel.loadSharedClips()

    #expect(viewModel.isLoadingClips == false)
    #expect(viewModel.clipState.clips.map(\.id) == [addedClip.id, clip2.id])
    #expect(viewModel.clipState.allLoadedClips.map(\.id) == [clip1.id, clip2.id, addedClip.id])
  }

  @Test("loadSharedClips surfaces errors and exits cleanly on cancellation")
  func loadSharedClipsErrorAndCancellation() async {
    let (settings, cleanup) = makeIsolatedSettings()
    defer { cleanup() }

    let failingEngine = MockVideoMergeEngine(
      initialClips: [],
      initialLoadError: VideoMergeError.unreadableVideo
    )
    let failingViewModel = ShareExtensionViewModel(
      extensionItems: [NSExtensionItem()],
      settings: settings,
      engine: failingEngine,
      completionDismissDelayMilliseconds: 0,
      onCancel: {},
      onComplete: {}
    )

    await failingViewModel.loadSharedClips()
    #expect(failingViewModel.isLoadingClips == false)
    #expect(failingViewModel.errorMessage == VideoMergeError.unreadableVideo.errorDescription)
    #expect(
      failingViewModel.displayedErrorMessage == VideoMergeError.unreadableVideo.errorDescription
    )

    let cancelledEngine = MockVideoMergeEngine(
      initialClips: [],
      initialLoadError: CancellationError()
    )
    let cancelledViewModel = ShareExtensionViewModel(
      extensionItems: [NSExtensionItem()],
      settings: settings,
      engine: cancelledEngine,
      completionDismissDelayMilliseconds: 0,
      onCancel: {},
      onComplete: {}
    )

    await cancelledViewModel.loadSharedClips()
    #expect(cancelledViewModel.isLoadingClips == true)
    #expect(cancelledViewModel.errorMessage == nil)
  }

  @Test("reorderClips and removeClip update state, ignore unknown IDs, and clean up removed file")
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

    // Unknown clip ID is a safe no-op.
    viewModel.removeClip(withID: UUID())
    #expect(viewModel.clipState.clips.count == 2)
    #expect(viewModel.selectionFeedbackTrigger == 1)
    #expect(mockEngine.cleanedSingleClipIDs.isEmpty)

    viewModel.removeClip(withID: clip2.id)
    #expect(viewModel.clipState.clips.map(\.id) == [clip1.id])
    #expect(viewModel.selectionFeedbackTrigger == 2)
    #expect(mockEngine.cleanedSingleClipIDs == [clip2.id])
    #expect(viewModel.clipState.allLoadedClips.map(\.id) == [clip1.id, clip2.id])
    #expect(viewModel.displayedErrorMessage == viewModel.clipState.noticeMessage(for: viewModel.configuration))
    #expect(viewModel.canSave == false)
  }

  @Test("Derived interaction, picker, and Auto-Trim toggle guards respect active states")
  func derivedFlagsAndInteractionGuards() async {
    let (settings, cleanup) = makeIsolatedSettings(
      autoTrimEnabled: true,
      autoTrimInterval: .fifteenSeconds
    )
    defer { cleanup() }

    let clip1 = makeClip(name: "c1", duration: 10.0)
    let clip2 = makeClip(name: "c2", duration: 10.0)
    let mockEngine = MockVideoMergeEngine(initialClips: [clip1, clip2])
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
    let initialOrder = [clip1.id, clip2.id]
    let reversedOrder = [clip2.id, clip1.id]

    #expect(viewModel.isMerging == false)
    #expect(viewModel.isCompleted == false)
    #expect(viewModel.isInteractionDisabled == false)
    #expect(viewModel.canSave == true)
    #expect(viewModel.estimatedOutputDuration == 15.0)

    // While the video picker sheet is presented, interaction, Save, reorder, remove, toggle, and merge are blocked.
    viewModel.presentVideoPicker()
    #expect(viewModel.isShowingVideoPicker == true)
    #expect(viewModel.isInteractionDisabled == true)
    #expect(viewModel.canSave == false)
    viewModel.reorderClips(orderedIDs: reversedOrder)
    #expect(viewModel.clipState.clips.map(\.id) == initialOrder)
    viewModel.removeClip(withID: clip2.id)
    #expect(viewModel.clipState.clips.map(\.id) == initialOrder)
    #expect(mockEngine.cleanedSingleClipIDs.isEmpty)
    viewModel.toggleAutoTrimForMerge()
    #expect(viewModel.isAutoTrimEnabledForMerge == true)
    #expect(viewModel.startMerge() == nil)

    // Empty picker result dismisses the sheet without starting an add operation.
    viewModel.handlePickedVideos([])
    #expect(viewModel.isShowingVideoPicker == false)
    #expect(viewModel.isAddingClips == false)
    #expect(viewModel.isInteractionDisabled == false)
    #expect(viewModel.canSave == true)

    // While adding clips, interaction, Save, picker, reorder, remove, merge, and Auto-Trim toggle are blocked.
    viewModel.isAddingClips = true
    #expect(viewModel.isInteractionDisabled == true)
    #expect(viewModel.canSave == false)
    viewModel.presentVideoPicker()
    #expect(viewModel.isShowingVideoPicker == false)
    viewModel.reorderClips(orderedIDs: reversedOrder)
    #expect(viewModel.clipState.clips.map(\.id) == initialOrder)
    viewModel.removeClip(withID: clip2.id)
    #expect(viewModel.clipState.clips.map(\.id) == initialOrder)
    #expect(mockEngine.cleanedSingleClipIDs.isEmpty)
    viewModel.toggleAutoTrimForMerge()
    #expect(viewModel.isAutoTrimEnabledForMerge == true)
    #expect(viewModel.startMerge() == nil)
    viewModel.isAddingClips = false

    // While actively merging, interaction, Save, picker, addClips, reorder, remove, toggle, and re-entrant merge are blocked.
    viewModel.mergePhase = .merging(0.4)
    #expect(viewModel.isMerging == true)
    #expect(viewModel.isCompleted == false)
    #expect(viewModel.isInteractionDisabled == true)
    #expect(viewModel.canSave == false)
    viewModel.presentVideoPicker()
    #expect(viewModel.isShowingVideoPicker == false)
    #expect(viewModel.addClips(from: [NSItemProvider()]) == nil)
    viewModel.reorderClips(orderedIDs: reversedOrder)
    #expect(viewModel.clipState.clips.map(\.id) == initialOrder)
    viewModel.removeClip(withID: clip2.id)
    #expect(viewModel.clipState.clips.map(\.id) == initialOrder)
    #expect(mockEngine.cleanedSingleClipIDs.isEmpty)
    viewModel.toggleAutoTrimForMerge()
    #expect(viewModel.isAutoTrimEnabledForMerge == true)
    #expect(viewModel.startMerge() == nil)

    // Once completed, isMerging is false but interaction, Save, and mutations remain disabled.
    viewModel.mergePhase = .completed
    #expect(viewModel.isMerging == false)
    #expect(viewModel.isCompleted == true)
    #expect(viewModel.isInteractionDisabled == true)
    #expect(viewModel.canSave == false)
    viewModel.presentVideoPicker()
    #expect(viewModel.isShowingVideoPicker == false)
    #expect(viewModel.addClips(from: [NSItemProvider()]) == nil)
    viewModel.reorderClips(orderedIDs: reversedOrder)
    #expect(viewModel.clipState.clips.map(\.id) == initialOrder)
    viewModel.removeClip(withID: clip2.id)
    #expect(viewModel.clipState.clips.map(\.id) == initialOrder)
    #expect(mockEngine.cleanedSingleClipIDs.isEmpty)
    viewModel.toggleAutoTrimForMerge()
    #expect(viewModel.isAutoTrimEnabledForMerge == true)
    #expect(viewModel.startMerge() == nil)
  }

  @Test("Per-merge Auto-Trim toggle defaults from AppSettings and overrides in both directions without mutating AppSettings")
  func perMergeAutoTrimOverrideDoesNotMutateSettings() async {
    // 1. Default ON from host settings: user can toggle OFF and back ON without changing AppSettings.
    let (enabledSettings, cleanupEnabled) = makeIsolatedSettings(
      autoTrimEnabled: true,
      autoTrimInterval: .fifteenSeconds
    )
    defer { cleanupEnabled() }

    let mockEngine = MockVideoMergeEngine(initialClips: [
      makeClip(name: "c1", duration: 10.0),
      makeClip(name: "c2", duration: 10.0),
    ])
    let viewModel = ShareExtensionViewModel(
      extensionItems: [],
      settings: enabledSettings,
      engine: mockEngine,
      completionDismissDelayMilliseconds: 0,
      onCancel: {},
      onComplete: {}
    )

    await viewModel.loadSharedClips()
    #expect(viewModel.isAutoTrimEnabledForMerge == true)
    #expect(viewModel.autoTrimInterval == .fifteenSeconds)
    #expect(viewModel.configuration.autoTrimEnabled == true)
    #expect(viewModel.estimatedOutputDuration == 15.0)

    // Setting the same value is a no-op.
    let triggerBeforeNoOp = viewModel.selectionFeedbackTrigger
    viewModel.setAutoTrimForMerge(true)
    #expect(viewModel.selectionFeedbackTrigger == triggerBeforeNoOp)

    viewModel.setAutoTrimForMerge(false)
    #expect(viewModel.isAutoTrimEnabledForMerge == false)
    #expect(viewModel.configuration.autoTrimEnabled == false)
    #expect(viewModel.estimatedOutputDuration == 20.0)
    #expect(enabledSettings.autoTrimEnabled == true)

    viewModel.setAutoTrimForMerge(true)
    #expect(viewModel.isAutoTrimEnabledForMerge == true)
    #expect(viewModel.configuration.autoTrimEnabled == true)
    #expect(viewModel.estimatedOutputDuration == 15.0)
    #expect(enabledSettings.autoTrimEnabled == true)

    // 2. Default OFF from host settings: user can still opt in for this merge only.
    let (disabledSettings, cleanupDisabled) = makeIsolatedSettings(
      autoTrimEnabled: false,
      autoTrimInterval: .fifteenSeconds
    )
    defer { cleanupDisabled() }

    let optInEngine = MockVideoMergeEngine(initialClips: [
      makeClip(name: "d1", duration: 10.0),
      makeClip(name: "d2", duration: 10.0),
    ])
    let optInViewModel = ShareExtensionViewModel(
      extensionItems: [],
      settings: disabledSettings,
      engine: optInEngine,
      completionDismissDelayMilliseconds: 0,
      onCancel: {},
      onComplete: {}
    )

    await optInViewModel.loadSharedClips()
    #expect(optInViewModel.isAutoTrimEnabledForMerge == false)
    #expect(optInViewModel.configuration.autoTrimEnabled == false)
    #expect(optInViewModel.estimatedOutputDuration == 20.0)

    optInViewModel.setAutoTrimForMerge(true)
    #expect(optInViewModel.isAutoTrimEnabledForMerge == true)
    #expect(optInViewModel.configuration.autoTrimEnabled == true)
    #expect(optInViewModel.estimatedOutputDuration == 15.0)
    #expect(disabledSettings.autoTrimEnabled == false)

    await optInViewModel.startMerge()?.value
    #expect(await optInEngine.lastMergeConfiguration?.autoTrimEnabled == true)
    #expect(disabledSettings.autoTrimEnabled == false)
  }

  @Test("addClips clamps incoming providers, ignores empty/full states, and handles errors")
  func addClipsCapacityAndErrorHandling() async {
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

    // Empty provider array returns nil without mutating state.
    #expect(viewModel.addClips(from: []) == nil)
    #expect(viewModel.isAddingClips == false)

    // Non-cancellation error surfaces cleanly and clears isAddingClips.
    await mockEngine.setAddClipsError(VideoMergeError.unreadableVideo)
    let failedTask = viewModel.addClips(from: [NSItemProvider()])
    await failedTask?.value
    #expect(viewModel.isAddingClips == false)
    #expect(viewModel.errorMessage == VideoMergeError.unreadableVideo.errorDescription)
    #expect(viewModel.clipState.clips.count == 2)

    // Successful add clamps providers to remaining capacity (1).
    await mockEngine.setAddClipsError(nil)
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

    // At capacity, picker and addClips are both blocked.
    viewModel.presentVideoPicker()
    #expect(viewModel.isShowingVideoPicker == false)
    #expect(viewModel.addClips(from: [NSItemProvider()]) == nil)

    // Initial extensionItems load also enforces maxClipCount so mixed Video + Live Photo
    // Share Sheet selections cannot exceed the extension's 30-clip ceiling.
    let overflowEngine = MockVideoMergeEngine(
      initialClips: [
        makeClip(name: "o1", duration: 3.0),
        makeClip(name: "o2", duration: 3.0),
        makeClip(name: "o3", duration: 3.0),
        makeClip(name: "o4", duration: 3.0),
      ]
    )
    let cappedViewModel = ShareExtensionViewModel(
      extensionItems: [],
      settings: settings,
      engine: overflowEngine,
      maxClipCount: 2,
      completionDismissDelayMilliseconds: 0,
      onCancel: {},
      onComplete: {}
    )
    await cappedViewModel.loadSharedClips()
    #expect(cappedViewModel.clipState.clips.count == 2)
    #expect(cappedViewModel.remainingClipCapacity == 0)
    #expect(cappedViewModel.canAddMoreClips == false)
  }

  @Test("Overlapping and cancelled addClips tasks preserve latest token state cleanly")
  func addClipsCancellationAndOverlapRace() async {
    let (settings, cleanup) = makeIsolatedSettings()
    defer { cleanup() }

    let existing = makeClip(name: "e1", duration: 5.0)
    let staleClip = makeClip(name: "stale", duration: 4.0)
    let latestClip = makeClip(name: "latest", duration: 6.0)
    let mockEngine = MockVideoMergeEngine(initialClips: [existing])

    let viewModel = ShareExtensionViewModel(
      extensionItems: [],
      settings: settings,
      engine: mockEngine,
      maxClipCount: 5,
      completionDismissDelayMilliseconds: 0,
      onCancel: {},
      onComplete: {}
    )
    await viewModel.loadSharedClips()

    // Case 1: Single cancelled addClips task clears isAddingClips without setting an error.
    await mockEngine.setAddClipsError(CancellationError())
    let cancelledTask = viewModel.addClips(from: [NSItemProvider()])
    await cancelledTask?.value
    #expect(viewModel.isAddingClips == false)
    #expect(viewModel.errorMessage == nil)
    #expect(viewModel.clipState.clips.count == 1)

    // Case 2: Overlapping addClips calls — first is cancelled when second starts.
    await mockEngine.setAddClipsError(nil)
    await mockEngine.enqueueAddClipsStep(.suspendThenReturn([staleClip]))
    await mockEngine.enqueueAddClipsStep(.suspendThenReturn([latestClip]))

    let firstTask = viewModel.addClips(from: [NSItemProvider()])
    await mockEngine.waitForSuspendedAddCount(1)
    #expect(viewModel.isAddingClips == true)

    let secondTask = viewModel.addClips(from: [NSItemProvider()])
    await mockEngine.waitForSuspendedAddCount(2)

    // Resume the first (stale) call while the second call is still in flight.
    await mockEngine.resumeOldestSuspendedAdd()
    await firstTask?.value

    // Stale task must NOT clear isAddingClips or append staleClip, and MUST clean up staleClip.
    #expect(viewModel.isAddingClips == true)
    #expect(viewModel.clipState.clips.map(\.id) == [existing.id])
    #expect(mockEngine.cleanedAllClipIDs == [staleClip.id])

    // Resume the latest call and verify only latestClip is appended.
    await mockEngine.resumeOldestSuspendedAdd()
    await secondTask?.value

    #expect(viewModel.isAddingClips == false)
    #expect(viewModel.clipState.clips.map(\.id) == [existing.id, latestClip.id])
  }

  @Test("Dismissing while loadSharedClips is in flight cleans up late clips and suppresses post-dismissal telemetry")
  func dismissingDuringInitialLoadCleansUpLateClipsAndSuppressesTelemetry() async {
    let (settings, cleanup) = makeIsolatedSettings()
    defer {
      cleanup()
    }

    let lateClip1 = makeClip(name: "late1", duration: 6.0)
    let lateClip2 = makeClip(name: "late2", duration: 8.0)
    let mockEngine = MockVideoMergeEngine(initialClips: [lateClip1, lateClip2])
    await mockEngine.setSuspendInitialLoad(true)

    var didCancel = false
    let viewModel = ShareExtensionViewModel(
      extensionItems: [NSExtensionItem()],
      settings: settings,
      engine: mockEngine,
      completionDismissDelayMilliseconds: 0,
      onCancel: {
        didCancel = true
      },
      onComplete: {}
    )

    let loadTask = Task {
      await viewModel.loadSharedClips()
    }
    await mockEngine.waitForSuspendedInitialLoad()

    // User cancels the Share Sheet before engine.loadClips returns.
    viewModel.cancelAndDismiss()
    #expect(didCancel == true)

    await mockEngine.resumeSuspendedInitialLoad()
    await loadTask.value

    // Late-loaded clips must be deleted immediately and must not populate clipState.
    #expect(viewModel.clipState.clips.isEmpty)
    #expect(mockEngine.cleanedAllClipIDs == [lateClip1.id, lateClip2.id])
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
      completionDismissDelayMilliseconds: 10,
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

  @Test("Cancelling during source cleanup or completion delay suppresses onComplete")
  func cancelDuringCleanupOrCompletionDelaySuppressesCompletion() async {
    let (settings, cleanup) = makeIsolatedSettings(deleteSourceClipsAfterMerge: true)
    defer {
      cleanup()
    }

    let clip1 = makeClip(name: "c1", duration: 6.0, assetID: "ASSET-1")
    let clip2 = makeClip(name: "c2", duration: 6.0, assetID: "ASSET-2")
    let mockEngine = MockVideoMergeEngine(initialClips: [clip1, clip2])
    await mockEngine.setSuspendSourceDelete(true)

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
    let mergeTask = viewModel.startMerge()
    await mockEngine.waitForSuspendedSourceDelete()
    #expect(viewModel.mergePhase == .cleaningUp)

    // User cancels while the PhotoKit source-deletion prompt is awaiting response.
    viewModel.cancelAndDismiss()
    await mockEngine.resumeSuspendedSourceDelete()
    await mergeTask?.value

    #expect(cancelCount == 1)
    #expect(completeCount == 0)
    #expect(viewModel.mergePhase == nil)

    // Also verify cancelling active tasks during the completion dismiss delay suppresses onComplete.
    let (delaySettings, delayCleanup) = makeIsolatedSettings(deleteSourceClipsAfterMerge: false)
    defer {
      delayCleanup()
    }

    let delayEngine = MockVideoMergeEngine(initialClips: [clip1, clip2])
    var delayCompleteCount = 0
    let delayViewModel = ShareExtensionViewModel(
      extensionItems: [],
      settings: delaySettings,
      engine: delayEngine,
      completionDismissDelayMilliseconds: 5000,
      onCancel: {},
      onComplete: {
        delayCompleteCount += 1
      }
    )

    await delayViewModel.loadSharedClips()
    let delayTask = delayViewModel.startMerge()
    await pollUntilForTesting(description: "delayViewModel mergePhase == .completed") {
      return delayViewModel.mergePhase == .completed
    }
    #expect(delayViewModel.mergePhase == .completed)

    delayViewModel.cancelActiveTasks()
    await delayTask?.value

    #expect(delayCompleteCount == 0)
    #expect(delayEngine.cleanedAllClipIDs == [clip1.id, clip2.id])
  }

  @Test("startMerge guards insufficient clips, clears phase on cancellation, and surfaces errors")
  func mergeErrorAndCancelHandling() async {
    let (settings, cleanup) = makeIsolatedSettings()
    defer { cleanup() }

    let clip1 = makeClip(name: "c1", duration: 5.0)
    let clip2 = makeClip(name: "c2", duration: 5.0)
    let mockEngine = MockVideoMergeEngine(
      initialClips: [clip1],
      mergeError: nil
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

    // With only 1 clip and Auto-Trim OFF, startMerge returns nil.
    await viewModel.loadSharedClips()
    #expect(viewModel.startMerge() == nil)
    #expect(viewModel.mergePhase == nil)

    // Load 2 clips and verify CancellationError clears mergePhase without setting errorMessage.
    viewModel.clipState.load([clip1, clip2])
    await mockEngine.setMergeError(CancellationError())
    let cancelledBySwiftTask = viewModel.startMerge()
    await cancelledBySwiftTask?.value
    #expect(viewModel.mergePhase == nil)
    #expect(viewModel.errorMessage == nil)
    #expect(completeCount == 0)

    // Verify VideoMergeError.cancelled clears mergePhase without setting errorMessage.
    await mockEngine.setMergeError(VideoMergeError.cancelled)
    let cancelledByEngineTask = viewModel.startMerge()
    await cancelledByEngineTask?.value
    #expect(viewModel.mergePhase == nil)
    #expect(viewModel.errorMessage == nil)
    #expect(completeCount == 0)

    // Verify real export error surfaces errorMessage.
    await mockEngine.setMergeError(VideoMergeError.exportFailed("Disk full"))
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

  @Test("Swipe-down disappearance cleans staged files once and blocks mid-merge pull-down")
  func swipeDownDisappearanceAndInteractiveDismissProtection() async {
    let (settings, cleanup) = makeIsolatedSettings()
    defer { cleanup() }

    let clip1 = makeClip(name: "c1", duration: 5.0)
    let clip2 = makeClip(name: "c2", duration: 7.0)
    let mockEngine = MockVideoMergeEngine(initialClips: [clip1, clip2])

    var cancelCount = 0
    let viewModel = ShareExtensionViewModel(
      extensionItems: [],
      settings: settings,
      engine: mockEngine,
      completionDismissDelayMilliseconds: 0,
      onCancel: {
        cancelCount += 1
      },
      onComplete: {}
    )

    await viewModel.loadSharedClips()
    #expect(viewModel.blocksInteractiveDismissal == false)

    // Presenting the Add Video picker must not trigger premature cleanup if a view disappears.
    viewModel.presentVideoPicker()
    #expect(viewModel.isShowingVideoPicker == true)
    viewModel.handleExtensionDisappear()
    #expect(cancelCount == 0)
    #expect(mockEngine.cleanedAllClipIDs.isEmpty)
    viewModel.handlePickedVideos([])

    // Interactive pull-to-dismiss is blocked while merging or completed.
    viewModel.mergePhase = .saving
    #expect(viewModel.blocksInteractiveDismissal == true)
    viewModel.mergePhase = .completed
    #expect(viewModel.blocksInteractiveDismissal == true)
    viewModel.mergePhase = nil
    #expect(viewModel.blocksInteractiveDismissal == false)

    // Swipe-down dismissal cancels the extension request and cleans up staged files once.
    viewModel.handleExtensionDisappear()
    #expect(cancelCount == 1)
    #expect(mockEngine.cleanedAllClipIDs == [clip1.id, clip2.id])

    // Subsequent cancelAndDismiss or repeated disappear must not double-cancel.
    viewModel.cancelAndDismiss()
    viewModel.handleExtensionDisappear()
    #expect(cancelCount == 1)
  }

  @Test("Host container dismissal and ViewModel deallocation clean staged files even when picker is open")
  func hostDismissalAndDeinitCleanupWithPickerOpen() async {
    let (settings, cleanup) = makeIsolatedSettings()
    defer { cleanup() }

    let clip1 = makeClip(name: "picker_open_1", duration: 5.0)
    let clip2 = makeClip(name: "picker_open_2", duration: 6.0)
    let hostDismissEngine = MockVideoMergeEngine(initialClips: [clip1, clip2])

    var cancelCount = 0
    let viewModel = ShareExtensionViewModel(
      extensionItems: [],
      settings: settings,
      engine: hostDismissEngine,
      completionDismissDelayMilliseconds: 0,
      onCancel: {
        cancelCount += 1
      },
      onComplete: {}
    )

    await viewModel.loadSharedClips()
    viewModel.presentVideoPicker()
    #expect(viewModel.isShowingVideoPicker == true)

    // Dismissing the outer Share Extension container while PHPicker is open must still finalize,
    // delete staged files, and invoke onCancel.
    viewModel.handleHostDismissal()
    #expect(viewModel.isShowingVideoPicker == false)
    #expect(cancelCount == 1)
    #expect(hostDismissEngine.cleanedAllClipIDs == [clip1.id, clip2.id])

    // Backstop: abrupt controller/process teardown while isShowingVideoPicker == true without
    // viewDidDisappear still cleans staged files once in ShareExtensionViewModel.deinit.
    let deinitEngine = MockVideoMergeEngine(initialClips: [clip1, clip2])
    do {
      let ephemeralVM = ShareExtensionViewModel(
        extensionItems: [],
        settings: settings,
        engine: deinitEngine,
        completionDismissDelayMilliseconds: 0,
        onCancel: {},
        onComplete: {}
      )
      await ephemeralVM.loadSharedClips()
      ephemeralVM.presentVideoPicker()
      #expect(ephemeralVM.isShowingVideoPicker == true)
      #expect(deinitEngine.cleanedAllClipIDs.isEmpty)
    }

    #expect(deinitEngine.cleanedAllClipIDs == [clip1.id, clip2.id])
  }

  @Test("Chronological defaultClipOrder sorts initial clips oldest-first while keeping later picked clips appended")
  func chronologicalDefaultClipOrderOnInitialLoad() async {
    let (settings, cleanup) = makeIsolatedSettings()
    defer {
      cleanup()
    }

    settings.defaultClipOrder = .chronological

    let baseDate = Date(timeIntervalSince1970: 1_750_000_000)
    let newerClip = ClipItem(
      fileURL: URL(fileURLWithPath: "/tmp/MontageInput/s_chrono/newer.mov"),
      duration: 5.0,
      naturalSize: CGSize(width: 1080, height: 1920),
      creationDate: baseDate.addingTimeInterval(300)
    )
    let olderClip = ClipItem(
      fileURL: URL(fileURLWithPath: "/tmp/MontageInput/s_chrono/older.mov"),
      duration: 6.0,
      naturalSize: CGSize(width: 1080, height: 1920),
      creationDate: baseDate
    )
    let earliestAddedClip = ClipItem(
      fileURL: URL(fileURLWithPath: "/tmp/MontageInput/s_chrono/earliest_added.mov"),
      duration: 4.0,
      naturalSize: CGSize(width: 1080, height: 1920),
      creationDate: baseDate.addingTimeInterval(-300)
    )

    let mockEngine = MockVideoMergeEngine(
      initialClips: [newerClip, olderClip],
      addedClips: [earliestAddedClip]
    )
    let viewModel = ShareExtensionViewModel(
      extensionItems: [NSExtensionItem()],
      settings: settings,
      engine: mockEngine,
      completionDismissDelayMilliseconds: 0,
      onCancel: {},
      onComplete: {}
    )

    await viewModel.loadSharedClips()
    #expect(viewModel.clipState.clips.map(\.id) == [olderClip.id, newerClip.id])

    // Adding a clip mid-session appends to the end without scrambling the user's current list.
    await viewModel.addClips(from: [NSItemProvider()])?.value
    #expect(
      viewModel.clipState.clips.map(\.id) == [
        olderClip.id,
        newerClip.id,
        earliestAddedClip.id,
      ]
    )
  }

  @Test("Host-app provider initializer, per-clip mute, whole-montage preview, and protected source cleanup skip work end-to-end")
  func hostOriginMutePreviewAndProtectedSourceCleanup() async throws {
    let (settings, cleanup) = makeIsolatedSettings(deleteSourceClipsAfterMerge: true)
    defer {
      cleanup()
    }

    let clip1 = makeClip(name: "host1", duration: 6.0, assetID: "FAV-ASSET-1")
    let clip2 = makeClip(name: "host2", duration: 8.0, assetID: "ALBUM-ASSET-2")
    let mockEngine = MockVideoMergeEngine(
      initialClips: [],
      addedClips: [clip1, clip2],
      sourceCleanupOutcome: .skippedNoDeletableAssets
    )

    var didCancel = false
    var didComplete = false

    let viewModel = ShareExtensionViewModel(
      providers: [NSItemProvider(), NSItemProvider()],
      assetIdentifiers: ["FAV-ASSET-1", "ALBUM-ASSET-2"],
      settings: settings,
      engine: mockEngine,
      completionDismissDelayMilliseconds: 0,
      onCancel: { didCancel = true },
      onComplete: { didComplete = true }
    )

    await viewModel.loadSharedClips()
    #expect(viewModel.clipState.clips.map(\.id) == [clip1.id, clip2.id])

    // Toggle mute on clip 1, then verify unknown IDs are ignored.
    viewModel.toggleMuteClip(withID: UUID())
    #expect(viewModel.clipState.clips[0].isMuted == false)

    viewModel.toggleMuteClip(withID: clip1.id)
    #expect(viewModel.clipState.clips[0].isMuted == true)

    // Present whole-montage preview and ensure handleExtensionDisappear does not cancel the session.
    viewModel.presentMontagePreview()
    #expect(viewModel.isShowingMontagePreview == true)
    #expect(viewModel.isInteractionDisabled == true)

    viewModel.handleExtensionDisappear()
    #expect(didCancel == false)

    let playerItem = try await viewModel.makePreviewPlayerItem()
    #expect(playerItem.preferredForwardBufferDuration == 1.5)

    viewModel.dismissMontagePreview()
    #expect(viewModel.isShowingMontagePreview == false)
    #expect(viewModel.isInteractionDisabled == false)

    // Merge when all source clips are protected (favorited / in albums) completes cleanly.
    await viewModel.startMerge()?.value
    #expect(didComplete == true)
  }

  @Test("refreshSettingsFromForeground syncs external settings before save while startMerge preserves previewed configuration and 600 Hz duration")
  func foregroundSettingsSyncAndQuantizedEstimatedDuration() async {
    let suiteName = "com.sareshwala.faraaz.montage.tests.fg-sync.\(UUID().uuidString)"
    let sharedDefaults = UserDefaults(suiteName: suiteName)!
    sharedDefaults.removePersistentDomain(forName: suiteName)
    defer {
      sharedDefaults.removePersistentDomain(forName: suiteName)
    }

    let extensionSettings = AppSettings(defaults: sharedDefaults)
    let hostSettings = AppSettings(defaults: sharedDefaults)

    // Sub-tick mediaDuration clips verifying 600 Hz .roundTowardZero quantization under a 0.5s
    // cross-dissolve when Auto-Trim is off:
    // Unquantized: 15.4998 + 15.0014 - 0.5 = 30.0012s.
    // 600 Hz quantized: 9299/600 + 9000/600 - 300/600 = 17999/600 = 29.9983s.
    let clip1 = ClipItem(
      fileURL: URL(fileURLWithPath: "/tmp/MontageInput/fg/c1.mov"),
      duration: 15.4998,
      mediaDuration: CMTime(value: 154_998, timescale: 10_000),
      naturalSize: CGSize(width: 1080, height: 1920)
    )
    let clip2 = ClipItem(
      fileURL: URL(fileURLWithPath: "/tmp/MontageInput/fg/c2.mov"),
      duration: 15.0014,
      mediaDuration: CMTime(value: 150_014, timescale: 10_000),
      naturalSize: CGSize(width: 1080, height: 1920)
    )

    let mockEngine = MockVideoMergeEngine(initialClips: [clip1, clip2])
    let viewModel = ShareExtensionViewModel(
      extensionItems: [],
      settings: extensionSettings,
      engine: mockEngine,
      completionDismissDelayMilliseconds: 0,
      onCancel: {},
      onComplete: {}
    )

    await viewModel.loadSharedClips()
    #expect(viewModel.isAutoTrimEnabledForMerge == false)

    // 1. Host app updates settings while Share Sheet is backgrounded; foreground sync updates UI
    // before the user taps Save (including syncing isAutoTrimEnabledForMerge when un-overridden).
    hostSettings.transitionStyle = .none
    hostSettings.autoTrimEnabled = true
    hostSettings.autoTrimInterval = .thirtySeconds
    viewModel.refreshSettingsFromForeground()

    #expect(viewModel.isAutoTrimEnabledForMerge == true)
    #expect(viewModel.autoTrimInterval == .thirtySeconds)
    #expect(viewModel.estimatedOutputDuration == 30.0)

    // 2. Once the user manually overrides the per-merge Auto-Trim toggle, foreground syncs update
    // other settings (such as transitionStyle and interval) without clobbering their choice.
    viewModel.toggleAutoTrimForMerge()
    #expect(viewModel.isAutoTrimEnabledForMerge == false)
    hostSettings.transitionStyle = .crossDissolve
    hostSettings.autoTrimInterval = .fifteenSeconds
    viewModel.refreshSettingsFromForeground()
    #expect(viewModel.isAutoTrimEnabledForMerge == false)
    #expect(viewModel.autoTrimInterval == .fifteenSeconds)
    #expect(viewModel.configuration.transitionStyle == .crossDissolve)

    // 3. Unsynced external mutations occurring without a foreground transition do not ambush
    // startMerge() with an unpreviewed configuration, and estimatedOutputDuration uses 600 Hz
    // quantization (29.9983s rather than unquantized 30.0012s).
    hostSettings.transitionStyle = .none
    hostSettings.autoTrimInterval = .fiveSeconds
    let previewedDuration = viewModel.estimatedOutputDuration
    #expect(abs(previewedDuration - (17_999.0 / 600.0)) < 0.0001)

    let mergeTask = viewModel.startMerge()
    await mergeTask?.value

    #expect(await mockEngine.lastMergeConfiguration?.autoTrimEnabled == false)
    #expect(await mockEngine.lastMergeConfiguration?.transitionStyle == .crossDissolve)
    #expect(await mockEngine.lastMergeConfiguration?.autoTrimInterval == .fifteenSeconds)
  }

  @Test("Unbaked HFR Slo-Mo clips reconcile save-time PhotoKit durations, surface newly triggered Auto-Trim warnings, and unblock single-clip Trim and Save while authorization is .notDetermined")
  func saveTimeSloMoReconciliationAndNotDeterminedSingleClipTrim() async {
    let (settings, cleanup) = makeIsolatedSettings(
      autoTrimEnabled: true,
      autoTrimInterval: .fifteenSeconds
    )
    defer {
      cleanup()
    }

    // 1. Single unbaked 120 fps clip (5s raw < 15s interval) while Photo Library is .notDetermined:
    // Trim and Save stays enabled so the user can trigger the save-time permission prompt.
    let singleRawHFR = ClipItem(
      fileURL: URL(fileURLWithPath: "/tmp/MontageInput/session/slomo_single.mov"),
      duration: 5.0,
      naturalSize: CGSize(width: 1080, height: 1920),
      nominalFrameRate: 120
    )
    let slowedSingleSegments = [
      TimeScaledSegment(
        sourceRange: CMTimeRange(
          start: .zero,
          duration: CMTime(seconds: 0.5, preferredTimescale: 600)
        ),
        targetDuration: CMTime(seconds: 0.5, preferredTimescale: 600)
      ),
      TimeScaledSegment(
        sourceRange: CMTimeRange(
          start: CMTime(seconds: 0.5, preferredTimescale: 600),
          duration: CMTime(seconds: 4.0, preferredTimescale: 600)
        ),
        targetDuration: CMTime(seconds: 17.0, preferredTimescale: 600)
      ),
      TimeScaledSegment(
        sourceRange: CMTimeRange(
          start: CMTime(seconds: 4.5, preferredTimescale: 600),
          duration: CMTime(seconds: 0.5, preferredTimescale: 600)
        ),
        targetDuration: CMTime(seconds: 0.5, preferredTimescale: 600)
      ),
    ]

    let singleEngine = MockVideoMergeEngine(
      initialClips: [singleRawHFR],
      initialPhotoAuthorizationStatus: .notDetermined,
      prepareClipsHandler: { clips in
        let enriched = clips.map { clip in
          clip
            .updatingPhotoAsset(
              localIdentifier: "ASSET-SLOMO-1",
              creationDate: nil,
              location: nil
            )
            .updatingScaledSegments(slowedSingleSegments)
        }
        return (.authorized, enriched)
      }
    )
    var singleCompleted = 0
    let singleVM = ShareExtensionViewModel(
      extensionItems: [NSExtensionItem()],
      settings: settings,
      engine: singleEngine,
      completionDismissDelayMilliseconds: 0,
      onCancel: {},
      onComplete: {
        singleCompleted += 1
      }
    )

    await singleVM.loadSharedClips()
    #expect(singleVM.canSave == true)
    #expect(singleVM.displayedErrorMessage == nil)
    #expect(singleVM.clipState.actionButtonTitle(for: singleVM.configuration) == "Trim and Save")
    #expect(singleVM.clipState.actionButtonSymbol(for: singleVM.configuration) == "scissors")

    // First Save tap grants Photo Library access, resolves the 18s slowed duration, and pauses to
    // display the newly unlocked Single Clip Trim warning (0:18 -> 0:15) before trimming.
    await singleVM.startMerge()?.value
    #expect(singleCompleted == 0)
    #expect(singleVM.mergePhase == nil)
    #expect(abs(singleVM.clipState.clips[0].duration - 18.0) < 0.01)
    let singleWarnings = singleVM.clipState.warningBanners(for: singleVM.configuration)
    #expect(singleWarnings.map(\.kind) == [.singleClipTrim])

    // Second Save tap confirms the previewed trim and completes the save.
    await singleVM.startMerge()?.value
    #expect(singleCompleted == 1)
    #expect(singleVM.isCompleted == true)

    // 2. If save-time resolution reveals the HFR clip was left at 1x (5s < 15s interval), Save
    // stops cleanly, disables Trim and Save, and shows the accurate shorter-than-interval notice.
    let unstretchedEngine = MockVideoMergeEngine(
      initialClips: [singleRawHFR],
      initialPhotoAuthorizationStatus: .notDetermined,
      prepareClipsHandler: { clips in
        let resolved = clips.map { clip in
          clip
            .updatingPhotoAsset(
              localIdentifier: "ASSET-HFR-1X",
              creationDate: nil,
              location: nil
            )
            .markingSloMoEnrichmentAttempted()
        }
        return (.authorized, resolved)
      }
    )
    let unstretchedVM = ShareExtensionViewModel(
      extensionItems: [NSExtensionItem()],
      settings: settings,
      engine: unstretchedEngine,
      completionDismissDelayMilliseconds: 0,
      onCancel: {},
      onComplete: {}
    )
    await unstretchedVM.loadSharedClips()
    #expect(unstretchedVM.canSave == true)

    await unstretchedVM.startMerge()?.value
    #expect(unstretchedVM.mergePhase == nil)
    #expect(unstretchedVM.canSave == false)
    #expect(
      unstretchedVM.displayedErrorMessage?.contains("shorter than the 15 seconds trim interval")
        == true
    )

    // 3. Multi-clip batch (7s raw HFR + 8s normal = 15s raw, no warning) where save-time Slo-Mo
    // expansion stretches Clip 1 to 20s (28s total -> cuts out Clip 2 completely at 15s) pauses to
    // surface the Clip Will Be Cut Out warning before exporting.
    let multiRawHFR = ClipItem(
      fileURL: URL(fileURLWithPath: "/tmp/MontageInput/session/slomo_multi.mov"),
      duration: 7.0,
      naturalSize: CGSize(width: 1080, height: 1920),
      nominalFrameRate: 240
    )
    let companionClip = makeClip(name: "companion", duration: 8.0)
    let multiSloMoSegments = [
      TimeScaledSegment(
        sourceRange: CMTimeRange(
          start: .zero,
          duration: CMTime(seconds: 7.0, preferredTimescale: 600)
        ),
        targetDuration: CMTime(seconds: 20.0, preferredTimescale: 600)
      ),
    ]
    let multiEngine = MockVideoMergeEngine(
      initialClips: [multiRawHFR, companionClip],
      initialPhotoAuthorizationStatus: .notDetermined,
      prepareClipsHandler: { clips in
        let resolved = clips.map { clip in
          if clip.id == multiRawHFR.id {
            return clip
              .updatingPhotoAsset(
                localIdentifier: "ASSET-MULTI-SLOMO",
                creationDate: nil,
                location: nil
              )
              .updatingScaledSegments(multiSloMoSegments)
          } else {
            return clip.updatingPhotoAsset(
              localIdentifier: "ASSET-COMPANION",
              creationDate: nil,
              location: nil
            )
          }
        }
        return (.authorized, resolved)
      }
    )

    var multiCompleted = 0
    let multiVM = ShareExtensionViewModel(
      extensionItems: [NSExtensionItem()],
      settings: settings,
      engine: multiEngine,
      completionDismissDelayMilliseconds: 0,
      onCancel: {},
      onComplete: {
        multiCompleted += 1
      }
    )
    await multiVM.loadSharedClips()
    #expect(multiVM.clipState.warningBanners(for: multiVM.configuration).isEmpty == true)

    await multiVM.startMerge()?.value
    #expect(multiCompleted == 0)
    #expect(multiVM.mergePhase == nil)
    let multiWarnings = multiVM.clipState.warningBanners(for: multiVM.configuration)
    #expect(multiWarnings.map(\.kind) == [.heavyTrim])
    #expect(multiWarnings.first?.title == "Clip Will Be Cut Out")

    await multiVM.startMerge()?.value
    #expect(multiCompleted == 1)
    #expect(multiVM.isCompleted == true)
  }

  @Test("Save-time PhotoKit Slo-Mo unlock invalidates stale 1x Highlight Mode windows, recomputes slowed Highlight trims before export or warnings, and unblocks single-clip HFR Highlight saves under .notDetermined")
  func saveTimeSloMoUnlockRecomputesHighlightTrimsAndUnblocksSingleClipHighlightSaves() async {
    let (settings, cleanup) = makeIsolatedSettings(
      autoTrimEnabled: false,
      autoTrimInterval: .fifteenSeconds
    )
    defer {
      cleanup()
    }

    settings.highlightMode = .fiveSeconds

    // 1. Multi-clip batch under .notDetermined with 5s Highlight Mode ON:
    // - shortHFR (4.0s raw 240fps -> 14.0s slowed): initially <= 5s (highlightTrimRange == nil).
    // - longHFR (6.0s raw 240fps -> 21.0s slowed): initially > 5s (gets a 5s 1x highlight window
    //   [0.5, 5.5] before Slo-Mo segments exist, which would stretch to ~19s if mapped!).
    // Save-time Slo-Mo unlock must clear the 1x highlight window, invalidate cached profiles,
    // re-analyze both slowed clips, and export exact 5.0s slowed highlights for each clip.
    let shortHFR = ClipItem(
      fileURL: URL(fileURLWithPath: "/tmp/MontageInput/session/hfr_short_multi.mov"),
      duration: 4.0,
      naturalSize: CGSize(width: 1080, height: 1920),
      nominalFrameRate: 240
    )
    let longHFR = ClipItem(
      fileURL: URL(fileURLWithPath: "/tmp/MontageInput/session/hfr_long_multi.mov"),
      duration: 6.0,
      naturalSize: CGSize(width: 1080, height: 1920),
      nominalFrameRate: 240
    )
    let shortSlowedSegments = [
      TimeScaledSegment(
        sourceRange: CMTimeRange(
          start: .zero,
          duration: CMTime(seconds: 0.5, preferredTimescale: 600)
        ),
        targetDuration: CMTime(seconds: 0.5, preferredTimescale: 600)
      ),
      TimeScaledSegment(
        sourceRange: CMTimeRange(
          start: CMTime(seconds: 0.5, preferredTimescale: 600),
          duration: CMTime(seconds: 3.0, preferredTimescale: 600)
        ),
        targetDuration: CMTime(seconds: 13.0, preferredTimescale: 600)
      ),
      TimeScaledSegment(
        sourceRange: CMTimeRange(
          start: CMTime(seconds: 3.5, preferredTimescale: 600),
          duration: CMTime(seconds: 0.5, preferredTimescale: 600)
        ),
        targetDuration: CMTime(seconds: 0.5, preferredTimescale: 600)
      ),
    ]
    let longSlowedSegments = [
      TimeScaledSegment(
        sourceRange: CMTimeRange(
          start: .zero,
          duration: CMTime(seconds: 0.5, preferredTimescale: 600)
        ),
        targetDuration: CMTime(seconds: 0.5, preferredTimescale: 600)
      ),
      TimeScaledSegment(
        sourceRange: CMTimeRange(
          start: CMTime(seconds: 0.5, preferredTimescale: 600),
          duration: CMTime(seconds: 5.0, preferredTimescale: 600)
        ),
        targetDuration: CMTime(seconds: 20.0, preferredTimescale: 600)
      ),
      TimeScaledSegment(
        sourceRange: CMTimeRange(
          start: CMTime(seconds: 5.5, preferredTimescale: 600),
          duration: CMTime(seconds: 0.5, preferredTimescale: 600)
        ),
        targetDuration: CMTime(seconds: 0.5, preferredTimescale: 600)
      ),
    ]

    let multiAnalyzer = DurationAwareHighlightAnalyzer()
    let multiEngine = MockVideoMergeEngine(
      initialClips: [shortHFR, longHFR],
      initialPhotoAuthorizationStatus: .notDetermined,
      prepareClipsHandler: { clips in
        let resolved = clips.map { clip in
          if clip.id == shortHFR.id {
            return
              clip
              .updatingPhotoAsset(
                localIdentifier: "ASSET-HFR-SHORT-MULTI",
                creationDate: nil,
                location: nil
              )
              .updatingScaledSegments(shortSlowedSegments)
          } else {
            return
              clip
              .updatingPhotoAsset(
                localIdentifier: "ASSET-HFR-LONG-MULTI",
                creationDate: nil,
                location: nil
              )
              .updatingScaledSegments(longSlowedSegments)
          }
        }
        return (.authorized, resolved)
      }
    )

    var multiCompleted = 0
    let multiVM = ShareExtensionViewModel(
      extensionItems: [NSExtensionItem()],
      settings: settings,
      engine: multiEngine,
      highlightAnalyzer: multiAnalyzer,
      completionDismissDelayMilliseconds: 0,
      onCancel: {},
      onComplete: {
        multiCompleted += 1
      }
    )
    await multiVM.loadSharedClips()

    // Wait for initial 1x highlight analysis on longHFR (6.0s > 5.0s) to finish.
    for _ in 0..<40 {
      if !multiVM.isAnalyzingHighlights {
        break
      }

      try? await Task.sleep(for: .milliseconds(10))
    }

    #expect(multiVM.clipState.clips[0].highlightTrimRange == nil)
    #expect(abs((multiVM.clipState.clips[1].highlightTrimRange?.duration ?? 0) - 5.0) < 0.01)
    #expect(multiAnalyzer.analyzedDurations(for: shortHFR.id).isEmpty == true)
    #expect(multiAnalyzer.analyzedDurations(for: longHFR.id).count == 1)

    await multiVM.startMerge()?.value
    #expect(multiCompleted == 1)
    #expect(multiVM.isCompleted == true)

    let mergedMultiClips = await multiEngine.lastMergedClips
    #expect(mergedMultiClips.count == 2)
    if mergedMultiClips.count == 2 {
      #expect(mergedMultiClips[0].hasTimeScaling == true)
      #expect(abs(mergedMultiClips[0].untrimmedDuration - 14.0) < 0.01)
      #expect(abs((mergedMultiClips[0].highlightTrimRange?.duration ?? 0) - 5.0) < 0.01)
      #expect(abs(mergedMultiClips[0].duration - 5.0) < 0.01)

      #expect(mergedMultiClips[1].hasTimeScaling == true)
      #expect(abs(mergedMultiClips[1].untrimmedDuration - 21.0) < 0.01)
      #expect(abs((mergedMultiClips[1].highlightTrimRange?.duration ?? 0) - 5.0) < 0.01)
      #expect(abs(mergedMultiClips[1].duration - 5.0) < 0.01)
    }

    #expect(multiAnalyzer.analyzedDurations(for: shortHFR.id).count == 1)
    #expect(multiAnalyzer.analyzedDurations(for: longHFR.id).count == 2)

    // 2. Single unbaked HFR clip (< 5s raw: 4.0s 240fps -> 14.0s slowed) under .notDetermined
    // with 5s Highlight Mode ON and Auto-Trim OFF enables Trim and Save, recomputes the 5s slowed
    // highlight at save time, and saves cleanly.
    let singleShortHFR = ClipItem(
      fileURL: URL(fileURLWithPath: "/tmp/MontageInput/session/hfr_single_short.mov"),
      duration: 4.0,
      naturalSize: CGSize(width: 1080, height: 1920),
      nominalFrameRate: 240
    )
    let singleShortAnalyzer = DurationAwareHighlightAnalyzer()
    let singleShortEngine = MockVideoMergeEngine(
      initialClips: [singleShortHFR],
      initialPhotoAuthorizationStatus: .notDetermined,
      prepareClipsHandler: { clips in
        let resolved = clips.map { clip in
          return
            clip
            .updatingPhotoAsset(
              localIdentifier: "ASSET-SINGLE-HFR-SHORT",
              creationDate: nil,
              location: nil
            )
            .updatingScaledSegments(shortSlowedSegments)
        }
        return (.authorized, resolved)
      }
    )
    var singleShortCompleted = 0
    let singleShortVM = ShareExtensionViewModel(
      extensionItems: [NSExtensionItem()],
      settings: settings,
      engine: singleShortEngine,
      highlightAnalyzer: singleShortAnalyzer,
      completionDismissDelayMilliseconds: 0,
      onCancel: {},
      onComplete: {
        singleShortCompleted += 1
      }
    )
    await singleShortVM.loadSharedClips()
    #expect(singleShortVM.canSave == true)
    #expect(singleShortVM.displayedErrorMessage == nil)
    #expect(
      singleShortVM.clipState.actionButtonTitle(for: singleShortVM.configuration) == "Trim and Save"
    )

    var singlePublishedInputs: [PreviewInputs] = []
    let previewCancellable = singleShortVM.previewInputsPublisher.sink { inputs in
      singlePublishedInputs.append(inputs)
    }
    defer {
      previewCancellable.cancel()
    }

    await singleShortVM.startMerge()?.value
    #expect(singleShortCompleted == 1)
    #expect(singleShortVM.isCompleted == true)
    #expect(!singlePublishedInputs.isEmpty)
    let mergedSingleShort = await singleShortEngine.lastMergedClips
    #expect(mergedSingleShort.count == 1)
    if let exportedClip = mergedSingleShort.first {
      #expect(abs(exportedClip.untrimmedDuration - 14.0) < 0.01)
      #expect(abs((exportedClip.highlightTrimRange?.duration ?? 0) - 5.0) < 0.01)
      #expect(abs(exportedClip.duration - 5.0) < 0.01)
    }

    // 3. Single unbaked HFR clip (> 5s raw: 6.0s 240fps -> 21.0s slowed) under .notDetermined
    // with 5s Highlight Mode ON replaces its 1x highlight window with a 5.0s slowed highlight
    // window (never a 4x-stretched ~19s window).
    let singleLongHFR = ClipItem(
      fileURL: URL(fileURLWithPath: "/tmp/MontageInput/session/hfr_single_long.mov"),
      duration: 6.0,
      naturalSize: CGSize(width: 1080, height: 1920),
      nominalFrameRate: 240
    )
    let singleLongAnalyzer = DurationAwareHighlightAnalyzer()
    let singleLongEngine = MockVideoMergeEngine(
      initialClips: [singleLongHFR],
      initialPhotoAuthorizationStatus: .notDetermined,
      prepareClipsHandler: { clips in
        let resolved = clips.map { clip in
          return
            clip
            .updatingPhotoAsset(
              localIdentifier: "ASSET-SINGLE-HFR-LONG",
              creationDate: nil,
              location: nil
            )
            .updatingScaledSegments(longSlowedSegments)
        }
        return (.authorized, resolved)
      }
    )
    var singleLongCompleted = 0
    let singleLongVM = ShareExtensionViewModel(
      extensionItems: [NSExtensionItem()],
      settings: settings,
      engine: singleLongEngine,
      highlightAnalyzer: singleLongAnalyzer,
      completionDismissDelayMilliseconds: 0,
      onCancel: {},
      onComplete: {
        singleLongCompleted += 1
      }
    )
    await singleLongVM.loadSharedClips()
    for _ in 0..<40 {
      if !singleLongVM.isAnalyzingHighlights {
        break
      }

      try? await Task.sleep(for: .milliseconds(10))
    }

    await singleLongVM.startMerge()?.value
    #expect(singleLongCompleted == 1)
    let mergedSingleLong = await singleLongEngine.lastMergedClips
    if let exportedLong = mergedSingleLong.first {
      #expect(abs(exportedLong.untrimmedDuration - 21.0) < 0.01)
      #expect(abs((exportedLong.highlightTrimRange?.duration ?? 0) - 5.0) < 0.01)
      #expect(abs(exportedLong.duration - 5.0) < 0.01)
    }

    // 4. If save-time PhotoKit resolution reveals the 4.0s single HFR clip was NOT slowed (stays
    // 4.0s <= 5.0s Highlight Mode target with Auto-Trim OFF), save aborts cleanly, disables
    // Trim and Save, and shows the single-clip notice.
    let unstretchedHighlightEngine = MockVideoMergeEngine(
      initialClips: [singleShortHFR],
      initialPhotoAuthorizationStatus: .notDetermined,
      prepareClipsHandler: { clips in
        let resolved = clips.map { clip in
          return
            clip
            .updatingPhotoAsset(
              localIdentifier: "ASSET-SINGLE-HFR-1X-HIGHLIGHT",
              creationDate: nil,
              location: nil
            )
            .markingSloMoEnrichmentAttempted()
        }
        return (.authorized, resolved)
      }
    )
    var unstretchedCompleted = 0
    let unstretchedHighlightVM = ShareExtensionViewModel(
      extensionItems: [NSExtensionItem()],
      settings: settings,
      engine: unstretchedHighlightEngine,
      highlightAnalyzer: DurationAwareHighlightAnalyzer(),
      completionDismissDelayMilliseconds: 0,
      onCancel: {},
      onComplete: {
        unstretchedCompleted += 1
      }
    )
    await unstretchedHighlightVM.loadSharedClips()
    #expect(unstretchedHighlightVM.canSave == true)

    await unstretchedHighlightVM.startMerge()?.value
    #expect(unstretchedCompleted == 0)
    #expect(unstretchedHighlightVM.mergePhase == nil)
    #expect(unstretchedHighlightVM.canSave == false)
    #expect(unstretchedHighlightVM.displayedErrorMessage != nil)

    // 5. When both Highlight Mode (10s) and Auto-Trim (5s) are enabled and save-time Slo-Mo
    // unlock triggers a new Clip Will Be Cut Out warning, startMerge() recomputes the 10s slowed
    // highlight trim BEFORE evaluating warnings and pausing.
    let (bothSettings, bothCleanup) = makeIsolatedSettings(
      autoTrimEnabled: true,
      autoTrimInterval: .fiveSeconds
    )
    defer {
      bothCleanup()
    }

    bothSettings.highlightMode = .tenSeconds
    let companionClip = makeClip(name: "highlight_slomo_companion", duration: 1.0)
    let warningSloMoEngine = MockVideoMergeEngine(
      initialClips: [shortHFR, companionClip],
      initialPhotoAuthorizationStatus: .notDetermined,
      prepareClipsHandler: { clips in
        let resolved = clips.map { clip in
          if clip.id == shortHFR.id {
            return
              clip
              .updatingPhotoAsset(
                localIdentifier: "ASSET-WARNING-SLOMO",
                creationDate: nil,
                location: nil
              )
              .updatingScaledSegments(shortSlowedSegments)
          } else {
            return clip.updatingPhotoAsset(
              localIdentifier: "ASSET-WARNING-COMPANION",
              creationDate: nil,
              location: nil
            )
          }
        }
        return (.authorized, resolved)
      }
    )
    var warningCompleted = 0
    let warningVM = ShareExtensionViewModel(
      extensionItems: [NSExtensionItem()],
      settings: bothSettings,
      engine: warningSloMoEngine,
      highlightAnalyzer: DurationAwareHighlightAnalyzer(),
      completionDismissDelayMilliseconds: 0,
      onCancel: {},
      onComplete: {
        warningCompleted += 1
      }
    )
    await warningVM.loadSharedClips()
    #expect(warningVM.clipState.warningBanners(for: warningVM.configuration).isEmpty == true)

    // First Save tap unlocks 14.0s Slo-Mo, recomputes 10.0s slowed highlight (10s + 1s -> 10s,
    // cutting out companionClip), and pauses to display Clip Will Be Cut Out with accurate UI.
    await warningVM.startMerge()?.value
    #expect(warningCompleted == 0)
    #expect(warningVM.mergePhase == nil)
    #expect(abs((warningVM.clipState.clips[0].highlightTrimRange?.duration ?? 0) - 10.0) < 0.01)
    #expect(abs(warningVM.clipState.clips[0].duration - 10.0) < 0.01)
    #expect(
      warningVM.clipState.warningBanners(for: warningVM.configuration).map(\.kind) == [.heavyTrim]
    )

    // Second Save tap confirms the previewed warning and exports the 10.0s highlight clip.
    await warningVM.startMerge()?.value
    #expect(warningCompleted == 1)
    #expect(warningVM.isCompleted == true)
  }

  @Test("Mid-session Photo Library authorization in Settings recovers single-clip Slo-Mo save state, clears stale access-denied errors, and reconciles multi-clip Auto-Trim warnings")
  func midSessionPhotoAuthorizationForegroundRecoveryAndSaveReconciliation() async {
    let (settings, cleanup) = makeIsolatedSettings(
      autoTrimEnabled: true,
      autoTrimInterval: .fifteenSeconds
    )
    defer {
      cleanup()
    }

    let singleRawHFR = ClipItem(
      fileURL: URL(fileURLWithPath: "/tmp/MontageInput/session/slomo_settings_single.mov"),
      duration: 5.0,
      naturalSize: CGSize(width: 1080, height: 1920),
      nominalFrameRate: 120
    )
    let slowedSingleSegments = [
      TimeScaledSegment(
        sourceRange: CMTimeRange(
          start: .zero,
          duration: CMTime(seconds: 5.0, preferredTimescale: 600)
        ),
        targetDuration: CMTime(seconds: 18.0, preferredTimescale: 600)
      ),
    ]

    // 1. Single unbaked HFR clip where the user initially denies the save-time prompt (surfacing
    // photoLibraryAccessDenied and disabling Trim and Save), then grants access in iOS Settings
    // and returns to foreground: stale error clears, Trim and Save stays active during async
    // resolution, and the resolved 18s Slo-Mo Single Clip Trim warning surfaces.
    let allowResolutionGate = LockedValue(false)
    let singleEngineRef = LockedValue<MockVideoMergeEngine?>(nil)
    let singleEngine = MockVideoMergeEngine(
      initialClips: [singleRawHFR],
      initialPhotoAuthorizationStatus: .notDetermined,
      prepareClipsHandler: { clips in
        if !allowResolutionGate.value {
          singleEngineRef.value?.setPhotoLibraryAuthorizationStatus(.denied)
          throw VideoMergeError.photoLibraryAccessDenied
        }

        let enriched = clips.map { clip in
          clip
            .updatingPhotoAsset(
              localIdentifier: "ASSET-SETTINGS-SLOMO-1",
              creationDate: nil,
              location: nil
            )
            .updatingScaledSegments(slowedSingleSegments)
        }
        return (.authorized, enriched)
      }
    )
    singleEngineRef.value = singleEngine

    var singleCompleted = 0
    let singleVM = ShareExtensionViewModel(
      extensionItems: [NSExtensionItem()],
      settings: settings,
      engine: singleEngine,
      completionDismissDelayMilliseconds: 0,
      onCancel: {},
      onComplete: {
        singleCompleted += 1
      }
    )

    await singleVM.loadSharedClips()
    #expect(singleVM.canSave == true)

    // User denies the prompt on Save.
    await singleVM.startMerge()?.value
    #expect(singleVM.canSave == false)
    #expect(
      singleVM.errorMessage == VideoMergeError.photoLibraryAccessDenied.localizedDescription
    )

    // User opens iOS Settings, enables Full Access, and returns to Montage.
    allowResolutionGate.value = true
    singleEngine.setPhotoLibraryAuthorizationStatus(.authorized)
    let foregroundTask = singleVM.refreshSettingsFromForeground()
    #expect(singleVM.errorMessage == nil)
    #expect(singleVM.canSave == true)

    await foregroundTask?.value
    #expect(singleVM.canSave == true)
    #expect(abs(singleVM.clipState.clips[0].duration - 18.0) < 0.01)
    #expect(
      singleVM.clipState.warningBanners(for: singleVM.configuration).map(\.kind)
        == [.singleClipTrim]
    )

    // Confirming Trim and Save now exports immediately since the warning is already previewed.
    await singleVM.startMerge()?.value
    #expect(singleCompleted == 1)
    #expect(singleVM.isCompleted == true)

    // 2. Multi-clip batch loaded under .limited (outside limited selection) where the user grants
    // Full Access in Settings:
    // (a) Tapping Merge and Save before foreground resolution finishes still runs save-time
    //     Slo-Mo reconciliation and pauses to display Clip Will Be Cut Out instead of exporting.
    // (b) Returning to foreground resolves Slo-Mo durations and surfaces Heavy Auto-Trim live.
    let multiRawHFR = ClipItem(
      fileURL: URL(fileURLWithPath: "/tmp/MontageInput/session/slomo_settings_multi.mov"),
      duration: 7.0,
      naturalSize: CGSize(width: 1080, height: 1920),
      nominalFrameRate: 240
    )
    let companionClip = makeClip(name: "settings_companion", duration: 8.0)
    let multiSloMoSegments = [
      TimeScaledSegment(
        sourceRange: CMTimeRange(
          start: .zero,
          duration: CMTime(seconds: 7.0, preferredTimescale: 600)
        ),
        targetDuration: CMTime(seconds: 20.0, preferredTimescale: 600)
      ),
    ]
    let multiEngine = MockVideoMergeEngine(
      initialClips: [multiRawHFR, companionClip],
      initialPhotoAuthorizationStatus: .limited,
      prepareClipsHandler: { clips in
        let resolved = clips.map { clip in
          if clip.id == multiRawHFR.id {
            return clip
              .updatingPhotoAsset(
                localIdentifier: "ASSET-SETTINGS-MULTI",
                creationDate: nil,
                location: nil
              )
              .updatingScaledSegments(multiSloMoSegments)
          } else {
            return clip.updatingPhotoAsset(
              localIdentifier: "ASSET-SETTINGS-COMPANION",
              creationDate: nil,
              location: nil
            )
          }
        }
        return (.authorized, resolved)
      }
    )

    var multiCompleted = 0
    let multiVM = ShareExtensionViewModel(
      extensionItems: [NSExtensionItem()],
      settings: settings,
      engine: multiEngine,
      completionDismissDelayMilliseconds: 0,
      onCancel: {},
      onComplete: {
        multiCompleted += 1
      }
    )

    await multiVM.loadSharedClips()
    #expect(multiVM.clipState.warningBanners(for: multiVM.configuration).isEmpty == true)

    // Authorization flips to .authorized in Settings and Save is tapped before foreground refresh
    // completes: startMerge must still reconcile Slo-Mo segments and pause on the new warning.
    multiEngine.setPhotoLibraryAuthorizationStatus(.authorized)
    await multiVM.startMerge()?.value
    #expect(multiCompleted == 0)
    #expect(multiVM.mergePhase == nil)
    let reconciledWarnings = multiVM.clipState.warningBanners(for: multiVM.configuration)
    #expect(reconciledWarnings.map(\.kind) == [.heavyTrim])
    #expect(reconciledWarnings.first?.title == "Clip Will Be Cut Out")

    // Second Save tap confirms and exports.
    await multiVM.startMerge()?.value
    #expect(multiCompleted == 1)
    #expect(multiVM.isCompleted == true)

    // 3. Multi-clip batch returning to foreground after mid-session Settings authorization
    // immediately resolves Slo-Mo durations and surfaces the Auto-Trim warning on screen.
    let foregroundMultiEngine = MockVideoMergeEngine(
      initialClips: [multiRawHFR, companionClip],
      initialPhotoAuthorizationStatus: .limited,
      prepareClipsHandler: { clips in
        let resolved = clips.map { clip in
          if clip.id == multiRawHFR.id {
            return clip
              .updatingPhotoAsset(
                localIdentifier: "ASSET-FG-MULTI",
                creationDate: nil,
                location: nil
              )
              .updatingScaledSegments(multiSloMoSegments)
          } else {
            return clip.updatingPhotoAsset(
              localIdentifier: "ASSET-FG-COMPANION",
              creationDate: nil,
              location: nil
            )
          }
        }
        return (.authorized, resolved)
      }
    )
    let foregroundMultiVM = ShareExtensionViewModel(
      extensionItems: [NSExtensionItem()],
      settings: settings,
      engine: foregroundMultiEngine,
      completionDismissDelayMilliseconds: 0,
      onCancel: {},
      onComplete: {}
    )
    await foregroundMultiVM.loadSharedClips()
    #expect(
      foregroundMultiVM.clipState.warningBanners(for: foregroundMultiVM.configuration).isEmpty
        == true
    )

    foregroundMultiEngine.setPhotoLibraryAuthorizationStatus(.authorized)
    await foregroundMultiVM.refreshSettingsFromForeground()?.value
    #expect(abs(foregroundMultiVM.clipState.clips[0].duration - 20.0) < 0.01)
    let foregroundWarnings = foregroundMultiVM.clipState.warningBanners(
      for: foregroundMultiVM.configuration
    )
    #expect(foregroundWarnings.map(\.kind) == [.heavyTrim])
    #expect(foregroundWarnings.first?.title == "Clip Will Be Cut Out")
  }

  @Test("Foreground return under Limited Photos access during in-flight loadSharedClips, addClips, or foreground resolution never poisons limitedAccessCheckedClipIDs")
  func foregroundReturnDuringSuspendedLimitedAccessLoadsResolvesSloMoAndReconcilesWarnings()
    async throws
  {
    let (settings, cleanup) = makeIsolatedSettings(
      autoTrimEnabled: true,
      autoTrimInterval: .fifteenSeconds
    )
    defer {
      cleanup()
    }

    // 1. Single-clip Slo-Mo loaded while authorization is `.limited` (initially outside Limited
    // selection): user expands Limited selection in iOS Settings and returns to foreground WHILE
    // `loadSharedClips()` is still suspended. Finishing `loadSharedClips()` must NOT mark the
    // unresolved clip checked under the stale generation; it must keep Trim and Save enabled and
    // resolve the unlocked Slo-Mo duration cleanly.
    let singleRawHFR = ClipItem(
      fileURL: URL(fileURLWithPath: "/tmp/MontageInput/limited-race-1/00_slomo_single.mov"),
      duration: 6.0,
      naturalSize: CGSize(width: 1080, height: 1920),
      nominalFrameRate: 240
    )
    let singleSloMoSegments = [
      TimeScaledSegment(
        sourceRange: CMTimeRange(
          start: .zero,
          duration: CMTime(seconds: 6.0, preferredTimescale: 600)
        ),
        targetDuration: CMTime(seconds: 18.0, preferredTimescale: 600)
      ),
    ]
    let singleLimitedExpanded = LockedValue(false)
    let singleEngine = MockVideoMergeEngine(
      initialClips: [singleRawHFR],
      initialPhotoAuthorizationStatus: .limited,
      prepareClipsHandler: { clips in
        guard singleLimitedExpanded.value else {
          return (.limited, clips)
        }

        let resolved = clips.map { clip in
          return
            clip
            .updatingPhotoAsset(
              localIdentifier: "ASSET-LIMITED-RACE-SINGLE",
              creationDate: nil,
              location: nil
            )
            .updatingScaledSegments(singleSloMoSegments)
        }
        return (.limited, resolved)
      }
    )
    await singleEngine.setSuspendInitialLoad(true)

    var singleCompleted = 0
    let singleVM = ShareExtensionViewModel(
      extensionItems: [NSExtensionItem()],
      settings: settings,
      engine: singleEngine,
      completionDismissDelayMilliseconds: 0,
      onCancel: {},
      onComplete: {
        singleCompleted += 1
      }
    )

    let loadTask = Task {
      await singleVM.loadSharedClips()
    }
    await singleEngine.waitForSuspendedInitialLoad()

    // User expands Limited Photos selection in Settings (status stays `.limited`) and returns to
    // Montage while `loadSharedClips` is still suspended.
    singleLimitedExpanded.value = true
    singleVM.refreshSettingsFromForeground()

    await singleEngine.resumeSuspendedInitialLoad()
    await loadTask.value

    // Trim and Save must remain enabled immediately after load finishes, and automatic foreground
    // resolution must resolve the 18s Slo-Mo duration under the updated Limited generation.
    #expect(singleVM.canSave == true)
    for _ in 0..<40 {
      if abs(singleVM.clipState.clips[0].duration - 18.0) < 0.01 {
        break
      }

      await Task.yield()
    }

    #expect(abs(singleVM.clipState.clips[0].duration - 18.0) < 0.01)
    #expect(singleVM.canSave == true)
    #expect(
      singleVM.clipState.warningBanners(for: singleVM.configuration).map(\.kind)
        == [.singleClipTrim]
    )

    await singleVM.startMerge()?.value
    #expect(singleCompleted == 1)
    #expect(singleVM.isCompleted == true)

    // 2. Multi-clip batch where `addClips` is suspended under `.limited` when the user expands
    // their Limited Photos selection and returns to foreground, then taps Merge and Save before
    // background resolution finishes: save-time Slo-Mo reconciliation must run and pause on the
    // newly unlocked `Clip Will Be Cut Out` warning rather than skipping preparation.
    let baseClip = ClipItem(
      fileURL: URL(fileURLWithPath: "/tmp/MontageInput/limited-race-2/00_base.mov"),
      duration: 8.0,
      naturalSize: CGSize(width: 1080, height: 1920)
    )
    let addedRawHFR = ClipItem(
      fileURL: URL(fileURLWithPath: "/tmp/MontageInput/limited-race-2/01_added_slomo.mov"),
      duration: 7.0,
      naturalSize: CGSize(width: 1080, height: 1920),
      nominalFrameRate: 240
    )
    let addedSloMoSegments = [
      TimeScaledSegment(
        sourceRange: CMTimeRange(
          start: .zero,
          duration: CMTime(seconds: 7.0, preferredTimescale: 600)
        ),
        targetDuration: CMTime(seconds: 20.0, preferredTimescale: 600)
      ),
    ]
    let multiLimitedExpanded = LockedValue(false)
    let blockFirstForegroundPrepare = LockedValue(true)
    let (fgStartedStream, fgStartedContinuation) = AsyncStream<Void>.makeStream()
    let (fgReleaseStream, fgReleaseContinuation) = AsyncStream<Void>.makeStream()

    let multiEngine = MockVideoMergeEngine(
      initialClips: [baseClip],
      initialPhotoAuthorizationStatus: .limited,
      prepareClipsHandler: { clips in
        let containsAdded = clips.contains { clip in
          return clip.id == addedRawHFR.id
        }
        if containsAdded, blockFirstForegroundPrepare.value {
          blockFirstForegroundPrepare.value = false
          fgStartedContinuation.yield()
          var iterator = fgReleaseStream.makeAsyncIterator()
          _ = await iterator.next()
          try Task.checkCancellation()
        }

        guard multiLimitedExpanded.value else {
          return (.limited, clips)
        }

        let resolved = clips.map { clip in
          if clip.id == addedRawHFR.id {
            return
              clip
              .updatingPhotoAsset(
                localIdentifier: "ASSET-LIMITED-RACE-ADDED",
                creationDate: nil,
                location: nil
              )
              .updatingScaledSegments(addedSloMoSegments)
          } else {
            return clip.updatingPhotoAsset(
              localIdentifier: "ASSET-LIMITED-RACE-BASE",
              creationDate: nil,
              location: nil
            )
          }
        }
        return (.limited, resolved)
      }
    )

    var multiCompleted = 0
    let multiVM = ShareExtensionViewModel(
      extensionItems: [NSExtensionItem()],
      settings: settings,
      engine: multiEngine,
      completionDismissDelayMilliseconds: 0,
      onCancel: {},
      onComplete: {
        multiCompleted += 1
      }
    )

    await multiVM.loadSharedClips()
    await multiEngine.enqueueAddClipsStep(.suspendThenReturn([addedRawHFR]))

    let addTask = multiVM.addClips(from: [NSItemProvider()])
    await multiEngine.waitForSuspendedAddCount(1)

    // User expands Limited selection in Settings while `addClips` is still suspended.
    multiLimitedExpanded.value = true
    multiVM.refreshSettingsFromForeground()

    await multiEngine.resumeOldestSuspendedAdd()
    await addTask?.value
    #expect(multiVM.clipState.clips.map(\.id) == [baseClip.id, addedRawHFR.id])

    // Wait for the post-add foreground resolution task to enter `prepareClipsForMerge`, then tap
    // Merge and Save immediately (cancelling foreground resolution) to verify save-time Slo-Mo
    // warning reconciliation still pauses export and surfaces `Heavy Auto-Trim`.
    await awaitStreamSignalForTesting(
      from: fgStartedStream,
      description: "post-add foreground prepareClipsForMerge entry"
    )

    let firstSaveTask = multiVM.startMerge()
    fgReleaseContinuation.yield()
    await firstSaveTask?.value

    #expect(multiCompleted == 0)
    #expect(multiVM.mergePhase == nil)
    let multiWarnings = multiVM.clipState.warningBanners(for: multiVM.configuration)
    #expect(multiWarnings.map(\.kind) == [.heavyTrim])
    #expect(multiWarnings.first?.title == "Heavy Auto-Trim")

    // Confirming Merge and Save now completes the export cleanly.
    await multiVM.startMerge()?.value
    #expect(multiCompleted == 1)
    #expect(multiVM.isCompleted == true)
  }

  @Test("ShareExtensionViewModel refreshes cross-process session heartbeats across foreground ticks, background transitions, and multi-batch clip additions")
  func sessionHeartbeatLifecycleAcrossForegroundBackgroundAndAdditions() async throws {
    let (settings, cleanup) = makeIsolatedSettings()
    defer {
      cleanup()
    }

    let initialClip = ClipItem(
      fileURL: URL(fileURLWithPath: "/tmp/MontageInput/session-a/00_initial.mov"),
      duration: 6.0,
      naturalSize: CGSize(width: 1080, height: 1920)
    )
    let addedClip = ClipItem(
      fileURL: URL(fileURLWithPath: "/tmp/MontageInput/session-b/00_added.mov"),
      duration: 8.0,
      naturalSize: CGSize(width: 1080, height: 1920)
    )
    let engine = MockVideoMergeEngine(
      initialClips: [initialClip],
      addedClips: [addedClip]
    )
    let viewModel = ShareExtensionViewModel(
      extensionItems: [NSExtensionItem()],
      settings: settings,
      engine: engine,
      completionDismissDelayMilliseconds: 0,
      heartbeatIntervalMilliseconds: 30,
      onCancel: {},
      onComplete: {}
    )

    await viewModel.loadSharedClips()
    #expect(engine.heartbeatClipBatches.last == [initialClip.id])

    // Adding a clip from PHPicker refreshes heartbeats for BOTH initial and newly added session
    // directories so older batches never age out while the session stays open.
    await viewModel.addClips(from: [NSItemProvider()])?.value
    #expect(engine.heartbeatClipBatches.last == [initialClip.id, addedClip.id])

    let countBeforePeriodicTick = engine.heartbeatClipBatches.count
    try await Task.sleep(for: .milliseconds(80))
    #expect(engine.heartbeatClipBatches.count > countBeforePeriodicTick)

    // Entering background flushes one fresh heartbeat and suspends periodic foreground ticks.
    viewModel.handleSceneDidEnterBackground()
    let countAtBackground = engine.heartbeatClipBatches.count
    try await Task.sleep(for: .milliseconds(80))
    #expect(engine.heartbeatClipBatches.count == countAtBackground)

    // Returning to foreground refreshes immediately and resumes the heartbeat loop until dismiss.
    viewModel.refreshSettingsFromForeground()
    #expect(engine.heartbeatClipBatches.count == countAtBackground + 1)
    viewModel.cancelAndDismiss()
    let countAfterDismiss = engine.heartbeatClipBatches.count
    try await Task.sleep(for: .milliseconds(80))
    #expect(engine.heartbeatClipBatches.count == countAfterDismiss)
  }

  @Test("Outer Share Extension container dismissal over open PHPicker or MontagePreviewView sheets cleans staged files and cancels request without false triggers on child or full-screen presentations")
  func outerShareExtensionContainerDismissalOverOpenChildSheetsFinalizesCleanly() async {
    await TestWindowSceneCoordinator.withExclusiveAccess {
      let (settings, cleanup) = makeIsolatedSettings()
      defer {
        cleanup()
      }

      let clip1 = ClipItem(
        fileURL: URL(fileURLWithPath: "/tmp/MontageInput/ext-root-1/00_c1.mov"),
        duration: 6.0,
        naturalSize: CGSize(width: 1080, height: 1920)
      )
      let clip2 = ClipItem(
        fileURL: URL(fileURLWithPath: "/tmp/MontageInput/ext-root-1/01_c2.mov"),
        duration: 8.0,
        naturalSize: CGSize(width: 1080, height: 1920)
      )

      let makeTestWindow = { () -> UIWindow in
        if let windowScene = UIApplication.shared.connectedScenes
          .compactMap({ $0 as? UIWindowScene })
          .first
        {
          return UIWindow(windowScene: windowScene)
        } else {
          return UIWindow(frame: CGRect(x: 0, y: 0, width: 393, height: 852))
        }
      }

      // 1. Presenting/dismissing child .pageSheet modals and .fullScreen overlays never falsely
      // finalizes the session, whereas XPC remote container disappearance over an open picker sheet
      // (parent == nil, isBeingDismissed == false) immediately cleans staged files and logs once.
      let pickerEngine = MockVideoMergeEngine(initialClips: [clip1, clip2])
      var pickerCancelCount = 0
      let pickerVM = ShareExtensionViewModel(
        extensionItems: [NSExtensionItem()],
        settings: settings,
        engine: pickerEngine,
        completionDismissDelayMilliseconds: 0,
        onCancel: {
          pickerCancelCount += 1
        },
        onComplete: {}
      )
      await pickerVM.loadSharedClips()

      let window1 = makeTestWindow()
      let rootVC1 = TestShareExtensionRootViewController(viewModel: pickerVM)
      window1.rootViewController = rootVC1
      window1.makeKeyAndVisible()
      rootVC1.loadViewIfNeeded()
      rootVC1.view.layoutIfNeeded()
      defer {
        window1.isHidden = true
        window1.rootViewController = nil
      }

      // Present a child .pageSheet (matching SwiftUI .sheet for PHPicker / MontagePreviewView).
      pickerVM.presentVideoPicker()
      #expect(pickerVM.isShowingVideoPicker == true)
      let childSheet = UIViewController()
      childSheet.modalPresentationStyle = .pageSheet
      await presentForTesting(childSheet, from: rootVC1.hostingController)
      #expect(pickerCancelCount == 0)
      #expect(pickerEngine.cleanedAllClipIDs.isEmpty == true)

      // Stack a .fullScreen overlay above the child sheet (matching AVPlayerViewController full-
      // screen video playback): rootVC1.viewDidDisappear fires, but the session must stay alive.
      let fullScreenChild = UIViewController()
      fullScreenChild.modalPresentationStyle = .fullScreen
      await presentForTesting(fullScreenChild, from: childSheet)
      #expect(pickerCancelCount == 0)
      #expect(pickerEngine.cleanedAllClipIDs.isEmpty == true)

      await dismissForTesting(fullScreenChild)
      #expect(pickerCancelCount == 0)
      #expect(pickerEngine.cleanedAllClipIDs.isEmpty == true)

      // Simulate the host app (Photos.app) dismissing the outer Share Extension container over XPC
      // while the child picker sheet is still open (`parent == nil`, `isBeingDismissed == false`).
      pickerVM.handleExtensionDisappear()
      #expect(pickerCancelCount == 0)

      rootVC1.beginAppearanceTransition(false, animated: false)
      rootVC1.endAppearanceTransition()

      #expect(pickerCancelCount == 1)
      #expect(pickerVM.isShowingVideoPicker == false)
      #expect(pickerEngine.cleanedAllClipIDs == [clip1.id, clip2.id])

      // 2. Tearing down `_UIHostedWindow` (`window.rootViewController = nil`) while
      // `MontagePreviewView` (.pageSheet) is open also finalizes and cleans staged files once.
      let previewEngine = MockVideoMergeEngine(initialClips: [clip1, clip2])
      var previewCancelCount = 0
      let previewVM = ShareExtensionViewModel(
        extensionItems: [NSExtensionItem()],
        settings: settings,
        engine: previewEngine,
        completionDismissDelayMilliseconds: 0,
        onCancel: {
          previewCancelCount += 1
        },
        onComplete: {}
      )
      await previewVM.loadSharedClips()

      let window2 = makeTestWindow()
      let rootVC2 = TestShareExtensionRootViewController(viewModel: previewVM)
      window2.rootViewController = rootVC2
      window2.makeKeyAndVisible()
      rootVC2.loadViewIfNeeded()
      rootVC2.view.layoutIfNeeded()
      defer {
        window2.isHidden = true
        window2.rootViewController = nil
      }

      previewVM.presentMontagePreview()
      #expect(previewVM.isShowingMontagePreview == true)
      let previewSheet = UIViewController()
      previewSheet.modalPresentationStyle = .pageSheet
      await presentForTesting(previewSheet, from: rootVC2.hostingController)
      #expect(previewCancelCount == 0)

      // Tear down the hosted window hierarchy while the preview sheet is presented.
      window2.rootViewController = nil

      #expect(previewCancelCount == 1)
      #expect(previewVM.isShowingMontagePreview == false)
      #expect(previewEngine.cleanedAllClipIDs == [clip1.id, clip2.id])
    }
  }

  @Test("Operator-hosted ShareViewController child hierarchy ignores view-removing full-screen modals and finalizes once on host teardown")
  func operatorHostedShareRootIgnoresFullScreenModalsAndFinalizesOnTeardown() async {
    await TestWindowSceneCoordinator.withExclusiveAccess {
      let (settings, cleanup) = makeIsolatedSettings()
      defer {
        cleanup()
      }

      let clip1 = ClipItem(
        fileURL: URL(fileURLWithPath: "/tmp/MontageInput/operator-host/00_c1.mov"),
        duration: 6.0,
        naturalSize: CGSize(width: 1080, height: 1920)
      )
      let clip2 = ClipItem(
        fileURL: URL(fileURLWithPath: "/tmp/MontageInput/operator-host/01_c2.mov"),
        duration: 8.0,
        naturalSize: CGSize(width: 1080, height: 1920)
      )

      let makeTestWindow = { () -> UIWindow in
        if let windowScene = UIApplication.shared.connectedScenes
          .compactMap({ $0 as? UIWindowScene })
          .first
        {
          return UIWindow(windowScene: windowScene)
        } else {
          return UIWindow(frame: CGRect(x: 0, y: 0, width: 393, height: 852))
        }
      }

      let mountUnderOperator = {
        (window: UIWindow, shareRoot: TestShareExtensionRootViewController) -> UIViewController in
        let operatorVC = UIViewController()
        window.rootViewController = operatorVC
        window.makeKeyAndVisible()
        operatorVC.loadViewIfNeeded()

        shareRoot.view.translatesAutoresizingMaskIntoConstraints = false
        operatorVC.addChild(shareRoot)
        operatorVC.view.addSubview(shareRoot.view)
        NSLayoutConstraint.activate([
          shareRoot.view.topAnchor.constraint(equalTo: operatorVC.view.topAnchor),
          shareRoot.view.bottomAnchor.constraint(equalTo: operatorVC.view.bottomAnchor),
          shareRoot.view.leadingAnchor.constraint(equalTo: operatorVC.view.leadingAnchor),
          shareRoot.view.trailingAnchor.constraint(equalTo: operatorVC.view.trailingAnchor),
        ])
        shareRoot.didMove(toParent: operatorVC)
        operatorVC.view.layoutIfNeeded()
        return operatorVC
      }

      // 1. Hosting ShareViewController as a child of an intermediate operator root view controller
      // (matching UIKit's `_UIViewServiceViewControllerOperator` inside `_UIHostedWindow`) must
      // NOT finalize when a view-removing `.fullScreen` modal detaches the presenter hierarchy,
      // and MUST finalize once when the outer operator container tears down.
      let engine1 = MockVideoMergeEngine(initialClips: [clip1, clip2])
      var cancelCount1 = 0
      let vm1 = ShareExtensionViewModel(
        extensionItems: [NSExtensionItem()],
        settings: settings,
        engine: engine1,
        completionDismissDelayMilliseconds: 0,
        onCancel: {
          cancelCount1 += 1
        },
        onComplete: {}
      )
      await vm1.loadSharedClips()

      let window1 = makeTestWindow()
      let shareRoot1 = TestShareExtensionRootViewController(viewModel: vm1)
      let operator1 = mountUnderOperator(window1, shareRoot1)
      defer {
        window1.isHidden = true
        window1.rootViewController = nil
      }

      #expect(window1.rootViewController === operator1)
      #expect(shareRoot1.parent === operator1)

      // Present a direct `.fullScreen` modal from the child hosting controller: UIKit detaches
      // `operator1.view` (and `shareRoot1.view`) from `window1`, firing both `didMoveToWindow`
      // and `viewDidDisappear` on `shareRoot1`.
      let directFullScreen = UIViewController()
      directFullScreen.modalPresentationStyle = .fullScreen
      await presentForTesting(directFullScreen, from: shareRoot1.hostingController)
      #expect(shareRoot1.view.window == nil)
      #expect(cancelCount1 == 0)
      #expect(engine1.cleanedAllClipIDs.isEmpty == true)

      await dismissForTesting(directFullScreen)
      #expect(shareRoot1.view.window === window1)
      #expect(cancelCount1 == 0)

      // Present a `.pageSheet` preview sheet and stack a `.fullScreen` video player modal above it.
      vm1.presentMontagePreview()
      let previewSheet = UIViewController()
      previewSheet.modalPresentationStyle = .pageSheet
      await presentForTesting(previewSheet, from: shareRoot1.hostingController)

      let stackedFullScreen = UIViewController()
      stackedFullScreen.modalPresentationStyle = .fullScreen
      await presentForTesting(stackedFullScreen, from: previewSheet)
      #expect(previewSheet.view.window == nil)
      #expect(stackedFullScreen.view.window === window1)
      #expect(cancelCount1 == 0)
      #expect(engine1.cleanedAllClipIDs.isEmpty == true)

      await dismissForTesting(stackedFullScreen)
      #expect(cancelCount1 == 0)

      // Now tear down the outer `_UIHostedWindow` hierarchy while `previewSheet` is still open.
      window1.rootViewController = nil

      #expect(cancelCount1 == 1)
      #expect(vm1.isShowingMontagePreview == false)
      #expect(engine1.cleanedAllClipIDs == [clip1.id, clip2.id])

      // 2. Operator removing the child ShareViewController directly (even while a `.fullScreen`
      // modal has already detached the root view from the window) also finalizes once.
      let engine2 = MockVideoMergeEngine(initialClips: [clip1, clip2])
      var cancelCount2 = 0
      let vm2 = ShareExtensionViewModel(
        extensionItems: [NSExtensionItem()],
        settings: settings,
        engine: engine2,
        completionDismissDelayMilliseconds: 0,
        onCancel: {
          cancelCount2 += 1
        },
        onComplete: {}
      )
      await vm2.loadSharedClips()

      let window2 = makeTestWindow()
      let shareRoot2 = TestShareExtensionRootViewController(viewModel: vm2)
      _ = mountUnderOperator(window2, shareRoot2)
      defer {
        window2.isHidden = true
        window2.rootViewController = nil
      }

      let coveringFullScreen = UIViewController()
      coveringFullScreen.modalPresentationStyle = .fullScreen
      await presentForTesting(coveringFullScreen, from: shareRoot2.hostingController)
      #expect(cancelCount2 == 0)

      shareRoot2.willMove(toParent: nil)
      shareRoot2.view.removeFromSuperview()
      shareRoot2.removeFromParent()

      #expect(cancelCount2 == 1)
      #expect(engine2.cleanedAllClipIDs == [clip1.id, clip2.id])

      // 3. XPC remote operator appearance disappearance over an open `.pageSheet` picker also
      // finalizes once when ShareViewController is hosted as an operator child.
      let engine3 = MockVideoMergeEngine(initialClips: [clip1, clip2])
      var cancelCount3 = 0
      let vm3 = ShareExtensionViewModel(
        extensionItems: [NSExtensionItem()],
        settings: settings,
        engine: engine3,
        completionDismissDelayMilliseconds: 0,
        onCancel: {
          cancelCount3 += 1
        },
        onComplete: {}
      )
      await vm3.loadSharedClips()

      let window3 = makeTestWindow()
      let shareRoot3 = TestShareExtensionRootViewController(viewModel: vm3)
      let operator3 = mountUnderOperator(window3, shareRoot3)
      defer {
        window3.isHidden = true
        window3.rootViewController = nil
      }

      vm3.presentVideoPicker()
      let pickerSheet = UIViewController()
      pickerSheet.modalPresentationStyle = .pageSheet
      await presentForTesting(pickerSheet, from: shareRoot3.hostingController)
      #expect(cancelCount3 == 0)

      operator3.beginAppearanceTransition(false, animated: false)
      operator3.endAppearanceTransition()

      #expect(cancelCount3 == 1)
      #expect(vm3.isShowingVideoPicker == false)
      #expect(engine3.cleanedAllClipIDs == [clip1.id, clip2.id])
    }
  }

  @Test("Completed merges increment shared rating counter while failed merges do not")
  func completedMergesIncrementRatingCounter() async {
    let (settings, cleanup) = makeIsolatedSettings()
    defer {
      cleanup()
    }

    let clip1 = makeClip(name: "rate_clip1", duration: 5.0)
    let clip2 = makeClip(name: "rate_clip2", duration: 6.0)

    let failingEngine = MockVideoMergeEngine(
      initialClips: [clip1, clip2],
      mergeError: VideoMergeError.exportFailed("disk full")
    )
    let failingViewModel = ShareExtensionViewModel(
      extensionItems: [NSExtensionItem()],
      settings: settings,
      engine: failingEngine,
      completionDismissDelayMilliseconds: 0,
      onCancel: {},
      onComplete: {}
    )
    await failingViewModel.loadSharedClips()
    await failingViewModel.startMerge()?.value

    #expect(settings.completedMergeCount == 0)
    #expect(settings.shouldShowRatingPrompt == false)

    for expectedCount in 1...3 {
      let engine = MockVideoMergeEngine(initialClips: [clip1, clip2])
      let viewModel = ShareExtensionViewModel(
        extensionItems: [NSExtensionItem()],
        settings: settings,
        engine: engine,
        completionDismissDelayMilliseconds: 0,
        onCancel: {},
        onComplete: {}
      )
      await viewModel.loadSharedClips()
      await viewModel.startMerge()?.value

      #expect(settings.completedMergeCount == expectedCount)
      if expectedCount < AppSettings.requiredMergesForRatingPrompt {
        #expect(settings.shouldShowRatingPrompt == false)
      } else {
        #expect(settings.shouldShowRatingPrompt == true)
      }
    }
  }
}

@MainActor
private final class TestShareExtensionRootViewController: UIViewController {
  let viewModel: ShareExtensionViewModel
  let hostingController = UIViewController()

  init(viewModel: ShareExtensionViewModel) {
    self.viewModel = viewModel
    super.init(nibName: nil, bundle: nil)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  override func loadView() {
    let containerView = ShareExtensionRootContainerView()
    containerView.onDetachedFromWindow = { [weak self] in
      guard let self else {
        return
      }

      if ShareExtensionContainerDismissalDetector.shouldFinalizeOnRootDisappear(for: self) {
        self.viewModel.handleHostDismissal()
      }
    }
    view = containerView
  }

  override func viewDidLoad() {
    super.viewDidLoad()
    hostingController.view.translatesAutoresizingMaskIntoConstraints = false
    addChild(hostingController)
    view.addSubview(hostingController.view)
    NSLayoutConstraint.activate([
      hostingController.view.topAnchor.constraint(equalTo: view.topAnchor),
      hostingController.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
      hostingController.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
      hostingController.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
    ])
    hostingController.didMove(toParent: self)
  }

  override func didMove(toParent parent: UIViewController?) {
    super.didMove(toParent: parent)

    if parent == nil {
      viewModel.handleHostDismissal()
    }
  }

  override func viewDidDisappear(_ animated: Bool) {
    super.viewDidDisappear(animated)

    if ShareExtensionContainerDismissalDetector.shouldFinalizeOnRootDisappear(for: self) {
      viewModel.handleHostDismissal()
    }
  }
}

// MARK: - Scoped Reconfigure Diffing Tests

@Suite("ClipListSnapshotState")
@MainActor
struct ClipListSnapshotStateTests {

  private func makeClip(
    name: String,
    duration: TimeInterval,
    size: CGSize
  ) -> ClipItem {
    ClipItem(
      fileURL: URL(fileURLWithPath: "/tmp/\(name).mov"),
      duration: duration,
      naturalSize: size
    )
  }

  @Test("Scoped reconfigure only refreshes rows whose display state actually changed")
  func scopedReconfigureDiffsOnlyChangedRows() {
    let portrait1 = makeClip(name: "p1", duration: 6.0, size: CGSize(width: 1080, height: 1920))
    let portrait2 = makeClip(name: "p2", duration: 6.0, size: CGSize(width: 1080, height: 1920))
    let portrait3 = makeClip(name: "p3", duration: 6.0, size: CGSize(width: 1080, height: 1920))

    var clipState = ShareClipListState()
    clipState.load([portrait1, portrait2, portrait3])
    let config = MergeConfiguration()

    let initialState = ClipListSnapshotState(
      clipState: clipState,
      configuration: config,
      errorMessage: "Initial error",
      isInteractionDisabled: false,
      isAddingClips: false,
      canAddMoreClips: true
    )

    // First application with nil previousState reconfigures surviving items.
    let initialSurviving = Set(initialState.rowIdentifiers)
    #expect(
      initialState.reconfiguredRows(comparedTo: nil, previousRowIDs: initialSurviving)
        == initialState.rowIdentifiers
    )

    // Identical state reconfigures nothing.
    #expect(
      initialState.reconfiguredRows(comparedTo: initialState, previousRowIDs: initialSurviving)
        .isEmpty
    )

    // Changing only errorMessage reconfigures ONLY `.error`, touching zero clip rows.
    let updatedErrorState = ClipListSnapshotState(
      clipState: clipState,
      configuration: config,
      errorMessage: "Updated error",
      isInteractionDisabled: false,
      isAddingClips: false,
      canAddMoreClips: true
    )
    #expect(
      updatedErrorState.reconfiguredRows(
        comparedTo: initialState,
        previousRowIDs: Set(initialState.rowIdentifiers)
      ) == [.error]
    )

    // Removing the trailing clip leaves surviving clips at identical indices & badges -> zero reconfigured.
    _ = clipState.removeClip(withID: portrait3.id)
    let afterTrailingRemoval = ClipListSnapshotState(
      clipState: clipState,
      configuration: config,
      errorMessage: "Updated error",
      isInteractionDisabled: false,
      isAddingClips: false,
      canAddMoreClips: true
    )
    #expect(
      afterTrailingRemoval.reconfiguredRows(
        comparedTo: updatedErrorState,
        previousRowIDs: Set(updatedErrorState.rowIdentifiers)
      ).isEmpty
    )
  }

  @Test("Reordering and banner state toggles reconfigure only affected clips and banners")
  func reorderAndBannerStateReconfigureScope() {
    let portrait = makeClip(name: "p1", duration: 10.0, size: CGSize(width: 1080, height: 1920))
    let landscape = makeClip(name: "l1", duration: 10.0, size: CGSize(width: 1920, height: 1080))
    let untouched = makeClip(name: "p2", duration: 5.0, size: CGSize(width: 1080, height: 1920))

    var clipState = ShareClipListState()
    clipState.load([portrait, landscape, untouched])
    let autoTrimConfig = MergeConfiguration(
      autoTrimEnabled: true,
      autoTrimInterval: .fifteenSeconds
    )

    let beforeReorder = ClipListSnapshotState(
      clipState: clipState,
      configuration: autoTrimConfig,
      errorMessage: nil,
      isInteractionDisabled: false,
      isAddingClips: false,
      canAddMoreClips: true
    )

    // Toggle isAddingClips -> warning banners have no inline action pills, so neither static
    // warning banners nor clip rows need reconfiguring while the section header updates separately.
    let whileAdding = ClipListSnapshotState(
      clipState: clipState,
      configuration: autoTrimConfig,
      errorMessage: nil,
      isInteractionDisabled: false,
      isAddingClips: true,
      canAddMoreClips: true
    )
    let addingChanged = whileAdding.reconfiguredRows(
      comparedTo: beforeReorder,
      previousRowIDs: Set(beforeReorder.rowIdentifiers)
    )
    #expect(addingChanged.isEmpty)

    // On a single-clip minimum-count notice, toggling isAddingClips reconfigures ONLY `.error`.
    var singleClipState = ShareClipListState()
    singleClipState.load([portrait])
    let singleNotice = singleClipState.noticeMessage(for: MergeConfiguration())
    let singleIdle = ClipListSnapshotState(
      clipState: singleClipState,
      configuration: MergeConfiguration(),
      errorMessage: singleNotice,
      isInteractionDisabled: false,
      isAddingClips: false,
      canAddMoreClips: true
    )
    let singleAdding = ClipListSnapshotState(
      clipState: singleClipState,
      configuration: MergeConfiguration(),
      errorMessage: singleNotice,
      isInteractionDisabled: false,
      isAddingClips: true,
      canAddMoreClips: true
    )
    #expect(
      singleAdding.reconfiguredRows(
        comparedTo: singleIdle,
        previousRowIDs: Set(singleIdle.rowIdentifiers)
      ) == [.error]
    )

    // Swap first two clips -> portrait & landscape swap orderIndex and orientation reference/mismatch,
    // and untouched changes orientation mismatch status because reference flipped to landscape.
    clipState.reorder(to: [landscape.id, portrait.id, untouched.id])
    let afterReorder = ClipListSnapshotState(
      clipState: clipState,
      configuration: autoTrimConfig,
      errorMessage: nil,
      isInteractionDisabled: false,
      isAddingClips: false,
      canAddMoreClips: true
    )
    let reorderChanged = afterReorder.reconfiguredRows(
      comparedTo: beforeReorder,
      previousRowIDs: Set(beforeReorder.rowIdentifiers)
    )
    #expect(reorderChanged.contains(.clip(landscape.id)))
    #expect(reorderChanged.contains(.clip(portrait.id)))
    #expect(reorderChanged.contains(.clip(untouched.id)))

    // Unknown clip ID returns nil display state.
    #expect(afterReorder.clipDisplayState(for: UUID()) == nil)
  }

  @Test("Light tail trims surface neutral row badges and reconfigure cleanly on reorder or override")
  func lightTailTrimRowBadgesAndScopedReconfigure() throws {
    let firstClip = makeClip(name: "p1", duration: 20.0, size: CGSize(width: 1080, height: 1920))
    let lastClip = makeClip(name: "p2", duration: 14.0, size: CGSize(width: 1080, height: 1920))

    var clipState = ShareClipListState()
    clipState.load([firstClip, lastClip])
    let trim30 = MergeConfiguration(
      autoTrimEnabled: true,
      autoTrimInterval: .thirtySeconds
    )

    let initial = ClipListSnapshotState(
      clipState: clipState,
      configuration: trim30,
      errorMessage: nil,
      isInteractionDisabled: false,
      isAddingClips: false,
      canAddMoreClips: true
    )

    // 34s -> 30s cuts 4s (29% <= 50%): no warning banner, neutral badge on lastClip only.
    #expect(initial.warningBanners.isEmpty)
    let firstDisplay = try #require(initial.clipDisplayState(for: firstClip.id))
    #expect(firstDisplay.configuration.trimImpact == nil)
    #expect(firstDisplay.configuration.hasWarningHighlight == false)

    let lastDisplay = try #require(initial.clipDisplayState(for: lastClip.id))
    #expect(lastDisplay.configuration.trimImpact?.rowBadgeText == "0:04 trimmed")
    #expect(lastDisplay.configuration.hasWarningHighlight == false)

    // Skipping Auto-Trim for the merge reconfigures only the trimmed last clip (clearing its badge).
    let skipped = ClipListSnapshotState(
      clipState: clipState,
      configuration: trim30.withAutoTrimEnabled(false),
      errorMessage: nil,
      isInteractionDisabled: false,
      isAddingClips: false,
      canAddMoreClips: true
    )
    let skippedChanged = skipped.reconfiguredRows(
      comparedTo: initial,
      previousRowIDs: Set(initial.rowIdentifiers)
    )
    #expect(skippedChanged == [.clip(lastClip.id)])
    #expect(skipped.clipDisplayState(for: lastClip.id)?.configuration.trimImpact == nil)

    // Reordering moves the "0:04 trimmed" badge to the new last clip (firstClip).
    clipState.reorder(to: [lastClip.id, firstClip.id])
    let reordered = ClipListSnapshotState(
      clipState: clipState,
      configuration: trim30,
      errorMessage: nil,
      isInteractionDisabled: false,
      isAddingClips: false,
      canAddMoreClips: true
    )
    #expect(reordered.clipDisplayState(for: lastClip.id)?.configuration.trimImpact == nil)
    #expect(
      reordered.clipDisplayState(for: firstClip.id)?.configuration.trimImpact?.rowBadgeText
        == "0:04 trimmed"
    )

    // Toggling mute on a single row reconfigures only that muted row.
    _ = clipState.toggleMute(forClipWithID: lastClip.id)
    let afterMute = ClipListSnapshotState(
      clipState: clipState,
      configuration: trim30,
      errorMessage: nil,
      isInteractionDisabled: false,
      isAddingClips: false,
      canAddMoreClips: true
    )
    let muteChanged = afterMute.reconfiguredRows(
      comparedTo: reordered,
      previousRowIDs: Set(reordered.rowIdentifiers)
    )
    #expect(muteChanged == [.clip(lastClip.id)])

    // Updating a clip's Slo-Mo duration in place marks ClipListSnapshotState unequal and
    // reconfigures that clip row even when clip IDs and interaction flags stay unchanged.
    let stretchedLast = lastClip.updatingScaledSegments([
      TimeScaledSegment(
        sourceRange: CMTimeRange(
          start: .zero,
          duration: CMTime(seconds: 14.0, preferredTimescale: 600)
        ),
        targetDuration: CMTime(seconds: 22.0, preferredTimescale: 600)
      ),
    ])
    clipState.updateResolvedClips([stretchedLast])
    let afterSloMoUpdate = ClipListSnapshotState(
      clipState: clipState,
      configuration: trim30.withAutoTrimEnabled(false),
      errorMessage: nil,
      isInteractionDisabled: false,
      isAddingClips: false,
      canAddMoreClips: true
    )
    let preSloMoUntrimmed = ClipListSnapshotState(
      clipState: ShareClipListState(clips: [lastClip.withMuted(true), firstClip]),
      configuration: trim30.withAutoTrimEnabled(false),
      errorMessage: nil,
      isInteractionDisabled: false,
      isAddingClips: false,
      canAddMoreClips: true
    )
    #expect(afterSloMoUpdate != preSloMoUntrimmed)
    #expect(
      afterSloMoUpdate.reconfiguredRows(
        comparedTo: preSloMoUntrimmed,
        previousRowIDs: Set(preSloMoUntrimmed.rowIdentifiers)
      ) == [.clip(lastClip.id)]
    )
  }

  @Test("presentClipTrim, applyManualTrim, and resetManualTrim update state, lock interaction, and survive PhotoKit resolution")
  @MainActor
  func manualTrimViewModelLifecycle() async {
    let suiteName = "com.sareshwala.faraaz.montage.tests.manual-trim-vm.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suiteName)!
    defaults.removePersistentDomain(forName: suiteName)
    defer {
      defaults.removePersistentDomain(forName: suiteName)
    }

    let settings = AppSettings(defaults: defaults)
    settings.autoTrimEnabled = false
    let clip = ClipItem(
      fileURL: URL(fileURLWithPath: "/tmp/single_vm_trim.mov"),
      duration: 6.0,
      naturalSize: CGSize(width: 1080, height: 1920)
    )
    let engine = MockVideoMergeEngine(initialClips: [clip])
    let viewModel = ShareExtensionViewModel(
      extensionItems: [NSExtensionItem()],
      settings: settings,
      engine: engine,
      completionDismissDelayMilliseconds: 0,
      onCancel: {},
      onComplete: {}
    )

    await viewModel.loadSharedClips()
    #expect(viewModel.canSave == false)

    viewModel.presentClipTrim(forClipWithID: clip.id)
    #expect(viewModel.trimmingClip?.id == clip.id)
    #expect(viewModel.isInteractionDisabled == true)

    let trimRange = ClipTrimRange(start: 1.5, end: 4.5)
    viewModel.applyManualTrim(trimRange, forClipWithID: clip.id)
    #expect(viewModel.trimmingClip == nil)
    #expect(viewModel.isInteractionDisabled == false)
    #expect(viewModel.clipState.clips[0].manualTrimRange == trimRange)
    #expect(abs(viewModel.estimatedOutputDuration - 3.0) < 0.01)
    #expect(viewModel.canSave == true)

    // PhotoKit metadata refresh without manualTrimRange must preserve the user's trim.
    let resolvedClip = clip.updatingPhotoAsset(
      localIdentifier: "PH-TRIM-1",
      creationDate: Date(timeIntervalSince1970: 1_750_000_000),
      location: nil
    )
    viewModel.clipState.updateResolvedClips([resolvedClip])
    #expect(viewModel.clipState.clips[0].manualTrimRange == trimRange)
    #expect(viewModel.clipState.clips[0].assetLocalIdentifier == "PH-TRIM-1")

    viewModel.resetManualTrim(forClipWithID: clip.id)
    #expect(viewModel.clipState.clips[0].isManuallyTrimmed == false)
    #expect(viewModel.canSave == false)
  }

  @Test("Picker accepts videos, Live Photos, and images unconditionally and single static photo shows add-more notice")
  func livePhotosAndStaticPhotosAvailableWithoutGating() async {
    #expect(
      VideoLibraryPickerView.makePickerFilter() == .any(of: [.videos, .livePhotos, .images])
    )

    // Single static photo shows clean notice without trim instructions.
    let singlePhoto = ClipItem(
      fileURL: URL(fileURLWithPath: "/tmp/single_photo.mov"),
      duration: ClipItem.defaultStaticPhotoDuration,
      naturalSize: CGSize(width: 1080, height: 1440),
      isStaticPhoto: true,
      kenBurnsAnchor: .center
    )
    let singlePhotoState = ShareClipListState(clips: [singlePhoto])
    let singlePhotoNotice = singlePhotoState.noticeMessage(for: MergeConfiguration())
    #expect(singlePhotoNotice?.contains("Select at least 2 items to merge") == true)
    expectValidUserFacingCopy(singlePhotoNotice ?? "")
  }

  @Test("Highlight Mode shortens static photos only at 3s, caches analysis, preserves manual trim precedence, and enables single-clip trim")
  func highlightModePhotosAndManualTrimPrecedence() async {
    let suiteName = "com.sareshwala.faraaz.montage.tests.highlight.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suiteName)!
    defaults.removePersistentDomain(forName: suiteName)
    defer {
      defaults.removePersistentDomain(forName: suiteName)
    }

    let settings = AppSettings(defaults: defaults)
    let videoA = makeClip(name: "video_a", duration: 12.0, size: CGSize(width: 1080, height: 1920))
    let photo = ClipItem(
      fileURL: URL(fileURLWithPath: "/tmp/photo.mov"),
      duration: ClipItem.defaultStaticPhotoDuration,
      naturalSize: CGSize(width: 1080, height: 1440),
      isStaticPhoto: true,
      kenBurnsAnchor: .center
    )
    let peakProfile = ClipHighlightProfile(
      untrimmedDuration: 12.0,
      binScores: [
        0.1, 0.1, 0.1, 0.1, 0.1, 0.1,
        0.1, 0.1, 0.95, 0.95, 0.95, 0.95,
        0.95, 0.95, 0.95, 0.95, 0.95, 0.95,
        0.1, 0.1, 0.1, 0.1, 0.1, 0.1,
      ]
    )
    let stubAnalyzer = StubHighlightAnalyzer(profilesByClipID: [videoA.id: peakProfile])

    // 3s shortens static photo to 3.0s and picks video peak; 5s restores photo to 4.0s.
    settings.highlightMode = .off
    let engine = MockVideoMergeEngine(initialClips: [videoA, photo])
    let vm = ShareExtensionViewModel(
      extensionItems: [NSExtensionItem()],
      settings: settings,
      engine: engine,
      highlightAnalyzer: stubAnalyzer,
      completionDismissDelayMilliseconds: 0,
      onCancel: {},
      onComplete: {}
    )
    await vm.loadSharedClips()

    await vm.setHighlightModeForMerge(.threeSeconds)?.value
    #expect(vm.highlightModeForMerge == .threeSeconds)
    #expect(vm.isAnalyzingHighlights == false)
    #expect(abs(vm.clipState.clips[0].duration - 3.0) <= 0.01)
    #expect(vm.clipState.clips[0].isHighlightTrimmed == true)
    #expect(abs(vm.clipState.clips[1].duration - 3.0) <= 0.01)
    #expect(vm.clipState.clips[1].isHighlightTrimmed == false)

    // Switch to 5s: photo returns to 4.0s and video reuses cached profile without re-analyzing.
    await vm.setHighlightModeForMerge(.fiveSeconds)?.value
    #expect(abs(vm.clipState.clips[0].duration - 5.0) <= 0.01)
    #expect(abs(vm.clipState.clips[1].duration - 4.0) <= 0.01)
    #expect(stubAnalyzer.callCount(for: videoA.id) == 1)

    // Manual trim takes precedence; Reset Trim restores the active 5s highlight window.
    let manualRange = ClipTrimRange(start: 1.0, end: 3.0)
    vm.applyManualTrim(manualRange, forClipWithID: videoA.id)
    #expect(vm.clipState.clips[0].isManuallyTrimmed == true)
    #expect(vm.clipState.clips[0].isHighlightTrimmed == false)
    #expect(abs(vm.clipState.clips[0].duration - 2.0) <= 0.01)

    vm.resetManualTrim(forClipWithID: videoA.id)
    #expect(vm.clipState.clips[0].isManuallyTrimmed == false)
    #expect(vm.clipState.clips[0].isHighlightTrimmed == true)
    #expect(abs(vm.clipState.clips[0].duration - 5.0) <= 0.01)

    // Turning Highlight Mode off clears highlight trims cleanly.
    await vm.setHighlightModeForMerge(.off)?.value
    #expect(vm.clipState.clips[0].isHighlightTrimmed == false)
    #expect(abs(vm.clipState.clips[0].duration - 12.0) <= 0.01)
    #expect(abs(vm.clipState.clips[1].duration - 4.0) <= 0.01)

    // Single highlight-trimmed video enables Trim and Save even with Auto-Trim off.
    vm.removeClip(withID: photo.id)
    await vm.setHighlightModeForMerge(.fiveSeconds)?.value
    #expect(vm.canSave == true)
    #expect(vm.clipState.actionButtonTitle(for: vm.configuration) == "Trim and Save")
  }

  @Test("Highlight Mode scales source window by playback speed without re-analyzing and supports single-clip speed save")
  func highlightModeWithPlaybackSpeedAndSingleClipSave() async {
    let suiteName = "com.sareshwala.faraaz.montage.tests.speed-highlight.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suiteName)!
    defaults.removePersistentDomain(forName: suiteName)
    defer {
      defaults.removePersistentDomain(forName: suiteName)
    }

    let settings = AppSettings(defaults: defaults)
    settings.autoTrimEnabled = false
    settings.highlightMode = .off

    let clip = makeClip(name: "long_action", duration: 20.0, size: CGSize(width: 1080, height: 1920))
    var scores = Array(repeating: 0.1, count: 40)
    for index in 10..<30 {
      scores[index] = 0.95
    }

    let profile = ClipHighlightProfile(untrimmedDuration: 20.0, binScores: scores)
    let stubAnalyzer = StubHighlightAnalyzer(profilesByClipID: [clip.id: profile])
    let engine = MockVideoMergeEngine(initialClips: [clip])
    var completedCount = 0
    let vm = ShareExtensionViewModel(
      extensionItems: [NSExtensionItem()],
      settings: settings,
      engine: engine,
      highlightAnalyzer: stubAnalyzer,
      completionDismissDelayMilliseconds: 0,
      onCancel: {},
      onComplete: {
        completedCount += 1
      }
    )
    await vm.loadSharedClips()

    // Enabling 5s Highlight Mode analyzes once and picks a 5s source window (5s output at 1x).
    await vm.setHighlightModeForMerge(.fiveSeconds)?.value
    #expect(stubAnalyzer.callCount(for: clip.id) == 1)
    let range1x = vm.clipState.clips[0].highlightTrimRange
    #expect(abs((range1x?.duration ?? 0) - 5.0) <= 0.01)
    #expect(abs(vm.clipState.clips[0].duration - 5.0) <= 0.01)

    // Speeding up to 2x picks a 10s source window (5s output) from cache with zero re-analysis.
    vm.setClipPlaybackSpeed(forClipWithID: clip.id, speed: .double)
    #expect(stubAnalyzer.callCount(for: clip.id) == 1)
    let range2x = vm.clipState.clips[0].highlightTrimRange
    #expect(abs((range2x?.duration ?? 0) - 10.0) <= 0.01)
    #expect(abs(vm.clipState.clips[0].duration - 5.0) <= 0.01)

    // Changing only speed through applyClipTrimEdit preserves Highlight Mode and updates to 1.5x.
    vm.applyClipTrimEdit(trimRange: nil, playbackSpeed: .onePointFive, forClipWithID: clip.id)
    #expect(vm.clipState.clips[0].isManuallyTrimmed == false)
    #expect(vm.clipState.clips[0].playbackSpeed == .onePointFive)
    let range15x = vm.clipState.clips[0].highlightTrimRange
    #expect(abs((range15x?.duration ?? 0) - 7.5) <= 0.01)
    #expect(abs(vm.clipState.clips[0].duration - 5.0) <= 0.01)
    #expect(stubAnalyzer.callCount(for: clip.id) == 1)

    // Turning Highlight Mode off leaves a single sped-up clip eligible for Save Video.
    await vm.setHighlightModeForMerge(.off)?.value
    #expect(vm.clipState.clips[0].isHighlightTrimmed == false)
    #expect(vm.canSave == true)
    #expect(vm.clipState.actionButtonTitle(for: vm.configuration) == "Save Video")

    await vm.startMerge()?.value
    #expect(completedCount == 1)
  }

  @Test("Resetting manual trim at non-1x playback speed recomputes speed-scaled Highlight Mode windows and ClipTrimView supports full-span Highlight overrides and consistent Reset Trim")
  func resetManualTrimRecomputesSpeedScaledHighlightAndClipTrimViewFullSpanOverride() async {
    let suiteName = "com.sareshwala.faraaz.montage.tests.reset-highlight.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suiteName)!
    defaults.removePersistentDomain(forName: suiteName)
    defer {
      defaults.removePersistentDomain(forName: suiteName)
    }

    let settings = AppSettings(defaults: defaults)
    settings.autoTrimEnabled = false
    settings.highlightMode = .fiveSeconds

    // Clip A (20.0s): at 1x gets a 5.0s highlight window; at 2x needs a 10.0s highlight window.
    // Clip B (9.0s): at 1x gets a 5.0s highlight window; at 2x (9.0s <= 10.0s) needs NO highlight
    // trim (full 9.0s -> 4.5s output).
    let longClip = makeClip(name: "long_20s", duration: 20.0, size: CGSize(width: 1080, height: 1920))
    let mediumClip = makeClip(name: "med_9s", duration: 9.0, size: CGSize(width: 1080, height: 1920))

    var longScores = Array(repeating: 0.15, count: 40)
    for index in 12..<32 {
      longScores[index] = 0.95
    }

    var mediumScores = Array(repeating: 0.15, count: 18)
    for index in 4..<14 {
      mediumScores[index] = 0.95
    }

    let stubAnalyzer = StubHighlightAnalyzer(
      profilesByClipID: [
        longClip.id: ClipHighlightProfile(untrimmedDuration: 20.0, binScores: longScores),
        mediumClip.id: ClipHighlightProfile(untrimmedDuration: 9.0, binScores: mediumScores),
      ]
    )
    let vm = ShareExtensionViewModel(
      extensionItems: [NSExtensionItem()],
      settings: settings,
      engine: MockVideoMergeEngine(initialClips: [longClip, mediumClip]),
      highlightAnalyzer: stubAnalyzer,
      completionDismissDelayMilliseconds: 0,
      onCancel: {},
      onComplete: {}
    )
    await vm.loadSharedClips()
    for _ in 0..<40 {
      if !vm.isAnalyzingHighlights {
        break
      }

      try? await Task.sleep(for: .milliseconds(10))
    }

    // Both clips initially carry 5.0s 1x highlight windows.
    #expect(abs((vm.clipState.clips[0].highlightTrimRange?.duration ?? 0) - 5.0) <= 0.01)
    #expect(abs((vm.clipState.clips[1].highlightTrimRange?.duration ?? 0) - 5.0) <= 0.01)

    // 1. Apply manual trim AND 2x speed simultaneously via applyClipTrimEdit on both clips
    // (leaving the underlying 1x highlightTrimRange stale until manual trim is reset).
    vm.applyClipTrimEdit(
      trimRange: ClipTrimRange(start: 1.0, end: 5.0),
      playbackSpeed: .double,
      forClipWithID: longClip.id
    )
    vm.applyClipTrimEdit(
      trimRange: ClipTrimRange(start: 1.0, end: 5.0),
      playbackSpeed: .double,
      forClipWithID: mediumClip.id
    )
    #expect(vm.clipState.clips[0].isManuallyTrimmed == true)
    #expect(vm.clipState.clips[1].isManuallyTrimmed == true)

    // Resetting manual trim via context menu resetManualTrim on longClip (20s at 2x) recomputes
    // the 10.0s 2x Highlight window (5.0s output, NOT stale 2.5s output!).
    vm.resetManualTrim(forClipWithID: longClip.id)
    #expect(vm.clipState.clips[0].isManuallyTrimmed == false)
    #expect(vm.clipState.clips[0].isHighlightTrimmed == true)
    #expect(abs((vm.clipState.clips[0].highlightTrimRange?.duration ?? 0) - 10.0) <= 0.01)
    #expect(abs(vm.clipState.clips[0].duration - 5.0) <= 0.01)

    // Resetting manual trim via applyClipTrimEdit(trimRange: nil, playbackSpeed: .double) on
    // mediumClip (9s at 2x) clears the stale 1x highlightTrimRange completely (4.5s output).
    vm.applyClipTrimEdit(
      trimRange: nil,
      playbackSpeed: .double,
      forClipWithID: mediumClip.id
    )
    #expect(vm.clipState.clips[1].isManuallyTrimmed == false)
    #expect(vm.clipState.clips[1].highlightTrimRange == nil)
    #expect(abs(vm.clipState.clips[1].duration - 4.5) <= 0.01)

    // 2. ClipTrimViewModel on a Highlight-only clip (manualTrimRange == nil, highlightTrimRange != nil):
    // - Hides Reset Trim initially (hasActiveTrim == false, matching row context menu).
    // - Dragging handles out to full span (0...untrimmedDuration) shows Reset Trim and persists an
    //   explicit full-span manualTrimRange overriding Highlight Mode!
    // - Re-opening ClipTrimViewModel on that full-span manual override shows Reset Trim, and
    //   tapping Reset Trim snaps handles back to the automatic speed-appropriate Highlight window
    //   and clears manualTrimRange back to nil!
    vm.setClipPlaybackSpeed(forClipWithID: longClip.id, speed: .normal)
    let highlightOnlyLong = vm.clipState.clips[0]
    #expect(highlightOnlyLong.isManuallyTrimmed == false)
    #expect(highlightOnlyLong.isHighlightTrimmed == true)

    let highlightTrimVM = ClipTrimViewModel(
      clip: highlightOnlyLong,
      automaticTrimProvider: { speed in
        return vm.automaticHighlightTrimRange(for: highlightOnlyLong, playbackSpeed: speed)
      }
    )
    #expect(highlightTrimVM.hasActiveTrim == false)
    #expect(highlightTrimVM.resolvedManualTrimRange == nil)

    // Expand handles to full 0...20.0s span to override Highlight Mode for this clip.
    highlightTrimVM.updateStart(0)
    highlightTrimVM.updateEnd(20.0)
    #expect(highlightTrimVM.hasActiveTrim == true)
    let fullSpanOverride = highlightTrimVM.resolvedManualTrimRange
    #expect(fullSpanOverride == ClipTrimRange(start: 0, end: 20.0))

    vm.applyClipTrimEdit(
      trimRange: fullSpanOverride,
      playbackSpeed: highlightTrimVM.playbackSpeed,
      forClipWithID: longClip.id
    )
    #expect(vm.clipState.clips[0].hasManualTrimOverride == true)
    #expect(vm.clipState.clips[0].isManuallyTrimmed == false)
    #expect(vm.clipState.clips[0].hasActiveTrimRange == false)
    #expect(vm.clipState.clips[0].activeTrimRange == nil)
    #expect(vm.clipState.clips[0].isHighlightTrimmed == false)
    #expect(abs(vm.clipState.clips[0].duration - 20.0) <= 0.01)
    #expect(vm.clipState.clips[0].formattedManualTrimBadge == nil)
    highlightTrimVM.stopAndReleasePlayer()

    // Re-open ClipTrimViewModel on the full-span manually overridden clip, switch to 2x, and tap
    // Reset Trim: Reset Trim is initially visible, snaps handles to the 10.0s 2x Highlight window,
    // hides Reset Trim, and applying Done restores automatic 2x Highlight Mode!
    let overriddenLong = vm.clipState.clips[0]
    let reopenTrimVM = ClipTrimViewModel(
      clip: overriddenLong,
      automaticTrimProvider: { speed in
        return vm.automaticHighlightTrimRange(for: overriddenLong, playbackSpeed: speed)
      }
    )
    #expect(reopenTrimVM.hasActiveTrim == true)
    #expect(abs(reopenTrimVM.startSeconds - 0) <= 0.001)
    #expect(abs(reopenTrimVM.endSeconds - 20.0) <= 0.001)
    reopenTrimVM.setPlaybackSpeed(.double)
    reopenTrimVM.resetTrim()
    #expect(reopenTrimVM.hasActiveTrim == false)
    #expect(reopenTrimVM.resolvedManualTrimRange == nil)
    #expect(abs((reopenTrimVM.endSeconds - reopenTrimVM.startSeconds) - 10.0) <= 0.01)

    vm.applyClipTrimEdit(
      trimRange: reopenTrimVM.resolvedManualTrimRange,
      playbackSpeed: reopenTrimVM.playbackSpeed,
      forClipWithID: longClip.id
    )
    #expect(vm.clipState.clips[0].hasManualTrimOverride == false)
    #expect(vm.clipState.clips[0].isManuallyTrimmed == false)
    #expect(vm.clipState.clips[0].isHighlightTrimmed == true)
    #expect(abs((vm.clipState.clips[0].highlightTrimRange?.duration ?? 0) - 10.0) <= 0.01)
    #expect(abs(vm.clipState.clips[0].duration - 5.0) <= 0.01)
    reopenTrimVM.stopAndReleasePlayer()
  }

  @Test("Full-span Highlight override is not treated as an active media cut on single 1x or sped-up clips, keeps Reset Trim in context menu, and clears when Highlight Mode turns Off")
  func fullSpanHighlightOverrideBlocksNoOpSingleClipSavePreservesSpeedOnlyLabelsAndClearsOnHighlightOff()
    async throws
  {
    let suiteName = "com.sareshwala.faraaz.montage.tests.fullspan-single.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suiteName)!
    defaults.removePersistentDomain(forName: suiteName)
    defer {
      defaults.removePersistentDomain(forName: suiteName)
    }

    let settings = AppSettings(defaults: defaults)
    settings.autoTrimEnabled = false
    settings.highlightMode = .fiveSeconds
    settings.deleteSourceClipsAfterMerge = true

    let singleClip = ClipItem(
      fileURL: URL(fileURLWithPath: "/tmp/MontageInput/session/single_fullspan.mov"),
      assetLocalIdentifier: "PH-SINGLE-FULLSPAN",
      hasResolvedPhotoAsset: false,
      duration: 12.0,
      naturalSize: CGSize(width: 1080, height: 1920),
      nominalFrameRate: 240
    )
    var scores = Array(repeating: 0.15, count: 24)
    for index in 6..<16 {
      scores[index] = 0.95
    }

    let stubAnalyzer = StubHighlightAnalyzer(
      profilesByClipID: [
        singleClip.id: ClipHighlightProfile(untrimmedDuration: 12.0, binScores: scores),
      ]
    )
    let mockEngine = MockVideoMergeEngine(
      initialClips: [singleClip],
      initialPhotoAuthorizationStatus: .notDetermined
    )
    let vm = ShareExtensionViewModel(
      extensionItems: [NSExtensionItem()],
      settings: settings,
      engine: mockEngine,
      highlightAnalyzer: stubAnalyzer,
      completionDismissDelayMilliseconds: 0,
      onCancel: {},
      onComplete: {}
    )
    await vm.loadSharedClips()
    for _ in 0..<40 {
      if !vm.isAnalyzingHighlights {
        break
      }

      try? await Task.sleep(for: .milliseconds(10))
    }

    // Initially governed by 5.0s Highlight Mode -> Trim and Save enabled.
    #expect(vm.clipState.clips[0].isHighlightTrimmed == true)
    #expect(vm.clipState.clips[0].hasActiveTrimRange == true)
    #expect(vm.canSave == true)
    #expect(vm.clipState.actionButtonTitle(for: vm.configuration) == "Trim and Save")

    // 1. Expand Trim Clip handles to full 0...12.0s at 1x speed:
    // No frames are cut, so Trim and Save disables, single-clip notice appears, no scissors or
    // highlight badge appears on the row, and startMerge() / canProcess(clips:) reject the no-op!
    let trimVM = ClipTrimViewModel(
      clip: vm.clipState.clips[0],
      automaticTrimProvider: { speed in
        return vm.automaticHighlightTrimRange(for: singleClip, playbackSpeed: speed)
      }
    )
    trimVM.updateStart(0)
    trimVM.updateEnd(12.0)
    #expect(trimVM.hasActiveTrim == true)
    vm.applyClipTrimEdit(
      trimRange: trimVM.resolvedManualTrimRange,
      playbackSpeed: .normal,
      forClipWithID: singleClip.id
    )
    trimVM.stopAndReleasePlayer()

    let overridden1x = vm.clipState.clips[0]
    #expect(overridden1x.hasManualTrimOverride == true)
    #expect(overridden1x.isManuallyTrimmed == false)
    #expect(overridden1x.isHighlightTrimmed == false)
    #expect(overridden1x.hasActiveTrimRange == false)
    #expect(overridden1x.activeTrimRange == nil)
    #expect(overridden1x.subClipTrimmedDuration == 0)
    #expect(overridden1x.formattedManualTrimBadge == nil)
    #expect(vm.configuration.canProcess(clips: [overridden1x]) == false)
    #expect(vm.canSave == false)
    #expect(vm.startMerge() == nil)
    #expect(settings.completedMergeCount == 0)
    #expect(await mockEngine.deletedSourceAssetIdentifiers.isEmpty == true)

    let singleNotice = try #require(vm.displayedErrorMessage)
    #expect(singleNotice.contains("Select at least 2 videos to merge"))
    expectValidUserFacingCopy(singleNotice)

    let snapshot1x = ClipListSnapshotState(
      clipState: vm.clipState,
      configuration: vm.configuration,
      analyzingHighlightClipIDs: vm.analyzingHighlightClipIDs,
      errorMessage: vm.displayedErrorMessage,
      isInteractionDisabled: vm.isInteractionDisabled,
      isAddingClips: vm.isAddingClips,
      canAddMoreClips: vm.canAddMoreClips
    )
    let rowConfig1x = try #require(snapshot1x.clipDisplayState(for: singleClip.id)?.configuration)
    #expect(rowConfig1x.highlightBadgeText == nil)
    #expect(rowConfig1x.clip.formattedManualTrimBadge == nil)

    // Verify ClipListCollectionViewController context menu still exposes Reset Trim.
    let listController = ClipListCollectionViewController()
    listController.loadViewIfNeeded()
    let menuWithOverride = listController.makeContextMenu(for: overridden1x)
    let overrideActionTitles = menuWithOverride.children.compactMap { element in
      return (element as? UIAction)?.title
    }
    #expect(
      overrideActionTitles == ["Trim Clip…", "Reset Trim", "Mute Clip", "Remove Clip"]
    )

    // 2. Speeding up the full-span-overridden single clip to 1.5x or 2x reports speed-only
    // single-clip save ("Save Video" + playbackSpeed icon + "Exporting clip…").
    vm.setClipPlaybackSpeed(forClipWithID: singleClip.id, speed: .onePointFive)
    #expect(vm.canSave == true)
    #expect(vm.displayedErrorMessage == nil)
    #expect(vm.clipState.isSpeedOnlySingleClip(for: vm.configuration) == true)
    #expect(vm.clipState.actionButtonTitle(for: vm.configuration) == "Save Video")
    #expect(
      vm.clipState.actionButtonSymbol(for: vm.configuration)
        == SystemSymbolCompatibility.shared.playbackSpeed
    )
    #expect(
      MergePhase.merging(0.5).statusText(
        forClipCount: 1,
        isSpeedOnlySingleClip: vm.clipState.isSpeedOnlySingleClip(for: vm.configuration)
      ) == "Exporting clip…"
    )

    // 3. Reset Trim restores the automatic Highlight window, and re-applying full-span override
    // then turning Highlight Mode Off clears the full-span override back to default untrimmed state.
    vm.setClipPlaybackSpeed(forClipWithID: singleClip.id, speed: .normal)
    vm.resetManualTrim(forClipWithID: singleClip.id)
    #expect(vm.clipState.clips[0].hasManualTrimOverride == false)
    #expect(vm.clipState.clips[0].isHighlightTrimmed == true)
    #expect(vm.canSave == true)
    #expect(vm.clipState.actionButtonTitle(for: vm.configuration) == "Trim and Save")

    vm.applyManualTrim(ClipTrimRange(start: 0, end: 12.0), forClipWithID: singleClip.id)
    #expect(vm.clipState.clips[0].hasManualTrimOverride == true)
    #expect(vm.canSave == false)

    _ = vm.setHighlightModeForMerge(.off)
    let clearedClip = vm.clipState.clips[0]
    #expect(clearedClip.hasManualTrimOverride == false)
    #expect(clearedClip.manualTrimRange == nil)
    #expect(clearedClip.highlightTrimRange == nil)
    #expect(clearedClip.hasActiveTrimRange == false)
    let menuAfterOff = listController.makeContextMenu(for: clearedClip)
    let offActionTitles = menuAfterOff.children.compactMap { element in
      return (element as? UIAction)?.title
    }
    #expect(offActionTitles == ["Trim Clip…", "Mute Clip", "Remove Clip"])
  }

  @Test("Explicit full-span Highlight override persists across foreground and save-time PhotoKit Slo-Mo unlock and Highlight duration switches")
  func fullSpanHighlightOverridePersistsAcrossForegroundAndSaveTimeSloMoUnlockAndModeSwitches()
    async throws
  {
    let suiteName = "com.sareshwala.faraaz.montage.tests.fullspan-slomo.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suiteName)!
    defaults.removePersistentDomain(forName: suiteName)
    defer {
      defaults.removePersistentDomain(forName: suiteName)
    }

    let longSlowedSegments = [
      TimeScaledSegment(
        sourceRange: CMTimeRange(
          start: .zero,
          duration: CMTime(seconds: 0.5, preferredTimescale: 600)
        ),
        targetDuration: CMTime(seconds: 0.5, preferredTimescale: 600)
      ),
      TimeScaledSegment(
        sourceRange: CMTimeRange(
          start: CMTime(seconds: 0.5, preferredTimescale: 600),
          duration: CMTime(seconds: 5.0, preferredTimescale: 600)
        ),
        targetDuration: CMTime(seconds: 20.0, preferredTimescale: 600)
      ),
      TimeScaledSegment(
        sourceRange: CMTimeRange(
          start: CMTime(seconds: 5.5, preferredTimescale: 600),
          duration: CMTime(seconds: 0.5, preferredTimescale: 600)
        ),
        targetDuration: CMTime(seconds: 0.5, preferredTimescale: 600)
      ),
    ]
    let shortSlowedSegments = [
      TimeScaledSegment(
        sourceRange: CMTimeRange(
          start: .zero,
          duration: CMTime(seconds: 0.5, preferredTimescale: 600)
        ),
        targetDuration: CMTime(seconds: 0.5, preferredTimescale: 600)
      ),
      TimeScaledSegment(
        sourceRange: CMTimeRange(
          start: CMTime(seconds: 0.5, preferredTimescale: 600),
          duration: CMTime(seconds: 3.0, preferredTimescale: 600)
        ),
        targetDuration: CMTime(seconds: 13.0, preferredTimescale: 600)
      ),
      TimeScaledSegment(
        sourceRange: CMTimeRange(
          start: CMTime(seconds: 3.5, preferredTimescale: 600),
          duration: CMTime(seconds: 0.5, preferredTimescale: 600)
        ),
        targetDuration: CMTime(seconds: 0.5, preferredTimescale: 600)
      ),
    ]

    // 1. Foreground Settings PhotoKit unlock: expanding a 6.0s .notDetermined HFR clip to 0...6.0s
    // under 5s Highlight Mode preserves the full 0...21.0s slowed clip on foreground unlock.
    let fgSettings = AppSettings(defaults: defaults)
    fgSettings.autoTrimEnabled = false
    fgSettings.highlightMode = .fiveSeconds

    let fgLongHFR = ClipItem(
      fileURL: URL(fileURLWithPath: "/tmp/MontageInput/session/fg_hfr_long.mov"),
      duration: 6.0,
      naturalSize: CGSize(width: 1080, height: 1920),
      nominalFrameRate: 240
    )
    let fgCompanion = ClipItem(
      fileURL: URL(fileURLWithPath: "/tmp/MontageInput/session/fg_companion.mov"),
      duration: 12.0,
      naturalSize: CGSize(width: 1080, height: 1920)
    )
    let fgAnalyzer = DurationAwareHighlightAnalyzer()
    let fgEngine = MockVideoMergeEngine(
      initialClips: [fgLongHFR, fgCompanion],
      initialPhotoAuthorizationStatus: .notDetermined,
      prepareClipsHandler: { clips in
        let resolved = clips.map { clip in
          if clip.id == fgLongHFR.id {
            return
              clip
              .updatingPhotoAsset(
                localIdentifier: "ASSET-FG-HFR-LONG",
                creationDate: nil,
                location: nil
              )
              .updatingScaledSegments(longSlowedSegments)
          } else {
            return clip.updatingPhotoAsset(
              localIdentifier: "ASSET-FG-COMPANION",
              creationDate: nil,
              location: nil
            )
          }
        }
        return (.authorized, resolved)
      }
    )

    let fgVM = ShareExtensionViewModel(
      extensionItems: [NSExtensionItem()],
      settings: fgSettings,
      engine: fgEngine,
      highlightAnalyzer: fgAnalyzer,
      completionDismissDelayMilliseconds: 0,
      onCancel: {},
      onComplete: {}
    )
    await fgVM.loadSharedClips()
    for _ in 0..<40 {
      if !fgVM.isAnalyzingHighlights {
        break
      }

      try? await Task.sleep(for: .milliseconds(10))
    }

    #expect(fgVM.clipState.clips[0].isHighlightTrimmed == true)
    #expect(abs(fgVM.clipState.clips[0].duration - 5.0) <= 0.01)

    let fgTrimVM = ClipTrimViewModel(
      clip: fgVM.clipState.clips[0],
      automaticTrimProvider: { speed in
        return fgVM.automaticHighlightTrimRange(for: fgLongHFR, playbackSpeed: speed)
      }
    )
    fgTrimVM.updateStart(0)
    fgTrimVM.updateEnd(6.0)
    fgVM.applyClipTrimEdit(
      trimRange: fgTrimVM.resolvedManualTrimRange,
      playbackSpeed: .normal,
      forClipWithID: fgLongHFR.id
    )
    fgTrimVM.stopAndReleasePlayer()

    #expect(fgVM.clipState.clips[0].suppressesHighlightTrim == true)
    #expect(abs(fgVM.clipState.clips[0].duration - 6.0) <= 0.01)

    // Grant PhotoKit access in Settings and return to foreground.
    fgEngine.setPhotoLibraryAuthorizationStatus(.authorized)
    await fgVM.refreshSettingsFromForeground()?.value
    for _ in 0..<40 {
      if !fgVM.isAnalyzingHighlights {
        break
      }

      try? await Task.sleep(for: .milliseconds(10))
    }

    let unlockedFgClip = fgVM.clipState.clips[0]
    #expect(unlockedFgClip.hasTimeScaling == true)
    #expect(unlockedFgClip.suppressesHighlightTrim == true)
    #expect(unlockedFgClip.isHighlightTrimmed == false)
    #expect(unlockedFgClip.isManuallyTrimmed == false)
    #expect(unlockedFgClip.hasActiveTrimRange == false)
    #expect(abs(unlockedFgClip.untrimmedDuration - 21.0) <= 0.01)
    #expect(abs(unlockedFgClip.duration - 21.0) <= 0.01)
    #expect(fgAnalyzer.analyzedDurations(for: fgLongHFR.id) == [6.0])
    #expect(abs(fgVM.clipState.clips[1].duration - 5.0) <= 0.01)

    // Reset Trim remains available on the 21.0s unlocked clip in both context menu and ClipTrimView,
    // and tapping Reset Trim analyzes and restores a 5.0s slowed Highlight window.
    let listController = ClipListCollectionViewController()
    listController.loadViewIfNeeded()
    listController.apply(
      ClipListCollectionView(
        clipState: fgVM.clipState,
        configuration: fgVM.configuration,
        errorMessage: fgVM.displayedErrorMessage,
        isInteractionDisabled: false,
        isAddingClips: false,
        isScrollDisabled: false,
        canAddMoreClips: true,
        onReorder: { _ in },
        onRemove: { _ in },
        onToggleMute: { _ in },
        onAddClips: {}
      )
    )
    let unlockedMenu = listController.makeContextMenu(for: unlockedFgClip)
    let unlockedMenuTitles = unlockedMenu.children.compactMap { element in
      return (element as? UIAction)?.title
    }
    #expect(unlockedMenuTitles == ["Trim Clip…", "Reset Trim", "Mute Clip", "Remove Clip"])

    let unlockedTrimVM = ClipTrimViewModel(
      clip: unlockedFgClip,
      automaticTrimProvider: { speed in
        return fgVM.automaticHighlightTrimRange(for: unlockedFgClip, playbackSpeed: speed)
      }
    )
    #expect(unlockedTrimVM.hasActiveTrim == true)
    #expect(abs(unlockedTrimVM.startSeconds - 0) <= 0.001)
    #expect(abs(unlockedTrimVM.endSeconds - 21.0) <= 0.001)
    unlockedTrimVM.stopAndReleasePlayer()

    fgVM.resetManualTrim(forClipWithID: fgLongHFR.id)
    for _ in 0..<40 {
      if !fgVM.isAnalyzingHighlights {
        break
      }

      try? await Task.sleep(for: .milliseconds(10))
    }

    #expect(fgVM.clipState.clips[0].suppressesHighlightTrim == false)
    #expect(fgVM.clipState.clips[0].isHighlightTrimmed == true)
    #expect(abs(fgVM.clipState.clips[0].duration - 5.0) <= 0.01)

    // 2. Save-time PhotoKit unlock: expanding a 6.0s .notDetermined HFR clip to 0...6.0s preserves
    // the full 0...21.0s slowed clip during startMerge() while non-overridden HFR clips re-trim to 5.0s.
    let saveLongHFR = ClipItem(
      fileURL: URL(fileURLWithPath: "/tmp/MontageInput/session/save_hfr_long.mov"),
      duration: 6.0,
      naturalSize: CGSize(width: 1080, height: 1920),
      nominalFrameRate: 240
    )
    let saveShortHFR = ClipItem(
      fileURL: URL(fileURLWithPath: "/tmp/MontageInput/session/save_hfr_short.mov"),
      duration: 4.0,
      naturalSize: CGSize(width: 1080, height: 1920),
      nominalFrameRate: 240
    )
    let saveAnalyzer = DurationAwareHighlightAnalyzer()
    let saveEngine = MockVideoMergeEngine(
      initialClips: [saveLongHFR, saveShortHFR],
      initialPhotoAuthorizationStatus: .notDetermined,
      prepareClipsHandler: { clips in
        let resolved = clips.map { clip in
          if clip.id == saveLongHFR.id {
            return
              clip
              .updatingPhotoAsset(
                localIdentifier: "ASSET-SAVE-HFR-LONG",
                creationDate: nil,
                location: nil
              )
              .updatingScaledSegments(longSlowedSegments)
          } else {
            return
              clip
              .updatingPhotoAsset(
                localIdentifier: "ASSET-SAVE-HFR-SHORT",
                creationDate: nil,
                location: nil
              )
              .updatingScaledSegments(shortSlowedSegments)
          }
        }
        return (.authorized, resolved)
      }
    )

    let saveVM = ShareExtensionViewModel(
      extensionItems: [NSExtensionItem()],
      settings: fgSettings,
      engine: saveEngine,
      highlightAnalyzer: saveAnalyzer,
      completionDismissDelayMilliseconds: 0,
      onCancel: {},
      onComplete: {}
    )
    await saveVM.loadSharedClips()
    for _ in 0..<40 {
      if !saveVM.isAnalyzingHighlights {
        break
      }

      try? await Task.sleep(for: .milliseconds(10))
    }

    #expect(saveVM.clipState.clips[0].isHighlightTrimmed == true)
    saveVM.applyManualTrim(ClipTrimRange(start: 0, end: 6.0), forClipWithID: saveLongHFR.id)
    #expect(saveVM.clipState.clips[0].suppressesHighlightTrim == true)

    await saveVM.startMerge()?.value
    let mergedClips = await saveEngine.lastMergedClips
    #expect(mergedClips.count == 2)
    #expect(mergedClips[0].suppressesHighlightTrim == true)
    #expect(mergedClips[0].hasActiveTrimRange == false)
    #expect(abs(mergedClips[0].duration - 21.0) <= 0.01)
    #expect(mergedClips[1].isHighlightTrimmed == true)
    #expect(abs(mergedClips[1].duration - 5.0) <= 0.01)
    #expect(saveAnalyzer.analyzedDurations(for: saveLongHFR.id) == [6.0])
    #expect(saveAnalyzer.analyzedDurations(for: saveShortHFR.id) == [14.0])

    // 3. Switching Highlight Mode 5s -> 10s -> 3s on a 7.0s full-span-overridden clip preserves
    // explicit full-clip suppression across mode switches while hiding Reset Trim at 10s (where
    // resetting would be a no-op) and re-exposing Reset Trim at 3s!
    let modeClip = makeClip(
      name: "mode_7s",
      duration: 7.0,
      size: CGSize(width: 1080, height: 1920)
    )
    let modeCompanion = makeClip(
      name: "mode_companion",
      duration: 15.0,
      size: CGSize(width: 1080, height: 1920)
    )
    let modeVM = ShareExtensionViewModel(
      extensionItems: [NSExtensionItem()],
      settings: fgSettings,
      engine: MockVideoMergeEngine(initialClips: [modeClip, modeCompanion]),
      highlightAnalyzer: DurationAwareHighlightAnalyzer(),
      completionDismissDelayMilliseconds: 0,
      onCancel: {},
      onComplete: {}
    )
    await modeVM.loadSharedClips()
    for _ in 0..<40 {
      if !modeVM.isAnalyzingHighlights {
        break
      }

      try? await Task.sleep(for: .milliseconds(10))
    }

    #expect(abs(modeVM.clipState.clips[0].duration - 5.0) <= 0.01)
    modeVM.applyManualTrim(ClipTrimRange(start: 0, end: 7.0), forClipWithID: modeClip.id)
    #expect(modeVM.clipState.clips[0].suppressesHighlightTrim == true)
    #expect(modeVM.clipState.clips[0].canResetTrim(for: .fiveSeconds) == true)

    // Switch 5s -> 10s: 7.0s <= 10.0s so Reset Trim hides (never a no-op), while suppression persists.
    await modeVM.setHighlightModeForMerge(.tenSeconds)?.value
    let atTenSeconds = modeVM.clipState.clips[0]
    #expect(atTenSeconds.suppressesHighlightTrim == true)
    #expect(atTenSeconds.highlightTrimRange == nil)
    #expect(atTenSeconds.canResetTrim(for: .tenSeconds) == false)
    #expect(abs(atTenSeconds.duration - 7.0) <= 0.01)
    let trimVMAtTen = ClipTrimViewModel(
      clip: atTenSeconds,
      automaticTrimProvider: { speed in
        return modeVM.automaticHighlightTrimRange(for: atTenSeconds, playbackSpeed: speed)
      }
    )
    #expect(trimVMAtTen.hasActiveTrim == false)
    trimVMAtTen.stopAndReleasePlayer()

    // Switch 10s -> 3s: full-clip override is still active (stays 7.0s instead of cutting to 3.0s)
    // and Reset Trim reappears!
    await modeVM.setHighlightModeForMerge(.threeSeconds)?.value
    let atThreeSeconds = modeVM.clipState.clips[0]
    #expect(atThreeSeconds.suppressesHighlightTrim == true)
    #expect(atThreeSeconds.isHighlightTrimmed == false)
    #expect(atThreeSeconds.canResetTrim(for: .threeSeconds) == true)
    #expect(abs(atThreeSeconds.duration - 7.0) <= 0.01)
    #expect(abs(modeVM.clipState.clips[1].duration - 3.0) <= 0.01)

    // Applying a partial manual trim clears suppressesHighlightTrim, and turning Highlight Mode Off
    // clears suppressesHighlightTrim while keeping partial manual trims intact.
    modeVM.applyManualTrim(ClipTrimRange(start: 1.0, end: 5.0), forClipWithID: modeClip.id)
    #expect(modeVM.clipState.clips[0].suppressesHighlightTrim == false)
    #expect(modeVM.clipState.clips[0].isManuallyTrimmed == true)
    #expect(abs(modeVM.clipState.clips[0].duration - 4.0) <= 0.01)

    _ = modeVM.setHighlightModeForMerge(.off)
    #expect(modeVM.clipState.clips[0].isManuallyTrimmed == true)
    #expect(abs(modeVM.clipState.clips[0].duration - 4.0) <= 0.01)
  }

  @Test("Background Music manages built-in moods, custom audio imports, error handling, and cleanup on dismiss")
  func backgroundMusicAndCustomAudioLifecycle() async {
    let suiteName = "com.sareshwala.faraaz.montage.tests.music.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suiteName)!
    defaults.removePersistentDomain(forName: suiteName)
    defer {
      defaults.removePersistentDomain(forName: suiteName)
    }

    let settings = AppSettings(defaults: defaults)
    let clip1 = makeClip(name: "clip1", duration: 6.0, size: CGSize(width: 1080, height: 1920))
    let clip2 = makeClip(name: "clip2", duration: 8.0, size: CGSize(width: 1080, height: 1920))

    let firstStaged = URL(fileURLWithPath: "/tmp/MontageInput/Music-1/custom_music.m4a")
    let secondStaged = URL(fileURLWithPath: "/tmp/MontageInput/Music-2/custom_music.m4a")
    let importer = StubAudioFileImporter(
      outcomes: [
        .success(ImportedAudioFile(stagedURL: firstStaged, displayName: "Acoustic Loop")),
        .failure(AudioImportError.unreadableAudioFile),
        .success(ImportedAudioFile(stagedURL: secondStaged, displayName: "Beach Day")),
      ]
    )

    let vm = ShareExtensionViewModel(
      extensionItems: [NSExtensionItem()],
      settings: settings,
      engine: MockVideoMergeEngine(initialClips: [clip1, clip2]),
      audioImporter: importer,
      completionDismissDelayMilliseconds: 0,
      onCancel: {},
      onComplete: {}
    )
    await vm.loadSharedClips()

    vm.setBackgroundMusicForMerge(.builtIn(.sunnyUpbeat))
    #expect(vm.backgroundMusicForMerge == .builtIn(.sunnyUpbeat))
    #expect(vm.previewInputs.backgroundMusic == .builtIn(.sunnyUpbeat))

    // Import first custom file.
    vm.presentAudioFilePicker()
    #expect(vm.isShowingAudioFilePicker == true)
    await vm.handlePickedAudioFile(URL(fileURLWithPath: "/tmp/pick1.m4a"))?.value
    #expect(vm.isShowingAudioFilePicker == false)
    #expect(vm.isImportingAudioFile == false)
    #expect(
      vm.backgroundMusicForMerge == .customFile(url: firstStaged, displayName: "Acoustic Loop")
    )

    // Failed import shows error and preserves previous selection.
    await vm.handlePickedAudioFile(URL(fileURLWithPath: "/tmp/bad.bin"))?.value
    #expect(vm.errorMessage == AudioImportError.unreadableAudioFile.localizedDescription)
    #expect(
      vm.backgroundMusicForMerge == .customFile(url: firstStaged, displayName: "Acoustic Loop")
    )

    // Second import cleans up first staged file automatically.
    await vm.handlePickedAudioFile(URL(fileURLWithPath: "/tmp/pick2.m4a"))?.value
    #expect(
      vm.backgroundMusicForMerge == .customFile(url: secondStaged, displayName: "Beach Day")
    )
    #expect(importer.cleanedURLs() == [firstStaged])

    // Canceling dismisses the sheet and deletes any active staged custom music file.
    vm.cancelAndDismiss()
    #expect(importer.cleanedURLs() == [firstStaged, secondStaged])
  }

  @Test("Saved presets hide row when empty, apply every preference including custom audio and clip order, and reset cleanly to Host App defaults on None")
  func savedPresetsVisibilityApplyAllSettingsAndResetToNone() async throws {
    let suiteName = "com.sareshwala.faraaz.montage.tests.presets-vm.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suiteName)!
    defaults.removePersistentDomain(forName: suiteName)
    let presetAudioDir = FileManager.default.temporaryDirectory
      .appendingPathComponent("montage-vm-preset-audio-\(UUID().uuidString)", isDirectory: true)
    let presetStore = PresetAudioStore(directoryURL: presetAudioDir)
    let sourceAudioURL = FileManager.default.temporaryDirectory
      .appendingPathComponent("preset-src-\(UUID().uuidString).wav")
    defer {
      defaults.removePersistentDomain(forName: suiteName)
      try? FileManager.default.removeItem(at: presetAudioDir)
      try? FileManager.default.removeItem(at: sourceAudioURL)
    }

    let samples = (0..<8000).map { index -> Float in
      return Float(0.35 * sin(2.0 * .pi * 440.0 * (Double(index) / 16_000.0)))
    }
    try BackgroundMusicLibrary.encodeWavePCM16(samples: samples, sampleRate: 16_000)
      .write(to: sourceAudioURL, options: [.atomic])
    let imported = try await presetStore.importPresetAudio(from: sourceAudioURL)

    let settings = AppSettings(defaults: defaults, presetAudioStore: presetStore)
    settings.defaultClipOrder = .selectionOrder
    settings.transitionStyle = .none
    settings.blurredBackgroundFillEnabled = true
    settings.dateAndLocationStampsEnabled = false
    settings.highlightMode = .off
    settings.autoTrimEnabled = false
    settings.autoTrimInterval = .thirtySeconds
    settings.deleteSourceClipsAfterMerge = false

    let newer = ClipItem(
      fileURL: URL(fileURLWithPath: "/tmp/newer.mov"),
      duration: 10.0,
      naturalSize: CGSize(width: 1080, height: 1920),
      creationDate: Date(timeIntervalSince1970: 1_750_000_200)
    )
    let older = ClipItem(
      fileURL: URL(fileURLWithPath: "/tmp/older.mov"),
      duration: 10.0,
      naturalSize: CGSize(width: 1080, height: 1920),
      creationDate: Date(timeIntervalSince1970: 1_750_000_100)
    )
    let stubAnalyzer = StubHighlightAnalyzer(profilesByClipID: [:])
    let stubImporter = StubAudioFileImporter(outcomes: [])

    // Empty presets list hides Preset row.
    let emptyVM = ShareExtensionViewModel(
      extensionItems: [NSExtensionItem()],
      settings: settings,
      engine: MockVideoMergeEngine(initialClips: [newer, older]),
      highlightAnalyzer: stubAnalyzer,
      audioImporter: stubImporter,
      completionDismissDelayMilliseconds: 0,
      onCancel: {},
      onComplete: {}
    )
    await emptyVM.loadSharedClips()
    #expect(emptyVM.showsPresetRow == false)

    // Save a preset where every preset-backed setting differs from Host App defaults.
    let preset = MergePreset(
      name: "Vacation",
      transitionStyle: .crossDissolve,
      blurredBackgroundFillEnabled: false,
      dateAndLocationStampsEnabled: true,
      highlightMode: .threeSeconds,
      backgroundMusic: .customFile(
        relativeFilename: imported.relativeFilename,
        displayName: "Trip Song"
      ),
      autoTrimEnabled: true,
      autoTrimInterval: .fiveSeconds,
      deleteSourceClipsAfterMerge: true
    )
    #expect(settings.savePreset(preset) == true)

    let vm = ShareExtensionViewModel(
      extensionItems: [NSExtensionItem()],
      settings: settings,
      engine: MockVideoMergeEngine(initialClips: [newer, older]),
      highlightAnalyzer: stubAnalyzer,
      audioImporter: stubImporter,
      completionDismissDelayMilliseconds: 0,
      onCancel: {},
      onComplete: {}
    )
    await vm.loadSharedClips()
    #expect(vm.showsPresetRow == true)
    #expect(vm.selectedPresetID == nil)
    #expect(vm.clipState.clips.map(\.id) == [newer.id, older.id])

    // Selecting the preset applies every preset setting while preserving clip order and Host
    // defaultClipOrder.
    vm.reorderClips(orderedIDs: [older.id, newer.id])
    await vm.selectPreset(withID: preset.id)?.value
    #expect(vm.selectedPresetID == preset.id)
    #expect(vm.clipState.clips.map(\.id) == [older.id, newer.id])
    #expect(vm.configuration.defaultClipOrder == .selectionOrder)
    #expect(vm.configuration.transitionStyle == .crossDissolve)
    #expect(vm.configuration.blurredBackgroundFillEnabled == false)
    #expect(vm.configuration.dateAndLocationStampsEnabled == true)
    #expect(vm.configuration.highlightMode == .threeSeconds)
    #expect(vm.configuration.autoTrimEnabled == true)
    #expect(vm.configuration.autoTrimInterval == .fiveSeconds)
    #expect(vm.autoTrimInterval == .fiveSeconds)
    #expect(vm.configuration.deleteSourceClipsAfterMerge == true)
    #expect(vm.backgroundMusicForMerge.displayName == "Trip Song")
    #expect(vm.clipState.clips.allSatisfy { $0.isHighlightTrimmed } == true)
    #expect(stubImporter.cleanedURLs().isEmpty)

    // Tweak a per-merge override on top of the preset, then switch back to None.
    vm.setBackgroundMusicForMerge(.builtIn(.calmAmbient))
    await vm.selectPreset(withID: nil)?.value

    // Switching back to None resets preset controls to Host App defaults without reshuffling clips.
    #expect(vm.selectedPresetID == nil)
    #expect(vm.clipState.clips.map(\.id) == [older.id, newer.id])
    #expect(vm.configuration.defaultClipOrder == .selectionOrder)
    #expect(vm.configuration.transitionStyle == .none)
    #expect(vm.configuration.blurredBackgroundFillEnabled == true)
    #expect(vm.configuration.dateAndLocationStampsEnabled == false)
    #expect(vm.configuration.highlightMode == .off)
    #expect(vm.configuration.autoTrimEnabled == false)
    #expect(vm.configuration.autoTrimInterval == .thirtySeconds)
    #expect(vm.configuration.deleteSourceClipsAfterMerge == false)
    #expect(vm.backgroundMusicForMerge == .none)
    #expect(vm.clipState.clips.allSatisfy { !$0.isHighlightTrimmed } == true)

    // Preset's persistent custom audio file was never deleted by Share Sheet cleanup.
    let presetAudioFile = presetAudioDir.appendingPathComponent(imported.relativeFilename)
    #expect(FileManager.default.fileExists(atPath: presetAudioFile.path))
  }

  @Test("Active option badge count and per-merge Date and Location Stamps override work alongside presets and foreground refreshes")
  func activeOptionsBadgeAndPerMergeStampsOverride() async {
    let suiteName = "com.sareshwala.faraaz.montage.tests.merge-options.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suiteName)!
    defaults.removePersistentDomain(forName: suiteName)
    defer {
      defaults.removePersistentDomain(forName: suiteName)
    }

    let settings = AppSettings(defaults: defaults)
    let preset = MergePreset(
      name: "Family",
      dateAndLocationStampsEnabled: true,
      highlightMode: .threeSeconds,
      backgroundMusic: .builtIn(.warmAcoustic),
      autoTrimEnabled: true
    )
    #expect(settings.savePreset(preset) == true)

    let clip1 = makeClip(name: "clip1", duration: 10.0, size: CGSize(width: 1080, height: 1920))
    let clip2 = makeClip(name: "clip2", duration: 10.0, size: CGSize(width: 1080, height: 1920))
    let stubAnalyzer = StubHighlightAnalyzer(profilesByClipID: [:])

    let vm = ShareExtensionViewModel(
      extensionItems: [NSExtensionItem()],
      settings: settings,
      engine: MockVideoMergeEngine(initialClips: [clip1, clip2]),
      highlightAnalyzer: stubAnalyzer,
      completionDismissDelayMilliseconds: 0,
      onCancel: {},
      onComplete: {}
    )
    await vm.loadSharedClips()

    #expect(vm.activeOptionsBadgeCount == 0)
    #expect(vm.isDateAndLocationStampsEnabledForMerge == false)
    #expect(vm.configuration.dateAndLocationStampsEnabled == false)

    // Before the user overrides stamps in Merge Options, foreground refresh tracks AppSettings.
    settings.dateAndLocationStampsEnabled = true
    await vm.refreshSettingsFromForeground()?.value
    #expect(vm.isDateAndLocationStampsEnabledForMerge == true)
    #expect(vm.configuration.dateAndLocationStampsEnabled == true)
    #expect(vm.activeOptionsBadgeCount == 1)

    settings.dateAndLocationStampsEnabled = false
    await vm.refreshSettingsFromForeground()?.value
    #expect(vm.isDateAndLocationStampsEnabledForMerge == false)
    #expect(vm.activeOptionsBadgeCount == 0)

    // Per-merge override updates effective configuration and badge count without mutating settings,
    // and survives subsequent foreground refreshes.
    await vm.setHighlightModeForMerge(.threeSeconds)?.value
    vm.setBackgroundMusicForMerge(.builtIn(.gentlePiano))
    vm.setDateAndLocationStampsForMerge(true)
    vm.setAutoTrimForMerge(true)

    #expect(vm.activeOptionsBadgeCount == 4)
    #expect(vm.isDateAndLocationStampsEnabledForMerge == true)
    #expect(vm.configuration.dateAndLocationStampsEnabled == true)
    #expect(settings.dateAndLocationStampsEnabled == false)

    await vm.refreshSettingsFromForeground()?.value
    #expect(vm.isDateAndLocationStampsEnabledForMerge == true)
    #expect(vm.configuration.dateAndLocationStampsEnabled == true)

    vm.toggleDateAndLocationStampsForMerge()
    #expect(vm.isDateAndLocationStampsEnabledForMerge == false)
    #expect(vm.configuration.dateAndLocationStampsEnabled == false)
    #expect(vm.activeOptionsBadgeCount == 3)

    vm.setBackgroundMusicForMerge(.none)
    #expect(vm.activeOptionsBadgeCount == 2)

    vm.setAutoTrimForMerge(false)
    #expect(vm.activeOptionsBadgeCount == 1)

    await vm.setHighlightModeForMerge(.off)?.value
    #expect(vm.activeOptionsBadgeCount == 0)

    // Selecting a saved preset applies all four active options; resetting to None restores defaults.
    await vm.selectPreset(withID: preset.id)?.value
    #expect(vm.activeOptionsBadgeCount == 4)
    #expect(vm.isDateAndLocationStampsEnabledForMerge == true)
    #expect(vm.configuration.dateAndLocationStampsEnabled == true)

    vm.setDateAndLocationStampsForMerge(false)
    #expect(vm.activeOptionsBadgeCount == 3)
    #expect(vm.configuration.dateAndLocationStampsEnabled == false)

    await vm.selectPreset(withID: nil)?.value
    #expect(vm.activeOptionsBadgeCount == 0)
    #expect(vm.isDateAndLocationStampsEnabledForMerge == false)
    #expect(vm.configuration.dateAndLocationStampsEnabled == false)
  }

  @Test("Foreground refresh syncs edited active MergePreset fields and replaced/removed custom preset audio while preserving explicit per-merge overrides")
  func foregroundRefreshSyncsEditedActivePresetAndCustomAudioWhilePreservingOverrides()
    async throws
  {
    let suiteName = "com.sareshwala.faraaz.montage.tests.preset-fg-edit.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suiteName)!
    defaults.removePersistentDomain(forName: suiteName)

    let tempRoot = FileManager.default.temporaryDirectory
      .appendingPathComponent("montage-preset-fg-edit-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
    let presetAudioDir = tempRoot.appendingPathComponent("PresetAudio", isDirectory: true)
    let presetStore = PresetAudioStore(directoryURL: presetAudioDir)
    defer {
      defaults.removePersistentDomain(forName: suiteName)
      try? FileManager.default.removeItem(at: tempRoot)
    }

    let sourceAudioA = tempRoot.appendingPathComponent("SongA.wav")
    let sourceAudioB = tempRoot.appendingPathComponent("SongB.wav")
    let stagedOverrideAudio = tempRoot.appendingPathComponent("ManualOverride.wav")
    let samples = (0..<8000).map { index -> Float in
      return Float(0.35 * sin(2.0 * .pi * 440.0 * (Double(index) / 16_000.0)))
    }
    let wavData = BackgroundMusicLibrary.encodeWavePCM16(samples: samples, sampleRate: 16_000)
    try wavData.write(to: sourceAudioA, options: [.atomic])
    try wavData.write(to: sourceAudioB, options: [.atomic])
    try wavData.write(to: stagedOverrideAudio, options: [.atomic])

    let importedA = try await presetStore.importPresetAudio(from: sourceAudioA)
    let audioPathA = presetAudioDir.appendingPathComponent(importedA.relativeFilename).path
    #expect(FileManager.default.fileExists(atPath: audioPathA) == true)

    let hostSettings = AppSettings(defaults: defaults, presetAudioStore: presetStore)
    let extensionSettings = AppSettings(defaults: defaults, presetAudioStore: presetStore)

    let initialPreset = MergePreset(
      name: "Road Trip",
      transitionStyle: .none,
      blurredBackgroundFillEnabled: true,
      dateAndLocationStampsEnabled: false,
      highlightMode: .threeSeconds,
      backgroundMusic: .customFile(
        relativeFilename: importedA.relativeFilename,
        displayName: "Song A"
      ),
      autoTrimEnabled: false,
      autoTrimInterval: .thirtySeconds,
      deleteSourceClipsAfterMerge: false
    )
    #expect(hostSettings.savePreset(initialPreset) == true)

    let videoURL1 = try await TestVideoFixtureFactory.makeVideo(
      in: tempRoot,
      filename: "clip1.mov",
      size: CGSize(width: 160, height: 240),
      duration: 8.0,
      fps: 10
    )
    let videoURL2 = try await TestVideoFixtureFactory.makeVideo(
      in: tempRoot,
      filename: "clip2.mov",
      size: CGSize(width: 160, height: 240),
      duration: 8.0,
      fps: 10
    )
    let clip1 = ClipItem(
      fileURL: videoURL1,
      duration: 8.0,
      naturalSize: CGSize(width: 160, height: 240)
    )
    let clip2 = ClipItem(
      fileURL: videoURL2,
      duration: 8.0,
      naturalSize: CGSize(width: 160, height: 240)
    )

    let profile1 = ClipHighlightProfile(
      untrimmedDuration: 8.0,
      binScores: Array(repeating: 0.1, count: 4)
        + Array(repeating: 0.95, count: 20)
        + Array(repeating: 0.1, count: 8)
    )
    let profile2 = ClipHighlightProfile(
      untrimmedDuration: 8.0,
      binScores: Array(repeating: 0.1, count: 8)
        + Array(repeating: 0.95, count: 20)
        + Array(repeating: 0.1, count: 4)
    )
    let stubAnalyzer = StubHighlightAnalyzer(
      profilesByClipID: [
        clip1.id: profile1,
        clip2.id: profile2,
      ]
    )
    let stubImporter = StubAudioFileImporter(
      outcomes: [
        .success(
          ImportedAudioFile(
            stagedURL: stagedOverrideAudio,
            displayName: "Manual Override"
          )
        ),
      ]
    )

    let vm = ShareExtensionViewModel(
      extensionItems: [NSExtensionItem()],
      settings: extensionSettings,
      engine: MockVideoMergeEngine(initialClips: [clip1, clip2]),
      highlightAnalyzer: stubAnalyzer,
      audioImporter: stubImporter,
      completionDismissDelayMilliseconds: 0,
      onCancel: {},
      onComplete: {}
    )
    await vm.loadSharedClips()

    var publishedPreviewInputs: [PreviewInputs] = []
    let cancellable = vm.previewInputsPublisher.sink { inputs in
      publishedPreviewInputs.append(inputs)
    }
    defer {
      cancellable.cancel()
    }

    await vm.selectPreset(withID: initialPreset.id)?.value
    #expect(vm.selectedPresetID == initialPreset.id)
    #expect(vm.highlightModeForMerge == .threeSeconds)
    #expect(vm.isAutoTrimEnabledForMerge == false)
    #expect(vm.isDateAndLocationStampsEnabledForMerge == false)
    #expect(vm.backgroundMusicForMerge.displayName == "Song A")
    #expect(abs((vm.clipState.clips[0].highlightTrimRange?.duration ?? 0) - 3.0) < 0.01)

    // 1. Host App edits the active preset (preserving id): replaces custom audio Song A -> Song B
    // (pruning Song A from disk) and updates Highlight Mode, Auto-Trim, Stamps, and Transition.
    let importedB = try await presetStore.importPresetAudio(from: sourceAudioB)
    var editedPreset = initialPreset
    editedPreset.transitionStyle = .crossDissolve
    editedPreset.blurredBackgroundFillEnabled = false
    editedPreset.dateAndLocationStampsEnabled = true
    editedPreset.highlightMode = .fiveSeconds
    editedPreset.backgroundMusic = .customFile(
      relativeFilename: importedB.relativeFilename,
      displayName: "Song B"
    )
    editedPreset.autoTrimEnabled = true
    editedPreset.autoTrimInterval = .fiveSeconds
    #expect(hostSettings.savePreset(editedPreset) == true)
    #expect(FileManager.default.fileExists(atPath: audioPathA) == false)

    let publishedBeforeFirstRefresh = publishedPreviewInputs.count
    await vm.refreshSettingsFromForeground()?.value

    #expect(vm.selectedPresetID == initialPreset.id)
    #expect(vm.highlightModeForMerge == .fiveSeconds)
    #expect(vm.isAutoTrimEnabledForMerge == true)
    #expect(vm.autoTrimInterval == .fiveSeconds)
    #expect(vm.isDateAndLocationStampsEnabledForMerge == true)
    #expect(vm.backgroundMusicForMerge.displayName == "Song B")
    #expect(vm.configuration.transitionStyle == .crossDissolve)
    #expect(vm.configuration.blurredBackgroundFillEnabled == false)
    #expect(abs((vm.clipState.clips[0].highlightTrimRange?.duration ?? 0) - 5.0) < 0.01)
    #expect(vm.clipState.warningBanners(for: vm.configuration).map(\.kind) == [.heavyTrim])
    #expect(publishedPreviewInputs.count > publishedBeforeFirstRefresh)

    // Verify real VideoMergeEngine preview composition succeeds with the refreshed custom track.
    let realEngine = VideoMergeEngine()
    let previewAfterReplace = try await realEngine.makePreviewComposition(
      clips: vm.clipState.clips,
      configuration: vm.configuration
    )
    #expect(previewAfterReplace.outputDuration > 0)

    // 2. User manually overrides Stamps (OFF) and Auto-Trim (OFF) in Share Sheet Merge Options,
    // while leaving Highlight Mode and Background Music managed by the preset.
    vm.setDateAndLocationStampsForMerge(false)
    vm.setAutoTrimForMerge(false)

    // Host App edits the active preset again: removes custom audio to .none and turns Highlight
    // Mode off (pruning Song B from disk).
    let audioPathB = presetAudioDir.appendingPathComponent(importedB.relativeFilename).path
    var presetWithoutAudioOrHighlight = editedPreset
    presetWithoutAudioOrHighlight.backgroundMusic = .none
    presetWithoutAudioOrHighlight.highlightMode = .off
    presetWithoutAudioOrHighlight.dateAndLocationStampsEnabled = true
    presetWithoutAudioOrHighlight.autoTrimEnabled = true
    #expect(hostSettings.savePreset(presetWithoutAudioOrHighlight) == true)
    #expect(FileManager.default.fileExists(atPath: audioPathB) == false)

    await vm.refreshSettingsFromForeground()?.value

    // Non-overridden preset fields (Background Music -> .none, Highlight Mode -> .off + cleared
    // highlight trims) update, while explicit per-merge Stamps/Auto-Trim overrides stay intact.
    #expect(vm.backgroundMusicForMerge == .none)
    #expect(vm.highlightModeForMerge == .off)
    #expect(
      vm.clipState.clips.allSatisfy { clip in
        if clip.isHighlightTrimmed {
          return false
        } else {
          return true
        }
      } == true
    )
    #expect(vm.isDateAndLocationStampsEnabledForMerge == false)
    #expect(vm.isAutoTrimEnabledForMerge == false)

    let previewAfterRemove = try await realEngine.makePreviewComposition(
      clips: vm.clipState.clips,
      configuration: vm.configuration
    )
    #expect(previewAfterRemove.outputDuration > 0)

    // 3. If a manually imported custom audio file vanishes from disk, foreground refresh falls
    // back to the active preset's music (or .none if missing) instead of leaving a dead URL.
    var presetWithBuiltIn = presetWithoutAudioOrHighlight
    presetWithBuiltIn.backgroundMusic = .builtIn(.gentlePiano)
    #expect(hostSettings.savePreset(presetWithBuiltIn) == true)

    await vm.handlePickedAudioFile(sourceAudioA)?.value
    #expect(vm.backgroundMusicForMerge.displayName == "Manual Override")

    // While the staged manual override file still exists on disk, foreground refresh preserves it.
    await vm.refreshSettingsFromForeground()?.value
    #expect(vm.backgroundMusicForMerge.displayName == "Manual Override")

    // Once the custom file no longer exists on disk, foreground refresh re-resolves from preset.
    try FileManager.default.removeItem(at: stagedOverrideAudio)
    await vm.refreshSettingsFromForeground()?.value
    #expect(vm.backgroundMusicForMerge == .builtIn(.gentlePiano))

    // 4. Deleting the active preset while Montage Preview is open still resets cleanly on
    // foreground refresh and publishes updated PreviewInputs.
    vm.presentMontagePreview()
    #expect(vm.isShowingMontagePreview == true)
    hostSettings.deletePreset(withID: initialPreset.id)
    let publishedBeforeDeleteRefresh = publishedPreviewInputs.count
    await vm.refreshSettingsFromForeground()?.value
    #expect(vm.selectedPresetID == nil)
    #expect(vm.backgroundMusicForMerge == .none)
    #expect(publishedPreviewInputs.count > publishedBeforeDeleteRefresh)
    vm.dismissMontagePreview()
  }

  @Test("Highlight Mode and Auto-Trim coexist with progressive per-clip analysis and reconciled row subtitles")
  func highlightModeAndAutoTrimCoexistWithProgressivePerClipAnalysis() async {
    let suiteName = "com.sareshwala.faraaz.montage.tests.highlight-autotrim.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suiteName)!
    defaults.removePersistentDomain(forName: suiteName)
    defer {
      defaults.removePersistentDomain(forName: suiteName)
    }

    let settings = AppSettings(defaults: defaults)
    settings.autoTrimEnabled = true
    settings.autoTrimInterval = .fifteenSeconds

    let clip1 = makeClip(name: "clip1", duration: 16.0, size: CGSize(width: 1080, height: 1920))
    let clip2 = makeClip(name: "clip2", duration: 16.0, size: CGSize(width: 1080, height: 1920))
    let clip3Short = makeClip(name: "clip3", duration: 4.0, size: CGSize(width: 1080, height: 1920))

    let profile1 = ClipHighlightProfile(
      untrimmedDuration: 16.0,
      binScores: Array(repeating: 0.1, count: 4)
        + Array(repeating: 0.95, count: 20)
        + Array(repeating: 0.1, count: 8)
    )
    let profile2 = ClipHighlightProfile(
      untrimmedDuration: 16.0,
      binScores: Array(repeating: 0.1, count: 2)
        + Array(repeating: 0.95, count: 20)
        + Array(repeating: 0.1, count: 10)
    )

    let gatedAnalyzer = GatedHighlightAnalyzer(
      profilesByClipID: [
        clip1.id: profile1,
        clip2.id: profile2,
      ]
    )

    let vm = ShareExtensionViewModel(
      extensionItems: [NSExtensionItem()],
      settings: settings,
      engine: MockVideoMergeEngine(initialClips: [clip1, clip2, clip3Short]),
      highlightAnalyzer: gatedAnalyzer,
      completionDismissDelayMilliseconds: 0,
      onCancel: {},
      onComplete: {}
    )
    await vm.loadSharedClips()
    #expect(vm.isAutoTrimEnabledForMerge == true)

    let analysisTask = vm.setHighlightModeForMerge(.tenSeconds)
    await gatedAnalyzer.waitForStartedAnalysis(of: clip1.id)

    // Both long clips immediately report analyzing state while the 4s clip shows its full 0:00–0:04
    // kept window (unless cut out by Auto-Trim).
    #expect(vm.isAnalyzingHighlights == true)
    #expect(vm.analyzingHighlightClipIDs == Set([clip1.id, clip2.id]))

    let analyzingSnapshot = ClipListSnapshotState(
      clipState: vm.clipState,
      configuration: vm.configuration,
      analyzingHighlightClipIDs: vm.analyzingHighlightClipIDs,
      errorMessage: vm.displayedErrorMessage,
      isInteractionDisabled: vm.isInteractionDisabled,
      isAddingClips: vm.isAddingClips,
      canAddMoreClips: vm.canAddMoreClips
    )
    #expect(
      analyzingSnapshot.clipDisplayState(for: clip1.id)?.configuration.highlightBadgeText
        == "Finding highlight…"
    )

    // Finishing clip 1 applies its 10s highlight trim immediately before clip 2 finishes.
    gatedAnalyzer.resumeAnalysis(of: clip1.id)
    await gatedAnalyzer.waitForStartedAnalysis(of: clip2.id)
    #expect(vm.analyzingHighlightClipIDs == Set([clip2.id]))
    #expect(vm.clipState.clips[0].isHighlightTrimmed == true)
    #expect(abs(vm.clipState.clips[0].duration - 10.0) < 0.01)

    // Finishing clip 2 yields 10s + 10s + 4s = 24s; 15s Auto-Trim cuts clip 3 (4s) completely and
    // trims 5s off clip 2's 0:01–0:11 highlight window so clip 2 displays 0:01–0:06 + 0:05 trimmed
    // and clip 3 suppresses its highlight badge while showing Removed by Auto-Trim.
    gatedAnalyzer.resumeAnalysis(of: clip2.id)
    if let analysisTask {
      await analysisTask.value
    }

    #expect(vm.isAnalyzingHighlights == false)
    #expect(vm.analyzingHighlightClipIDs.isEmpty)

    let finishedSnapshot = ClipListSnapshotState(
      clipState: vm.clipState,
      configuration: vm.configuration,
      analyzingHighlightClipIDs: vm.analyzingHighlightClipIDs,
      errorMessage: vm.displayedErrorMessage,
      isInteractionDisabled: vm.isInteractionDisabled,
      isAddingClips: vm.isAddingClips,
      canAddMoreClips: vm.canAddMoreClips
    )
    #expect(finishedSnapshot != analyzingSnapshot)
    #expect(
      finishedSnapshot.clipDisplayState(for: clip1.id)?.configuration.highlightBadgeText
        == "0:02–0:12"
    )
    #expect(
      finishedSnapshot.clipDisplayState(for: clip2.id)?.configuration.highlightBadgeText
        == "0:01–0:06"
    )
    #expect(
      finishedSnapshot.clipDisplayState(for: clip2.id)?.configuration.trimImpact?.rowBadgeText
        == "0:05 trimmed"
    )
    #expect(
      finishedSnapshot.clipDisplayState(for: clip3Short.id)?.configuration.highlightBadgeText == nil
    )
    #expect(
      finishedSnapshot.clipDisplayState(for: clip3Short.id)?.configuration.trimImpact?.rowBadgeText
        == "Removed by Auto-Trim"
    )
  }

  @Test("Enabling Highlight Mode skips uncached analysis on boundary-trimmed manual clips without disabling Save, and analyzes once manual trim is reset")
  func enablingHighlightModeSkipsUncachedBoundaryTrimmedManualClipsUntilReset() async throws {
    let suiteName =
      "com.sareshwala.faraaz.montage.tests.manual-trim-highlight-skip.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suiteName)!
    defaults.removePersistentDomain(forName: suiteName)
    defer {
      defaults.removePersistentDomain(forName: suiteName)
    }

    let settings = AppSettings(defaults: defaults)
    settings.highlightMode = .off
    settings.autoTrimEnabled = false

    let clip1 = makeClip(name: "clip1", duration: 20.0, size: CGSize(width: 1080, height: 1920))
    let clip2 = makeClip(name: "clip2", duration: 18.0, size: CGSize(width: 1080, height: 1920))

    let profile1 = ClipHighlightProfile(
      untrimmedDuration: 20.0,
      binScores: Array(repeating: 0.1, count: 16)
        + Array(repeating: 0.95, count: 8)
        + Array(repeating: 0.1, count: 16)
    )
    let profile2 = ClipHighlightProfile(
      untrimmedDuration: 18.0,
      binScores: Array(repeating: 0.1, count: 14)
        + Array(repeating: 0.95, count: 8)
        + Array(repeating: 0.1, count: 14)
    )
    let gatedAnalyzer = GatedHighlightAnalyzer(
      profilesByClipID: [
        clip1.id: profile1,
        clip2.id: profile2,
      ]
    )

    let vm = ShareExtensionViewModel(
      extensionItems: [NSExtensionItem()],
      settings: settings,
      engine: MockVideoMergeEngine(initialClips: [clip1, clip2]),
      highlightAnalyzer: gatedAnalyzer,
      completionDismissDelayMilliseconds: 0,
      onCancel: {},
      onComplete: {}
    )
    await vm.loadSharedClips()

    // Apply boundary-cutting manual trims (isManuallyTrimmed == true, suppressesHighlightTrim == false)
    // before Highlight Mode is ever turned on so neither clip has a cached highlight profile.
    vm.applyManualTrim(ClipTrimRange(start: 1.0, end: 5.0), forClipWithID: clip1.id)
    vm.applyManualTrim(ClipTrimRange(start: 2.0, end: 7.0), forClipWithID: clip2.id)
    #expect(vm.clipState.clips[0].isManuallyTrimmed == true)
    #expect(vm.clipState.clips[0].suppressesHighlightTrim == false)
    #expect(vm.clipState.clips[0].hasManualTrimOverride == true)
    #expect(vm.clipState.clips[1].isManuallyTrimmed == true)
    #expect(vm.clipState.clips[1].suppressesHighlightTrim == false)
    #expect(vm.clipState.clips[1].hasManualTrimOverride == true)

    // Enabling Highlight Mode must not trigger background analysis or disable Merge and Save.
    let task = vm.setHighlightModeForMerge(.threeSeconds)
    #expect(task == nil)
    #expect(vm.highlightModeForMerge == .threeSeconds)
    #expect(vm.isAnalyzingHighlights == false)
    #expect(vm.analyzingHighlightClipIDs.isEmpty)
    #expect(vm.canSave == true)
    #expect(gatedAnalyzer.hasStartedAnalysis(of: clip1.id) == false)
    #expect(gatedAnalyzer.hasStartedAnalysis(of: clip2.id) == false)
    #expect(abs(vm.clipState.clips[0].duration - 4.0) <= 0.01)
    #expect(abs(vm.clipState.clips[1].duration - 5.0) <= 0.01)

    // Resetting manual trim on clip1 schedules analysis only for clip1 while keeping clip2 untouched.
    vm.resetManualTrim(forClipWithID: clip1.id)
    await gatedAnalyzer.waitForStartedAnalysis(of: clip1.id)
    #expect(vm.isAnalyzingHighlights == true)
    #expect(vm.analyzingHighlightClipIDs == Set([clip1.id]))
    #expect(vm.canSave == false)
    #expect(gatedAnalyzer.hasStartedAnalysis(of: clip2.id) == false)

    gatedAnalyzer.resumeAnalysis(of: clip1.id)
    for _ in 0..<40 {
      if !vm.isAnalyzingHighlights {
        break
      }

      try? await Task.sleep(for: .milliseconds(10))
    }

    #expect(vm.isAnalyzingHighlights == false)
    #expect(vm.analyzingHighlightClipIDs.isEmpty)
    #expect(vm.canSave == true)
    #expect(vm.clipState.clips[0].isHighlightTrimmed == true)
    #expect(abs(vm.clipState.clips[0].duration - 3.0) <= 0.01)
    #expect(vm.clipState.clips[1].isManuallyTrimmed == true)
    #expect(abs(vm.clipState.clips[1].duration - 5.0) <= 0.01)
    #expect(gatedAnalyzer.hasStartedAnalysis(of: clip2.id) == false)
  }

  @Test("ClipTrimViewModel.setPlaybackSpeed updates startSeconds, endSeconds, playhead, and single-handle drag baselines on non-overridden Highlight clips while preserving manual trim overrides")
  func clipTrimViewModelSetPlaybackSpeedUpdatesAutomaticHighlightWindowAndPreservesManualOverrides()
    async throws
  {
    let dir = try TestVideoFixtureFactory.makeTempDirectory(named: "ClipTrimSpeedHighlightWindow")
    defer {
      try? FileManager.default.removeItem(at: dir)
    }

    let suiteName = "com.sareshwala.faraaz.montage.tests.trim-speed-window.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suiteName)!
    defaults.removePersistentDomain(forName: suiteName)
    defer {
      defaults.removePersistentDomain(forName: suiteName)
    }

    let settings = AppSettings(defaults: defaults)
    settings.autoTrimEnabled = false
    settings.highlightMode = .fiveSeconds

    let mediumVideoURL = try await TestVideoFixtureFactory.makeVideo(
      in: dir,
      filename: "medium_9s.mov",
      size: CGSize(width: 160, height: 90),
      duration: 9.0,
      fps: 10,
      color: .blue
    )

    let longClip = ClipItem(
      fileURL: URL(fileURLWithPath: "/tmp/MontageInput/session/long_20s.mov"),
      duration: 20.0,
      naturalSize: CGSize(width: 1080, height: 1920)
    )
    let mediumClip = ClipItem(
      fileURL: mediumVideoURL,
      duration: 9.0,
      naturalSize: CGSize(width: 160, height: 90)
    )

    // Score peaks centered around 4.0...9.0s on the 20s clip (40 x 0.5s bins -> 8..<18) and
    // 2.0...7.0s on the 9s clip (18 x 0.5s bins -> 4..<14).
    var longScores = Array(repeating: 0.10, count: 40)
    for index in 8..<18 {
      longScores[index] = 0.95
    }

    var mediumScores = Array(repeating: 0.10, count: 18)
    for index in 4..<14 {
      mediumScores[index] = 0.95
    }

    let stubAnalyzer = StubHighlightAnalyzer(
      profilesByClipID: [
        longClip.id: ClipHighlightProfile(untrimmedDuration: 20.0, binScores: longScores),
        mediumClip.id: ClipHighlightProfile(untrimmedDuration: 9.0, binScores: mediumScores),
      ]
    )
    let vm = ShareExtensionViewModel(
      extensionItems: [NSExtensionItem()],
      settings: settings,
      engine: MockVideoMergeEngine(initialClips: [longClip, mediumClip]),
      highlightAnalyzer: stubAnalyzer,
      completionDismissDelayMilliseconds: 0,
      onCancel: {},
      onComplete: {}
    )
    await vm.loadSharedClips()
    for _ in 0..<40 {
      if !vm.isAnalyzingHighlights {
        break
      }

      try? await Task.sleep(for: .milliseconds(10))
    }

    // 1. 20s clip under 5s Highlight Mode: switching 1x <-> 1.5x <-> 2x updates startSeconds,
    //    endSeconds, and playheadSeconds to the speed-scaled source window while keeping output
    //    duration at 5.0s and preserving automatic Highlight Mode (`resolvedManualTrimRange == nil`).
    let loadedLong = vm.clipState.clips[0]
    let longTrimVM = ClipTrimViewModel(
      clip: loadedLong,
      automaticTrimProvider: { speed in
        return vm.automaticHighlightTrimRange(for: loadedLong, playbackSpeed: speed)
      }
    )
    defer {
      longTrimVM.stopAndReleasePlayer()
    }

    #expect(abs(longTrimVM.startSeconds - 4.0) <= 0.01)
    #expect(abs(longTrimVM.endSeconds - 9.0) <= 0.01)
    #expect(abs(longTrimVM.keptDuration - 5.0) <= 0.01)
    #expect(abs(longTrimVM.keptOutputDuration - 5.0) <= 0.01)
    #expect(abs(longTrimVM.playheadSeconds - longTrimVM.startSeconds) <= 0.01)
    #expect(longTrimVM.hasActiveTrim == false)
    #expect(longTrimVM.resolvedManualTrimRange == nil)

    longTrimVM.setPlaybackSpeed(.onePointFive)
    let expectedLong15x = try #require(
      vm.automaticHighlightTrimRange(for: loadedLong, playbackSpeed: .onePointFive)
    )
    #expect(abs(longTrimVM.startSeconds - expectedLong15x.start) <= 0.01)
    #expect(abs(longTrimVM.endSeconds - expectedLong15x.end) <= 0.01)
    #expect(abs(longTrimVM.keptDuration - 7.5) <= 0.01)
    #expect(abs(longTrimVM.keptOutputDuration - 5.0) <= 0.01)
    #expect(abs(longTrimVM.playheadSeconds - expectedLong15x.start) <= 0.01)
    #expect(longTrimVM.hasActiveTrim == false)
    #expect(longTrimVM.resolvedManualTrimRange == nil)

    longTrimVM.setPlaybackSpeed(.double)
    let expectedLong2x = try #require(
      vm.automaticHighlightTrimRange(for: loadedLong, playbackSpeed: .double)
    )
    #expect(abs(longTrimVM.startSeconds - expectedLong2x.start) <= 0.01)
    #expect(abs(longTrimVM.endSeconds - expectedLong2x.end) <= 0.01)
    #expect(abs(longTrimVM.keptDuration - 10.0) <= 0.01)
    #expect(abs(longTrimVM.keptOutputDuration - 5.0) <= 0.01)
    #expect(abs(longTrimVM.playheadSeconds - expectedLong2x.start) <= 0.01)
    #expect(longTrimVM.hasActiveTrim == false)
    #expect(longTrimVM.resolvedManualTrimRange == nil)

    longTrimVM.setPlaybackSpeed(.normal)
    #expect(abs(longTrimVM.startSeconds - 4.0) <= 0.01)
    #expect(abs(longTrimVM.endSeconds - 9.0) <= 0.01)
    #expect(abs(longTrimVM.keptDuration - 5.0) <= 0.01)
    #expect(abs(longTrimVM.keptOutputDuration - 5.0) <= 0.01)

    // 2. 9s clip under 5s Highlight Mode:
    //    - 1x selects 2.0...7.0s (5.0s output).
    //    - Switching 1x -> 2x expands to full 0.0...9.0s (4.5s output, since 10s source > 9s clip).
    //    - Live player playback at 8.4s clamps/seeks back into 2.0...7.0s when switching 2x -> 1x.
    //    - Switching 1x -> 2x and dragging ONLY End to 8.5s keeps untouched Start at 0.0s (not 2.0s!).
    let loadedMedium = vm.clipState.clips[1]
    let mediumTrimVM = ClipTrimViewModel(
      clip: loadedMedium,
      automaticTrimProvider: { speed in
        return vm.automaticHighlightTrimRange(for: loadedMedium, playbackSpeed: speed)
      }
    )
    defer {
      mediumTrimVM.stopAndReleasePlayer()
    }

    mediumTrimVM.prepareMediaIfNeeded()
    await pollUntilForTesting(description: "mediumTrimVM player installed") {
      return mediumTrimVM.player != nil
    }

    #expect(abs(mediumTrimVM.startSeconds - 2.0) <= 0.01)
    #expect(abs(mediumTrimVM.endSeconds - 7.0) <= 0.01)
    #expect(abs(mediumTrimVM.keptOutputDuration - 5.0) <= 0.01)

    mediumTrimVM.setPlaybackSpeed(.double)
    #expect(abs(mediumTrimVM.startSeconds - 0.0) <= 0.01)
    #expect(abs(mediumTrimVM.endSeconds - 9.0) <= 0.01)
    #expect(abs(mediumTrimVM.keptDuration - 9.0) <= 0.01)
    #expect(abs(mediumTrimVM.keptOutputDuration - 4.5) <= 0.01)
    #expect(mediumTrimVM.resolvedManualTrimRange == nil)

    // Simulate live playback reaching 8.4s inside the 0.0...9.0s 2x window, then switch 2x -> 1x:
    // playheadSeconds and player seek must clamp/rewind into 2.0...7.0s!
    mediumTrimVM.handlePlaybackTick(CMTime(seconds: 8.4, preferredTimescale: 600))
    #expect(abs(mediumTrimVM.playheadSeconds - 8.4) <= 0.01)

    mediumTrimVM.setPlaybackSpeed(.normal)
    #expect(abs(mediumTrimVM.startSeconds - 2.0) <= 0.01)
    #expect(abs(mediumTrimVM.endSeconds - 7.0) <= 0.01)
    #expect(abs(mediumTrimVM.keptOutputDuration - 5.0) <= 0.01)
    #expect(abs(mediumTrimVM.playheadSeconds - 2.0) <= 0.01)
    let soughtTime = try #require(mediumTrimVM.lastSeekPlayerTime)
    #expect(abs(soughtTime.seconds - 2.0) <= 0.01)

    // Switch 1x -> 2x (0.0...9.0s) and drag ONLY the End handle to 8.5s: Start must remain 0.0s!
    mediumTrimVM.setPlaybackSpeed(.double)
    #expect(abs(mediumTrimVM.startSeconds - 0.0) <= 0.01)
    #expect(abs(mediumTrimVM.endSeconds - 9.0) <= 0.01)
    mediumTrimVM.beginScrubbing()
    mediumTrimVM.updateEnd(8.5)
    mediumTrimVM.endScrubbing()

    #expect(abs(mediumTrimVM.startSeconds - 0.0) <= 0.01)
    #expect(abs(mediumTrimVM.endSeconds - 8.5) <= 0.01)
    #expect(mediumTrimVM.hasActiveTrim == true)
    #expect(mediumTrimVM.resolvedManualTrimRange == ClipTrimRange(start: 0.0, end: 8.5))

    // 3. When hasManualTrimOverride == true, setPlaybackSpeed leaves manual trim handles untouched;
    //    after resetTrim(), speed switches resume updating automatic Highlight windows.
    mediumTrimVM.setPlaybackSpeed(.normal)
    #expect(abs(mediumTrimVM.startSeconds - 0.0) <= 0.01)
    #expect(abs(mediumTrimVM.endSeconds - 8.5) <= 0.01)
    #expect(abs(mediumTrimVM.keptOutputDuration - 8.5) <= 0.01)

    mediumTrimVM.setPlaybackSpeed(.onePointFive)
    #expect(abs(mediumTrimVM.startSeconds - 0.0) <= 0.01)
    #expect(abs(mediumTrimVM.endSeconds - 8.5) <= 0.01)
    #expect(abs(mediumTrimVM.keptOutputDuration - (8.5 / 1.5)) <= 0.01)
    #expect(mediumTrimVM.resolvedManualTrimRange == ClipTrimRange(start: 0.0, end: 8.5))

    mediumTrimVM.resetTrim()
    let expectedMedium15x = try #require(
      vm.automaticHighlightTrimRange(for: loadedMedium, playbackSpeed: .onePointFive)
    )
    #expect(abs(mediumTrimVM.startSeconds - expectedMedium15x.start) <= 0.01)
    #expect(abs(mediumTrimVM.endSeconds - expectedMedium15x.end) <= 0.01)
    #expect(mediumTrimVM.resolvedManualTrimRange == nil)

    mediumTrimVM.setPlaybackSpeed(.double)
    #expect(abs(mediumTrimVM.startSeconds - 0.0) <= 0.01)
    #expect(abs(mediumTrimVM.endSeconds - 9.0) <= 0.01)
    #expect(mediumTrimVM.resolvedManualTrimRange == nil)
  }

  @Test("ClipTrimViewModel keeps full untrimmed range while Highlight analysis is in flight, resolves live clipState updates from stale snapshots, and center-scales standalone Highlight trims")
  func clipTrimViewModelInFlightHighlightAnalysisLiveClipLookupAndStandaloneSpeedScaling()
    async throws
  {
    let suiteName = "com.sareshwala.faraaz.montage.tests.trim-inflight.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suiteName)!
    defaults.removePersistentDomain(forName: suiteName)
    defer {
      defaults.removePersistentDomain(forName: suiteName)
    }

    let settings = AppSettings(defaults: defaults)
    settings.autoTrimEnabled = false
    settings.highlightMode = .fiveSeconds

    let longClip = ClipItem(
      fileURL: URL(fileURLWithPath: "/tmp/MontageInput/session/inflight_20s.mov"),
      duration: 20.0,
      naturalSize: CGSize(width: 1080, height: 1920)
    )
    let preSloMoClip = ClipItem(
      fileURL: URL(fileURLWithPath: "/tmp/MontageInput/session/slomo_raw_4s.mov"),
      assetLocalIdentifier: "SLOMO-ASSET-ID",
      hasResolvedPhotoAsset: true,
      duration: 4.0,
      naturalSize: CGSize(width: 1080, height: 1920),
      nominalFrameRate: 240
    )
    let skippedAt2xClip = ClipItem(
      fileURL: URL(fileURLWithPath: "/tmp/MontageInput/session/skipped_9s.mov"),
      duration: 9.0,
      naturalSize: CGSize(width: 1080, height: 1920),
      playbackSpeed: .double
    )

    // Score peaks at 2.0...7.0s on longClip (bins 4..<14) and 10.0...15.0s on the 16.0s Slo-Mo
    // unlocked clip (bins 20..<30).
    var longScores = Array(repeating: 0.10, count: 40)
    for index in 4..<14 {
      longScores[index] = 0.95
    }

    var sloMoScores = Array(repeating: 0.10, count: 32)
    for index in 20..<30 {
      sloMoScores[index] = 0.95
    }

    let gatedAnalyzer = GatedHighlightAnalyzer(
      profilesByClipID: [
        longClip.id: ClipHighlightProfile(untrimmedDuration: 20.0, binScores: longScores),
        preSloMoClip.id: ClipHighlightProfile(untrimmedDuration: 16.0, binScores: sloMoScores),
      ]
    )
    let sloMoSegment = TimeScaledSegment(
      sourceRange: CMTimeRange(
        start: .zero,
        duration: CMTime(seconds: 4.0, preferredTimescale: 600)
      ),
      targetDuration: CMTime(seconds: 16.0, preferredTimescale: 600)
    )
    let preSloMoClipID = preSloMoClip.id
    let mockEngine = MockVideoMergeEngine(
      initialClips: [longClip, preSloMoClip, skippedAt2xClip],
      initialPhotoAuthorizationStatus: .notDetermined,
      prepareClipsHandler: { clips in
        let updated = clips.map { candidate -> ClipItem in
          if candidate.id == preSloMoClipID {
            return ClipItem(
              id: candidate.id,
              fileURL: candidate.fileURL,
              assetLocalIdentifier: candidate.assetLocalIdentifier,
              hasResolvedPhotoAsset: true,
              duration: 16.0,
              naturalSize: candidate.naturalSize,
              nominalFrameRate: candidate.nominalFrameRate,
              scaledSegments: [sloMoSegment]
            )
          } else {
            return candidate
          }
        }
        return (.authorized, updated)
      }
    )

    let vm = ShareExtensionViewModel(
      extensionItems: [NSExtensionItem()],
      settings: settings,
      engine: mockEngine,
      highlightAnalyzer: gatedAnalyzer,
      completionDismissDelayMilliseconds: 0,
      onCancel: {},
      onComplete: {}
    )
    await vm.loadSharedClips()
    await gatedAnalyzer.waitForStartedAnalysis(of: longClip.id)

    #expect(vm.analyzingHighlightClipIDs.contains(longClip.id) == true)
    #expect(vm.clipState.clips[0].highlightTrimRange == nil)

    // 1. Opening ClipTrimViewModel while Highlight analysis is still queued / running keeps
    //    0...untrimmedDuration across 1x -> 2x -> 1x speed switches and handle drag + resetTrim()
    //    instead of jumping to a fabricated centered window (7.5...12.5s).
    let sheetOpenSnapshot = vm.clipState.clips[0]
    let inFlightTrimVM = ClipTrimViewModel(
      clip: sheetOpenSnapshot,
      automaticTrimProvider: { speed in
        return vm.automaticHighlightTrimRange(for: sheetOpenSnapshot, playbackSpeed: speed)
      }
    )
    defer {
      inFlightTrimVM.stopAndReleasePlayer()
    }

    #expect(abs(inFlightTrimVM.startSeconds - 0.0) <= 0.01)
    #expect(abs(inFlightTrimVM.endSeconds - 20.0) <= 0.01)
    #expect(inFlightTrimVM.hasActiveTrim == false)
    #expect(inFlightTrimVM.resolvedManualTrimRange == nil)
    #expect(vm.automaticHighlightTrimRange(for: sheetOpenSnapshot, playbackSpeed: .normal) == nil)
    #expect(vm.automaticHighlightTrimRange(for: sheetOpenSnapshot, playbackSpeed: .double) == nil)

    inFlightTrimVM.setPlaybackSpeed(.double)
    #expect(abs(inFlightTrimVM.startSeconds - 0.0) <= 0.01)
    #expect(abs(inFlightTrimVM.endSeconds - 20.0) <= 0.01)
    #expect(inFlightTrimVM.resolvedManualTrimRange == nil)

    inFlightTrimVM.setPlaybackSpeed(.normal)
    #expect(abs(inFlightTrimVM.startSeconds - 0.0) <= 0.01)
    #expect(abs(inFlightTrimVM.endSeconds - 20.0) <= 0.01)
    #expect(inFlightTrimVM.hasActiveTrim == false)
    #expect(inFlightTrimVM.resolvedManualTrimRange == nil)

    inFlightTrimVM.beginScrubbing()
    inFlightTrimVM.updateStart(3.0)
    inFlightTrimVM.updateEnd(11.0)
    inFlightTrimVM.endScrubbing()
    #expect(inFlightTrimVM.hasActiveTrim == true)
    #expect(inFlightTrimVM.resolvedManualTrimRange == ClipTrimRange(start: 3.0, end: 11.0))

    inFlightTrimVM.resetTrim()
    #expect(abs(inFlightTrimVM.startSeconds - 0.0) <= 0.01)
    #expect(abs(inFlightTrimVM.endSeconds - 20.0) <= 0.01)
    #expect(inFlightTrimVM.hasActiveTrim == false)
    #expect(inFlightTrimVM.resolvedManualTrimRange == nil)

    // Meanwhile, skippedAt2xClip (9.0s at 2x, neither cached nor in analyzingHighlightClipIDs)
    // retains the centered neutral fallback when switched down to 1x inside ClipTrimViewModel.
    let skippedSnapshot = vm.clipState.clips[2]
    #expect(vm.analyzingHighlightClipIDs.contains(skippedSnapshot.id) == false)
    let skippedNeutral1x = try #require(
      vm.automaticHighlightTrimRange(for: skippedSnapshot, playbackSpeed: .normal)
    )
    #expect(abs(skippedNeutral1x.start - 2.0) <= 0.01)
    #expect(abs(skippedNeutral1x.end - 7.0) <= 0.01)

    // 2. Once background Highlight analysis finishes (and foreground PhotoKit Slo-Mo enrichment
    //    updates preSloMoClip from 4.0s -> 16.0s), automaticHighlightTrimRange resolves the live
    //    clipState clip even when passed the stale sheet-open ClipItem snapshots.
    let stalePreSloMoSnapshot = vm.clipState.clips[1]
    let preSloMoTrimVM = ClipTrimViewModel(
      clip: stalePreSloMoSnapshot,
      automaticTrimProvider: { speed in
        return vm.automaticHighlightTrimRange(for: stalePreSloMoSnapshot, playbackSpeed: speed)
      }
    )
    defer {
      preSloMoTrimVM.stopAndReleasePlayer()
    }

    gatedAnalyzer.resumeAnalysis(of: longClip.id)
    for _ in 0..<40 {
      if !vm.isAnalyzingHighlights {
        break
      }

      try? await Task.sleep(for: .milliseconds(10))
    }

    let resolvedLong1x = try #require(
      vm.automaticHighlightTrimRange(for: sheetOpenSnapshot, playbackSpeed: .normal)
    )
    #expect(abs(resolvedLong1x.start - 2.0) <= 0.01)
    #expect(abs(resolvedLong1x.end - 7.0) <= 0.01)

    let resolvedLong2x = try #require(
      vm.automaticHighlightTrimRange(for: sheetOpenSnapshot, playbackSpeed: .double)
    )
    #expect(abs(resolvedLong2x.start - 2.0) <= 0.01)
    #expect(abs(resolvedLong2x.end - 12.0) <= 0.01)

    inFlightTrimVM.setPlaybackSpeed(.double)
    #expect(abs(inFlightTrimVM.startSeconds - resolvedLong2x.start) <= 0.01)
    #expect(abs(inFlightTrimVM.endSeconds - resolvedLong2x.end) <= 0.01)
    inFlightTrimVM.setPlaybackSpeed(.normal)
    #expect(abs(inFlightTrimVM.startSeconds - 2.0) <= 0.01)
    #expect(abs(inFlightTrimVM.endSeconds - 7.0) <= 0.01)

    // Simulate foreground PhotoKit Slo-Mo enrichment stretching preSloMoClip from 4.0s -> 16.0s.
    mockEngine.setPhotoLibraryAuthorizationStatus(.authorized)
    vm.refreshSettingsFromForeground()
    await gatedAnalyzer.waitForStartedAnalysis(of: preSloMoClip.id)
    gatedAnalyzer.resumeAnalysis(of: preSloMoClip.id)
    for _ in 0..<40 {
      if !vm.isAnalyzingHighlights, vm.clipState.clips[1].untrimmedDuration > 15.0 {
        break
      }

      try? await Task.sleep(for: .milliseconds(10))
    }

    let resolvedSloMo1x = try #require(
      vm.automaticHighlightTrimRange(for: stalePreSloMoSnapshot, playbackSpeed: .normal)
    )
    #expect(abs(resolvedSloMo1x.start - 10.0) <= 0.01)
    #expect(abs(resolvedSloMo1x.end - 15.0) <= 0.01)

    // Pre-existing ClipTrimViewModel opened on the 4.0s snapshot clamps safely to 0...4.0s.
    preSloMoTrimVM.setPlaybackSpeed(.onePointFive)
    #expect(preSloMoTrimVM.startSeconds >= 0.0)
    #expect(preSloMoTrimVM.endSeconds <= preSloMoTrimVM.untrimmedDuration + 0.001)
    preSloMoTrimVM.resetTrim()
    #expect(abs(preSloMoTrimVM.startSeconds - 0.0) <= 0.01)
    #expect(abs(preSloMoTrimVM.endSeconds - 4.0) <= 0.01)

    // Uncached existing highlightTrimRange on live clipState also center-scales across speeds.
    let uncached20sClip = ClipItem(
      fileURL: URL(fileURLWithPath: "/tmp/MontageInput/session/pretrimmed_20s.mov"),
      duration: 20.0,
      naturalSize: CGSize(width: 1080, height: 1920),
      highlightTrimRange: ClipTrimRange(start: 2.0, end: 7.0)
    )
    let uncachedVM = ShareExtensionViewModel(
      extensionItems: [],
      settings: settings,
      engine: MockVideoMergeEngine(initialClips: [uncached20sClip]),
      completionDismissDelayMilliseconds: 0,
      onCancel: {},
      onComplete: {}
    )
    uncachedVM.clipState.load([uncached20sClip])
    let staleUncachedSnapshot = ClipItem(
      id: uncached20sClip.id,
      fileURL: uncached20sClip.fileURL,
      duration: 20.0,
      naturalSize: uncached20sClip.naturalSize
    )
    #expect(
      uncachedVM.automaticHighlightTrimRange(for: staleUncachedSnapshot, playbackSpeed: .normal)
        == ClipTrimRange(start: 2.0, end: 7.0)
    )
    let uncachedScaled15x = try #require(
      uncachedVM.automaticHighlightTrimRange(
        for: staleUncachedSnapshot,
        playbackSpeed: .onePointFive
      )
    )
    #expect(abs(uncachedScaled15x.start - 0.75) <= 0.01)
    #expect(abs(uncachedScaled15x.end - 8.25) <= 0.01)
    let uncachedScaled2x = try #require(
      uncachedVM.automaticHighlightTrimRange(for: staleUncachedSnapshot, playbackSpeed: .double)
    )
    #expect(abs(uncachedScaled2x.start - 0.0) <= 0.01)
    #expect(abs(uncachedScaled2x.end - 10.0) <= 0.01)

    // 3. Standalone ClipTrimViewModel (`automaticTrimProvider == nil`) center-scales
    //    `clip.highlightTrimRange` across speed changes and returns `nil` when scaled window >= clip.
    let standaloneLongTrimVM = ClipTrimViewModel(clip: uncached20sClip)
    defer {
      standaloneLongTrimVM.stopAndReleasePlayer()
    }

    #expect(abs(standaloneLongTrimVM.startSeconds - 2.0) <= 0.01)
    #expect(abs(standaloneLongTrimVM.endSeconds - 7.0) <= 0.01)

    standaloneLongTrimVM.setPlaybackSpeed(.onePointFive)
    #expect(abs(standaloneLongTrimVM.startSeconds - 0.75) <= 0.01)
    #expect(abs(standaloneLongTrimVM.endSeconds - 8.25) <= 0.01)
    #expect(abs(standaloneLongTrimVM.keptOutputDuration - 5.0) <= 0.01)

    standaloneLongTrimVM.setPlaybackSpeed(.double)
    #expect(abs(standaloneLongTrimVM.startSeconds - 0.0) <= 0.01)
    #expect(abs(standaloneLongTrimVM.endSeconds - 10.0) <= 0.01)
    #expect(abs(standaloneLongTrimVM.keptOutputDuration - 5.0) <= 0.01)

    standaloneLongTrimVM.setPlaybackSpeed(.normal)
    #expect(abs(standaloneLongTrimVM.startSeconds - 2.0) <= 0.01)
    #expect(abs(standaloneLongTrimVM.endSeconds - 7.0) <= 0.01)

    let standalone9sClip = ClipItem(
      fileURL: URL(fileURLWithPath: "/tmp/MontageInput/session/standalone_9s.mov"),
      duration: 9.0,
      naturalSize: CGSize(width: 1080, height: 1920),
      highlightTrimRange: ClipTrimRange(start: 2.0, end: 7.0)
    )
    let standalone9sTrimVM = ClipTrimViewModel(clip: standalone9sClip)
    defer {
      standalone9sTrimVM.stopAndReleasePlayer()
    }

    standalone9sTrimVM.setPlaybackSpeed(.double)
    #expect(abs(standalone9sTrimVM.startSeconds - 0.0) <= 0.01)
    #expect(abs(standalone9sTrimVM.endSeconds - 9.0) <= 0.01)
    standalone9sTrimVM.setPlaybackSpeed(.normal)
    #expect(abs(standalone9sTrimVM.startSeconds - 2.0) <= 0.01)
    #expect(abs(standalone9sTrimVM.endSeconds - 7.0) <= 0.01)

    let standalone2xClip = ClipItem(
      fileURL: URL(fileURLWithPath: "/tmp/MontageInput/session/standalone_2x_20s.mov"),
      duration: 20.0,
      naturalSize: CGSize(width: 1080, height: 1920),
      playbackSpeed: .double,
      highlightTrimRange: ClipTrimRange(start: 5.0, end: 15.0)
    )
    let standalone2xTrimVM = ClipTrimViewModel(clip: standalone2xClip)
    defer {
      standalone2xTrimVM.stopAndReleasePlayer()
    }

    standalone2xTrimVM.setPlaybackSpeed(.normal)
    #expect(abs(standalone2xTrimVM.startSeconds - 7.5) <= 0.01)
    #expect(abs(standalone2xTrimVM.endSeconds - 12.5) <= 0.01)
    #expect(abs(standalone2xTrimVM.keptOutputDuration - 5.0) <= 0.01)
  }
}

private nonisolated final class GatedHighlightAnalyzer: HighlightWindowAnalyzing, @unchecked Sendable
{
  private let profilesByClipID: [UUID: ClipHighlightProfile]
  private let lock = NSLock()
  private var startedClipIDs: Set<UUID> = []
  private var startWaiters: [UUID: [OnceTestResumeGate]] = [:]
  private var resumeGates: [UUID: OnceTestResumeGate] = [:]

  init(profilesByClipID: [UUID: ClipHighlightProfile]) {
    self.profilesByClipID = profilesByClipID
  }

  func analyzeClipProfile(for clip: ClipItem) async -> ClipHighlightProfile {
    let resumeGate = OnceTestResumeGate()
    let waitersToNotify = lock.withLock { () -> [OnceTestResumeGate] in
      startedClipIDs.insert(clip.id)
      resumeGates[clip.id] = resumeGate
      return startWaiters.removeValue(forKey: clip.id) ?? []
    }

    for waiter in waitersToNotify {
      _ = waiter.tryResume(didSucceed: true)
    }

    _ = await withCheckedContinuation { continuation in
      resumeGate.install(continuation)
    }

    return profilesByClipID[clip.id]
      ?? ClipHighlightProfile.neutral(untrimmedDuration: clip.untrimmedDuration)
  }

  func waitForStartedAnalysis(
    of clipID: UUID,
    timeoutSeconds: TimeInterval = 5.0,
    sourceLocation: SourceLocation = #_sourceLocation
  ) async {
    let waiter = lock.withLock { () -> OnceTestResumeGate? in
      if startedClipIDs.contains(clipID) {
        return nil
      }

      let gate = OnceTestResumeGate()
      startWaiters[clipID, default: []].append(gate)
      return gate
    }

    guard let waiter else {
      return
    }

    let timeoutTask = Task {
      try? await Task.sleep(for: .seconds(timeoutSeconds))
      _ = waiter.tryResume(didSucceed: false)
    }
    let completed = await withCheckedContinuation { continuation in
      waiter.install(continuation)
    }
    timeoutTask.cancel()

    if !completed {
      Issue.record(
        "Timed out after \(timeoutSeconds)s waiting for highlight analysis of \(clipID)",
        sourceLocation: sourceLocation
      )
    }
  }

  func resumeAnalysis(of clipID: UUID) {
    let gate = lock.withLock { () -> OnceTestResumeGate? in
      return resumeGates.removeValue(forKey: clipID)
    }
    _ = gate?.tryResume(didSucceed: true)
  }

  func hasStartedAnalysis(of clipID: UUID) -> Bool {
    return lock.withLock {
      if startedClipIDs.contains(clipID) {
        return true
      } else {
        return false
      }
    }
  }
}

private nonisolated final class StubAudioFileImporter: AudioFileImporting, @unchecked Sendable {
  private let lock = NSLock()
  private var outcomes: [Result<ImportedAudioFile, Error>]
  private var cleaned: [URL] = []

  init(outcomes: [Result<ImportedAudioFile, Error>]) {
    self.outcomes = outcomes
  }

  func importAudioFile(from sourceURL: URL) async throws -> ImportedAudioFile {
    let result = lock.withLock { () -> Result<ImportedAudioFile, Error> in
      if outcomes.isEmpty {
        return .failure(AudioImportError.unreadableAudioFile)
      }

      return outcomes.removeFirst()
    }
    return try result.get()
  }

  func refreshHeartbeat(for stagedURL: URL) {}

  func cleanupImportedAudioFile(at stagedURL: URL) {
    lock.withLock {
      cleaned.append(stagedURL)
    }
  }

  func cleanedURLs() -> [URL] {
    return lock.withLock {
      return cleaned
    }
  }
}

private nonisolated final class StubHighlightAnalyzer: HighlightWindowAnalyzing, @unchecked Sendable
{
  private let profilesByClipID: [UUID: ClipHighlightProfile]
  private let lock = NSLock()
  private var counts: [UUID: Int] = [:]

  init(profilesByClipID: [UUID: ClipHighlightProfile]) {
    self.profilesByClipID = profilesByClipID
  }

  func analyzeClipProfile(for clip: ClipItem) async -> ClipHighlightProfile {
    lock.withLock {
      counts[clip.id, default: 0] += 1
    }

    return profilesByClipID[clip.id]
      ?? ClipHighlightProfile.neutral(untrimmedDuration: clip.untrimmedDuration)
  }

  func callCount(for id: UUID) -> Int {
    return lock.withLock {
      return counts[id, default: 0]
    }
  }
}

private nonisolated final class DurationAwareHighlightAnalyzer: HighlightWindowAnalyzing,
  @unchecked Sendable
{
  private let lock = NSLock()
  private var durationsByClipID: [UUID: [TimeInterval]] = [:]

  func analyzeClipProfile(for clip: ClipItem) async -> ClipHighlightProfile {
    lock.withLock {
      durationsByClipID[clip.id, default: []].append(clip.untrimmedDuration)
    }

    let binCount = max(1, Int(ceil(clip.untrimmedDuration / ClipHighlightProfile.binDuration)))
    var scores = Array(repeating: 0.2, count: binCount)
    let midIndex = binCount / 2
    scores[midIndex] = 0.95
    return ClipHighlightProfile(
      untrimmedDuration: clip.untrimmedDuration,
      binScores: scores
    )
  }

  func analyzedDurations(for id: UUID) -> [TimeInterval] {
    return lock.withLock {
      return durationsByClipID[id, default: []]
    }
  }
}

// MARK: - Deterministic Mock Engine

private actor MockVideoMergeEngine: VideoMerging {
  enum AddClipsStep: Sendable {
    case suspendThenReturn([ClipItem])
  }

  private let initialClips: [ClipItem]
  private let addedClips: [ClipItem]
  private let initialLoadError: (any Error)?
  private var addClipsError: (any Error)?
  private var mergeError: (any Error)?

  private var queuedAddSteps: [AddClipsStep] = []
  private var suspendedAddContinuations: [CheckedContinuation<Void, Never>] = []
  private var suspendedAddWaiters: [(target: Int, gate: OnceTestResumeGate)] = []
  private var totalSuspendedAdds = 0
  private var shouldSuspendInitialLoad = false
  private var suspendedInitialLoadContinuation: CheckedContinuation<Void, Never>?
  private var initialLoadWaiters: [OnceTestResumeGate] = []
  private var shouldSuspendSourceDelete = false
  private var suspendedSourceDeleteContinuation: CheckedContinuation<Void, Never>?
  private var sourceDeleteWaiters: [OnceTestResumeGate] = []

  private let singleCleanupRecorder = LockedRecorder<UUID>()
  private let allCleanupRecorder = LockedRecorder<[UUID]>()
  private let heartbeatRecorder = LockedRecorder<[UUID]>()
  private let photoAuthStatusBox: LockedValue<PHAuthorizationStatus>
  private let prepareClipsHandler:
    (@Sendable ([ClipItem]) async throws -> (PHAuthorizationStatus, [ClipItem]))?

  private(set) var lastAddedProviderCount: Int?
  private(set) var lastAddedAssetIdentifiers: [String?]?
  private(set) var lastMergeConfiguration: MergeConfiguration?
  private(set) var lastMergedClips: [ClipItem] = []
  private(set) var deletedSourceAssetIdentifiers: [String] = []
  private(set) var capturedPhaseCallback: (@Sendable (MergePhase) -> Void)?
  private let sourceCleanupOutcome: SourceCleanupExecutionResult?

  init(
    initialClips: [ClipItem],
    addedClips: [ClipItem] = [],
    initialLoadError: (any Error)? = nil,
    mergeError: (any Error)? = nil,
    sourceCleanupOutcome: SourceCleanupExecutionResult? = nil,
    initialPhotoAuthorizationStatus: PHAuthorizationStatus = .authorized,
    prepareClipsHandler:
      (@Sendable ([ClipItem]) async throws -> (PHAuthorizationStatus, [ClipItem]))? = nil
  ) {
    self.initialClips = initialClips
    self.addedClips = addedClips
    self.initialLoadError = initialLoadError
    self.mergeError = mergeError
    self.sourceCleanupOutcome = sourceCleanupOutcome
    self.photoAuthStatusBox = LockedValue(initialPhotoAuthorizationStatus)
    self.prepareClipsHandler = prepareClipsHandler
  }

  func setAddClipsError(_ error: (any Error)?) {
    addClipsError = error
  }

  func setMergeError(_ error: (any Error)?) {
    mergeError = error
  }

  func enqueueAddClipsStep(_ step: AddClipsStep) {
    queuedAddSteps.append(step)
  }

  func waitForSuspendedAddCount(
    _ count: Int,
    timeoutSeconds: TimeInterval = 5.0,
    sourceLocation: SourceLocation = #_sourceLocation
  ) async {
    if totalSuspendedAdds >= count {
      return
    }

    let gate = OnceTestResumeGate()
    suspendedAddWaiters.append((count, gate))
    let timeoutTask = Task {
      try? await Task.sleep(for: .seconds(timeoutSeconds))
      _ = gate.tryResume(didSucceed: false)
    }
    let completed = await withCheckedContinuation { continuation in
      gate.install(continuation)
    }
    timeoutTask.cancel()

    if !completed {
      Issue.record(
        "Timed out after \(timeoutSeconds)s waiting for \(count) suspended addClips call(s)",
        sourceLocation: sourceLocation
      )
    }
  }

  func resumeOldestSuspendedAdd() {
    guard !suspendedAddContinuations.isEmpty else {
      return
    }

    let continuation = suspendedAddContinuations.removeFirst()
    continuation.resume()
  }

  func setSuspendInitialLoad(_ suspend: Bool) {
    shouldSuspendInitialLoad = suspend
  }

  func waitForSuspendedInitialLoad(
    timeoutSeconds: TimeInterval = 5.0,
    sourceLocation: SourceLocation = #_sourceLocation
  ) async {
    if suspendedInitialLoadContinuation != nil {
      return
    }

    let gate = OnceTestResumeGate()
    initialLoadWaiters.append(gate)
    let timeoutTask = Task {
      try? await Task.sleep(for: .seconds(timeoutSeconds))
      _ = gate.tryResume(didSucceed: false)
    }
    let completed = await withCheckedContinuation { continuation in
      gate.install(continuation)
    }
    timeoutTask.cancel()

    if !completed {
      Issue.record(
        "Timed out after \(timeoutSeconds)s waiting for suspended initial loadClips call",
        sourceLocation: sourceLocation
      )
    }
  }

  func resumeSuspendedInitialLoad() {
    let continuation = suspendedInitialLoadContinuation
    suspendedInitialLoadContinuation = nil
    continuation?.resume()
  }

  func setSuspendSourceDelete(_ suspend: Bool) {
    shouldSuspendSourceDelete = suspend
  }

  func waitForSuspendedSourceDelete(
    timeoutSeconds: TimeInterval = 5.0,
    sourceLocation: SourceLocation = #_sourceLocation
  ) async {
    if suspendedSourceDeleteContinuation != nil {
      return
    }

    let gate = OnceTestResumeGate()
    sourceDeleteWaiters.append(gate)
    let timeoutTask = Task {
      try? await Task.sleep(for: .seconds(timeoutSeconds))
      _ = gate.tryResume(didSucceed: false)
    }
    let completed = await withCheckedContinuation { continuation in
      gate.install(continuation)
    }
    timeoutTask.cancel()

    if !completed {
      Issue.record(
        "Timed out after \(timeoutSeconds)s waiting for suspended source delete call",
        sourceLocation: sourceLocation
      )
    }
  }

  func resumeSuspendedSourceDelete() {
    let continuation = suspendedSourceDeleteContinuation
    suspendedSourceDeleteContinuation = nil
    continuation?.resume()
  }

  nonisolated var cleanedSingleClipIDs: [UUID] {
    singleCleanupRecorder.snapshot()
  }

  nonisolated var cleanedAllClipIDs: [UUID] {
    allCleanupRecorder.snapshot().last ?? []
  }

  nonisolated var heartbeatClipBatches: [[UUID]] {
    heartbeatRecorder.snapshot()
  }

  func loadClips(
    from extensionItems: [NSExtensionItem],
    maxCount: Int?,
    onProgress: (@Sendable (Int, Int) -> Void)?
  ) async throws -> [ClipItem] {
    if shouldSuspendInitialLoad {
      await withCheckedContinuation { continuation in
        suspendedInitialLoadContinuation = continuation
        for waiter in initialLoadWaiters {
          _ = waiter.tryResume(didSucceed: true)
        }

        initialLoadWaiters.removeAll()
      }
    }

    if let initialLoadError {
      throw initialLoadError
    }

    let clamped: [ClipItem]
    if let maxCount {
      clamped = Array(initialClips.prefix(max(0, maxCount)))
    } else {
      clamped = initialClips
    }

    for index in clamped.indices {
      onProgress?(index + 1, clamped.count)
    }

    return clamped
  }

  func loadClips(
    from providers: [NSItemProvider],
    assetIdentifiers: [String?],
    maxCount: Int?,
    onProgress: (@Sendable (Int, Int) -> Void)?
  ) async throws -> [ClipItem] {
    let effectiveCount: Int
    if let maxCount {
      effectiveCount = min(providers.count, max(0, maxCount))
    } else {
      effectiveCount = providers.count
    }

    lastAddedProviderCount = effectiveCount
    lastAddedAssetIdentifiers = Array(assetIdentifiers.prefix(effectiveCount))

    if !queuedAddSteps.isEmpty {
      let step = queuedAddSteps.removeFirst()
      switch step {
      case .suspendThenReturn(let clips):
        await withCheckedContinuation { continuation in
          suspendedAddContinuations.append(continuation)
          totalSuspendedAdds += 1
          notifySuspendedAddWaiters()
        }
        if let maxCount {
          return Array(clips.prefix(max(0, maxCount)))
        } else {
          return clips
        }
      }
    }

    if let addClipsError {
      throw addClipsError
    }

    if let maxCount {
      return Array(addedClips.prefix(max(0, maxCount)))
    } else {
      return addedClips
    }
  }

  nonisolated func photoLibraryAuthorizationStatus() -> PHAuthorizationStatus {
    return photoAuthStatusBox.value
  }

  nonisolated func setPhotoLibraryAuthorizationStatus(_ status: PHAuthorizationStatus) {
    photoAuthStatusBox.value = status
  }

  func prepareClipsForMerge(clips: [ClipItem]) async throws -> [ClipItem] {
    if let prepareClipsHandler {
      let (nextStatus, prepared) = try await prepareClipsHandler(clips)
      photoAuthStatusBox.value = nextStatus
      return prepared
    }

    return clips
  }

  func mergeAndSave(
    clips: [ClipItem],
    configuration: MergeConfiguration,
    onPhaseChange: (@Sendable (MergePhase) -> Void)?
  ) async throws -> MergeResult {
    lastMergedClips = clips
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
    let result = try await performSourceAssetCleanup(localIdentifiers: localIdentifiers)
    return result.didDeleteAssets
  }

  func performSourceAssetCleanup(
    localIdentifiers: [String]
  ) async throws -> SourceCleanupExecutionResult {
    deletedSourceAssetIdentifiers = localIdentifiers
    if shouldSuspendSourceDelete {
      await withCheckedContinuation { continuation in
        suspendedSourceDeleteContinuation = continuation
        for waiter in sourceDeleteWaiters {
          _ = waiter.tryResume(didSucceed: true)
        }

        sourceDeleteWaiters.removeAll()
      }
    }

    if let sourceCleanupOutcome {
      return sourceCleanupOutcome
    }

    return .deleted(count: localIdentifiers.count)
  }

  nonisolated func refreshTemporaryFilesHeartbeat(for clips: [ClipItem]) {
    heartbeatRecorder.record(clips.map(\.id))
  }

  nonisolated func cleanupTemporaryFile(for clip: ClipItem) {
    singleCleanupRecorder.record(clip.id)
  }

  nonisolated func cleanupTemporaryFiles(for clips: [ClipItem]) {
    allCleanupRecorder.record(clips.map(\.id))
  }

  private func notifySuspendedAddWaiters() {
    var remaining: [(target: Int, gate: OnceTestResumeGate)] = []
    for waiter in suspendedAddWaiters {
      if totalSuspendedAdds >= waiter.target {
        _ = waiter.gate.tryResume(didSucceed: true)
      } else {
        remaining.append(waiter)
      }
    }

    suspendedAddWaiters = remaining
  }
}
