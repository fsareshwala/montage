import AVFoundation
import AVKit
import Combine
import CoreGraphics
import CoreMedia
import SwiftUI
import UICompatibility
import UIKit

/// Snapshot of a single clip's playback-affecting properties used to detect when an open
/// whole-montage preview needs to rebuild its composition.
nonisolated struct PreviewClipInput: Equatable, Sendable {
  let id: UUID
  let sourceURL: URL
  let duration: TimeInterval
  let mediaDuration: CMTime
  let sourceVideoTimeRange: CMTimeRange
  let naturalSize: CGSize
  let preferredTransform: CGAffineTransform
  let nominalFrameRate: Float?
  let isMuted: Bool
  let scaledSegments: [TimeScaledSegment]?

  init(clip: ClipItem) {
    self.id = clip.id
    self.sourceURL = clip.fileURL
    self.duration = clip.duration
    self.mediaDuration = clip.mediaDuration
    self.sourceVideoTimeRange = clip.sourceVideoTimeRange
    self.naturalSize = clip.naturalSize
    self.preferredTransform = clip.preferredTransform
    self.nominalFrameRate = clip.nominalFrameRate
    self.isMuted = clip.isMuted
    self.scaledSegments = clip.scaledSegments
  }

  static func == (lhs: PreviewClipInput, rhs: PreviewClipInput) -> Bool {
    if lhs.id != rhs.id {
      return false
    }

    if lhs.sourceURL != rhs.sourceURL {
      return false
    }

    if lhs.duration != rhs.duration {
      return false
    }

    if !areEqualTimes(lhs.mediaDuration, rhs.mediaDuration) {
      return false
    }

    if !areEqualTimeRanges(lhs.sourceVideoTimeRange, rhs.sourceVideoTimeRange) {
      return false
    }

    if lhs.naturalSize != rhs.naturalSize {
      return false
    }

    if lhs.preferredTransform != rhs.preferredTransform {
      return false
    }

    if lhs.nominalFrameRate != rhs.nominalFrameRate {
      return false
    }

    if lhs.isMuted != rhs.isMuted {
      return false
    }

    return lhs.scaledSegments == rhs.scaledSegments
  }

  private static func areEqualTimes(_ lhs: CMTime, _ rhs: CMTime) -> Bool {
    if !lhs.isValid, !rhs.isValid {
      return true
    }

    if lhs.isValid != rhs.isValid {
      return false
    }

    return CMTimeCompare(lhs, rhs) == 0
  }

  private static func areEqualTimeRanges(_ lhs: CMTimeRange, _ rhs: CMTimeRange) -> Bool {
    if !lhs.isValid, !rhs.isValid {
      return true
    }

    if lhs.isValid != rhs.isValid {
      return false
    }

    if !areEqualTimes(lhs.start, rhs.start) {
      return false
    }

    return areEqualTimes(lhs.duration, rhs.duration)
  }
}

/// Equatable signature of all inputs that affect `VideoMergeEngine.makePreviewComposition`
/// playback so non-playback foreground refreshes leave an active preview uninterrupted.
nonisolated struct PreviewInputs: Equatable, Sendable {
  let transitionStyle: TransitionStyle
  let autoTrimEnabled: Bool
  let autoTrimInterval: TrimInterval
  let clips: [PreviewClipInput]

  init(
    clips: [ClipItem] = [],
    configuration: MergeConfiguration = MergeConfiguration()
  ) {
    self.transitionStyle = configuration.transitionStyle
    self.autoTrimEnabled = configuration.autoTrimEnabled
    self.autoTrimInterval = configuration.autoTrimInterval
    self.clips = clips.map { clip in
      return PreviewClipInput(clip: clip)
    }
  }
}

/// Coordinates asynchronous `AVComposition` preview item construction, live foreground rebuilds,
/// and deterministic player teardown so whole-montage previews never hold two decoded `AVPlayer`
/// pipelines simultaneously and release decoder memory immediately on dismissal.
@MainActor
final class MontagePreviewViewModel: ObservableObject {
  @Published private(set) var player: AVPlayer?
  @Published private(set) var isLoading = true
  @Published private(set) var errorMessage: String?

  private let itemBuilder: () async throws -> AVPlayerItem
  private(set) var activeInputs: PreviewInputs
  private var hasStartedLoad = false
  private var isStoppedForDismissal = false
  private var activeBuildRevision: UInt64 = 0
  private var buildTask: Task<Void, Never>?
  private nonisolated let buildTaskBox = LockedValue<Task<Void, Never>?>(nil)
  private nonisolated let playerBox = LockedValue<AVPlayer?>(nil)
  private nonisolated let endObserverBox = LockedValue<(any NSObjectProtocol)?>(nil)

  init(
    initialInputs: PreviewInputs = PreviewInputs(),
    itemBuilder: @escaping () async throws -> AVPlayerItem
  ) {
    self.activeInputs = initialInputs
    self.itemBuilder = itemBuilder
  }

  deinit {
    buildTaskBox.value?.cancel()
    if let observer = endObserverBox.value {
      NotificationCenter.default.removeObserver(observer)
    }

    let existingPlayer = playerBox.value
    existingPlayer?.pause()
    existingPlayer?.replaceCurrentItem(with: nil)
  }

  func loadPreviewIfNeeded(for inputs: PreviewInputs? = nil) async {
    let targetInputs = inputs ?? activeInputs
    if let startedTask = updateInputs(targetInputs) {
      await startedTask.value
    } else if let existingTask = buildTask {
      await existingTask.value
    }
  }

  @discardableResult
  func updateInputs(_ newInputs: PreviewInputs) -> Task<Void, Never>? {
    guard !isStoppedForDismissal else {
      return nil
    }

    if hasStartedLoad, newInputs == activeInputs {
      return nil
    }

    activeInputs = newInputs
    hasStartedLoad = true
    activeBuildRevision += 1
    let revision = activeBuildRevision

    buildTask?.cancel()
    buildTask = nil
    buildTaskBox.value = nil

    // Release the previous AVPlayer and AVPlayerItem BEFORE building the replacement composition
    // so two decoded playback pipelines never coexist under the Share Extension memory ceiling.
    releasePlayerResources()
    errorMessage = nil
    isLoading = true

    let task = Task { @MainActor [weak self] in
      guard let self else {
        return
      }

      await self.runBuild(revision: revision)
    }
    buildTask = task
    buildTaskBox.value = task
    return task
  }

  func stopAndReleasePlayer() {
    isStoppedForDismissal = true
    activeBuildRevision += 1
    buildTask?.cancel()
    buildTask = nil
    buildTaskBox.value = nil
    releasePlayerResources()
  }

  private func releasePlayerResources() {
    if let observer = endObserverBox.value {
      NotificationCenter.default.removeObserver(observer)
      endObserverBox.value = nil
    }

    let activePlayer = player ?? playerBox.value
    activePlayer?.pause()
    activePlayer?.replaceCurrentItem(with: nil)
    playerBox.value = nil
    player = nil
  }

  private func runBuild(revision: UInt64) async {
    do {
      let playerItem = try await itemBuilder()
      guard
        !Task.isCancelled,
        !isStoppedForDismissal,
        activeBuildRevision == revision
      else {
        return
      }

      let previewPlayer = AVPlayer(playerItem: playerItem)
      previewPlayer.automaticallyWaitsToMinimizeStalling = false
      previewPlayer.actionAtItemEnd = .pause

      let observer = NotificationCenter.default.addObserver(
        forName: .AVPlayerItemDidPlayToEndTime,
        object: playerItem,
        queue: .main
      ) { [weak previewPlayer] _ in
        previewPlayer?.seek(to: .zero, toleranceBefore: .zero, toleranceAfter: .zero)
      }

      endObserverBox.value = observer
      playerBox.value = previewPlayer
      player = previewPlayer
      isLoading = false
      buildTask = nil
      buildTaskBox.value = nil
      previewPlayer.play()
    } catch is CancellationError {
      return
    } catch {
      guard
        !Task.isCancelled,
        !isStoppedForDismissal,
        activeBuildRevision == revision
      else {
        return
      }

      errorMessage = error.localizedDescription
      isLoading = false
      buildTask = nil
      buildTaskBox.value = nil
    }
  }
}

/// Sheet presenting a live, zero-export playback preview of the full montage (including
/// transitions, orientation normalization, muted clips, loud-outlier leveling, Slo-Mo speed ramps,
/// and Auto-Trim cut points).
struct MontagePreviewView: View {
  @StateObject private var previewModel: MontagePreviewViewModel
  private let inputs: PreviewInputs
  private let durationLabel: String
  private let onDismiss: () -> Void

  init(
    inputs: PreviewInputs = PreviewInputs(),
    durationLabel: String,
    itemBuilder: @escaping () async throws -> AVPlayerItem,
    onDismiss: @escaping () -> Void
  ) {
    self.init(
      previewModel: MontagePreviewViewModel(
        initialInputs: inputs,
        itemBuilder: itemBuilder
      ),
      inputs: inputs,
      durationLabel: durationLabel,
      onDismiss: onDismiss
    )
  }

  init(
    previewModel: MontagePreviewViewModel,
    inputs: PreviewInputs? = nil,
    durationLabel: String,
    onDismiss: @escaping () -> Void
  ) {
    _previewModel = StateObject(wrappedValue: previewModel)
    self.inputs = inputs ?? previewModel.activeInputs
    self.durationLabel = durationLabel
    self.onDismiss = onDismiss
  }

  private var playerOpacity: Double {
    if previewModel.isLoading {
      return 0
    } else {
      return 1
    }
  }

  private var isPlayerInteractive: Bool {
    if previewModel.isLoading {
      return false
    } else {
      return true
    }
  }

  var body: some View {
    CompatibleNavigationContainer {
      Group {
        if !previewModel.isLoading, previewModel.player == nil {
          CompatibleContentUnavailableView(
            title: "Preview Unavailable",
            systemImage: SystemSymbolCompatibility.shared.videoStack,
            description: previewModel.errorMessage ?? "Unable to preview this montage.",
            actionTitle: "Close",
            action: dismissPreview
          )
        } else {
          ZStack {
            MontagePlayerViewControllerRepresentable(
              player: previewModel.player,
              onContainerDismiss: {
                previewModel.stopAndReleasePlayer()
              }
            )
            .ignoresSafeArea(edges: [.bottom, .horizontal])
            .opacity(playerOpacity)
            .allowsHitTesting(isPlayerInteractive)
            .accessibilityHidden(previewModel.isLoading)

            if previewModel.isLoading {
              VStack(spacing: 12) {
                ProgressView()
                  .controlSize(.large)

                Text("Preparing Preview…")
                  .font(.subheadline)
                  .foregroundStyle(.secondary)
              }
              .frame(maxWidth: .infinity, maxHeight: .infinity)
              .background(Color.black)
            }
          }
          .background(Color.black)
        }
      }
      .navigationTitle("Preview · \(durationLabel)")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .confirmationAction) {
          Button("Done") {
            dismissPreview()
          }
        }
      }
    }
    .task {
      await previewModel.loadPreviewIfNeeded(for: inputs)
    }
    .compatibleOnChange(of: inputs) { updatedInputs in
      previewModel.updateInputs(updatedInputs)
    }
  }

  private func dismissPreview() {
    previewModel.stopAndReleasePlayer()
    onDismiss()
  }
}

private struct MontagePlayerViewControllerRepresentable: UIViewControllerRepresentable {
  let player: AVPlayer?
  let onContainerDismiss: () -> Void

  func makeCoordinator() -> Coordinator {
    Coordinator()
  }

  func makeUIViewController(context: Context) -> PreviewPlayerViewController {
    let controller = PreviewPlayerViewController()
    controller.player = player
    controller.delegate = context.coordinator
    controller.coordinator = context.coordinator
    controller.onContainerDismiss = onContainerDismiss
    controller.allowsPictureInPicturePlayback = false
    controller.entersFullScreenWhenPlaybackBegins = false
    controller.exitsFullScreenWhenPlaybackEnds = false
    controller.videoGravity = .resizeAspect
    return controller
  }

  func updateUIViewController(_ uiViewController: PreviewPlayerViewController, context: Context) {
    uiViewController.onContainerDismiss = onContainerDismiss
    if uiViewController.player !== player {
      uiViewController.player = player
    }
  }

  static func dismantleUIViewController(
    _ uiViewController: PreviewPlayerViewController,
    coordinator: Coordinator
  ) {
    uiViewController.player = nil
  }

  final class Coordinator: NSObject, AVPlayerViewControllerDelegate {
    private(set) var isFullScreenPresentationActive = false

    func playerViewController(
      _ playerViewController: AVPlayerViewController,
      willBeginFullScreenPresentationWithAnimationCoordinator coordinator:
        any UIViewControllerTransitionCoordinator
    ) {
      isFullScreenPresentationActive = true
      coordinator.animate(alongsideTransition: nil) { [weak self] context in
        if context.isCancelled {
          self?.isFullScreenPresentationActive = false
        }
      }
    }

    func playerViewController(
      _ playerViewController: AVPlayerViewController,
      willEndFullScreenPresentationWithAnimationCoordinator coordinator:
        any UIViewControllerTransitionCoordinator
    ) {
      coordinator.animate(alongsideTransition: nil) { [weak self] context in
        if !context.isCancelled {
          self?.isFullScreenPresentationActive = false
        }
      }
    }
  }
}

private final class PreviewPlayerViewController: AVPlayerViewController {
  weak var coordinator: MontagePlayerViewControllerRepresentable.Coordinator?
  var onContainerDismiss: (() -> Void)?

  override func viewDidDisappear(_ animated: Bool) {
    super.viewDidDisappear(animated)

    let isFullScreenActive = coordinator?.isFullScreenPresentationActive ?? false
    if !isFullScreenActive, isContainerBeingDismissedOrRemoved {
      onContainerDismiss?()
    }
  }

  private var isContainerBeingDismissedOrRemoved: Bool {
    if isBeingDismissed || isMovingFromParent {
      return true
    }

    var topContainer: UIViewController = self
    var ancestor = parent
    while let current = ancestor {
      if current.isBeingDismissed || current.isMovingFromParent {
        return true
      }

      topContainer = current
      ancestor = current.parent
    }

    var presenting = topContainer.presentingViewController
    while let current = presenting {
      if current.isBeingDismissed {
        return true
      }

      presenting = current.presentingViewController
    }

    return false
  }
}
