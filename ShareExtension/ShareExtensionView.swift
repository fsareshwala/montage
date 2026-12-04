import PhotosUI
import SwiftUI
import UICompatibility
import UIKit

/// Focused, distraction-free Share Sheet UI for reordering, removing, merging, and trimming
/// video clips. Keeps host-app settings untouched while supporting per-merge Auto-Trim overrides
/// and adding extra clips when heavy trimming is detected.
struct ShareExtensionView: View {
  @StateObject private var viewModel: ShareExtensionViewModel

  init(
    extensionItems: [NSExtensionItem],
    onCancel: @escaping () -> Void,
    onComplete: @escaping () -> Void
  ) {
    _viewModel = StateObject(
      wrappedValue: ShareExtensionViewModel(
        extensionItems: extensionItems,
        onCancel: onCancel,
        onComplete: onComplete
      )
    )
  }

  var body: some View {
    CompatibleNavigationContainer {
      Group {
        if viewModel.isLoadingClips {
          loadingStateView
        } else if viewModel.clipState.clips.isEmpty {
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
            viewModel.cancelAndDismiss()
          }
          .disabled(viewModel.isCompleted)
        }

        ToolbarItem(placement: ToolbarPlacementCompatibility.shared.topBarTrailing) {
          if !viewModel.clipState.clips.isEmpty {
            summaryPill
          }
        }
      }
      .safeAreaInset(edge: .bottom) {
        if !viewModel.isLoadingClips && !viewModel.clipState.clips.isEmpty {
          floatingBottomBar
        }
      }
    }
    .compatibleSensoryFeedback(.selection, trigger: viewModel.selectionFeedbackTrigger)
    .compatibleSensoryFeedback(.success, trigger: viewModel.completionFeedbackTrigger)
    .sheet(isPresented: $viewModel.isShowingVideoPicker) {
      VideoLibraryPickerView(selectionLimit: max(1, viewModel.remainingClipCapacity)) { results in
        viewModel.handlePickedVideos(results)
      }
    }
    .task {
      await viewModel.loadSharedClips()
    }
    .onDisappear {
      viewModel.cancelActiveTasks()
    }
  }

  // MARK: - Header Summary Pill

  private var summaryPill: some View {
    HStack(spacing: 5) {
      Text(viewModel.clipState.clipCountLabel)
      Text("·")
        .foregroundStyle(.tertiary)
      Text(DurationFormatter.format(viewModel.estimatedOutputDuration))
    }
    .font(.footnote.weight(.semibold))
    .monospacedDigit()
    .foregroundStyle(.secondary)
    .compatibleToolbarPill()
    .accessibilityElement(children: .combine)
    .accessibilityLabel(
      "\(viewModel.clipState.clipCountLabel), total duration \(DurationFormatter.format(viewModel.estimatedOutputDuration))"
    )
  }

  // MARK: - Loading and Empty States

  private var loadingStateView: some View {
    VStack(spacing: 14) {
      ProgressView()
        .controlSize(.large)

      Text(viewModel.loadingProgressTitle)
        .font(.headline)
        .monospacedDigit()
        .foregroundStyle(.primary)

      Text(viewModel.loadingProgressSubtitle)
        .font(.footnote)
        .foregroundStyle(.secondary)
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .padding()
  }

  private var emptyStateView: some View {
    CompatibleContentUnavailableView(
      title: viewModel.clipState.emptyStateTitle,
      systemImage: SystemSymbolCompatibility.shared.videoStack,
      description: viewModel.errorMessage ?? viewModel.clipState.emptyStateDescription,
      actionTitle: "Close",
      action: viewModel.cancelAndDismiss
    )
    .frame(maxWidth: .infinity, maxHeight: .infinity)
  }

  // MARK: - Reorderable Clip List

  private var clipListView: some View {
    ClipListCollectionView(
      clipState: viewModel.clipState,
      configuration: viewModel.configuration,
      autoTrimOverrideInterval: viewModel.autoTrimOverrideInterval,
      errorMessage: viewModel.displayedErrorMessage,
      isInteractionDisabled: viewModel.isInteractionDisabled,
      isAddingClips: viewModel.isAddingClips,
      isScrollDisabled: viewModel.isMerging,
      canAddMoreClips: viewModel.canAddMoreClips,
      onReorder: viewModel.reorderClips,
      onRemove: viewModel.removeClip,
      onAddClips: viewModel.presentVideoPicker,
      onToggleAutoTrimForMerge: viewModel.toggleAutoTrimForMerge
    )
    .ignoresSafeArea()
  }

  // MARK: - Floating Bottom Action Bar

  private var floatingBottomBar: some View {
    Group {
      if viewModel.isCompleted {
        floatingBarCard {
          completedContent
        }
      } else if let mergePhase = viewModel.mergePhase {
        floatingBarCard {
          mergingProgressContent(phase: mergePhase)
        }
      } else {
        mergeActionButton
      }
    }
    .padding(.horizontal, 16)
    .padding(.bottom, 8)
    .animation(AnimationCompatibility.shared.snappy(duration: 0.25), value: viewModel.mergePhase)
  }

  private func floatingBarCard<Content: View>(@ViewBuilder content: () -> Content) -> some View {
    content()
      .padding(16)
      .frame(maxWidth: .infinity)
      .compatibleFloatingBar(cornerRadius: 24)
  }

  private var mergeActionButton: some View {
    Button {
      viewModel.startMerge()
    } label: {
      Label(
        viewModel.clipState.actionButtonTitle(for: viewModel.configuration),
        systemImage: viewModel.clipState.actionButtonSymbol(for: viewModel.configuration)
      )
      .font(.headline)
      .frame(maxWidth: .infinity, minHeight: 50)
    }
    .compatibleButtonStyle(.prominent)
    .disabled(!viewModel.canSave)
  }

  private func mergingProgressContent(phase: MergePhase) -> some View {
    VStack(spacing: 10) {
      HStack {
        Text(phase.statusText(forClipCount: viewModel.clipState.clips.count))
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
        .compatibleSymbolBounce(value: viewModel.completionFeedbackTrigger)

      Text("Saved to Photos")
        .font(.headline)
        .foregroundStyle(.primary)
    }
    .frame(maxWidth: .infinity, minHeight: 50)
  }
}
