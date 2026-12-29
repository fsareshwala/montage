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
  let manualTrimRange: ClipTrimRange?
  let highlightTrimRange: ClipTrimRange?
  let suppressesHighlightTrim: Bool
  let sourceVideoTimeRange: CMTimeRange
  let naturalSize: CGSize
  let preferredTransform: CGAffineTransform
  let nominalFrameRate: Float?
  let isMuted: Bool
  let playbackSpeed: ClipSpeed
  let isStaticPhoto: Bool
  let kenBurnsAnchor: KenBurnsAnchor?
  let scaledSegments: [TimeScaledSegment]?
  let creationDate: Date?
  let locationLatitude: Double?
  let locationLongitude: Double?

  init(clip: ClipItem) {
    self.id = clip.id
    self.sourceURL = clip.fileURL
    self.duration = clip.duration
    self.mediaDuration = clip.mediaDuration
    self.manualTrimRange = clip.manualTrimRange
    self.highlightTrimRange = clip.highlightTrimRange
    self.suppressesHighlightTrim = clip.suppressesHighlightTrim
    self.sourceVideoTimeRange = clip.sourceVideoTimeRange
    self.naturalSize = clip.naturalSize
    self.preferredTransform = clip.preferredTransform
    self.nominalFrameRate = clip.nominalFrameRate
    self.isMuted = clip.isMuted
    self.playbackSpeed = clip.playbackSpeed
    self.isStaticPhoto = clip.isStaticPhoto
    self.kenBurnsAnchor = clip.kenBurnsAnchor
    self.scaledSegments = clip.scaledSegments
    self.creationDate = clip.creationDate
    self.locationLatitude = clip.location?.coordinate.latitude
    self.locationLongitude = clip.location?.coordinate.longitude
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

    if lhs.manualTrimRange != rhs.manualTrimRange {
      return false
    }

    if lhs.highlightTrimRange != rhs.highlightTrimRange {
      return false
    }

    if lhs.suppressesHighlightTrim != rhs.suppressesHighlightTrim {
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

    if lhs.playbackSpeed != rhs.playbackSpeed {
      return false
    }

    if lhs.isStaticPhoto != rhs.isStaticPhoto {
      return false
    }

    if lhs.kenBurnsAnchor != rhs.kenBurnsAnchor {
      return false
    }

    if lhs.creationDate != rhs.creationDate {
      return false
    }

    if lhs.locationLatitude != rhs.locationLatitude {
      return false
    }

    if lhs.locationLongitude != rhs.locationLongitude {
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
  let blurredBackgroundFillEnabled: Bool
  let dateAndLocationStampsEnabled: Bool
  let backgroundMusic: BackgroundMusicSelection
  let clips: [PreviewClipInput]

  init(
    clips: [ClipItem] = [],
    configuration: MergeConfiguration = MergeConfiguration()
  ) {
    self.transitionStyle = configuration.transitionStyle
    self.autoTrimEnabled = configuration.autoTrimEnabled
    self.autoTrimInterval = configuration.autoTrimInterval
    self.blurredBackgroundFillEnabled = configuration.blurredBackgroundFillEnabled
    self.dateAndLocationStampsEnabled = configuration.dateAndLocationStampsEnabled
    self.backgroundMusic = configuration.backgroundMusic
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
  private var lastObservedViewInputs: PreviewInputs?
  private var inputsCancellable: AnyCancellable?
  private var hasStartedLoad = false
  private(set) var isStoppedForDismissal = false
  private var activeBuildRevision: UInt64 = 0
  private var buildTask: Task<Void, Never>?
  fileprivate weak var boundPlayerViewController: PreviewPlayerViewController?
  private nonisolated let buildTaskBox = LockedValue<Task<Void, Never>?>(nil)
  private nonisolated let playerBox = LockedValue<AVPlayer?>(nil)
  private nonisolated let endObserverBox = LockedValue<(any NSObjectProtocol)?>(nil)

  init(
    initialInputs: PreviewInputs = PreviewInputs(),
    inputsPublisher: AnyPublisher<PreviewInputs, Never>? = nil,
    itemBuilder: @escaping () async throws -> AVPlayerItem
  ) {
    self.activeInputs = initialInputs
    self.lastObservedViewInputs = initialInputs
    self.itemBuilder = itemBuilder

    if let inputsPublisher {
      self.inputsCancellable = inputsPublisher.sink { [weak self] updatedInputs in
        _ = self?.updateInputs(updatedInputs)
      }
    }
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

  func handleViewAppearOrTask(inputs: PreviewInputs) {
    if !hasStartedLoad {
      lastObservedViewInputs = inputs
      _ = updateInputs(inputs)
      return
    }

    if let lastObservedViewInputs, lastObservedViewInputs == inputs {
      return
    }

    lastObservedViewInputs = inputs
    _ = updateInputs(inputs)
  }

  func handleViewInputsChange(inputs: PreviewInputs) {
    lastObservedViewInputs = inputs
    _ = updateInputs(inputs)
  }

  fileprivate func recordRenderedViewInputsIfActive(_ viewInputs: PreviewInputs) {
    if hasStartedLoad, viewInputs == activeInputs {
      lastObservedViewInputs = viewInputs
    }
  }

  func stopAndReleasePlayer() {
    isStoppedForDismissal = true
    inputsCancellable?.cancel()
    inputsCancellable = nil
    activeBuildRevision += 1
    buildTask?.cancel()
    buildTask = nil
    buildTaskBox.value = nil
    releasePlayerResources()
  }

  fileprivate func bindPlayerViewController(_ controller: PreviewPlayerViewController?) {
    boundPlayerViewController = controller
    if let controller, controller.player !== player {
      controller.player = player
    }
  }

  private func releasePlayerResources() {
    if let observer = endObserverBox.value {
      NotificationCenter.default.removeObserver(observer)
      endObserverBox.value = nil
    }

    if boundPlayerViewController?.player != nil {
      boundPlayerViewController?.player = nil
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
      if boundPlayerViewController?.player !== previewPlayer {
        boundPlayerViewController?.player = previewPlayer
      }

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
      boundPlayerViewController?.handlePreviewUnavailable()
    }
  }
}

/// Sheet presenting a live, zero-export playback preview of the full montage (including
/// transitions, orientation normalization, muted clips, loud-outlier leveling, Slo-Mo speed ramps,
/// and Auto-Trim cut points).
struct MontagePreviewView: View {
  @Environment(\.colorScheme) private var systemColorScheme
  @StateObject private var previewModel: MontagePreviewViewModel
  private let inputs: PreviewInputs
  private let durationLabel: String
  private let onDismiss: () -> Void

  init(
    inputs: PreviewInputs = PreviewInputs(),
    inputsPublisher: AnyPublisher<PreviewInputs, Never>? = nil,
    durationLabel: String,
    itemBuilder: @escaping () async throws -> AVPlayerItem,
    onDismiss: @escaping () -> Void
  ) {
    _previewModel = StateObject(
      wrappedValue: MontagePreviewViewModel(
        initialInputs: inputs,
        inputsPublisher: inputsPublisher,
        itemBuilder: itemBuilder
      )
    )
    self.inputs = inputs
    self.durationLabel = durationLabel
    self.onDismiss = onDismiss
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

  private var isPreviewUnavailable: Bool {
    if previewModel.isLoading {
      return false
    }

    if previewModel.player != nil {
      return false
    }

    if previewModel.errorMessage != nil {
      return true
    }

    if previewModel.isStoppedForDismissal {
      return false
    } else {
      return true
    }
  }

  private var isPlayerVisible: Bool {
    if previewModel.isLoading {
      return false
    }

    if previewModel.player == nil {
      return false
    } else {
      return true
    }
  }

  private var playerOpacity: Double {
    if isPlayerVisible {
      return 1
    } else {
      return 0
    }
  }

  private var isPlayerAccessibilityHidden: Bool {
    if isPlayerVisible {
      return false
    } else {
      return true
    }
  }

  private var containerBackgroundColor: Color {
    if isPreviewUnavailable {
      return Color(.systemBackground)
    } else {
      return Color.black
    }
  }

  private var containerColorScheme: ColorScheme {
    if isPreviewUnavailable {
      return systemColorScheme
    } else {
      return .dark
    }
  }

  private var unavailableDescription: String {
    if let errorMessage = previewModel.errorMessage, !errorMessage.isEmpty {
      return errorMessage
    } else {
      return "Unable to preview this montage."
    }
  }

  var body: some View {
    CompatibleNavigationContainer {
      ZStack {
        MontagePlayerViewControllerRepresentable(
          previewModel: previewModel,
          viewInputs: inputs,
          player: previewModel.player,
          isPreviewUnavailable: isPreviewUnavailable,
          onContainerDismiss: {
            previewModel.stopAndReleasePlayer()
          }
        )
        .ignoresSafeArea(edges: [.bottom, .horizontal])
        .opacity(playerOpacity)
        .allowsHitTesting(isPlayerVisible)
        .accessibilityHidden(isPlayerAccessibilityHidden)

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
          .environment(\.colorScheme, .dark)
        } else if isPreviewUnavailable {
          CompatibleContentUnavailableView(
            title: "Preview Unavailable",
            systemImage: SystemSymbolCompatibility.shared.videoStack,
            description: unavailableDescription,
            actionTitle: "Close",
            action: dismissPreview
          )
          .frame(maxWidth: .infinity, maxHeight: .infinity)
          .background(Color(.systemBackground))
        }
      }
      .background(containerBackgroundColor)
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
    .environment(\.colorScheme, containerColorScheme)
    .task {
      previewModel.handleViewAppearOrTask(inputs: inputs)
    }
    .compatibleOnChange(of: inputs) { updatedInputs in
      previewModel.handleViewInputsChange(inputs: updatedInputs)
    }
  }

  private func dismissPreview() {
    previewModel.stopAndReleasePlayer()
    onDismiss()
  }
}

fileprivate struct MontagePlayerViewControllerRepresentable: UIViewControllerRepresentable {
  let previewModel: MontagePreviewViewModel
  let viewInputs: PreviewInputs
  let player: AVPlayer?
  let isPreviewUnavailable: Bool
  let onContainerDismiss: () -> Void

  func makeCoordinator() -> Coordinator {
    return Coordinator()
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
    previewModel.bindPlayerViewController(controller)
    previewModel.recordRenderedViewInputsIfActive(viewInputs)
    return controller
  }

  func updateUIViewController(_ uiViewController: PreviewPlayerViewController, context: Context) {
    uiViewController.onContainerDismiss = onContainerDismiss
    previewModel.bindPlayerViewController(uiViewController)
    previewModel.recordRenderedViewInputsIfActive(viewInputs)
    if uiViewController.player !== player {
      uiViewController.player = player
    }

    if isPreviewUnavailable {
      uiViewController.dismissFullScreenPresentationIfNeeded()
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

    func clearFullScreenPresentationState() {
      isFullScreenPresentationActive = false
    }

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

fileprivate final class PreviewPlayerViewController: AVPlayerViewController {
  weak var coordinator: MontagePlayerViewControllerRepresentable.Coordinator?
  var onContainerDismiss: (() -> Void)?
  private var isDismissingFullScreenPresentation = false

  override func viewDidLoad() {
    super.viewDidLoad()
    overrideUserInterfaceStyle = .dark
    view.overrideUserInterfaceStyle = .dark
  }

  override func viewDidDisappear(_ animated: Bool) {
    super.viewDidDisappear(animated)

    let isFullScreenActive = coordinator?.isFullScreenPresentationActive ?? false
    if !isFullScreenActive, !isDismissingFullScreenPresentation, isContainerBeingDismissedOrRemoved {
      onContainerDismiss?()
    }
  }

  func handlePreviewUnavailable() {
    if player != nil {
      player = nil
    }

    dismissFullScreenPresentationIfNeeded()
  }

  func dismissFullScreenPresentationIfNeeded() {
    if isDismissingFullScreenPresentation {
      return
    }

    if isContainerBeingDismissedOrRemoved {
      return
    }

    guard let presented = activePresentedController else {
      coordinator?.clearFullScreenPresentationState()
      return
    }

    if presented.isBeingPresented, let transitionCoordinator = presented.transitionCoordinator {
      transitionCoordinator.animate(alongsideTransition: nil) { [weak self] context in
        if !context.isCancelled {
          self?.dismissFullScreenPresentationIfNeeded()
        }
      }

      return
    }

    if presented.isBeingDismissed {
      if let transitionCoordinator = presented.transitionCoordinator {
        transitionCoordinator.animate(alongsideTransition: nil) { [weak self] context in
          if !context.isCancelled {
            self?.coordinator?.clearFullScreenPresentationState()
          }
        }
      } else {
        coordinator?.clearFullScreenPresentationState()
      }

      return
    }

    guard
      let presenter = presented.presentingViewController,
      isWithinPreviewContainer(presenter)
    else {
      coordinator?.clearFullScreenPresentationState()
      return
    }

    isDismissingFullScreenPresentation = true
    presenter.dismiss(animated: false) { [weak self] in
      self?.isDismissingFullScreenPresentation = false
      self?.coordinator?.clearFullScreenPresentationState()
    }
  }

  private var activePresentedController: UIViewController? {
    var candidate: UIViewController? = self
    while let current = candidate {
      if let presented = current.presentedViewController {
        return presented
      }

      candidate = current.parent
    }

    return nil
  }

  private func isWithinPreviewContainer(_ controller: UIViewController) -> Bool {
    var candidate: UIViewController? = self
    while let current = candidate {
      if current === controller {
        return true
      }

      candidate = current.parent
    }

    return false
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
