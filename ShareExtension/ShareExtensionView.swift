import SwiftUI
import UIKit

/// Focused, distraction-free Share Sheet UI for reordering, removing, merging, and trimming
/// video clips. Intentionally contains no settings controls — all preferences live in the host app.
struct ShareExtensionView: View {
  let extensionItems: [NSExtensionItem]
  let onCancel: () -> Void
  let onComplete: () -> Void

  @StateObject private var settings = AppSettings()
  @State private var clipState = ShareClipListState()
  @State private var isLoadingClips = true
  @State private var loadedCount = 0
  @State private var totalToLoad = 0

  @State private var mergePhase: MergePhase?
  @State private var errorMessage: String?
  @State private var selectionFeedbackTrigger = 0
  @State private var completionFeedbackTrigger = 0
  @State private var activeTask: Task<Void, Never>?

  private let engine = VideoMergeEngine()

  private var isMerging: Bool {
    guard let mergePhase else {
      return false
    }

    if mergePhase == .completed {
      return false
    } else {
      return true
    }
  }

  private var isCompleted: Bool {
    return mergePhase == .completed
  }

  private var configuration: MergeConfiguration {
    settings.makeConfiguration()
  }

  private var estimatedOutputDuration: TimeInterval {
    configuration.estimatedOutputDuration(for: clipState.clips.map(\.duration))
  }

  private var displayedErrorMessage: String? {
    errorMessage ?? clipState.noticeMessage(for: configuration)
  }

  private var displayedWarningBanner: ShareSheetWarningBanner? {
    clipState.warningBanner(for: configuration)
  }

  var body: some View {
    CompatibleNavigationContainer {
      Group {
        if isLoadingClips {
          loadingStateView
        } else if clipState.clips.isEmpty {
          emptyStateView
        } else {
          clipListView
        }
      }
      .background(Color(.systemGroupedBackground))
      .navigationTitle("Montage")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button("Cancel") {
            cancelAndDismiss()
          }
          .disabled(isCompleted)
        }

        ToolbarItem(placement: ToolbarPlacementCompatibility.shared.topBarTrailing) {
          if !clipState.clips.isEmpty {
            summaryPill
          }
        }
      }
      .safeAreaInset(edge: .bottom) {
        if !isLoadingClips && !clipState.clips.isEmpty {
          floatingBottomBar
        }
      }
    }
    .compatibleSensoryFeedback(.selection, trigger: selectionFeedbackTrigger)
    .compatibleSensoryFeedback(.success, trigger: completionFeedbackTrigger)
    .task {
      await loadSharedClips()
    }
    .onDisappear {
      activeTask?.cancel()
    }
  }

  // MARK: - Header Summary Pill

  private var summaryPill: some View {
    HStack(spacing: 5) {
      Text(clipState.clipCountLabel)
      Text("·")
        .foregroundStyle(.tertiary)
      Text(DurationFormatter.format(estimatedOutputDuration))
    }
    .font(.footnote.weight(.semibold))
    .monospacedDigit()
    .foregroundStyle(.secondary)
    .compatibleToolbarPill()
    .accessibilityElement(children: .combine)
    .accessibilityLabel(
      "\(clipState.clipCountLabel), total duration \(DurationFormatter.format(estimatedOutputDuration))"
    )
  }

  // MARK: - Loading and Empty States

  private var loadingStateView: some View {
    VStack(spacing: 14) {
      ProgressView()
        .controlSize(.large)

      Text(loadingProgressTitle)
        .font(.headline)
        .monospacedDigit()
        .foregroundStyle(.primary)

      Text(loadingProgressSubtitle)
        .font(.footnote)
        .foregroundStyle(.secondary)
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .padding()
  }

  private var loadingProgressTitle: String {
    if totalToLoad > 0 {
      "Loading Clip \(loadedCount) of \(totalToLoad)…"
    } else {
      "Loading Clips…"
    }
  }

  private var loadingProgressSubtitle: String {
    if totalToLoad == 1 {
      "Preparing video…"
    } else {
      "Preparing videos for quick reordering…"
    }
  }

  private var emptyStateView: some View {
    CompatibleContentUnavailableView(
      title: clipState.emptyStateTitle,
      systemImage: SystemSymbolCompatibility.shared.videoStack,
      description: errorMessage ?? clipState.emptyStateDescription,
      actionTitle: "Close",
      action: cancelAndDismiss
    )
    .frame(maxWidth: .infinity, maxHeight: .infinity)
  }

  // MARK: - Reorderable Clip List

  private var clipListView: some View {
    ClipListCollectionView(
      clips: clipState.clips,
      configuration: configuration,
      errorMessage: displayedErrorMessage,
      warningBanner: displayedWarningBanner,
      orientationAudit: clipState.orientationAudit,
      sectionHeaderTitle: clipState.sectionHeaderTitle,
      isInteractionDisabled: isMerging || isCompleted,
      isScrollDisabled: isMerging,
      onReorder: reorderClips,
      onRemove: removeClip
    )
    .ignoresSafeArea()
  }

  // MARK: - Floating Bottom Action Bar

  private var floatingBottomBar: some View {
    Group {
      if isCompleted {
        completedContent
          .padding(16)
          .frame(maxWidth: .infinity)
          .compatibleFloatingBar(cornerRadius: 24)
      } else if let mergePhase {
        mergingProgressContent(phase: mergePhase)
          .padding(16)
          .frame(maxWidth: .infinity)
          .compatibleFloatingBar(cornerRadius: 24)
      } else {
        mergeActionButton
      }
    }
    .padding(.horizontal, 16)
    .padding(.bottom, 8)
    .animation(AnimationCompatibility.shared.snappy(duration: 0.25), value: mergePhase)
  }

  private var mergeActionButton: some View {
    Button {
      startMerge()
    } label: {
      Label(
        clipState.actionButtonTitle(for: configuration),
        systemImage: clipState.actionButtonSymbol(for: configuration)
      )
      .font(.headline)
      .frame(maxWidth: .infinity, minHeight: 50)
    }
    .compatibleButtonStyle(.prominent)
    .disabled(!clipState.canSave(with: configuration))
  }

  private func mergingProgressContent(phase: MergePhase) -> some View {
    VStack(spacing: 10) {
      HStack {
        Text(phase.statusText(forClipCount: clipState.clips.count))
          .font(.subheadline.weight(.semibold))
          .foregroundStyle(.primary)

        Spacer()

        Text("\(Int((phase.overallProgress * 100).rounded()))%")
          .font(.subheadline.weight(.semibold))
          .monospacedDigit()
          .foregroundStyle(.secondary)
      }

      ProgressView(value: phase.overallProgress, total: 1.0)
        .progressViewStyle(.linear)
        .tint(.accentColor)
    }
    .padding(.vertical, 6)
  }

  private var completedContent: some View {
    HStack(spacing: 10) {
      Image(systemName: "checkmark.circle.fill")
        .font(.title2)
        .foregroundStyle(.green)
        .compatibleSymbolBounce(value: completionFeedbackTrigger)

      Text("Saved to Photos")
        .font(.headline)
        .foregroundStyle(.primary)
    }
    .frame(maxWidth: .infinity, minHeight: 50)
  }

  // MARK: - Actions

  private func reorderClips(orderedIDs: [UUID]) {
    clipState.reorder(to: orderedIDs)
    errorMessage = nil
    selectionFeedbackTrigger += 1
  }

  private func removeClip(withID id: UUID) {
    guard let removedClip = clipState.removeClip(withID: id) else {
      return
    }

    errorMessage = nil
    engine.cleanupTemporaryFile(for: removedClip)
    selectionFeedbackTrigger += 1
  }

  private func loadSharedClips() async {
    settings.reload()
    isLoadingClips = true
    errorMessage = nil

    do {
      let loaded = try await engine.loadClips(from: extensionItems) { current, total in
        Task { @MainActor in
          loadedCount = current
          totalToLoad = total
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

  private func startMerge() {
    guard !isMerging, !isCompleted else {
      return
    }

    settings.reload()
    let config = settings.makeConfiguration()
    guard clipState.canSave(with: config) else {
      return
    }

    let currentClips = clipState.clips
    let allLoadedClips = clipState.allLoadedClips
    errorMessage = nil
    mergePhase = .preparing

    activeTask = Task {
      do {
        let result = try await engine.mergeAndSave(
          clips: currentClips,
          configuration: config
        ) { phase in
          Task { @MainActor in
            mergePhase = phase
          }
        }

        // Only prompt to delete source clips AFTER the exported video is safely saved.
        if config.deleteSourceClipsAfterMerge, !result.sourceAssetIdentifiers.isEmpty {
          mergePhase = .cleaningUp
          _ = try? await engine.deleteSourceAssets(
            localIdentifiers: result.sourceAssetIdentifiers
          )
        }

        mergePhase = .completed
        completionFeedbackTrigger += 1

        try? await TaskSleepCompatibility.shared.sleep(milliseconds: 1100)
        engine.cleanupTemporaryFiles(for: allLoadedClips)
        onComplete()
      } catch is CancellationError {
        mergePhase = nil
      } catch VideoMergeError.cancelled {
        mergePhase = nil
      } catch {
        mergePhase = nil
        errorMessage = error.localizedDescription
      }
    }
  }

  private func cancelAndDismiss() {
    activeTask?.cancel()
    engine.cleanupTemporaryFiles(for: clipState.allLoadedClips)
    onCancel()
  }
}
