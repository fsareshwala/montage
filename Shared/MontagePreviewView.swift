import AVFoundation
import AVKit
import Combine
import SwiftUI
import UICompatibility
import UIKit

/// Coordinates asynchronous `AVComposition` preview item construction and deterministic player
/// teardown so whole-montage previews release decoder memory immediately on dismissal.
@MainActor
final class MontagePreviewViewModel: ObservableObject {
  @Published private(set) var player: AVPlayer?
  @Published private(set) var isLoading = true
  @Published private(set) var errorMessage: String?

  private let itemBuilder: () async throws -> AVPlayerItem
  private nonisolated let playerBox = LockedValue<AVPlayer?>(nil)
  private nonisolated let endObserverBox = LockedValue<(any NSObjectProtocol)?>(nil)

  init(itemBuilder: @escaping () async throws -> AVPlayerItem) {
    self.itemBuilder = itemBuilder
  }

  deinit {
    if let observer = endObserverBox.value {
      NotificationCenter.default.removeObserver(observer)
    }

    let existingPlayer = playerBox.value
    existingPlayer?.pause()
    existingPlayer?.replaceCurrentItem(with: nil)
  }

  func loadPreviewIfNeeded() async {
    guard player == nil, errorMessage == nil else {
      return
    }

    isLoading = true
    do {
      let playerItem = try await itemBuilder()
      guard !Task.isCancelled else {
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
      previewPlayer.play()
    } catch is CancellationError {
      return
    } catch {
      guard !Task.isCancelled else {
        return
      }

      errorMessage = error.localizedDescription
      isLoading = false
    }
  }

  func stopAndReleasePlayer() {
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
}

/// Sheet presenting a live, zero-export playback preview of the full montage (including
/// transitions, orientation normalization, muted clips, loud-outlier leveling, Slo-Mo speed ramps,
/// and Auto-Trim cut points).
struct MontagePreviewView: View {
  @StateObject private var previewModel: MontagePreviewViewModel
  private let durationLabel: String
  private let onDismiss: () -> Void

  init(
    durationLabel: String,
    itemBuilder: @escaping () async throws -> AVPlayerItem,
    onDismiss: @escaping () -> Void
  ) {
    self.init(
      previewModel: MontagePreviewViewModel(itemBuilder: itemBuilder),
      durationLabel: durationLabel,
      onDismiss: onDismiss
    )
  }

  init(
    previewModel: MontagePreviewViewModel,
    durationLabel: String,
    onDismiss: @escaping () -> Void
  ) {
    _previewModel = StateObject(wrappedValue: previewModel)
    self.durationLabel = durationLabel
    self.onDismiss = onDismiss
  }

  var body: some View {
    CompatibleNavigationContainer {
      Group {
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
        } else if let player = previewModel.player {
          MontagePlayerViewControllerRepresentable(
            player: player,
            onContainerDismiss: {
              previewModel.stopAndReleasePlayer()
            }
          )
          .ignoresSafeArea(edges: [.bottom, .horizontal])
          .background(Color.black)
        } else {
          CompatibleContentUnavailableView(
            title: "Preview Unavailable",
            systemImage: SystemSymbolCompatibility.shared.videoStack,
            description: previewModel.errorMessage ?? "Unable to preview this montage.",
            actionTitle: "Close",
            action: dismissPreview
          )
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
      await previewModel.loadPreviewIfNeeded()
    }
  }

  private func dismissPreview() {
    previewModel.stopAndReleasePlayer()
    onDismiss()
  }
}

private struct MontagePlayerViewControllerRepresentable: UIViewControllerRepresentable {
  let player: AVPlayer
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
