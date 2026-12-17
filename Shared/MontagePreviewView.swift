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
  private var loadTask: Task<Void, Never>?
  private nonisolated let playerBox = LockedValue<AVPlayer?>(nil)
  private nonisolated let endObserverBox = LockedValue<(any NSObjectProtocol)?>(nil)

  init(itemBuilder: @escaping () async throws -> AVPlayerItem) {
    self.itemBuilder = itemBuilder
  }

  deinit {
    loadTask?.cancel()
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
    loadTask?.cancel()
    loadTask = nil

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
    _previewModel = StateObject(wrappedValue: MontagePreviewViewModel(itemBuilder: itemBuilder))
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
          MontagePlayerViewControllerRepresentable(player: player)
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
    .onDisappear {
      previewModel.stopAndReleasePlayer()
    }
  }

  private func dismissPreview() {
    previewModel.stopAndReleasePlayer()
    onDismiss()
  }
}

private struct MontagePlayerViewControllerRepresentable: UIViewControllerRepresentable {
  let player: AVPlayer

  func makeUIViewController(context: Context) -> AVPlayerViewController {
    let controller = AVPlayerViewController()
    controller.player = player
    controller.allowsPictureInPicturePlayback = false
    controller.entersFullScreenWhenPlaybackBegins = false
    controller.exitsFullScreenWhenPlaybackEnds = false
    controller.videoGravity = .resizeAspect
    return controller
  }

  func updateUIViewController(_ uiViewController: AVPlayerViewController, context: Context) {
    if uiViewController.player !== player {
      uiViewController.player = player
    }
  }
}
