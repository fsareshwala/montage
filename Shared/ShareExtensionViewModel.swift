import Combine
import Foundation
import PhotosUI
import UICompatibility

/// Protocol abstracting `VideoMergeEngine` for `ShareExtensionViewModel` so Share Sheet
/// orchestration, progress gating, and cleanup can be unit tested deterministically.
public protocol VideoMerging: Actor {
  func loadClips(
    from extensionItems: [NSExtensionItem],
    onProgress: (@Sendable (Int, Int) -> Void)?
  ) async throws -> [ClipItem]

  func loadClips(
    from providers: [NSItemProvider],
    assetIdentifiers: [String?],
    onProgress: (@Sendable (Int, Int) -> Void)?
  ) async throws -> [ClipItem]

  func mergeAndSave(
    clips: [ClipItem],
    configuration: MergeConfiguration,
    onPhaseChange: (@Sendable (MergePhase) -> Void)?
  ) async throws -> MergeResult

  func deleteSourceAssets(localIdentifiers: [String]) async throws -> Bool
  nonisolated func cleanupTemporaryFile(for clip: ClipItem)
  nonisolated func cleanupTemporaryFiles(for clips: [ClipItem])
}

extension VideoMergeEngine: VideoMerging {}

/// Coordinates clip loading, reordering, removal, per-merge Auto-Trim overrides, adding extra
/// videos, and merge/save lifecycle for the Montage Share Extension.
@MainActor
final class ShareExtensionViewModel: ObservableObject {
  @Published var clipState = ShareClipListState()
  @Published var isLoadingClips = true
  @Published var isAddingClips = false
  @Published var isShowingVideoPicker = false
  @Published var isAutoTrimDisabledForMerge = false
  @Published var loadedCount = 0
  @Published var totalToLoad = 0
  @Published var mergePhase: MergePhase?
  @Published var errorMessage: String?
  @Published var selectionFeedbackTrigger = 0
  @Published var completionFeedbackTrigger = 0

  private let extensionItems: [NSExtensionItem]
  private let settings: AppSettings
  private let engine: any VideoMerging
  private let maxClipCount: Int
  private let completionDismissDelayMilliseconds: UInt64
  private let onCancel: () -> Void
  private let onComplete: () -> Void

  private var activeTask: Task<Void, Never>?
  private var addClipsTask: Task<Void, Never>?
  private var activeMergeToken = 0
  private var activeAddClipsToken = 0

  init(
    extensionItems: [NSExtensionItem],
    settings: AppSettings? = nil,
    engine: any VideoMerging = VideoMergeEngine(),
    maxClipCount: Int? = nil,
    completionDismissDelayMilliseconds: UInt64 = 1100,
    onCancel: @escaping () -> Void,
    onComplete: @escaping () -> Void
  ) {
    self.extensionItems = extensionItems
    self.settings = settings ?? AppSettings()
    self.engine = engine
    self.maxClipCount = max(1, maxClipCount ?? ShareExtensionLimits.maxClipCount)
    self.completionDismissDelayMilliseconds = completionDismissDelayMilliseconds
    self.onCancel = onCancel
    self.onComplete = onComplete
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
    if isMerging || isCompleted || isAddingClips {
      return true
    } else {
      return false
    }
  }

  var configuration: MergeConfiguration {
    makeEffectiveConfiguration()
  }

  var autoTrimOverrideInterval: TrimInterval? {
    guard settings.autoTrimEnabled, isAutoTrimDisabledForMerge else {
      return nil
    }

    return settings.autoTrimInterval
  }

  var remainingClipCapacity: Int {
    max(0, maxClipCount - clipState.clips.count)
  }

  var canAddMoreClips: Bool {
    return remainingClipCapacity > 0
  }

  var estimatedOutputDuration: TimeInterval {
    configuration.estimatedOutputDuration(for: clipState.clips.map(\.duration))
  }

  var displayedErrorMessage: String? {
    errorMessage ?? clipState.noticeMessage(for: configuration)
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
    if isAddingClips {
      return false
    }

    return clipState.canSave(with: configuration)
  }

  // MARK: - Lifecycle Actions

  func loadSharedClips() async {
    settings.reload()
    objectWillChange.send()
    isLoadingClips = true
    errorMessage = nil

    do {
      let loaded = try await engine.loadClips(from: extensionItems) { [weak self] current, total in
        Task { @MainActor [weak self] in
          self?.loadedCount = current
          self?.totalToLoad = total
        }
      }
      clipState.load(loaded)
    } catch is CancellationError {
      return
    } catch {
      errorMessage = error.localizedDescription
    }

    isLoadingClips = false
  }

  func presentVideoPicker() {
    guard !isMerging, !isCompleted, !isAddingClips, canAddMoreClips else {
      return
    }

    isShowingVideoPicker = true
  }

  func toggleAutoTrimForMerge() {
    guard !isMerging, !isCompleted, !isAddingClips else {
      return
    }

    isAutoTrimDisabledForMerge.toggle()
    errorMessage = nil
    selectionFeedbackTrigger += 1
  }

  func handlePickedVideos(_ results: [PHPickerResult]) {
    isShowingVideoPicker = false
    guard !results.isEmpty else {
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
    let capacity = remainingClipCapacity
    guard !providers.isEmpty, capacity > 0 else {
      return nil
    }

    let clampedProviders = Array(providers.prefix(capacity))
    let clampedIdentifiers = Array(assetIdentifiers.prefix(capacity))

    addClipsTask?.cancel()
    activeAddClipsToken += 1
    let token = activeAddClipsToken

    isAddingClips = true
    errorMessage = nil

    let task = Task { @MainActor [weak self] in
      guard let self else {
        return
      }

      do {
        let loaded = try await self.engine.loadClips(
          from: clampedProviders,
          assetIdentifiers: clampedIdentifiers,
          onProgress: nil
        )
        guard !Task.isCancelled, self.activeAddClipsToken == token else {
          return
        }

        if !loaded.isEmpty {
          self.clipState.append(loaded)
          self.selectionFeedbackTrigger += 1
        }
      } catch is CancellationError {
        if self.activeAddClipsToken == token {
          self.isAddingClips = false
        }

        return
      } catch {
        if self.activeAddClipsToken == token {
          self.errorMessage = error.localizedDescription
        }
      }

      if self.activeAddClipsToken == token {
        self.isAddingClips = false
      }
    }
    addClipsTask = task
    return task
  }

  func reorderClips(orderedIDs: [UUID]) {
    clipState.reorder(to: orderedIDs)
    errorMessage = nil
    selectionFeedbackTrigger += 1
  }

  func removeClip(withID id: UUID) {
    guard let removedClip = clipState.removeClip(withID: id) else {
      return
    }

    errorMessage = nil
    engine.cleanupTemporaryFile(for: removedClip)
    selectionFeedbackTrigger += 1
  }

  @discardableResult
  func startMerge() -> Task<Void, Never>? {
    guard !isMerging, !isCompleted, !isAddingClips else {
      return nil
    }

    settings.reload()
    objectWillChange.send()
    let config = makeEffectiveConfiguration()
    guard clipState.canSave(with: config) else {
      return nil
    }

    let currentClips = clipState.clips
    let allLoadedClips = clipState.allLoadedClips
    errorMessage = nil
    mergePhase = .preparing

    activeMergeToken += 1
    let token = activeMergeToken

    let task = Task { @MainActor [weak self] in
      guard let self else {
        return
      }

      do {
        let result = try await self.engine.mergeAndSave(
          clips: currentClips,
          configuration: config
        ) { [weak self] phase in
          Task { @MainActor [weak self] in
            self?.applyMergePhase(phase, for: token)
          }
        }

        // Invalidate the merge progress token immediately so any late export-progress callbacks
        // queued on MainActor cannot overwrite `.cleaningUp` or `.completed`.
        guard self.activeMergeToken == token else {
          return
        }

        self.activeMergeToken += 1

        // Only prompt to delete source clips AFTER the exported video is safely saved.
        if config.deleteSourceClipsAfterMerge, !result.sourceAssetIdentifiers.isEmpty {
          self.mergePhase = .cleaningUp
          _ = try? await self.engine.deleteSourceAssets(
            localIdentifiers: result.sourceAssetIdentifiers
          )
        }

        self.mergePhase = .completed
        self.completionFeedbackTrigger += 1

        if self.completionDismissDelayMilliseconds > 0 {
          try? await TaskSleepCompatibility.shared.sleep(
            milliseconds: self.completionDismissDelayMilliseconds
          )
        }

        self.engine.cleanupTemporaryFiles(for: allLoadedClips)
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
        }
      }
    }
    activeTask = task
    return task
  }

  func cancelAndDismiss() {
    cancelActiveTasks()
    engine.cleanupTemporaryFiles(for: clipState.allLoadedClips)
    onCancel()
  }

  func cancelActiveTasks() {
    activeMergeToken += 1
    activeAddClipsToken += 1
    activeTask?.cancel()
    addClipsTask?.cancel()
    isAddingClips = false
  }

  // MARK: - Private Helpers

  private func makeEffectiveConfiguration() -> MergeConfiguration {
    let base = settings.makeConfiguration()
    if isAutoTrimDisabledForMerge {
      return base.withAutoTrimEnabled(false)
    } else {
      return base
    }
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
}
