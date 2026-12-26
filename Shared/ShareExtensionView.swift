import PhotosUI
import SwiftUI
import UICompatibility
import UIKit

/// Focused, distraction-free Share Sheet UI for reordering, removing, merging, and trimming
/// video clips. Keeps host-app settings untouched while supporting per-merge Auto-Trim overrides
/// and adding extra clips when heavy trimming is detected.
struct ShareExtensionView: View {
  @ObservedObject private var viewModel: ShareExtensionViewModel
  private let onModalInPresentationChange: ((Bool) -> Void)?

  init(
    viewModel: ShareExtensionViewModel,
    onModalInPresentationChange: ((Bool) -> Void)? = nil
  ) {
    self.viewModel = viewModel
    self.onModalInPresentationChange = onModalInPresentationChange
  }

  init(
    extensionItems: [NSExtensionItem],
    onModalInPresentationChange: ((Bool) -> Void)? = nil,
    onCancel: @escaping () -> Void,
    onComplete: @escaping () -> Void
  ) {
    self.init(
      viewModel: ShareExtensionViewModel(
        extensionItems: extensionItems,
        onCancel: onCancel,
        onComplete: onComplete
      ),
      onModalInPresentationChange: onModalInPresentationChange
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
          VStack(spacing: 0) {
            clipListView

            dockedBottomBar
          }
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
    }
    .compatibleSensoryFeedback(.selection, trigger: viewModel.selectionFeedbackTrigger)
    .compatibleSensoryFeedback(.success, trigger: viewModel.completionFeedbackTrigger)
    .interactiveDismissDisabled(viewModel.blocksInteractiveDismissal)
    .compatibleOnChange(of: viewModel.blocksInteractiveDismissal) { isProtected in
      onModalInPresentationChange?(isProtected)
    }
    .sheet(isPresented: $viewModel.isShowingVideoPicker) {
      VideoLibraryPickerView(
        selectionLimit: max(1, viewModel.remainingClipCapacity)
      ) { results in
        viewModel.handlePickedVideos(results)
      }
    }
    .sheet(isPresented: $viewModel.isShowingAudioFilePicker) {
      AudioFilePickerView { pickedURL in
        viewModel.handlePickedAudioFile(pickedURL)
      }
    }
    .sheet(isPresented: $viewModel.isShowingMontagePreview) {
      MontagePreviewView(
        inputs: viewModel.previewInputs,
        inputsPublisher: viewModel.previewInputsPublisher,
        durationLabel: DurationFormatter.format(viewModel.estimatedOutputDuration),
        itemBuilder: {
          try await viewModel.makePreviewPlayerItem()
        },
        onDismiss: {
          viewModel.dismissMontagePreview()
        }
      )
    }
    .sheet(item: $viewModel.trimmingClip) { clip in
      ClipTrimView(
        clip: clip,
        onCancel: {
          viewModel.dismissClipTrim()
        },
        onApply: { trimRange in
          viewModel.applyManualTrim(trimRange, forClipWithID: clip.id)
        }
      )
    }
    .task {
      await viewModel.loadSharedClips()
    }
    .onReceive(
      NotificationCenter.default.publisher(for: .NSExtensionHostWillEnterForeground)
    ) { _ in
      viewModel.refreshSettingsFromForeground()
    }
    .onReceive(
      NotificationCenter.default.publisher(for: UIApplication.willEnterForegroundNotification)
    ) { _ in
      viewModel.refreshSettingsFromForeground()
    }
    .onReceive(
      NotificationCenter.default.publisher(for: .NSExtensionHostDidEnterBackground)
    ) { _ in
      viewModel.handleSceneDidEnterBackground()
    }
    .onReceive(
      NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)
    ) { _ in
      viewModel.handleSceneDidEnterBackground()
    }
    .onDisappear {
      viewModel.handleExtensionDisappear()
    }
  }

  // MARK: - Header Summary Pill

  private var summaryPill: some View {
    Button {
      viewModel.presentMontagePreview()
    } label: {
      HStack(spacing: 5) {
        Image(systemName: "play.fill")
          .font(.caption2)
          .accessibilityHidden(true)

        Text(viewModel.clipState.clipCountLabel)

        Text("·")
          .foregroundStyle(.tertiary)

        Text(DurationFormatter.format(viewModel.estimatedOutputDuration))
      }
      .font(.footnote.weight(.semibold))
      .monospacedDigit()
      .foregroundStyle(.secondary)
      .compatibleToolbarPill()
    }
    .buttonStyle(.plain)
    .disabled(viewModel.isInteractionDisabled)
    .accessibilityElement(children: .combine)
    .accessibilityLabel(
      "\(viewModel.clipState.clipCountLabel), total duration \(DurationFormatter.format(viewModel.estimatedOutputDuration))"
    )
    .accessibilityHint("Plays a preview of the montage")
    .accessibilityIdentifier("toolbar.summaryPreviewButton")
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
      systemImage: viewModel.clipState.emptyStateSymbolName,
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
      errorMessage: viewModel.displayedErrorMessage,
      isInteractionDisabled: viewModel.isInteractionDisabled,
      isAddingClips: viewModel.isAddingClips,
      isScrollDisabled: viewModel.isMerging,
      canAddMoreClips: viewModel.canAddMoreClips,
      onReorder: viewModel.reorderClips,
      onRemove: viewModel.removeClip,
      onToggleMute: viewModel.toggleMuteClip,
      onAddClips: viewModel.presentVideoPicker,
      onTrimClip: viewModel.presentClipTrim,
      onResetTrimClip: viewModel.resetManualTrim
    )
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .ignoresSafeArea(edges: [.top, .horizontal])
  }

  // MARK: - Docked Bottom Action Bar

  private var highlightModeBinding: Binding<HighlightMode> {
    Binding(
      get: { viewModel.highlightModeForMerge },
      set: { mode in
        viewModel.setHighlightModeForMerge(mode)
      }
    )
  }

  private var autoTrimBinding: Binding<Bool> {
    Binding(
      get: { viewModel.isAutoTrimEnabledForMerge },
      set: { isEnabled in
        viewModel.setAutoTrimForMerge(isEnabled)
      }
    )
  }

  private var dockedBottomBar: some View {
    VStack(spacing: 0) {
      Divider()

      Group {
        if viewModel.isCompleted {
          completedContent
        } else if let mergePhase = viewModel.mergePhase {
          mergingProgressContent(phase: mergePhase)
        } else {
          VStack(spacing: 10) {
            if viewModel.showsPresetRow {
              presetRow
              Divider()
            }

            if !viewModel.activeOptionChips.isEmpty {
              activeOptionChipsStrip
            }

            HStack(spacing: 10) {
              mergeOptionsMenuButton
              mergeActionButton
            }
          }
        }
      }
      .padding(.horizontal, 16)
      .padding(.top, 12)
      .padding(.bottom, 12)
      .animation(AnimationCompatibility.shared.snappy(duration: 0.25), value: viewModel.mergePhase)
      .animation(
        AnimationCompatibility.shared.snappy(duration: 0.2),
        value: viewModel.activeOptionChips
      )
    }
    .frame(maxWidth: .infinity)
    .background(
      Color(.secondarySystemGroupedBackground)
        .ignoresSafeArea(edges: [.bottom, .horizontal])
    )
  }

  private var presetRowSymbolName: String {
    if viewModel.selectedPreset != nil {
      return "bookmark.fill"
    } else {
      return "bookmark"
    }
  }

  private var presetRowSubtitle: String {
    if let preset = viewModel.selectedPreset {
      return preset.summaryLine
    } else {
      return "Default settings"
    }
  }

  private var presetRow: some View {
    HStack(alignment: .center, spacing: 10) {
      Image(systemName: presetRowSymbolName)
        .font(.body.weight(.semibold))
        .foregroundStyle(Color.accentColor)
        .frame(width: 24, height: 24)
        .accessibilityHidden(true)

      VStack(alignment: .leading, spacing: 1) {
        Text("Preset")
          .font(.subheadline.weight(.semibold))
          .foregroundStyle(.primary)

        Text(presetRowSubtitle)
          .font(.caption)
          .foregroundStyle(.secondary)
          .lineLimit(1)
      }

      Spacer(minLength: 8)

      Menu {
        Button {
          viewModel.selectPreset(withID: nil)
        } label: {
          if viewModel.selectedPreset == nil {
            Label("None", systemImage: "checkmark")
          } else {
            Text("None")
          }
        }

        Section("Saved Presets") {
          ForEach(viewModel.availablePresets) { preset in
            Button {
              viewModel.selectPreset(withID: preset.id)
            } label: {
              if viewModel.selectedPreset?.id == preset.id {
                Label(preset.name, systemImage: "checkmark")
              } else {
                Text(preset.name)
              }
            }
          }
        }
      } label: {
        HStack(spacing: 4) {
          Text(viewModel.selectedPreset?.name ?? "None")
            .font(.subheadline)
            .lineLimit(1)
            .truncationMode(.middle)

          Image(systemName: "chevron.up.chevron.down")
            .font(.caption2.weight(.semibold))
        }
        .foregroundStyle(Color.accentColor)
        .frame(minHeight: 44)
        .contentShape(Rectangle())
      }
      .disabled(viewModel.isInteractionDisabled)
      .accessibilityLabel("Preset, \(viewModel.selectedPreset?.name ?? "None")")
    }
    .frame(minHeight: 44)
  }

  private var activeOptionChipsStrip: some View {
    ScrollView(.horizontal, showsIndicators: false) {
      HStack(spacing: 8) {
        ForEach(viewModel.activeOptionChips) { chip in
          Button {
            viewModel.clearOptionChip(chip.kind)
          } label: {
            HStack(spacing: 6) {
              if chip.isLoading {
                ProgressView()
                  .controlSize(.mini)
              } else {
                Image(systemName: chip.symbolName)
                  .font(.caption2.weight(.semibold))
              }

              Text(chip.title)
                .font(.caption.weight(.semibold))
                .monospacedDigit()
                .lineLimit(1)

              Image(systemName: "xmark")
                .font(.system(size: 10, weight: .bold))
            }
            .foregroundStyle(Color.accentColor)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .frame(minHeight: 32)
            .background(Color.accentColor.opacity(0.14), in: Capsule())
            .overlay(
              Capsule()
                .strokeBorder(Color.accentColor.opacity(0.28), lineWidth: 1)
            )
          }
          .buttonStyle(.plain)
          .disabled(!viewModel.canInteractWithOptionChips)
          .accessibilityLabel(chip.accessibilityRemoveLabel)
        }
      }
    }
  }

  private var backgroundMusicMenuLabel: String {
    if viewModel.backgroundMusicForMerge.isEnabled {
      return "Music: \(viewModel.backgroundMusicForMerge.displayName)"
    } else {
      return "Background Music"
    }
  }

  private var mergeOptionsAccessibilityLabel: String {
    let activeCount = viewModel.activeOptionsBadgeCount
    if activeCount == 0 {
      return "Merge Options"
    } else if activeCount == 1 {
      return "Merge Options, 1 active"
    } else {
      return "Merge Options, \(activeCount) active"
    }
  }

  private var mergeOptionsMenuButton: some View {
    Menu {
      Picker(selection: highlightModeBinding) {
        ForEach(HighlightMode.allCases) { mode in
          Text(mode.displayName)
            .monospacedDigit()
            .tag(mode)
        }
      } label: {
        Label("Highlight Mode", systemImage: "bolt.fill")
      }

      Menu {
        Button {
          viewModel.setBackgroundMusicForMerge(.none)
        } label: {
          if !viewModel.backgroundMusicForMerge.isEnabled {
            Label("None", systemImage: "checkmark")
          } else {
            Text("None")
          }
        }

        Section("Built-In Moods") {
          ForEach(BuiltInMusicMood.allCases) { mood in
            Button {
              viewModel.setBackgroundMusicForMerge(.builtIn(mood))
            } label: {
              if viewModel.backgroundMusicForMerge == .builtIn(mood) {
                Label(mood.displayName, systemImage: "checkmark")
              } else {
                Text(mood.displayName)
              }
            }
          }
        }

        Section {
          if case .customFile(_, let name) = viewModel.backgroundMusicForMerge {
            Label(name, systemImage: "checkmark")
          }

          Button {
            viewModel.presentAudioFilePicker()
          } label: {
            Label("Choose Audio File…", systemImage: "folder")
          }
        }
      } label: {
        Label(backgroundMusicMenuLabel, systemImage: "music.note")
      }

      Toggle(isOn: autoTrimBinding) {
        Label(
          "Auto-Trim (\(viewModel.autoTrimInterval.markLabel))",
          systemImage: "scissors"
        )
      }
    } label: {
      Image(systemName: "slider.horizontal.3")
        .font(.headline)
        .frame(minWidth: 26, minHeight: 50)
    }
    .compatibleButtonStyle(.standard)
    .overlay(alignment: .topTrailing) {
      if viewModel.activeOptionsBadgeCount > 0 {
        Text("\(viewModel.activeOptionsBadgeCount)")
          .font(.caption2.weight(.bold))
          .monospacedDigit()
          .foregroundStyle(.white)
          .frame(minWidth: 20, minHeight: 20)
          .padding(.horizontal, 4)
          .background(Color.accentColor, in: Capsule())
          .offset(x: 4, y: -4)
          .allowsHitTesting(false)
          .accessibilityHidden(true)
      }
    }
    .disabled(viewModel.isInteractionDisabled)
    .accessibilityLabel(mergeOptionsAccessibilityLabel)
    .accessibilityIdentifier("footer.mergeOptionsButton")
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

/// Root `UIView` for `ShareViewController` that notifies when an already-mounted extension root
/// hierarchy is detached from its `_UIHostedWindow` (for example, when `window.rootViewController`
/// is cleared during host container teardown without an appearance transition).
final class ShareExtensionRootContainerView: UIView {
  var onDetachedFromWindow: (() -> Void)?
  private var hasAttachedToWindow = false

  override func didMoveToWindow() {
    super.didMoveToWindow()

    if window != nil {
      hasAttachedToWindow = true
      return
    }

    if hasAttachedToWindow {
      onDetachedFromWindow?()
    }
  }
}

/// Evaluates whether `ShareViewController.viewDidDisappear` or root-view window detachment
/// represents outer Share Extension host container dismissal/teardown versus an in-extension
/// full-screen modal covering the root view.
enum ShareExtensionContainerDismissalDetector {
  @MainActor
  static func shouldFinalizeOnRootDisappear(
    for rootViewController: UIViewController
  ) -> Bool {
    if isBeingDismissedOrRemovedFromParent(rootViewController) {
      return true
    }

    if let nav = rootViewController.navigationController,
      nav.viewControllers.contains(rootViewController),
      !isBeingDismissedOrRemovedFromParent(nav)
    {
      return false
    }

    // Ignore disappearance or window detachment caused by an active in-extension view-removing
    // modal (such as `.fullScreen` video playback) still mounted in the same live host window.
    // All other root disappearances—including XPC remote container dismissal over an open `.sheet`
    // and `_UIHostedWindow` root teardown—represent outer Share Extension dismissal.
    if hasActivePresentedModalInHostWindow(from: rootViewController) {
      return false
    }

    return true
  }

  @MainActor
  private static func isBeingDismissedOrRemovedFromParent(
    _ viewController: UIViewController
  ) -> Bool {
    if viewController.isBeingDismissed || viewController.isMovingFromParent {
      return true
    }

    var ancestor = viewController.parent
    while let current = ancestor {
      if current.isBeingDismissed || current.isMovingFromParent {
        return true
      }

      ancestor = current.parent
    }

    return false
  }

  @MainActor
  private static func hasActivePresentedModalInHostWindow(
    from rootViewController: UIViewController
  ) -> Bool {
    let topContainer = topmostAncestor(of: rootViewController)
    var candidates: [UIViewController] = []
    collectPresentedModals(from: topContainer, into: &candidates)

    for modal in candidates {
      if modal.isBeingDismissed {
        continue
      }

      if !removesPresentingViewFromWindow(modal) {
        continue
      }

      if let modalWindow = modal.viewIfLoaded?.window,
        !modalWindow.isHidden,
        let windowRoot = modalWindow.rootViewController,
        windowRoot === topContainer,
        isDescendantOrSame(rootViewController, of: windowRoot)
      {
        return true
      }
    }

    return false
  }

  @MainActor
  private static func topmostAncestor(of viewController: UIViewController) -> UIViewController {
    var current = viewController
    while let parent = current.parent {
      let isAttachedChild = parent.children.contains { child in
        return child === current
      }
      if !isAttachedChild {
        break
      }

      current = parent
    }

    return current
  }

  @MainActor
  private static func isDescendantOrSame(
    _ viewController: UIViewController,
    of potentialAncestor: UIViewController
  ) -> Bool {
    if viewController === potentialAncestor {
      return true
    }

    var current = viewController
    while let parent = current.parent {
      let isAttachedChild = parent.children.contains { child in
        return child === current
      }
      if !isAttachedChild {
        return false
      }

      if parent === potentialAncestor {
        return true
      }

      current = parent
    }

    return false
  }

  @MainActor
  private static func removesPresentingViewFromWindow(_ modal: UIViewController) -> Bool {
    if let presentationController = modal.presentationController {
      return presentationController.shouldRemovePresentersView
    }

    if modal.modalPresentationStyle == .fullScreen
      || modal.modalPresentationStyle == .currentContext
    {
      return true
    } else {
      return false
    }
  }

  @MainActor
  private static func collectPresentedModals(
    from controller: UIViewController,
    into results: inout [UIViewController]
  ) {
    var currentPresented = controller.presentedViewController
    while let presented = currentPresented {
      let alreadyRecorded = results.contains { existing in
        return existing === presented
      }
      if !alreadyRecorded {
        results.append(presented)
        for presentedChild in presented.children {
          collectPresentedModals(from: presentedChild, into: &results)
        }
      }

      currentPresented = presented.presentedViewController
    }

    for child in controller.children {
      collectPresentedModals(from: child, into: &results)
    }
  }
}
