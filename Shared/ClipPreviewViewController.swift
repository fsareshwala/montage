import AVFoundation
import CoreGraphics
import Foundation
import UIKit

/// Computes aspect-matched preview dimensions for press-and-hold video previews in the
/// Share Extension without exceeding comfortable sheet bounds.
public nonisolated enum ClipPreviewLayout {
  public static let maxPreviewWidth: CGFloat = 320
  public static let maxPreviewHeight: CGFloat = 460
  public static let minContainerWidth: CGFloat = 200
  public static let minContainerHeight: CGFloat = 200
  public static let horizontalMargin: CGFloat = 48
  public static let maxHeightFraction: CGFloat = 0.58

  /// Returns an aspect-ratio-preserving `preferredContentSize` for a clip's oriented dimensions
  /// bounded cleanly within the presenting container.
  public static func preferredSize(
    forOrientedSize orientedSize: CGSize,
    in containerSize: CGSize
  ) -> CGSize {
    let availableWidth: CGFloat
    if containerSize.width > 0 {
      availableWidth = min(maxPreviewWidth, max(minContainerWidth, containerSize.width - horizontalMargin))
    } else {
      availableWidth = maxPreviewWidth
    }

    let availableHeight: CGFloat
    if containerSize.height > 0 {
      availableHeight = min(
        maxPreviewHeight,
        max(minContainerHeight, containerSize.height * maxHeightFraction)
      )
    } else {
      availableHeight = maxPreviewHeight
    }

    let effectiveSize: CGSize
    if orientedSize.width > 0, orientedSize.height > 0 {
      effectiveSize = orientedSize
    } else {
      effectiveSize = CGSize(width: 16, height: 9)
    }

    let scale = min(availableWidth / effectiveSize.width, availableHeight / effectiveSize.height)
    let width = max(1, (effectiveSize.width * scale).rounded())
    let height = max(1, (effectiveSize.height * scale).rounded())
    return CGSize(width: width, height: height)
  }
}

/// Lightweight looping video player view controller used for press-and-hold clip previews
/// inside `UIContextMenuConfiguration`. Uses `AVQueuePlayer` + `AVPlayerLooper` + `AVPlayerLayer`
/// with a short forward buffer and deterministic teardown to stay well within Share Extension
/// memory limits.
final class ClipPreviewViewController: UIViewController {
  let clip: ClipItem
  let posterImageView = UIImageView()
  let placeholderIconView = UIImageView()

  private let playerView = PlayerLayerView()
  private var queuePlayer: AVQueuePlayer?
  private var playerLooper: AVPlayerLooper?
  private var readyForDisplayObservation: NSKeyValueObservation?

  var hasActivePlayer: Bool {
    if queuePlayer != nil {
      return true
    } else {
      return false
    }
  }

  init(clip: ClipItem, containerSize: CGSize) {
    self.clip = clip
    super.init(nibName: nil, bundle: nil)
    self.preferredContentSize = ClipPreviewLayout.preferredSize(
      forOrientedSize: clip.orientedSize,
      in: containerSize
    )
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  deinit {
    readyForDisplayObservation?.invalidate()
    playerLooper?.disableLooping()
    queuePlayer?.pause()
    queuePlayer?.removeAllItems()
  }

  override func viewDidLoad() {
    super.viewDidLoad()

    view.backgroundColor = .black
    view.clipsToBounds = true
    view.isAccessibilityElement = true
    if clip.isMuted {
      view.accessibilityLabel = "Video preview, duration \(clip.formattedDuration), muted"
    } else {
      view.accessibilityLabel = "Video preview, duration \(clip.formattedDuration)"
    }

    posterImageView.translatesAutoresizingMaskIntoConstraints = false
    posterImageView.contentMode = .scaleAspectFill
    posterImageView.clipsToBounds = true
    posterImageView.image = clip.thumbnail
    view.addSubview(posterImageView)

    placeholderIconView.translatesAutoresizingMaskIntoConstraints = false
    placeholderIconView.image = UIImage(systemName: "video.fill")
    placeholderIconView.tintColor = .secondaryLabel
    placeholderIconView.contentMode = .scaleAspectFit
    placeholderIconView.isHidden = clip.thumbnail != nil
    view.addSubview(placeholderIconView)

    playerView.translatesAutoresizingMaskIntoConstraints = false
    playerView.alpha = 0
    playerView.playerLayer.videoGravity = .resizeAspectFill
    view.addSubview(playerView)

    NSLayoutConstraint.activate([
      posterImageView.topAnchor.constraint(equalTo: view.topAnchor),
      posterImageView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
      posterImageView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
      posterImageView.trailingAnchor.constraint(equalTo: view.trailingAnchor),

      placeholderIconView.centerXAnchor.constraint(equalTo: view.centerXAnchor),
      placeholderIconView.centerYAnchor.constraint(equalTo: view.centerYAnchor),
      placeholderIconView.widthAnchor.constraint(equalToConstant: 40),
      placeholderIconView.heightAnchor.constraint(equalToConstant: 40),

      playerView.topAnchor.constraint(equalTo: view.topAnchor),
      playerView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
      playerView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
      playerView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
    ])

    preparePlayerIfNeeded()
  }

  override func viewWillAppear(_ animated: Bool) {
    super.viewWillAppear(animated)
    preparePlayerIfNeeded()
    queuePlayer?.play()
  }

  override func viewWillDisappear(_ animated: Bool) {
    super.viewWillDisappear(animated)
    stopAndReleasePlayer()
  }

  override func viewDidDisappear(_ animated: Bool) {
    super.viewDidDisappear(animated)
    stopAndReleasePlayer()
  }

  /// Stops playback and releases AVFoundation decoder buffers immediately.
  func stopAndReleasePlayer() {
    readyForDisplayObservation?.invalidate()
    readyForDisplayObservation = nil

    playerLooper?.disableLooping()
    playerLooper = nil

    queuePlayer?.pause()
    queuePlayer?.removeAllItems()
    queuePlayer = nil

    playerView.playerLayer.player = nil
    playerView.alpha = 0
  }

  // MARK: - Private Helpers

  private func preparePlayerIfNeeded() {
    guard queuePlayer == nil else {
      return
    }

    let asset = AVURLAsset(url: clip.fileURL)
    let templateItem = AVPlayerItem(asset: asset)
    templateItem.preferredForwardBufferDuration = 1.0

    let player = AVQueuePlayer()
    player.actionAtItemEnd = .none
    player.automaticallyWaitsToMinimizeStalling = false
    player.isMuted = clip.isMuted

    let looper = AVPlayerLooper(player: player, templateItem: templateItem)
    self.queuePlayer = player
    self.playerLooper = looper
    playerView.playerLayer.player = player

    readyForDisplayObservation = playerView.playerLayer.observe(
      \.isReadyForDisplay,
      options: [.initial, .new]
    ) { [weak self] _, change in
      let isReady = change.newValue ?? false
      Task { @MainActor [weak self] in
        self?.handleReadyForDisplayChange(isReady)
      }
    }
  }

  private func handleReadyForDisplayChange(_ isReady: Bool) {
    guard isReady, queuePlayer != nil else {
      return
    }

    if playerView.alpha < 1 {
      UIView.animate(withDuration: 0.12) {
        self.playerView.alpha = 1
      }
    }
  }
}

/// `UIView` backed directly by an `AVPlayerLayer` so video bounds stay synchronized with
/// Auto Layout without manual layer-frame updates.
private final class PlayerLayerView: UIView {
  override class var layerClass: AnyClass {
    AVPlayerLayer.self
  }

  var playerLayer: AVPlayerLayer {
    layer as! AVPlayerLayer
  }
}
