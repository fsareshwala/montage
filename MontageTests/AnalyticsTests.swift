import CoreGraphics
import CoreLocation
import Foundation
import Photos
import PhotosUI
import SwiftUI
import Testing
import UIKit

@testable import Montage

/// Thread-safe test double recording all analytics events and user properties in emission order.
private final class RecordingAnalyticsLogger: AnalyticsLogging, @unchecked Sendable {
  private let lock = NSLock()
  private var recordedEvents: [AnalyticsEvent] = []
  private var recordedUserProperties: [AnalyticsUserProperty] = []

  func log(_ event: AnalyticsEvent) {
    lock.lock()
    recordedEvents.append(event)
    lock.unlock()
  }

  func setUserProperty(_ property: AnalyticsUserProperty) {
    lock.lock()
    recordedUserProperties.append(property)
    lock.unlock()
  }

  func eventsSnapshot() -> [AnalyticsEvent] {
    lock.lock()
    defer { lock.unlock() }
    return recordedEvents
  }

  func userPropertiesSnapshot() -> [AnalyticsUserProperty] {
    lock.lock()
    defer { lock.unlock() }
    return recordedUserProperties
  }
}

/// Minimal mock merge engine for deterministic `ShareExtensionViewModel` analytics tests.
private actor AnalyticsTestMergeEngine: VideoMerging {
  var clipsToLoad: [ClipItem]
  var pickedClipsToLoad: [ClipItem]
  var loadError: Error?
  var mergeResult: MergeResult
  var mergeError: Error?
  var deleteSourceOutcome: Result<Bool, Error>

  init(
    clipsToLoad: [ClipItem] = [],
    pickedClipsToLoad: [ClipItem] = [],
    loadError: Error? = nil,
    mergeResult: MergeResult = MergeResult(
      savedAssetIdentifier: "saved-id",
      outputDuration: 24.0,
      sourceAssetIdentifiers: ["asset-1", "asset-2"],
      trimmedDuration: 0,
      exportPreset: .passthrough,
      wasPassthroughEligible: true,
      usedFallbackPreset: false,
      exportDurationMilliseconds: 185,
      preservedCreationDate: true,
      preservedLocation: true
    ),
    mergeError: Error? = nil,
    deleteSourceOutcome: Result<Bool, Error> = .success(true)
  ) {
    self.clipsToLoad = clipsToLoad
    self.pickedClipsToLoad = pickedClipsToLoad
    self.loadError = loadError
    self.mergeResult = mergeResult
    self.mergeError = mergeError
    self.deleteSourceOutcome = deleteSourceOutcome
  }

  func loadClips(
    from extensionItems: [NSExtensionItem],
    maxCount: Int?,
    onProgress: (@Sendable (Int, Int) -> Void)?
  ) async throws -> [ClipItem] {
    if let loadError {
      throw loadError
    }

    let clamped: [ClipItem]
    if let maxCount {
      clamped = Array(clipsToLoad.prefix(max(0, maxCount)))
    } else {
      clamped = clipsToLoad
    }

    onProgress?(clamped.count, clamped.count)
    return clamped
  }

  func loadClips(
    from providers: [NSItemProvider],
    assetIdentifiers: [String?],
    maxCount: Int?,
    onProgress: (@Sendable (Int, Int) -> Void)?
  ) async throws -> [ClipItem] {
    if let loadError {
      throw loadError
    }

    if let maxCount {
      return Array(pickedClipsToLoad.prefix(max(0, maxCount)))
    } else {
      return pickedClipsToLoad
    }
  }

  func mergeAndSave(
    clips: [ClipItem],
    configuration: MergeConfiguration,
    onPhaseChange: (@Sendable (MergePhase) -> Void)?
  ) async throws -> MergeResult {
    onPhaseChange?(.preparing)
    onPhaseChange?(.merging(0.5))
    if let mergeError {
      throw mergeError
    }

    onPhaseChange?(.saving)
    return mergeResult
  }

  func deleteSourceAssets(localIdentifiers: [String]) async throws -> Bool {
    return try deleteSourceOutcome.get()
  }

  nonisolated func cleanupTemporaryFile(for clip: ClipItem) {}

  nonisolated func cleanupTemporaryFiles(for clips: [ClipItem]) {}
}

@Suite("Google Analytics Telemetry & App Group Event Relay")
struct AnalyticsTests {

  private static func isValidGA4Identifier(_ identifier: String) -> Bool {
    guard let first = identifier.unicodeScalars.first else {
      return false
    }

    let startsWithLowerLetter = first.value >= 97 && first.value <= 122
    guard startsWithLowerLetter else {
      return false
    }

    let reservedPrefixes = ["firebase_", "google_", "ga_"]
    for prefix in reservedPrefixes {
      if identifier.hasPrefix(prefix) {
        return false
      }
    }

    for scalar in identifier.unicodeScalars {
      let isLowerAlpha = scalar.value >= 97 && scalar.value <= 122
      let isDigit = scalar.value >= 48 && scalar.value <= 57
      let isUnderscore = scalar.value == 95
      if !isLowerAlpha && !isDigit && !isUnderscore {
        return false
      }
    }

    return true
  }

  private static var sampleEventsCoveringAllCases: [AnalyticsEvent] {
    let config = MergeConfiguration(
      transitionStyle: .crossDissolve,
      deleteSourceClipsAfterMerge: true,
      autoTrimEnabled: true,
      autoTrimInterval: .fifteenSeconds
    )

    return [
      .screenView(screenName: "host_settings", screenClass: "ContentView"),
      .settingChanged(
        setting: .transitionStyle,
        value: "cross_dissolve",
        previousValue: "none"
      ),
      .photoAccessBannerShown(status: .limited),
      .openSystemSettingsTapped(status: .denied),
      .aboutActionTapped(.privacyPolicy),
      .ratingPromptAction(action: .rateTapped, completedMergeCount: 3),
      .otherAppTapped(appName: "Forecash"),
      .hostSelectVideosTapped,
      .presetAction(action: .created, presetCount: 1, hasCustomMusic: true),
      .shareSheetOpened(
        ShareSheetOpenedPayload(
          initialClipCount: 3,
          mode: .multiClipMerge,
          totalInputDuration: 42.4,
          referenceOrientation: .portrait,
          orientationMismatchCount: 1,
          hasHeavyTrimWarning: true,
          hasSingleClipTrimWarning: false,
          configuration: config,
          loadDurationMilliseconds: 95
        )
      ),
      .shareLoadFailed(source: .initialShare, errorCategory: "unreadable_video"),
      .shareWarningShown(
        kind: .heavyTrim,
        clipCount: 3,
        mismatchCount: 1,
        completelyRemovedCount: 1
      ),
      .shareClipsReordered(
        clipCount: 3,
        resolvedOrientationMismatch: true,
        resolvedHeavyTrim: false
      ),
      .shareClipRemoved(
        remainingClipCount: 2,
        wasOrientationMismatched: true,
        wasHeavilyTrimmed: false,
        resolvedOrientationMismatch: true
      ),
      .shareAddVideoTapped(
        currentClipCount: 2,
        remainingCapacity: 28,
        autoTrimInterval: .fifteenSeconds
      ),
      .shareVideosAdded(
        addedClipCount: 1,
        totalClipCount: 3,
        resolvedHeavyTrim: true
      ),
      .shareAutoTrimToggled(
        isEnabledForMerge: false,
        clipCount: 3,
        autoTrimInterval: .fifteenSeconds
      ),
      .shareHighlightModeChanged(
        mode: .fiveSeconds,
        clipCount: 3
      ),
      .shareBackgroundMusicChanged(
        selection: BackgroundMusicSelection.builtIn(.warmAcoustic).analyticsValue,
        clipCount: 3
      ),
      .sharePresetSelected(
        isNone: false,
        clipCount: 3
      ),
      .shareClipMuteToggled(
        isMuted: true,
        mutedClipCount: 1,
        clipCount: 3
      ),
      .shareClipTrimmed(
        isReset: false,
        trimmedClipCount: 1,
        clipCount: 3
      ),
      .sharePreviewOpened(
        clipCount: 3,
        estimatedDuration: 30.0
      ),
      .shareDismissed(
        ShareDismissedPayload(
          clipCount: 2,
          initialClipCount: 3,
          wasMerging: false,
          canSave: true,
          hadOrientationWarning: true,
          hadHeavyTrimWarning: false,
          reorderedCount: 1,
          removedCount: 1,
          addedClipsCount: 0
        )
      ),
      .mergeStarted(
        MergeStartedPayload(
          mode: .multiClipMerge,
          clipCount: 3,
          estimatedOutputDuration: 30.0,
          configuration: config,
          isAutoTrimSkippedOverride: false,
          hasOrientationMismatch: false,
          hasHeavyTrimWarning: false
        )
      ),
      .mergeCompleted(
        MergeCompletedPayload(
          mode: .multiClipMerge,
          clipCount: 3,
          outputDuration: 30.0,
          trimmedDuration: 6.5,
          configuration: config,
          isAutoTrimSkippedOverride: false,
          exportPreset: .highestQuality,
          wasPassthroughEligible: false,
          usedFallbackPreset: false,
          exportDurationMilliseconds: 1420,
          preservedCreationDate: true,
          preservedLocation: true,
          matchedPhotoAssetsCount: 3,
          hadOrientationMismatch: false,
          reorderedCount: 1,
          removedCount: 0,
          addedClipsCount: 1
        )
      ),
      .mergeFailed(
        mode: .multiClipMerge,
        clipCount: 3,
        configuration: config,
        errorCategory: "export_failed"
      ),
      .sourceCleanupPrompted(outcome: .confirmed, sourceClipCount: 3),
      .shortcutMergeExecuted(
        outcome: .succeeded,
        clipCount: 3,
        usedPreset: true,
        highlightMode: .threeSeconds,
        backgroundMusic: BuiltInMusicMood.warmAcoustic.rawValue
      ),
    ]
  }

  @Test("Every AnalyticsEvent and AnalyticsUserProperty conforms to GA4 naming and size limits")
  func eventAndUserPropertySchemaConformsToGA4Limits() {
    let events = Self.sampleEventsCoveringAllCases
    #expect(events.count == 29)

    let uniqueEventNames = Set(events.map(\.name))
    #expect(uniqueEventNames.count == 29)

    for event in events {
      #expect(event.name.count <= AnalyticsEvent.maxNameLength)
      #expect(Self.isValidGA4Identifier(event.name))

      let parameters = event.firebaseParameters
      #expect(parameters.count <= AnalyticsEvent.maxParameterCount)

      for (key, value) in parameters {
        #expect(key.count <= AnalyticsEvent.maxNameLength)
        #expect(Self.isValidGA4Identifier(key))

        if let stringValue = value as? String {
          #expect(stringValue.count <= AnalyticsParameterValue.maxStringLength)
        }
      }
    }

    let longStringValue = AnalyticsParameterValue.string(String(repeating: "x", count: 160))
    let truncated = longStringValue.firebaseValue as? String
    #expect(truncated?.count == AnalyticsParameterValue.maxStringLength)

    let allProperties: [AnalyticsUserProperty] = [
      .preferredClipOrder(.chronological),
      .preferredTransitionStyle(.dipToBlack),
      .preferredBlurredBackgroundFillEnabled(true),
      .preferredDateAndLocationStampsEnabled(false),
      .preferredAutoTrimEnabled(true),
      .preferredAutoTrimInterval(.thirtySeconds),
      .preferredHighlightMode(.fiveSeconds),
      .preferredSourceCleanupEnabled(false),
      .photoAuthorizationStatus(.authorized),
    ]

    for property in allProperties {
      #expect(property.name.count <= AnalyticsUserProperty.maxNameLength)
      #expect(Self.isValidGA4Identifier(property.name))
      #expect(property.value.count <= AnalyticsUserProperty.maxValueLength)
      #expect(!property.value.isEmpty)
    }

    for aboutAction in AnalyticsAboutAction.allCases {
      #expect(Self.isValidGA4Identifier(aboutAction.rawValue))
      #expect(aboutAction.rawValue.count <= AnalyticsParameterValue.maxStringLength)
    }

    for ratingAction in RatingPromptAction.allCases {
      #expect(Self.isValidGA4Identifier(ratingAction.rawValue))
      #expect(ratingAction.rawValue.count <= AnalyticsParameterValue.maxStringLength)
    }

    for source in ShareClipLoadSource.allCases {
      #expect(Self.isValidGA4Identifier(source.rawValue))
      #expect(source.rawValue.count <= AnalyticsParameterValue.maxStringLength)
    }

    for action in PresetAnalyticsAction.allCases {
      #expect(Self.isValidGA4Identifier(action.rawValue))
      #expect(action.rawValue.count <= AnalyticsParameterValue.maxStringLength)
    }

    for outcome in ShortcutMergeOutcome.allCases {
      #expect(Self.isValidGA4Identifier(outcome.rawValue))
      #expect(outcome.rawValue.count <= AnalyticsParameterValue.maxStringLength)
    }

    #expect(BackgroundMusicSelection.none.analyticsValue == "none")
    #expect(BackgroundMusicSelection.builtIn(.calmAmbient).analyticsValue == "calm_ambient")
    #expect(
      BackgroundMusicSelection.customFile(
        url: URL(fileURLWithPath: "/tmp/private-filename.m4a"),
        displayName: "Private Family Song"
      ).analyticsValue == "custom_file"
    )
  }

  @Test("AnalyticsBuckets and AnalyticsErrorClassifier produce low-cardinality, path-free values")
  func bucketingAndSanitizedErrorClassification() {
    #expect(AnalyticsBuckets.clipCountBucket(for: 0) == "0")
    #expect(AnalyticsBuckets.clipCountBucket(for: 1) == "1")
    #expect(AnalyticsBuckets.clipCountBucket(for: 3) == "2_3")
    #expect(AnalyticsBuckets.clipCountBucket(for: 5) == "4_6")
    #expect(AnalyticsBuckets.clipCountBucket(for: 9) == "7_10")
    #expect(AnalyticsBuckets.clipCountBucket(for: 20) == "11_plus")

    #expect(AnalyticsBuckets.durationBucket(for: 8) == "under_15s")
    #expect(AnalyticsBuckets.durationBucket(for: 20) == "15_30s")
    #expect(AnalyticsBuckets.durationBucket(for: 45) == "30_60s")
    #expect(AnalyticsBuckets.durationBucket(for: 120) == "1_3m")
    #expect(AnalyticsBuckets.durationBucket(for: 240) == "3_5m")
    #expect(AnalyticsBuckets.durationBucket(for: 400) == "over_5m")

    #expect(
      AnalyticsErrorClassifier.category(for: VideoMergeError.photoLibraryAccessDenied)
        == "photo_access_denied"
    )
    #expect(
      AnalyticsErrorClassifier.category(
        for: VideoMergeError.exportFailed("/private/var/mobile/IMG_9182.MOV failed")
      ) == "export_failed"
    )

    let pathError = NSError(
      domain: "AVFoundationErrorDomain",
      code: -11800,
      userInfo: [NSLocalizedDescriptionKey: "Cannot open /Users/parent/KidsParkClip.mov"]
    )
    let category = AnalyticsErrorClassifier.category(for: pathError)
    #expect(category == "avfoundationerrordomain_-11800")
    #expect(!category.contains("KidsParkClip"))
    #expect(!category.contains("/"))
  }

  @Test("FirebaseConfigurationValidator rejects template plists and accepts valid credentials")
  func firebaseConfigurationValidation() throws {
    let bundledPlistURL = try #require(
      Bundle.main.url(forResource: "GoogleService-Info", withExtension: "plist")
    )
    let data = try Data(contentsOf: bundledPlistURL)
    let bundledDict = try #require(
      PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
    )
    #expect(bundledDict["BUNDLE_ID"] as? String == Bundle.main.bundleIdentifier)
    #expect(FirebaseConfigurationValidator.isValidConfigurationPlist(at: bundledPlistURL) == true)

    let placeholderDict: [String: Any] = [
      "API_KEY": "REPLACE_WITH_FIREBASE_API_KEY",
      "GCM_SENDER_ID": "000000000000",
      "PROJECT_ID": "REPLACE_WITH_FIREBASE_PROJECT_ID",
      "GOOGLE_APP_ID": "1:000000000000:ios:0000000000000000000000",
    ]
    #expect(FirebaseConfigurationValidator.isValidConfigurationDictionary(placeholderDict) == false)

    let validDict: [String: Any] = [
      "API_KEY": "AIzaSyTestValidLookingKey1234567890",
      "GCM_SENDER_ID": "849201938471",
      "PROJECT_ID": "montage-ios-prod",
      "GOOGLE_APP_ID": "1:849201938471:ios:7a8b9c0d1e2f3a4b5c6d7e",
    ]
    #expect(FirebaseConfigurationValidator.isValidConfigurationDictionary(validDict) == true)

    #expect(
      FirebaseConfigurationValidator.shouldEnableCollectionInDebug(arguments: ["Montage"]) == false
    )
    #expect(
      FirebaseConfigurationValidator.shouldEnableCollectionInDebug(
        arguments: ["Montage", "-FIRDebugEnabled"]
      ) == true
    )
    #expect(
      FirebaseConfigurationValidator.shouldEnableCollectionInDebug(
        arguments: ["Montage", "-FIRAnalyticsDebugEnabled"]
      ) == true
    )
    #expect(
      FirebaseConfigurationValidator.shouldEnableCollection(
        isDebugBuild: true,
        arguments: ["Montage"]
      ) == false
    )
    #expect(
      FirebaseConfigurationValidator.shouldEnableCollection(
        isDebugBuild: true,
        arguments: ["Montage", "-FIRDebugEnabled"]
      ) == true
    )
    #expect(
      FirebaseConfigurationValidator.shouldEnableCollection(
        isDebugBuild: false,
        arguments: ["Montage"]
      ) == true
    )
  }

  @Test("AppGroupAnalyticsQueue spools atomically, preserves chronological order, prunes overflow, and ignores corrupt files")
  func appGroupAnalyticsQueueLifecycle() throws {
    let tempDir = FileManager.default.temporaryDirectory
      .appendingPathComponent("MontageAnalyticsQueueTests-\(UUID().uuidString)", isDirectory: true)
    defer {
      try? FileManager.default.removeItem(at: tempDir)
    }

    let queue = AppGroupAnalyticsQueue(directoryURL: tempDir, maxQueuedRecords: 3)
    #expect(queue.pendingCount() == 0)

    let baseDate = Date(timeIntervalSince1970: 1_700_000_000)
    queue.enqueue(
      .screenView(screenName: "first_dropped_by_cap", screenClass: "Test"),
      now: baseDate
    )
    queue.enqueue(
      .aboutActionTapped(.sourceCode),
      now: baseDate.addingTimeInterval(1)
    )
    queue.enqueueUserProperty(
      .preferredTransitionStyle(.slide),
      now: baseDate.addingTimeInterval(2)
    )
    queue.enqueue(
      .otherAppTapped(appName: "Clean Dial"),
      now: baseDate.addingTimeInterval(3)
    )

    // Cap of 3 prunes the oldest record ("first_dropped_by_cap").
    #expect(queue.pendingCount() == 3)

    // Inject a corrupt JSON file to verify drain cleans it up without failing.
    let corruptURL = tempDir.appendingPathComponent("999999999999999-corrupt.json")
    try Data("not-valid-json".utf8).write(to: corruptURL)
    #expect(queue.pendingCount() == 4)

    var drained: [QueuedAnalyticsRecord] = []
    let drainedCount = queue.drain { record in
      drained.append(record)
    }

    #expect(drainedCount == 3)
    #expect(queue.pendingCount() == 0)
    #expect(drained.map(\.name) == ["about_action_tapped", "pref_transition_style", "tap_other_app"])
    #expect(drained[1].kind == .userProperty)
    #expect(drained[1].userPropertyValue == "slide")
  }

  @Test("AppGroupAnalyticsQueue serializes concurrent drains and stops cleanly on background task expiration")
  func appGroupQueueConcurrentSerializationAndExpiration() async {
    let tempDir = FileManager.default.temporaryDirectory
      .appendingPathComponent("MontageAnalyticsQueueRace-\(UUID().uuidString)", isDirectory: true)
    defer {
      try? FileManager.default.removeItem(at: tempDir)
    }

    let queue = AppGroupAnalyticsQueue(directoryURL: tempDir, maxQueuedRecords: 50)
    let baseDate = Date(timeIntervalSince1970: 1_700_000_000)
    for index in 0..<20 {
      queue.enqueue(
        .otherAppTapped(appName: "App-\(index)"),
        now: baseDate.addingTimeInterval(TimeInterval(index))
      )
    }

    // 1. Concurrent drains across multiple tasks must never double-deliver any record.
    let deliveredRecorder = LockedRecorder<String>()
    await withTaskGroup(of: Int.self) { group in
      for _ in 0..<6 {
        group.addTask {
          return queue.drain { record in
            if case .string(let name) = record.parameters?["app_name"] {
              deliveredRecorder.record(name)
            }
          }
        }
      }
    }

    let delivered = deliveredRecorder.snapshot()
    #expect(delivered.count == 20)
    #expect(Set(delivered).count == 20)
    #expect(queue.pendingCount() == 0)

    // 2. Expiring BackgroundFlushTaskState mid-drain stops remaining files and completes once with false.
    for index in 0..<4 {
      queue.enqueue(
        .otherAppTapped(appName: "Batch2-\(index)"),
        now: baseDate.addingTimeInterval(TimeInterval(100 + index))
      )
    }

    let completionOutcomes = LockedRecorder<Bool>()
    let taskState = BackgroundFlushTaskState { success in
      completionOutcomes.record(success)
    }

    var consumedBeforeExpiry = 0
    let drainedBeforeExpiry = queue.drain(
      while: {
        return taskState.shouldContinueDraining
      }
    ) { _ in
      consumedBeforeExpiry += 1
      if consumedBeforeExpiry == 2 {
        taskState.markExpiredAndCompleteIfNeeded()
      }
    }
    taskState.markFinishedIfNeeded()

    #expect(drainedBeforeExpiry == 2)
    #expect(queue.pendingCount() == 2)
    #expect(completionOutcomes.snapshot() == [false])

    // 3. Normal non-expired completion reports true once and ignores subsequent expiration.
    let normalOutcomes = LockedRecorder<Bool>()
    let normalState = BackgroundFlushTaskState { success in
      normalOutcomes.record(success)
    }
    let remainingDrained = queue.drain(
      while: {
        return normalState.shouldContinueDraining
      }
    ) { _ in }
    normalState.markFinishedIfNeeded()
    normalState.markExpiredAndCompleteIfNeeded()

    #expect(remainingDrained == 2)
    #expect(queue.pendingCount() == 0)
    #expect(normalOutcomes.snapshot() == [true])
  }

  @Test("Background flush awaits Firebase worker barrier, skips empty reschedules, and handles barrier expiration")
  func backgroundFlushWorkerBarrierAndConditionalScheduling() {
    let tempDir = FileManager.default.temporaryDirectory
      .appendingPathComponent("MontageAnalyticsBGFlush-\(UUID().uuidString)", isDirectory: true)
    defer {
      try? FileManager.default.removeItem(at: tempDir)
    }

    let queue = AppGroupAnalyticsQueue(directoryURL: tempDir, maxQueuedRecords: 10)
    #expect(AnalyticsBackgroundFlushScheduler.shouldScheduleFlush(for: queue) == false)

    // 1. Empty queue completes synchronously without hopping to worker barrier or rescheduling.
    let emptyOutcomes = LockedRecorder<Bool>()
    let emptyState = BackgroundFlushTaskState { success in
      emptyOutcomes.record(success)
    }
    var emptyBarrierCalled = false
    var emptyRescheduled = false
    FirebaseAnalyticsLogger.performBackgroundFlush(
      from: queue,
      taskState: emptyState,
      configure: {
        return true
      },
      drainQueue: { targetQueue, shouldContinue in
        return targetQueue.drain(while: shouldContinue) { _ in }
      },
      scheduleRemainingFlush: { targetQueue in
        if AnalyticsBackgroundFlushScheduler.shouldScheduleFlush(for: targetQueue) {
          emptyRescheduled = true
        }
      },
      awaitWorkerBarrier: { completion in
        emptyBarrierCalled = true
        completion()
      }
    )

    #expect(emptyBarrierCalled == false)
    #expect(emptyRescheduled == false)
    #expect(emptyOutcomes.snapshot() == [true])

    // 2. Non-empty drain defers task completion until the worker-queue barrier fires and skips empty reschedule.
    queue.enqueue(.otherAppTapped(appName: "Clean Dial"))
    queue.enqueue(.aboutActionTapped(.privacyPolicy))
    #expect(AnalyticsBackgroundFlushScheduler.shouldScheduleFlush(for: queue) == true)

    let barrierOutcomes = LockedRecorder<Bool>()
    let barrierState = BackgroundFlushTaskState { success in
      barrierOutcomes.record(success)
    }
    var pendingBarrierCompletion: (@Sendable () -> Void)?
    var barrierRescheduled = false

    FirebaseAnalyticsLogger.performBackgroundFlush(
      from: queue,
      taskState: barrierState,
      configure: {
        return true
      },
      drainQueue: { targetQueue, shouldContinue in
        return targetQueue.drain(while: shouldContinue) { _ in }
      },
      scheduleRemainingFlush: { targetQueue in
        if AnalyticsBackgroundFlushScheduler.shouldScheduleFlush(for: targetQueue) {
          barrierRescheduled = true
        }
      },
      awaitWorkerBarrier: { completion in
        pendingBarrierCompletion = completion
      }
    )

    #expect(queue.pendingCount() == 0)
    #expect(AnalyticsBackgroundFlushScheduler.shouldScheduleFlush(for: queue) == false)
    #expect(barrierRescheduled == false)
    #expect(barrierOutcomes.snapshot().isEmpty)

    pendingBarrierCompletion?()
    #expect(barrierOutcomes.snapshot() == [true])

    // 3. Expiration while worker barrier is in flight completes once with false; mid-drain expiry reschedules remaining items.
    queue.enqueue(.otherAppTapped(appName: "Item-1"))
    queue.enqueue(.otherAppTapped(appName: "Item-2"))

    let expiredBarrierOutcomes = LockedRecorder<Bool>()
    let expiredBarrierState = BackgroundFlushTaskState { success in
      expiredBarrierOutcomes.record(success)
    }
    var lateBarrierCompletion: (@Sendable () -> Void)?
    var partialRescheduled = false
    var drainedSoFar = 0

    FirebaseAnalyticsLogger.performBackgroundFlush(
      from: queue,
      taskState: expiredBarrierState,
      configure: {
        return true
      },
      drainQueue: { targetQueue, shouldContinue in
        return targetQueue.drain(while: shouldContinue) { _ in
          drainedSoFar += 1
          if drainedSoFar == 1 {
            expiredBarrierState.markExpiredAndCompleteIfNeeded()
          }
        }
      },
      scheduleRemainingFlush: { targetQueue in
        if AnalyticsBackgroundFlushScheduler.shouldScheduleFlush(for: targetQueue) {
          partialRescheduled = true
        }
      },
      awaitWorkerBarrier: { completion in
        lateBarrierCompletion = completion
      }
    )

    #expect(queue.pendingCount() == 1)
    #expect(partialRescheduled == true)
    #expect(lateBarrierCompletion == nil)
    #expect(expiredBarrierOutcomes.snapshot() == [false])

    // Drain last item and expire AFTER drain while awaiting the worker barrier.
    let inFlightExpiryOutcomes = LockedRecorder<Bool>()
    let inFlightExpiryState = BackgroundFlushTaskState { success in
      inFlightExpiryOutcomes.record(success)
    }
    FirebaseAnalyticsLogger.performBackgroundFlush(
      from: queue,
      taskState: inFlightExpiryState,
      configure: {
        return true
      },
      drainQueue: { targetQueue, shouldContinue in
        return targetQueue.drain(while: shouldContinue) { _ in }
      },
      scheduleRemainingFlush: { _ in },
      awaitWorkerBarrier: { completion in
        lateBarrierCompletion = completion
      }
    )

    #expect(inFlightExpiryOutcomes.snapshot().isEmpty)
    inFlightExpiryState.markExpiredAndCompleteIfNeeded()
    #expect(inFlightExpiryOutcomes.snapshot() == [false])
    lateBarrierCompletion?()
    #expect(inFlightExpiryOutcomes.snapshot() == [false])
  }

  @Test("Host app setting helpers persist values, sync user properties, and emit setting_changed only on real changes")
  @MainActor
  func hostAppSettingChangesEmitEventsAndUserProperties() {
    let suiteName = "com.sareshwala.faraaz.montage.tests.analytics.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suiteName)!
    defaults.removePersistentDomain(forName: suiteName)
    defer {
      defaults.removePersistentDomain(forName: suiteName)
    }

    let settings = AppSettings(defaults: defaults)
    let recorder = RecordingAnalyticsLogger()

    ContentView.applyDefaultClipOrder(.chronological, to: settings, analytics: recorder)
    ContentView.applyDefaultClipOrder(.chronological, to: settings, analytics: recorder)

    ContentView.applyTransitionStyle(.crossDissolve, to: settings, analytics: recorder)
    // Repeating the same selection should not emit a duplicate event.
    ContentView.applyTransitionStyle(.crossDissolve, to: settings, analytics: recorder)

    ContentView.applyBlurredBackgroundFillEnabled(false, to: settings, analytics: recorder)
    // Repeating the same selection should not emit a duplicate event.
    ContentView.applyBlurredBackgroundFillEnabled(false, to: settings, analytics: recorder)

    ContentView.applyDateAndLocationStampsEnabled(true, to: settings, analytics: recorder)
    // Repeating the same selection should not emit a duplicate event.
    ContentView.applyDateAndLocationStampsEnabled(true, to: settings, analytics: recorder)

    ContentView.applyAutoTrimEnabled(true, to: settings, analytics: recorder)
    ContentView.applyAutoTrimInterval(.fifteenSeconds, to: settings, analytics: recorder)
    ContentView.applySourceCleanupEnabled(true, to: settings, analytics: recorder)

    #expect(settings.defaultClipOrder == .chronological)
    #expect(settings.transitionStyle == .crossDissolve)
    #expect(settings.blurredBackgroundFillEnabled == false)
    #expect(settings.dateAndLocationStampsEnabled == true)
    #expect(settings.autoTrimEnabled == true)
    #expect(settings.autoTrimInterval == .fifteenSeconds)
    #expect(settings.deleteSourceClipsAfterMerge == true)

    let events = recorder.eventsSnapshot()
    #expect(
      events == [
        .settingChanged(
          setting: .defaultClipOrder,
          value: "chronological",
          previousValue: "selection_order"
        ),
        .settingChanged(
          setting: .transitionStyle,
          value: "cross_dissolve",
          previousValue: "none"
        ),
        .settingChanged(
          setting: .blurredBackgroundFillEnabled,
          value: "false",
          previousValue: "true"
        ),
        .settingChanged(
          setting: .dateAndLocationStampsEnabled,
          value: "true",
          previousValue: "false"
        ),
        .settingChanged(
          setting: .autoTrimEnabled,
          value: "true",
          previousValue: "false"
        ),
        .settingChanged(
          setting: .autoTrimInterval,
          value: "15s",
          previousValue: "30s"
        ),
        .settingChanged(
          setting: .sourceCleanupEnabled,
          value: "true",
          previousValue: "false"
        ),
      ]
    )

    #expect(
      recorder.userPropertiesSnapshot() == [
        .preferredClipOrder(.chronological),
        .preferredTransitionStyle(.crossDissolve),
        .preferredBlurredBackgroundFillEnabled(false),
        .preferredDateAndLocationStampsEnabled(true),
        .preferredAutoTrimEnabled(true),
        .preferredAutoTrimInterval(.fifteenSeconds),
        .preferredSourceCleanupEnabled(true),
      ]
    )
  }

  @Test("ShareExtensionViewModel emits full funnel, warning resolution, cleanup, and completion analytics")
  @MainActor
  func shareExtensionViewModelFullAnalyticsFunnel() async {
    let suiteName = "com.sareshwala.faraaz.montage.tests.share-analytics.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suiteName)!
    defaults.removePersistentDomain(forName: suiteName)
    defer {
      defaults.removePersistentDomain(forName: suiteName)
    }

    let settings = AppSettings(defaults: defaults)
    settings.transitionStyle = .none
    settings.autoTrimEnabled = true
    settings.autoTrimInterval = .fifteenSeconds
    settings.deleteSourceClipsAfterMerge = true

    // Clip 1 is landscape (16s), Clip 2 is portrait (16s), Clip 3 is portrait (4s -> heavy trim past 30s mark).
    let landscapeClip = ClipItem(
      fileURL: URL(fileURLWithPath: "/tmp/MontageInput/s1/landscape.mov"),
      assetLocalIdentifier: "asset-landscape",
      duration: 16.0,
      naturalSize: CGSize(width: 1920, height: 1080)
    )
    let portraitClip1 = ClipItem(
      fileURL: URL(fileURLWithPath: "/tmp/MontageInput/s1/portrait1.mov"),
      assetLocalIdentifier: "asset-p1",
      duration: 16.0,
      naturalSize: CGSize(width: 1080, height: 1920)
    )
    let portraitClip2 = ClipItem(
      fileURL: URL(fileURLWithPath: "/tmp/MontageInput/s1/portrait2.mov"),
      assetLocalIdentifier: "asset-p2",
      duration: 4.0,
      naturalSize: CGSize(width: 1080, height: 1920)
    )
    let fillerPortraitClip = ClipItem(
      fileURL: URL(fileURLWithPath: "/tmp/MontageInput/s1/filler.mov"),
      assetLocalIdentifier: "asset-filler",
      duration: 11.0,
      naturalSize: CGSize(width: 1080, height: 1920)
    )

    let engine = AnalyticsTestMergeEngine(
      clipsToLoad: [landscapeClip, portraitClip1, portraitClip2],
      pickedClipsToLoad: [fillerPortraitClip],
      mergeResult: MergeResult(
        savedAssetIdentifier: "saved-montage",
        outputDuration: 30.0,
        sourceAssetIdentifiers: ["asset-p1", "asset-p2", "asset-filler"],
        trimmedDuration: 1.0,
        exportPreset: .highestQuality,
        wasPassthroughEligible: false,
        usedFallbackPreset: false,
        exportDurationMilliseconds: 640,
        preservedCreationDate: true,
        preservedLocation: false
      ),
      deleteSourceOutcome: .success(true)
    )
    let recorder = RecordingAnalyticsLogger()

    let viewModel = ShareExtensionViewModel(
      extensionItems: [NSExtensionItem()],
      settings: settings,
      engine: engine,
      analytics: recorder,
      completionDismissDelayMilliseconds: 0,
      onCancel: {},
      onComplete: {}
    )

    await viewModel.loadSharedClips()

    // Remove the mismatched landscape clip so all remaining clips are portrait (resolves orientation mismatch).
    viewModel.removeClip(withID: landscapeClip.id)

    // Present video picker and add filler clip (20s + 11s = 31s -> 1s trimmed off 11s clip, resolving heavy trim!).
    viewModel.presentVideoPicker()
    await viewModel.addClips(from: [NSItemProvider()], assetIdentifiers: ["asset-filler"])?.value

    // Reorder portrait clips.
    viewModel.reorderClips(orderedIDs: [portraitClip2.id, portraitClip1.id, fillerPortraitClip.id])

    // Toggle Auto-Trim off for merge, then back on.
    viewModel.toggleAutoTrimForMerge()
    viewModel.toggleAutoTrimForMerge()

    // Execute merge and save.
    await viewModel.startMerge()?.value

    let eventNames = recorder.eventsSnapshot().map(\.name)
    #expect(
      eventNames == [
        "screen_view",
        "share_sheet_opened",
        "share_warning_shown",
        "share_warning_shown",
        "share_clip_removed",
        "share_add_video_tapped",
        "share_videos_added",
        "share_clips_reordered",
        "share_auto_trim_toggled",
        "share_auto_trim_toggled",
        "merge_started",
        "source_cleanup_prompted",
        "merge_completed",
      ]
    )

    let events = recorder.eventsSnapshot()
    #expect(events[1].typedParameters["blurred_fill_enabled"] == .bool(true))
    #expect(events[1].typedParameters["stamps_enabled"] == .bool(false))
    #expect(events[1].typedParameters["static_photo_count"] == .int(0))
    #expect(events[10].typedParameters["blurred_fill_enabled"] == .bool(true))
    #expect(events[10].typedParameters["stamps_enabled"] == .bool(false))

    let removedParams = events[4].typedParameters
    #expect(removedParams["remaining_clip_count"] == .int(2))
    #expect(removedParams["resolved_orientation_mismatch"] == .bool(true))

    let addedParams = events[6].typedParameters
    #expect(addedParams["added_clip_count"] == .int(1))
    #expect(addedParams["resolved_heavy_trim"] == .bool(true))

    let disabledTrimParams = events[8].typedParameters
    #expect(disabledTrimParams["action"] == .string("disabled_for_merge"))
    let enabledTrimParams = events[9].typedParameters
    #expect(enabledTrimParams["action"] == .string("enabled_for_merge"))

    let completedParams = events[12].typedParameters
    #expect(completedParams["blurred_fill_enabled"] == .bool(true))
    #expect(completedParams["stamps_enabled"] == .bool(false))
    #expect(completedParams["export_preset"] == .string("highest_quality"))
    #expect(completedParams["preserved_creation_date"] == .bool(true))
    #expect(completedParams["preserved_location"] == .bool(false))
    #expect(completedParams["reordered_count"] == .int(1))
    #expect(completedParams["removed_count"] == .int(1))
    #expect(completedParams["added_clips_count"] == .int(1))
  }

  @Test("ShareExtensionViewModel emits share_load_failed, merge_failed, and share_dismissed on error and cancel")
  @MainActor
  func shareExtensionFailureAndDismissalAnalytics() async {
    let suiteName = "com.sareshwala.faraaz.montage.tests.share-fail.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suiteName)!
    defaults.removePersistentDomain(forName: suiteName)
    defer {
      defaults.removePersistentDomain(forName: suiteName)
    }

    let settings = AppSettings(defaults: defaults)
    let recorder = RecordingAnalyticsLogger()

    let failingLoadVM = ShareExtensionViewModel(
      extensionItems: [NSExtensionItem()],
      settings: settings,
      engine: AnalyticsTestMergeEngine(loadError: VideoMergeError.unreadableVideo),
      analytics: recorder,
      completionDismissDelayMilliseconds: 0,
      onCancel: {},
      onComplete: {}
    )
    await failingLoadVM.loadSharedClips()

    let clip1 = ClipItem(
      fileURL: URL(fileURLWithPath: "/tmp/MontageInput/s2/c1.mov"),
      duration: 6.0,
      naturalSize: CGSize(width: 1080, height: 1920)
    )
    let clip2 = ClipItem(
      fileURL: URL(fileURLWithPath: "/tmp/MontageInput/s2/c2.mov"),
      duration: 7.0,
      naturalSize: CGSize(width: 1080, height: 1920)
    )
    let failingMergeVM = ShareExtensionViewModel(
      extensionItems: [NSExtensionItem()],
      settings: settings,
      engine: AnalyticsTestMergeEngine(
        clipsToLoad: [clip1, clip2],
        mergeError: VideoMergeError.photoLibraryAccessDenied
      ),
      analytics: recorder,
      completionDismissDelayMilliseconds: 0,
      onCancel: {},
      onComplete: {}
    )
    await failingMergeVM.loadSharedClips()
    await failingMergeVM.startMerge()?.value
    failingMergeVM.cancelAndDismiss()

    let events = recorder.eventsSnapshot()
    #expect(
      events.contains(
        .shareLoadFailed(source: .initialShare, errorCategory: "unreadable_video")
      )
    )
    #expect(
      events.contains(
        .mergeFailed(
          mode: .multiClipMerge,
          clipCount: 2,
          configuration: settings.makeConfiguration(),
          errorCategory: "photo_access_denied"
        )
      )
    )
    #expect(events.last?.name == "share_dismissed")
  }

  @Test("Background flushes defer screen_view files and foreground flushes restore host screen attribution")
  func deferredBackgroundScreenViewsAndHostScreenRestoration() {
    let tempDir = FileManager.default.temporaryDirectory
      .appendingPathComponent("MontageAnalyticsScreenAttribution-\(UUID().uuidString)", isDirectory: true)
    defer {
      try? FileManager.default.removeItem(at: tempDir)
      FirebaseAnalyticsLogger.activeHostScreen = nil
    }

    let baseDate = Date(timeIntervalSince1970: 1_735_000_000)
    let queue = AppGroupAnalyticsQueue(directoryURL: tempDir, maxQueuedRecords: 20)
    queue.enqueue(
      .screenView(screenName: "share_sheet", screenClass: "ShareExtensionView"),
      now: baseDate
    )
    queue.enqueueUserProperty(
      .preferredTransitionStyle(.crossDissolve),
      now: baseDate.addingTimeInterval(0.01)
    )
    queue.enqueue(
      .shareDismissed(
        ShareDismissedPayload(
          clipCount: 2,
          initialClipCount: 2,
          wasMerging: false,
          canSave: true,
          hadOrientationWarning: false,
          hadHeavyTrimWarning: false,
          reorderedCount: 0,
          removedCount: 0,
          addedClipsCount: 0
        )
      ),
      now: baseDate.addingTimeInterval(0.02)
    )

    #expect(queue.pendingCount(includeScreenViews: true) == 3)
    #expect(queue.pendingCount(includeScreenViews: false) == 2)
    #expect(AnalyticsBackgroundFlushScheduler.shouldScheduleFlush(for: queue) == true)

    // 1. Background drain delivers non-screen_view records, preserves screen_view on disk, and
    // stops rescheduling BGAppRefreshTask once only screen_view remains.
    var backgroundDeliveredEvents: [(name: String, screenName: String?)] = []
    var backgroundProperties: [(name: String, value: String?)] = []
    let bgDrained = FirebaseAnalyticsLogger.deliverQueuedEvents(
      from: queue,
      includeScreenViews: false,
      activeScreen: FirebaseAnalyticsLogger.HostScreenContext(
        screenName: "host_settings",
        screenClass: "ContentView"
      ),
      logEvent: { name, params in
        backgroundDeliveredEvents.append((name, params["screen_name"] as? String))
      },
      setUserProperty: { value, name in
        backgroundProperties.append((name, value))
      }
    )

    #expect(bgDrained == 2)
    #expect(backgroundDeliveredEvents.map(\.name) == ["share_dismissed"])
    #expect(backgroundProperties.count == 1)
    #expect(backgroundProperties[0].name == "pref_transition_style")
    #expect(queue.pendingCount(includeScreenViews: true) == 1)
    #expect(queue.pendingCount(includeScreenViews: false) == 0)
    #expect(AnalyticsBackgroundFlushScheduler.shouldScheduleFlush(for: queue) == false)

    // 2. Foreground drain delivers the deferred share_sheet screen_view (and any subsequent share
    // events) and then immediately restores the active Host App screen_view.
    FirebaseAnalyticsLogger.shared.log(
      .screenView(screenName: "host_settings", screenClass: "ContentView")
    )
    #expect(
      FirebaseAnalyticsLogger.activeHostScreen
        == FirebaseAnalyticsLogger.HostScreenContext(
          screenName: "host_settings",
          screenClass: "ContentView"
        )
    )

    queue.enqueue(
      .otherAppTapped(appName: "Forecash"),
      now: baseDate.addingTimeInterval(0.03)
    )

    var foregroundDeliveredEvents: [(name: String, screenName: String?)] = []
    let fgDrained = FirebaseAnalyticsLogger.deliverQueuedEvents(
      from: queue,
      includeScreenViews: true,
      activeScreen: FirebaseAnalyticsLogger.activeHostScreen,
      logEvent: { name, params in
        foregroundDeliveredEvents.append((name, params["screen_name"] as? String))
      },
      setUserProperty: { _, _ in }
    )

    #expect(fgDrained == 2)
    #expect(queue.pendingCount() == 0)
    #expect(foregroundDeliveredEvents.count == 3)
    #expect(foregroundDeliveredEvents[0].name == "screen_view")
    #expect(foregroundDeliveredEvents[0].screenName == "share_sheet")
    #expect(foregroundDeliveredEvents[1].name == "tap_other_app")
    #expect(foregroundDeliveredEvents[2].name == "screen_view")
    #expect(foregroundDeliveredEvents[2].screenName == "host_settings")
  }

  @Test("ShareSessionMode.classify honors autoTrimTolerance on boundary single clips")
  func shareSessionModeClassifyHonorsAutoTrimTolerance() {
    let config = MergeConfiguration(autoTrimEnabled: true, autoTrimInterval: .thirtySeconds)

    let toleranceMatchClip = ClipItem(
      fileURL: URL(fileURLWithPath: "/tmp/ntsc_29_995.mov"),
      duration: 29.995,
      naturalSize: CGSize(width: 1080, height: 1920)
    )
    let toleranceState = ShareClipListState(clips: [toleranceMatchClip])
    #expect(
      ShareSessionMode.classify(clipState: toleranceState, configuration: config)
        == .singleClipExactMatch
    )

    let genuinelyShortClip = ClipItem(
      fileURL: URL(fileURLWithPath: "/tmp/short_29_98.mov"),
      duration: 29.98,
      naturalSize: CGSize(width: 1080, height: 1920)
    )
    let shortState = ShareClipListState(clips: [genuinelyShortClip])
    #expect(
      ShareSessionMode.classify(clipState: shortState, configuration: config)
        == .singleClipTooShort
    )
  }

  @Test("Cold background launches skip foreground queue draining so BGAppRefreshTask preserves screen_view and awaits worker barrier")
  func backgroundLaunchDefersQueueDrainToBackgroundRefreshHandler() {
    let tempDir = FileManager.default.temporaryDirectory
      .appendingPathComponent("MontageAnalyticsBGLaunch-\(UUID().uuidString)", isDirectory: true)
    defer {
      try? FileManager.default.removeItem(at: tempDir)
    }

    let baseDate = Date(timeIntervalSince1970: 1_740_000_000)
    let queue = AppGroupAnalyticsQueue(directoryURL: tempDir, maxQueuedRecords: 20)
    queue.enqueue(
      .screenView(screenName: "share_sheet", screenClass: "ShareExtensionView"),
      now: baseDate
    )
    queue.enqueue(
      .otherAppTapped(appName: "Clean Dial"),
      now: baseDate.addingTimeInterval(0.01)
    )

    var registerCount = 0
    var foregroundFlushCount = 0
    var launchScheduleCount = 0

    // 1. Silent background launch registers the BGAppRefreshTask handler without draining the queue.
    FirebaseAnalyticsLogger.handleApplicationDidFinishLaunching(
      applicationState: .background,
      from: queue,
      registerBackgroundTask: {
        registerCount += 1
      },
      configure: {
        return true
      },
      flushForegroundEvents: { targetQueue in
        foregroundFlushCount += 1
        return FirebaseAnalyticsLogger.deliverQueuedEvents(
          from: targetQueue,
          includeScreenViews: true,
          activeScreen: nil,
          logEvent: { _, _ in },
          setUserProperty: { _, _ in }
        )
      },
      scheduleRemainingFlush: { _ in
        launchScheduleCount += 1
      }
    )

    #expect(registerCount == 1)
    #expect(foregroundFlushCount == 0)
    #expect(launchScheduleCount == 0)
    #expect(queue.pendingCount(includeScreenViews: true) == 2)
    #expect(queue.pendingCount(includeScreenViews: false) == 1)

    // 2. The BGAppRefreshTask handler that runs immediately afterward sees the non-screen_view
    // record, awaits Firebase's worker barrier before completing, and leaves screen_view on disk.
    let taskCompletions = LockedRecorder<Bool>()
    let taskState = BackgroundFlushTaskState { success in
      taskCompletions.record(success)
    }
    var backgroundDeliveredNames: [String] = []
    var pendingBarrier: (@Sendable () -> Void)?

    FirebaseAnalyticsLogger.performBackgroundFlush(
      from: queue,
      taskState: taskState,
      configure: {
        return true
      },
      drainQueue: { targetQueue, shouldContinue in
        return FirebaseAnalyticsLogger.deliverQueuedEvents(
          from: targetQueue,
          includeScreenViews: false,
          activeScreen: nil,
          while: shouldContinue,
          logEvent: { name, _ in
            backgroundDeliveredNames.append(name)
          },
          setUserProperty: { _, _ in }
        )
      },
      scheduleRemainingFlush: { _ in },
      awaitWorkerBarrier: { completion in
        pendingBarrier = completion
      }
    )

    #expect(backgroundDeliveredNames == ["tap_other_app"])
    #expect(queue.pendingCount(includeScreenViews: true) == 1)
    #expect(queue.pendingCount(includeScreenViews: false) == 0)
    #expect(taskCompletions.snapshot().isEmpty)
    #expect(pendingBarrier != nil)

    pendingBarrier?()
    #expect(taskCompletions.snapshot() == [true])

    // 3. A normal foreground launch (.inactive) drains deferred screen_view records immediately.
    var foregroundDeliveredNames: [String] = []
    FirebaseAnalyticsLogger.handleApplicationDidFinishLaunching(
      applicationState: .inactive,
      from: queue,
      registerBackgroundTask: {
        registerCount += 1
      },
      configure: {
        return true
      },
      flushForegroundEvents: { targetQueue in
        foregroundFlushCount += 1
        return FirebaseAnalyticsLogger.deliverQueuedEvents(
          from: targetQueue,
          includeScreenViews: true,
          activeScreen: nil,
          logEvent: { name, _ in
            foregroundDeliveredNames.append(name)
          },
          setUserProperty: { _, _ in }
        )
      },
      scheduleRemainingFlush: { _ in
        launchScheduleCount += 1
      }
    )

    #expect(registerCount == 2)
    #expect(foregroundFlushCount == 1)
    #expect(launchScheduleCount == 1)
    #expect(foregroundDeliveredNames == ["screen_view"])
    #expect(queue.pendingCount(includeScreenViews: true) == 0)
  }

  @Test("ExtensionAnalyticsLogger schedules background refresh only when background-flushable records are queued")
  func extensionAnalyticsLoggerSkipsBackgroundFlushForScreenViewOnlyQueue() {
    let tempDir = FileManager.default.temporaryDirectory
      .appendingPathComponent("MontageExtensionFlushGate-\(UUID().uuidString)", isDirectory: true)
    defer {
      try? FileManager.default.removeItem(at: tempDir)
    }

    let queue = AppGroupAnalyticsQueue(directoryURL: tempDir, maxQueuedRecords: 20)
    let submitRecorder = LockedRecorder<Int>()
    let logger = ExtensionAnalyticsLogger(
      queue: queue,
      scheduleBackgroundFlush: true,
      submitBackgroundFlush: {
        submitRecorder.record(1)
      }
    )

    // Logging a foreground-only screen_view into an otherwise empty queue must not submit a
    // BGAppRefreshTaskRequest that cannot drain screen_view in the background.
    logger.log(.screenView(screenName: "share_sheet", screenClass: "ShareExtensionView"))
    #expect(queue.pendingCount(includeScreenViews: true) == 1)
    #expect(queue.pendingCount(includeScreenViews: false) == 0)
    #expect(submitRecorder.snapshot().isEmpty)

    // Once a background-flushable event arrives, ExtensionAnalyticsLogger submits a refresh request.
    logger.log(
      .shareDismissed(
        ShareDismissedPayload(
          clipCount: 2,
          initialClipCount: 2,
          wasMerging: false,
          canSave: true,
          hadOrientationWarning: false,
          hadHeavyTrimWarning: false,
          reorderedCount: 0,
          removedCount: 0,
          addedClipsCount: 0
        )
      )
    )
    #expect(queue.pendingCount(includeScreenViews: true) == 2)
    #expect(queue.pendingCount(includeScreenViews: false) == 1)
    #expect(submitRecorder.snapshot().count == 1)

    // Disabling background flush suppresses submission even when flushable records exist.
    let unscheduledLogger = ExtensionAnalyticsLogger(
      queue: queue,
      scheduleBackgroundFlush: false,
      submitBackgroundFlush: {
        submitRecorder.record(1)
      }
    )
    unscheduledLogger.log(.otherAppTapped(appName: "Forecash"))
    #expect(submitRecorder.snapshot().count == 1)
  }

  @Test("Host merge sheet onDismiss finalizes sessions closed with a child sheet open before restoring host_settings")
  @MainActor
  func hostMergeSheetDismissalFinalizesOpenChildSheetSession() async {
    let suiteName = "com.sareshwala.faraaz.montage.tests.host-dismiss.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suiteName)!
    defaults.removePersistentDomain(forName: suiteName)
    defer {
      defaults.removePersistentDomain(forName: suiteName)
    }

    let settings = AppSettings(defaults: defaults)
    let clip1 = ClipItem(
      fileURL: URL(fileURLWithPath: "/tmp/MontageInput/host-s1/c1.mov"),
      duration: 6.0,
      naturalSize: CGSize(width: 1080, height: 1920)
    )
    let clip2 = ClipItem(
      fileURL: URL(fileURLWithPath: "/tmp/MontageInput/host-s1/c2.mov"),
      duration: 8.0,
      naturalSize: CGSize(width: 1080, height: 1920)
    )

    let recorder = RecordingAnalyticsLogger()
    var cancelCount = 0
    let viewModel = ShareExtensionViewModel(
      providers: [NSItemProvider()],
      sessionOrigin: .hostApp,
      settings: settings,
      engine: AnalyticsTestMergeEngine(pickedClipsToLoad: [clip1, clip2]),
      analytics: recorder,
      completionDismissDelayMilliseconds: 0,
      onCancel: {
        cancelCount += 1
      },
      onComplete: {}
    )

    await viewModel.loadSharedClips()
    viewModel.presentMontagePreview()
    #expect(viewModel.isShowingMontagePreview == true)

    // ShareExtensionView.onDisappear defers finalization while a child sheet is open.
    viewModel.handleExtensionDisappear()
    #expect(recorder.eventsSnapshot().contains(where: { $0.name == "share_dismissed" }) == false)

    // Host sheet onDismiss must finalize the merge session first, then restore host_settings.
    var refreshCount = 0
    ContentView.completeHostMergeSheetDismissal(for: viewModel) {
      refreshCount += 1
      recorder.log(.screenView(screenName: "host_settings", screenClass: "ContentView"))
    }

    #expect(viewModel.isShowingMontagePreview == false)
    #expect(cancelCount == 1)
    #expect(refreshCount == 1)

    let eventNames = recorder.eventsSnapshot().map(\.name)
    #expect(
      eventNames == [
        "screen_view",
        "share_sheet_opened",
        "share_preview_opened",
        "share_dismissed",
        "screen_view",
      ]
    )

    // Repeat invocation after normal finalization is idempotent and emits no duplicate share_dismissed.
    ContentView.completeHostMergeSheetDismissal(for: viewModel) {
      refreshCount += 1
    }
    #expect(cancelCount == 1)
    #expect(refreshCount == 2)
    #expect(recorder.eventsSnapshot().filter { $0.name == "share_dismissed" }.count == 1)
  }

  @Test("PrivacyPolicyView logs about_action_tapped and screen_view on repeat navigation visits even when SwiftUI retains @State")
  @MainActor
  func privacyPolicyViewLogsRepeatNavigationVisitsAcrossRetainedState() async {
    await TestWindowSceneCoordinator.withExclusiveAccess {
      let recorder = RecordingAnalyticsLogger()

      let window: UIWindow
      if let windowScene = UIApplication.shared.connectedScenes
        .compactMap({ $0 as? UIWindowScene })
        .first
      {
        window = UIWindow(windowScene: windowScene)
      } else {
        window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
      }

      let rootController = UIViewController()
      window.rootViewController = rootController
      window.makeKeyAndVisible()
      rootController.loadViewIfNeeded()
      rootController.view.layoutIfNeeded()
      defer {
        window.isHidden = true
        window.rootViewController = nil
      }

      let policyHosting = UIHostingController(
        rootView: PrivacyPolicyView(analytics: recorder)
      )

      await presentForTesting(policyHosting, from: rootController)
      policyHosting.view.layoutIfNeeded()

      #expect(
        recorder.eventsSnapshot() == [
          .aboutActionTapped(.privacyPolicy),
          .screenView(screenName: "privacy_policy", screenClass: "PrivacyPolicyView"),
        ]
      )

      await dismissForTesting(policyHosting)

      // Re-presenting the same hosting controller preserves SwiftUI @State across disappearance.
      await presentForTesting(policyHosting, from: rootController)
      policyHosting.view.layoutIfNeeded()

      #expect(
        recorder.eventsSnapshot() == [
          .aboutActionTapped(.privacyPolicy),
          .screenView(screenName: "privacy_policy", screenClass: "PrivacyPolicyView"),
          .aboutActionTapped(.privacyPolicy),
          .screenView(screenName: "privacy_policy", screenClass: "PrivacyPolicyView"),
        ]
      )

      await dismissForTesting(policyHosting)
    }
  }

  @Test("Node.js relay allowlists match Swift AnalyticsEvent and AnalyticsUserProperty definitions")
  func relaySchemaMatchesSwiftAnalyticsDefinitions() throws {
    let relayFileURL = try #require(
      Bundle(for: BundleToken.self).url(forResource: "relay", withExtension: "js"),
      "relay.js must be bundled as a resource in MontageTests"
    )
    let source = try String(contentsOf: relayFileURL, encoding: .utf8)

    let relayEventNames = try Self.extractJavaScriptSetLiterals(
      named: "EVENT_NAMES",
      in: source
    )
    let relayUserPropertyNames = try Self.extractJavaScriptSetLiterals(
      named: "USER_PROPERTY_NAMES",
      in: source
    )

    let swiftEventNames = Set(Self.sampleEventsCoveringAllCases.map(\.name))
    #expect(swiftEventNames == relayEventNames)
    #expect(!relayEventNames.contains("relay_probe"))

    let allProperties: [AnalyticsUserProperty] = [
      .preferredClipOrder(.chronological),
      .preferredTransitionStyle(.dipToBlack),
      .preferredBlurredBackgroundFillEnabled(true),
      .preferredDateAndLocationStampsEnabled(false),
      .preferredAutoTrimEnabled(true),
      .preferredAutoTrimInterval(.thirtySeconds),
      .preferredHighlightMode(.fiveSeconds),
      .preferredSourceCleanupEnabled(false),
      .photoAuthorizationStatus(.authorized),
    ]
    let swiftUserPropertyNames = Set(allProperties.map(\.name))
    #expect(swiftUserPropertyNames == relayUserPropertyNames)

    for event in Self.sampleEventsCoveringAllCases {
      #expect(event.typedParameters.count <= AnalyticsEvent.maxParameterCount)
    }
  }

  @Test("AnalyticsRelayCredentials enforces app ID isolation, token expiry margin, and session timeouts")
  func analyticsRelayCredentialsRoundTripExpiryAndSessionResolution() {
    let suiteName = "com.sareshwala.faraaz.montage.tests.relay-creds.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suiteName)!
    defaults.removePersistentDomain(forName: suiteName)
    defer {
      defaults.removePersistentDomain(forName: suiteName)
    }

    let appID = AnalyticsRelayCredentials.productionGoogleAppID
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    let expiry = now.addingTimeInterval(3600)

    #expect(AnalyticsRelayCredentials.load(from: defaults, expectedGoogleAppID: appID) == nil)

    AnalyticsRelayCredentials.saveAppInstanceID("INSTANCE_1234567890", googleAppID: appID, to: defaults)
    AnalyticsRelayCredentials.saveToken("token-abc", expiry: expiry, googleAppID: appID, to: defaults)
    AnalyticsRelayCredentials.saveSession(1_799_999_500, at: now, googleAppID: appID, to: defaults)

    let loaded = AnalyticsRelayCredentials.load(from: defaults, expectedGoogleAppID: appID)
    #expect(loaded != nil)
    #expect(loaded?.googleAppID == appID)
    #expect(loaded?.appInstanceID == "INSTANCE_1234567890")
    #expect(loaded?.appCheckToken == "token-abc")
    #expect(loaded?.sessionID == 1_799_999_500)

    // Mismatched Firebase app ID rejects stale credentials (e.g. from test project).
    #expect(
      AnalyticsRelayCredentials.load(
        from: defaults,
        expectedGoogleAppID: "1:999:ios:different"
      ) == nil
    )

    // Token expiry enforces the 60-second safety margin.
    #expect(loaded?.isTokenUsable(now: expiry.addingTimeInterval(-61)) == true)
    #expect(loaded?.isTokenUsable(now: expiry.addingTimeInterval(-60)) == false)
    #expect(loaded?.isTokenUsable(now: expiry.addingTimeInterval(-10)) == false)

    // Host session stays active within 30 minutes and rolls to fallback afterward.
    let extensionStart = Date(timeIntervalSince1970: 1_800_002_000)
    #expect(
      loaded?.resolvedSessionID(
        now: now.addingTimeInterval(29 * 60 + 59),
        fallbackSessionStart: extensionStart
      ) == 1_799_999_500
    )
    #expect(
      loaded?.resolvedSessionID(
        now: now.addingTimeInterval(30 * 60),
        fallbackSessionStart: extensionStart
      ) == 1_800_002_000
    )
    #expect(
      loaded?.resolvedSessionID(
        now: now.addingTimeInterval(-60),
        fallbackSessionStart: extensionStart
      ) == 1_799_999_500
    )
    #expect(
      loaded?.resolvedSessionID(
        now: now.addingTimeInterval(-301),
        fallbackSessionStart: extensionStart
      ) == 1_800_002_000
    )

    // Switching Firebase project clears prior credentials cleanly.
    AnalyticsRelayCredentials.saveAppInstanceID(
      "OTHER_INSTANCE_1234",
      googleAppID: "1:222:ios:other",
      to: defaults
    )
    #expect(AnalyticsRelayCredentials.load(from: defaults, expectedGoogleAppID: appID) == nil)
    #expect(
      AnalyticsRelayCredentials.load(from: defaults, expectedGoogleAppID: "1:222:ios:other") == nil
    )

    AnalyticsRelayCredentials.saveAppInstanceID("INSTANCE_1234567890", googleAppID: appID, to: defaults)
    AnalyticsRelayCredentials.saveToken("token-xyz", expiry: expiry, googleAppID: appID, to: defaults)
    AnalyticsRelayCredentials.clearToken(in: defaults)
    #expect(AnalyticsRelayCredentials.load(from: defaults, expectedGoogleAppID: appID) == nil)
  }

  @Test("ExtensionAnalyticsLogger delivers events and user properties via relay on 204 without debug params")
  func relayDispatcherDeliversEventsAndUserProperties() throws {
    let suiteName = "com.sareshwala.faraaz.montage.tests.relay-send.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suiteName)!
    defaults.removePersistentDomain(forName: suiteName)
    let tempDir = FileManager.default.temporaryDirectory
      .appendingPathComponent("MontageRelaySend-\(UUID().uuidString)", isDirectory: true)
    defer {
      defaults.removePersistentDomain(forName: suiteName)
      try? FileManager.default.removeItem(at: tempDir)
    }

    let appID = AnalyticsRelayCredentials.productionGoogleAppID
    let now = Date()
    let expectedSessionID: Int64 = 1_800_000_000
    AnalyticsRelayCredentials.saveAppInstanceID(
      "APP_INSTANCE_0123456789ABCDEF",
      googleAppID: appID,
      to: defaults
    )
    AnalyticsRelayCredentials.saveToken(
      "app-check-token-123",
      expiry: now.addingTimeInterval(3600),
      googleAppID: appID,
      to: defaults
    )
    AnalyticsRelayCredentials.saveSession(expectedSessionID, at: now, googleAppID: appID, to: defaults)

    let transport = MockRelayTransport { request, completion in
      completion(204, nil)
      return RelayCancelSpy()
    }
    let dispatcher = AnalyticsRelayDispatcher(
      endpoint: URL(string: "https://example.invalid/collect"),
      defaultsProvider: { return defaults },
      expectedGoogleAppID: appID,
      isCollectionEnabled: { return true },
      extensionSessionStart: now.addingTimeInterval(-2),
      requestTimeout: 2.0,
      transport: transport,
      performExpiringActivity: { _, handler in
        handler(false)
      }
    )

    let queue = AppGroupAnalyticsQueue(directoryURL: tempDir, maxQueuedRecords: 50)
    let submitRecorder = LockedRecorder<Int>()
    let logger = ExtensionAnalyticsLogger(
      queue: queue,
      scheduleBackgroundFlush: true,
      relayDispatcher: dispatcher,
      submitBackgroundFlush: {
        submitRecorder.record(1)
      }
    )

    logger.setUserProperty(.preferredHighlightMode(.fiveSeconds))
    logger.log(.shareHighlightModeChanged(mode: .fiveSeconds, clipCount: 3))

    #expect(queue.pendingCount() == 0)
    #expect(submitRecorder.snapshot().isEmpty)

    let requests = transport.requestsSnapshot()
    #expect(requests.count == 1)
    let request = try #require(requests.first)
    #expect(request.httpMethod == "POST")
    #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/json")
    #expect(request.value(forHTTPHeaderField: "X-Firebase-AppCheck") == "app-check-token-123")

    let bodyData = try #require(request.httpBody)
    let json = try #require(
      JSONSerialization.jsonObject(with: bodyData) as? [String: Any]
    )
    #expect(json["app_instance_id"] as? String == "APP_INSTANCE_0123456789ABCDEF")
    #expect((json["session_id"] as? NSNumber)?.int64Value == expectedSessionID)

    let userProperties = try #require(json["user_properties"] as? [String: String])
    #expect(userProperties == ["pref_highlight_mode": "5s"])

    let events = try #require(json["events"] as? [[String: Any]])
    #expect(events.count == 1)
    #expect(events[0]["name"] as? String == "share_highlight_mode_changed")
    #expect((events[0]["timestamp_micros"] as? NSNumber)?.int64Value ?? 0 > 0)
    #expect((events[0]["engagement_time_msec"] as? NSNumber)?.int64Value ?? 0 >= 1)

    let params = try #require(events[0]["params"] as? [String: Any])
    #expect(params["highlight_mode"] as? String == "5s")
    #expect((params["clip_count"] as? NSNumber)?.intValue == 3)
    #expect(params["relay_delivery"] == nil)
    #expect(params["relay_session"] == nil)
  }

  @Test("AnalyticsRelayDispatcher batches queued events while an earlier request is in flight")
  func relayDispatcherBatchesEventsWhileInFlight() async throws {
    let suiteName = "com.sareshwala.faraaz.montage.tests.relay-batch.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suiteName)!
    defaults.removePersistentDomain(forName: suiteName)
    defer {
      defaults.removePersistentDomain(forName: suiteName)
    }

    let appID = AnalyticsRelayCredentials.productionGoogleAppID
    let now = Date(timeIntervalSince1970: 1_800_000_100)
    AnalyticsRelayCredentials.saveAppInstanceID(
      "APP_INSTANCE_BATCH_0123456789",
      googleAppID: appID,
      to: defaults
    )
    AnalyticsRelayCredentials.saveToken(
      "batch-token",
      expiry: now.addingTimeInterval(3600),
      googleAppID: appID,
      to: defaults
    )

    let batchGate = DispatchSemaphore(value: 0)
    let firstStarted = DispatchSemaphore(value: 0)
    let callCount = RelayCancelSpy()
    let transport = MockRelayTransport { _, completion in
      callCount.cancel()
      let count = callCount.cancelCount
      if count == 1 {
        DispatchQueue.global(qos: .userInitiated).async {
          firstStarted.signal()
          _ = batchGate.wait(timeout: .now() + 5)
          completion(204, nil)
        }
      } else {
        completion(204, nil)
      }

      return RelayCancelSpy()
    }

    let allDrained = DispatchSemaphore(value: 0)
    let dispatcher = AnalyticsRelayDispatcher(
      endpoint: URL(string: "https://example.invalid/collect"),
      defaultsProvider: { return defaults },
      expectedGoogleAppID: appID,
      isCollectionEnabled: { return true },
      extensionSessionStart: now.addingTimeInterval(-1),
      requestTimeout: 2.0,
      transport: transport,
      performExpiringActivity: { _, handler in
        DispatchQueue.global(qos: .userInitiated).async {
          handler(false)
          allDrained.signal()
        }
      }
    )

    let fallbackRecords = LockedRecorder<QueuedAnalyticsRecord>()
    dispatcher.dispatchEvent(
      QueuedAnalyticsRecord.event(.hostSelectVideosTapped, queuedAt: now)
    ) { records in
      for record in records {
        fallbackRecords.record(record)
      }
    }

    #expect(firstStarted.wait(timeout: .now() + 5) == .success)

    dispatcher.stageUserProperty(
      QueuedAnalyticsRecord.userProperty(.preferredAutoTrimEnabled(true), queuedAt: now.addingTimeInterval(0.1))
    ) { records in
      for record in records {
        fallbackRecords.record(record)
      }
    }
    dispatcher.dispatchEvent(
      QueuedAnalyticsRecord.event(.aboutActionTapped(.sourceCode), queuedAt: now.addingTimeInterval(0.2))
    ) { records in
      for record in records {
        fallbackRecords.record(record)
      }
    }
    dispatcher.dispatchEvent(
      QueuedAnalyticsRecord.event(.otherAppTapped(appName: "Forecash"), queuedAt: now.addingTimeInterval(0.3))
    ) { records in
      for record in records {
        fallbackRecords.record(record)
      }
    }

    batchGate.signal()
    #expect(allDrained.wait(timeout: .now() + 5) == .success)
    #expect(fallbackRecords.snapshot().isEmpty)

    let requests = transport.requestsSnapshot()
    #expect(requests.count == 2)

    let secondBodyData = try #require(requests[1].httpBody)
    let secondPayload = try #require(
      JSONSerialization.jsonObject(with: secondBodyData) as? [String: Any]
    )
    let secondEvents = try #require(secondPayload["events"] as? [[String: Any]])
    #expect(secondEvents.map { $0["name"] as? String } == ["about_action_tapped", "tap_other_app"])
    let secondProps = try #require(secondPayload["user_properties"] as? [String: String])
    #expect(secondProps == ["pref_auto_trim": "true"])
  }

  @Test("ExtensionAnalyticsLogger and AnalyticsRelayDispatcher fall back without duplicates on errors, timeouts, and expiration")
  func relayFallbacksOnUnavailableFailureTimeoutAndExpiration() {
    let suiteName = "com.sareshwala.faraaz.montage.tests.relay-fallback.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suiteName)!
    defaults.removePersistentDomain(forName: suiteName)
    let tempDir = FileManager.default.temporaryDirectory
      .appendingPathComponent("MontageRelayFallback-\(UUID().uuidString)", isDirectory: true)
    defer {
      defaults.removePersistentDomain(forName: suiteName)
      try? FileManager.default.removeItem(at: tempDir)
    }

    let appID = AnalyticsRelayCredentials.productionGoogleAppID
    let now = Date(timeIntervalSince1970: 1_800_000_200)
    let queue = AppGroupAnalyticsQueue(directoryURL: tempDir, maxQueuedRecords: 50)
    let submitRecorder = LockedRecorder<Int>()

    func makeLogger(
      enabled: @escaping @Sendable () -> Bool = { return true },
      timeout: TimeInterval = 2.0,
      transport: any AnalyticsRelayTransport,
      runner: @escaping AnalyticsRelayDispatcher.ExpiringActivityRunner = { _, handler in
        handler(false)
      }
    ) -> ExtensionAnalyticsLogger {
      let dispatcher = AnalyticsRelayDispatcher(
        endpoint: URL(string: "https://example.invalid/collect"),
        defaultsProvider: { return defaults },
        expectedGoogleAppID: appID,
        isCollectionEnabled: enabled,
        extensionSessionStart: now.addingTimeInterval(-1),
        requestTimeout: timeout,
        transport: transport,
        performExpiringActivity: runner
      )
      return ExtensionAnalyticsLogger(
        queue: queue,
        scheduleBackgroundFlush: true,
        relayDispatcher: dispatcher,
        submitBackgroundFlush: {
          submitRecorder.record(1)
        }
      )
    }

    // 1. Missing credentials fall back to queue; screen_view alone does not schedule BG refresh.
    let noopTransport = MockRelayTransport { _, completion in
      completion(204, nil)
      return RelayCancelSpy()
    }
    let missingCredsLogger = makeLogger(transport: noopTransport)
    missingCredsLogger.log(.screenView(screenName: "share_sheet", screenClass: "ShareExtensionView"))
    #expect(queue.pendingCount(includeScreenViews: true) == 1)
    #expect(submitRecorder.snapshot().isEmpty)
    _ = queue.drain { _ in }

    // 2. Expired token and disabled collection fall back including user properties.
    AnalyticsRelayCredentials.saveAppInstanceID("APP_INSTANCE_FALLBACK_0123", googleAppID: appID, to: defaults)
    AnalyticsRelayCredentials.saveToken(
      "expired-token",
      expiry: Date().addingTimeInterval(30),
      googleAppID: appID,
      to: defaults
    )
    let expiredLogger = makeLogger(transport: noopTransport)
    expiredLogger.log(.aboutActionTapped(.privacyPolicy))
    #expect(queue.pendingCount() == 1)
    #expect(submitRecorder.snapshot().count == 1)
    _ = queue.drain { _ in }

    AnalyticsRelayCredentials.saveToken(
      "valid-token",
      expiry: Date().addingTimeInterval(3600),
      googleAppID: appID,
      to: defaults
    )
    let disabledLogger = makeLogger(enabled: { return false }, transport: noopTransport)
    disabledLogger.setUserProperty(.preferredAutoTrimEnabled(false))
    disabledLogger.log(.otherAppTapped(appName: "Clean Dial"))
    #expect(queue.pendingCount() == 2)
    _ = queue.drain { _ in }

    // 3. HTTP 401 and transport error fall back cleanly.
    let unauthorizedLogger = makeLogger(
      transport: MockRelayTransport { _, completion in
        completion(401, nil)
        return RelayCancelSpy()
      }
    )
    unauthorizedLogger.log(.hostSelectVideosTapped)
    #expect(queue.pendingCount() == 1)
    _ = queue.drain { _ in }

    let networkErrorLogger = makeLogger(
      transport: MockRelayTransport { _, completion in
        completion(nil, URLError(.notConnectedToInternet))
        return RelayCancelSpy()
      }
    )
    networkErrorLogger.log(.hostSelectVideosTapped)
    #expect(queue.pendingCount() == 1)
    _ = queue.drain { _ in }

    // 4. Timeout cancels in-flight task and falls back once without duplicates.
    let timeoutCancelSpy = RelayCancelSpy()
    let timeoutLogger = makeLogger(
      timeout: -2.1,
      transport: MockRelayTransport { _, _ in
        return timeoutCancelSpy
      }
    )
    timeoutLogger.log(.aboutActionTapped(.shareMontage))
    #expect(timeoutCancelSpy.cancelCount == 1)
    #expect(queue.pendingCount() == 1)
    _ = queue.drain { _ in }

    // 5. System expiration cancels in-flight task and falls back once even if transport completes late.
    let expireCancelSpy = RelayCancelSpy()
    let completionBox = LockedRecorder<@Sendable (Int?, Error?) -> Void>()
    let transportStarted = DispatchSemaphore(value: 0)
    let expireTransport = MockRelayTransport { _, completion in
      completionBox.record(completion)
      transportStarted.signal()
      return expireCancelSpy
    }
    let drainFinished = DispatchSemaphore(value: 0)
    let expirationFinished = DispatchSemaphore(value: 0)
    let expireLogger = makeLogger(
      timeout: 5.0,
      transport: expireTransport,
      runner: { _, handler in
        DispatchQueue.global(qos: .userInitiated).async {
          handler(false)
          drainFinished.signal()
        }
        DispatchQueue.global(qos: .userInitiated).async {
          _ = transportStarted.wait(timeout: .now() + 5)
          handler(true)
          expirationFinished.signal()
        }
      }
    )
    expireLogger.log(.otherAppTapped(appName: "Forecash"))
    #expect(drainFinished.wait(timeout: .now() + 5) == .success)
    #expect(expirationFinished.wait(timeout: .now() + 5) == .success)
    completionBox.snapshot().first?(502, nil)
    #expect(expireCancelSpy.cancelCount == 1)
    #expect(queue.pendingCount() == 1)
    _ = queue.drain { _ in }
  }

  private static func extractJavaScriptSetLiterals(
    named constantName: String,
    in source: String
  ) throws -> Set<String> {
    let pattern = "const \(constantName) = new Set\\(\\[([\\s\\S]*?)\\]\\);"
    let regex = try NSRegularExpression(pattern: pattern)
    let fullRange = NSRange(source.startIndex..., in: source)
    let match = try #require(regex.firstMatch(in: source, range: fullRange))
    let bodyRange = try #require(Range(match.range(at: 1), in: source))
    let body = String(source[bodyRange])

    let itemRegex = try NSRegularExpression(pattern: "\"([^\"]+)\"")
    let matches = itemRegex.matches(in: body, range: NSRange(body.startIndex..., in: body))
    var values: Set<String> = []
    for item in matches {
      if let itemRange = Range(item.range(at: 1), in: body) {
        values.insert(String(body[itemRange]))
      }
    }

    return values
  }
}

private nonisolated final class RelayCancelSpy: AnalyticsRelayCancellable, @unchecked Sendable {
  private let lock = NSLock()
  private var count = 0

  var cancelCount: Int {
    lock.lock()
    let current = count
    lock.unlock()
    return current
  }

  func cancel() {
    lock.lock()
    count += 1
    lock.unlock()
  }
}

private nonisolated final class MockRelayTransport: AnalyticsRelayTransport, @unchecked Sendable {
  private let lock = NSLock()
  private var recordedRequests: [URLRequest] = []
  private let handler: @Sendable (URLRequest, @escaping @Sendable (Int?, Error?) -> Void) ->
    any AnalyticsRelayCancellable

  init(
    handler: @escaping @Sendable (URLRequest, @escaping @Sendable (Int?, Error?) -> Void) ->
      any AnalyticsRelayCancellable
  ) {
    self.handler = handler
  }

  func send(
    _ request: URLRequest,
    completion: @escaping @Sendable (Int?, Error?) -> Void
  ) -> any AnalyticsRelayCancellable {
    lock.lock()
    recordedRequests.append(request)
    lock.unlock()
    return handler(request, completion)
  }

  func requestsSnapshot() -> [URLRequest] {
    lock.lock()
    let snapshot = recordedRequests
    lock.unlock()
    return snapshot
  }
}

private final class BundleToken {}
