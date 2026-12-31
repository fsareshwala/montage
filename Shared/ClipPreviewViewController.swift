import AVFoundation
import CoreGraphics
import CoreMedia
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
  private(set) var activeLoopTimeRange: CMTimeRange?
  private var preparationTask: Task<Void, Never>?
  private var readyForDisplayObservation: NSKeyValueObservation?
  private var isPlaybackRequested = false

  var hasActivePlayer: Bool {
    if queuePlayer != nil {
      return true
    } else {
      return false
    }
  }

  var hasPreparedLooper: Bool {
    if playerLooper != nil {
      return true
    } else {
      return false
    }
  }

  init(clip: ClipItem, containerSize: CGSize) {
    self.clip = clip
    super.init(nibName: nil, bundle: nil)
    self.overrideUserInterfaceStyle = .dark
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
    preparationTask?.cancel()
    readyForDisplayObservation?.invalidate()
    queuePlayer?.pause()
    playerLooper?.disableLooping()
    queuePlayer?.removeAllItems()
  }

  override func viewDidLoad() {
    super.viewDidLoad()

    overrideUserInterfaceStyle = .dark
    view.overrideUserInterfaceStyle = .dark
    view.backgroundColor = .black
    view.clipsToBounds = true
    view.isAccessibilityElement = true
    if clip.isStaticPhoto {
      view.accessibilityLabel = "Photo preview, duration \(clip.formattedDuration)"
    } else {
      var previewParts = ["Video preview", "duration \(clip.formattedDuration)"]
      if clip.isSpedUp {
        previewParts.append("\(clip.playbackSpeed.displayName) speed")
      }

      if clip.isMuted {
        previewParts.append("muted")
      }

      view.accessibilityLabel = previewParts.joined(separator: ", ")
    }

    posterImageView.translatesAutoresizingMaskIntoConstraints = false
    posterImageView.contentMode = .scaleAspectFill
    posterImageView.clipsToBounds = true
    posterImageView.image = clip.thumbnail
    view.addSubview(posterImageView)

    placeholderIconView.translatesAutoresizingMaskIntoConstraints = false
    if clip.isStaticPhoto {
      placeholderIconView.image = UIImage(systemName: "photo.fill")
    } else {
      placeholderIconView.image = UIImage(systemName: "video.fill")
    }
    placeholderIconView.tintColor = .secondaryLabel
    placeholderIconView.contentMode = .scaleAspectFit
    placeholderIconView.isHidden = clip.thumbnail != nil
    view.addSubview(placeholderIconView)

    playerView.translatesAutoresizingMaskIntoConstraints = false
    playerView.backgroundColor = .black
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
    isPlaybackRequested = true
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
    isPlaybackRequested = false
    preparationTask?.cancel()
    preparationTask = nil

    readyForDisplayObservation?.invalidate()
    readyForDisplayObservation = nil

    playerView.layer.removeAllAnimations()
    playerView.alpha = 0
    playerView.playerLayer.player = nil

    queuePlayer?.pause()
    playerLooper?.disableLooping()
    playerLooper = nil
    activeLoopTimeRange = nil

    queuePlayer?.removeAllItems()
    queuePlayer = nil
  }

  nonisolated struct LoadedSourceVideoMetadata: @unchecked Sendable {
    let videoTrack: AVAssetTrack
    let assetDuration: CMTime?
    let resolvedTimeRange: CMTimeRange?
  }

  nonisolated static func loadSourceVideoMetadata(
    for clip: ClipItem,
    in sourceAsset: AVAsset
  ) async -> LoadedSourceVideoMetadata? {
    if Task.isCancelled {
      return nil
    }

    guard let sourceVideoTrack = try? await sourceAsset.loadTracks(withMediaType: .video).first
    else {
      return nil
    }

    if Task.isCancelled {
      return nil
    }

    async let assetDurationTask = sourceAsset.load(.duration)
    async let rawVideoRangeTask = sourceVideoTrack.load(.timeRange)
    async let videoSegmentsTask = sourceVideoTrack.load(.segments)
    let loadedAssetDuration = try? await assetDurationTask
    if let assetDuration = loadedAssetDuration,
      let rawVideoRange = try? await rawVideoRangeTask
    {
      let videoSegments = (try? await videoSegmentsTask) ?? []
      let resolvedRange =
        VideoMergeEngine.resolvedVideoTimeRange(
          for: clip,
          trackTimeRange: rawVideoRange,
          segments: videoSegments,
          assetDuration: assetDuration
        ) ?? rawVideoRange
      return LoadedSourceVideoMetadata(
        videoTrack: sourceVideoTrack,
        assetDuration: assetDuration,
        resolvedTimeRange: resolvedRange
      )
    }

    let fallbackRange = try? await sourceVideoTrack.load(.timeRange)
    return LoadedSourceVideoMetadata(
      videoTrack: sourceVideoTrack,
      assetDuration: loadedAssetDuration,
      resolvedTimeRange: fallbackRange
    )
  }

  nonisolated static func resolveSourceVideoTimeRange(
    for clip: ClipItem,
    in sourceAsset: AVAsset
  ) async -> CMTimeRange? {
    return await loadSourceVideoMetadata(for: clip, in: sourceAsset)?.resolvedTimeRange
  }

  nonisolated static func loopTimeRange(
    for clip: ClipItem,
    sourceRange: CMTimeRange
  ) -> CMTimeRange? {
    let effectiveSourceRange: CMTimeRange?
    if sourceRange.isValid,
      sourceRange.start.isNumeric,
      sourceRange.duration.isNumeric,
      CMTimeCompare(sourceRange.duration, .zero) > 0
    {
      effectiveSourceRange = sourceRange
    } else if clip.untrimmedMediaDuration.isValid,
      clip.untrimmedMediaDuration.isNumeric,
      CMTimeCompare(clip.untrimmedMediaDuration, .zero) > 0
    {
      effectiveSourceRange = CMTimeRange(start: .zero, duration: clip.untrimmedMediaDuration)
    } else {
      effectiveSourceRange = nil
    }

    if let activeTrim = clip.activeTrimRange {
      let baseStart = effectiveSourceRange?.start ?? .zero
      let trimOffset = CMTime(
        seconds: max(0, activeTrim.start),
        preferredTimescale: MergeConfiguration.compositionTimescale
      )
      let trimDuration = CMTime(
        seconds: max(0.001, activeTrim.duration),
        preferredTimescale: MergeConfiguration.compositionTimescale
      )
      let unclampedStart = CMTimeAdd(baseStart, trimOffset)
      if let effectiveSourceRange {
        let clampedStart = CMTimeMinimum(effectiveSourceRange.end, unclampedStart)
        let available = CMTimeMaximum(.zero, CMTimeSubtract(effectiveSourceRange.end, clampedStart))
        let clampedDuration = CMTimeMinimum(available, trimDuration)
        if CMTimeCompare(clampedDuration, .zero) > 0 {
          return CMTimeRange(start: clampedStart, duration: clampedDuration)
        }
      }

      return CMTimeRange(start: unclampedStart, duration: trimDuration)
    }

    return effectiveSourceRange
  }

  /// Builds a playable `AVAsset` for `clip`, preserving PhotoKit Slo-Mo speed ramps, per-clip
  /// playback speed, and non-zero `sourceVideoTimeRange` / QuickTime edit-list windows via a
  /// lightweight `AVComposition` and falling back to a zero-overhead `AVURLAsset` otherwise.
  nonisolated static func makePreviewAsset(for clip: ClipItem) async -> AVAsset {
    let sourceAsset = AVURLAsset(url: clip.fileURL)
    return await makePreviewAsset(for: clip, sourceAsset: sourceAsset)
  }

  nonisolated static func makePreviewAsset(
    for clip: ClipItem,
    sourceAsset: AVAsset,
    resolvedSourceVideoTimeRange: CMTimeRange? = nil,
    preloadedVideoTrack: AVAssetTrack? = nil,
    preloadedAssetDuration: CMTime? = nil
  ) async -> AVAsset {
    if Task.isCancelled {
      return sourceAsset
    }

    let sourceVideoTrack: AVAssetTrack
    let loadedAssetDuration: CMTime?
    let videoTrackRange: CMTimeRange

    if let preloadedVideoTrack, let resolvedSourceVideoTimeRange {
      sourceVideoTrack = preloadedVideoTrack
      if let preloadedAssetDuration {
        loadedAssetDuration = preloadedAssetDuration
      } else {
        loadedAssetDuration = try? await sourceAsset.load(.duration)
      }

      videoTrackRange = resolvedSourceVideoTimeRange
    } else if let resolvedSourceVideoTimeRange {
      guard let track = try? await sourceAsset.loadTracks(withMediaType: .video).first else {
        return sourceAsset
      }

      if Task.isCancelled {
        return sourceAsset
      }

      sourceVideoTrack = track
      if let preloadedAssetDuration {
        loadedAssetDuration = preloadedAssetDuration
      } else {
        loadedAssetDuration = try? await sourceAsset.load(.duration)
      }

      videoTrackRange = resolvedSourceVideoTimeRange
    } else {
      guard let metadata = await loadSourceVideoMetadata(for: clip, in: sourceAsset) else {
        return sourceAsset
      }

      sourceVideoTrack = metadata.videoTrack
      loadedAssetDuration = metadata.assetDuration
      videoTrackRange = metadata.resolvedTimeRange ?? .invalid
    }

    if Task.isCancelled {
      return sourceAsset
    }

    var clampedSegments: [TimeScaledSegment]
    if let segments = clip.scaledSegments, !segments.isEmpty {
      clampedSegments = TimeScaledSegment.clampedSegments(
        segments,
        to: videoTrackRange,
        timescale: MergeConfiguration.compositionTimescale
      )
    } else {
      guard
        videoTrackRange.isValid,
        videoTrackRange.duration.isNumeric,
        CMTimeCompare(videoTrackRange.duration, .zero) > 0
      else {
        return sourceAsset
      }

      clampedSegments = [
        TimeScaledSegment(
          sourceRange: videoTrackRange,
          targetDuration: videoTrackRange.duration
        ),
      ]
    }

    let hasScaledSegment = clampedSegments.contains { segment in
      return segment.isTimeScaled
    }
    let hasNonZeroStart =
      videoTrackRange.start.isValid
      && videoTrackRange.start.isNumeric
      && CMTimeCompare(videoTrackRange.start, .zero) > 0
    let overhangThreshold = CMTime(
      seconds: ClipTrimRange.boundaryTolerance,
      preferredTimescale: MergeConfiguration.compositionTimescale
    )
    let hasTrailingOverhang: Bool
    if let loadedAssetDuration,
      loadedAssetDuration.isValid,
      loadedAssetDuration.isNumeric,
      CMTimeCompare(CMTimeSubtract(loadedAssetDuration, videoTrackRange.end), overhangThreshold) > 0
    {
      hasTrailingOverhang = true
    } else {
      hasTrailingOverhang = false
    }

    let needsSlicedComposition =
      hasScaledSegment
      || clip.isSpedUp
      || clip.activeTrimRange != nil
      || hasNonZeroStart
      || hasTrailingOverhang
    guard needsSlicedComposition else {
      return sourceAsset
    }

    guard !clampedSegments.isEmpty, !Task.isCancelled else {
      return sourceAsset
    }

    if let activeTrim = clip.activeTrimRange {
      let sliced = TimeScaledSegment.slicedSegments(
        clampedSegments,
        toTargetStart: activeTrim.start,
        targetEnd: activeTrim.end,
        timescale: MergeConfiguration.compositionTimescale
      )
      guard !sliced.isEmpty else {
        return sourceAsset
      }

      clampedSegments = sliced
    }

    if clip.isSpedUp {
      clampedSegments = TimeScaledSegment.applyingPlaybackSpeed(
        clip.playbackSpeed,
        to: clampedSegments,
        timescale: MergeConfiguration.compositionTimescale
      )
    }

    let preferredTransform =
      (try? await sourceVideoTrack.load(.preferredTransform)) ?? clip.preferredTransform
    if Task.isCancelled {
      return sourceAsset
    }

    let sourceAudioTrack: AVAssetTrack?
    let audioTrackRange: CMTimeRange?
    if clip.isMuted {
      sourceAudioTrack = nil
      audioTrackRange = nil
    } else {
      let loadedAudioTrack = try? await sourceAsset.loadTracks(withMediaType: .audio).first
      sourceAudioTrack = loadedAudioTrack
      if let loadedAudioTrack {
        async let rawAudioRangeTask = loadedAudioTrack.load(.timeRange)
        async let audioSegmentsTask = loadedAudioTrack.load(.segments)
        if let rawAudioRange = try? await rawAudioRangeTask {
          let audioSegments = (try? await audioSegmentsTask) ?? []
          audioTrackRange = VideoMergeEngine.activeTrackTimeRange(
            trackTimeRange: rawAudioRange,
            segments: audioSegments
          )
        } else {
          audioTrackRange = nil
        }
      } else {
        audioTrackRange = nil
      }
    }

    if Task.isCancelled {
      return sourceAsset
    }

    let composition = AVMutableComposition()
    guard
      let compVideoTrack = composition.addMutableTrack(
        withMediaType: .video,
        preferredTrackID: kCMPersistentTrackID_Invalid
      )
    else {
      return sourceAsset
    }

    compVideoTrack.preferredTransform = preferredTransform

    let compAudioTrack: AVMutableCompositionTrack?
    if sourceAudioTrack != nil {
      compAudioTrack = composition.addMutableTrack(
        withMediaType: .audio,
        preferredTrackID: kCMPersistentTrackID_Invalid
      )
    } else {
      compAudioTrack = nil
    }

    var cursor = CMTime.zero
    for segment in clampedSegments {
      let effectiveSource = segment.sourceRange
      let effectiveTargetDuration = segment.targetDuration

      guard (try? compVideoTrack.insertTimeRange(effectiveSource, of: sourceVideoTrack, at: cursor))
        != nil
      else {
        continue
      }

      if CMTimeCompare(effectiveSource.duration, effectiveTargetDuration) != 0 {
        compVideoTrack.scaleTimeRange(
          CMTimeRange(start: cursor, duration: effectiveSource.duration),
          toDuration: effectiveTargetDuration
        )
      }

      let segmentEnd = CMTimeAdd(cursor, effectiveTargetDuration)

      if let sourceAudioTrack,
        let compAudioTrack,
        let audioTrackRange,
        audioTrackRange.isValid
      {
        let overlap = effectiveSource.intersection(audioTrackRange)
        if overlap.isValid,
          overlap.duration.isNumeric,
          CMTimeCompare(overlap.duration, .zero) > 0
        {
          let scaleRatio =
            effectiveTargetDuration.seconds / max(0.0001, effectiveSource.duration.seconds)
          let relativeOffset = CMTimeSubtract(overlap.start, effectiveSource.start)
          let destinationStart: CMTime
          if CMTimeCompare(relativeOffset, .zero) > 0 {
            let scaledOffset = CMTime(
              seconds: relativeOffset.seconds * scaleRatio,
              preferredTimescale: 600
            )
            destinationStart = CMTimeAdd(cursor, scaledOffset)
          } else {
            destinationStart = cursor
          }

          let maxAvailableAudioDuration = CMTimeSubtract(segmentEnd, destinationStart)
          if CMTimeCompare(maxAvailableAudioDuration, .zero) > 0 {
            let unclampedAudioDuration: CMTime
            if CMTimeCompare(overlap.duration, effectiveSource.duration) == 0 {
              unclampedAudioDuration = effectiveTargetDuration
            } else {
              unclampedAudioDuration = CMTime(
                seconds: max(0.001, overlap.duration.seconds * scaleRatio),
                preferredTimescale: 600
              )
            }

            let scaledAudioDuration = CMTimeMinimum(
              unclampedAudioDuration,
              maxAvailableAudioDuration
            )
            if (try? compAudioTrack.insertTimeRange(
              overlap,
              of: sourceAudioTrack,
              at: destinationStart
            )) != nil,
              CMTimeCompare(overlap.duration, scaledAudioDuration) != 0
            {
              compAudioTrack.scaleTimeRange(
                CMTimeRange(start: destinationStart, duration: overlap.duration),
                toDuration: scaledAudioDuration
              )
            }
          }
        }
      }

      cursor = segmentEnd
    }

    if let compAudioTrack, compAudioTrack.segments.isEmpty {
      composition.removeTrack(compAudioTrack)
    }

    if CMTimeCompare(composition.duration, .zero) > 0 {
      return composition
    } else {
      return sourceAsset
    }
  }

  // MARK: - Private Helpers

  private func preparePlayerIfNeeded() {
    guard queuePlayer == nil else {
      return
    }

    let player = AVQueuePlayer()
    player.actionAtItemEnd = .none
    player.automaticallyWaitsToMinimizeStalling = false
    player.isMuted = clip.isMuted
    self.queuePlayer = player
    playerView.playerLayer.player = player

    readyForDisplayObservation = Self.observeReadyForDisplay(on: playerView.playerLayer) {
      [weak self] in
      self?.handleReadyForDisplay()
    }

    if clip.isStaticPhoto {
      let clipToLoad = clip
      preparationTask = Task { @MainActor [weak self, weak player] in
        let asset = AVURLAsset(url: clipToLoad.fileURL)
        guard
          !Task.isCancelled,
          let videoTrack = try? await asset.loadTracks(withMediaType: .video).first,
          let self,
          let player,
          self.queuePlayer === player
        else {
          return
        }

        let loadedAssetDuration = (try? await asset.load(.duration)) ?? clipToLoad.mediaDuration
        let naturalSize = (try? await videoTrack.load(.naturalSize)) ?? clipToLoad.naturalSize
        let preferredTransform =
          (try? await videoTrack.load(.preferredTransform)) ?? clipToLoad.preferredTransform
        let oriented = ClipItem.orientedSize(
          naturalSize: naturalSize,
          preferredTransform: preferredTransform
        )
        let renderWidth = max(2, Int(oriented.width.rounded()) & ~1)
        let renderHeight = max(2, Int(oriented.height.rounded()) & ~1)
        let renderSize = CGSize(width: renderWidth, height: renderHeight)
        let previewRange = CMTimeRange(start: .zero, duration: clipToLoad.mediaDuration)
        let instructionRange = CMTimeRange(
          start: .zero,
          duration: CMTimeMaximum(loadedAssetDuration, clipToLoad.mediaDuration)
        )
        let kenBurns = KenBurnsMotionSpec.make(
          clipTimeRange: previewRange,
          anchor: clipToLoad.kenBurnsAnchor ?? .center,
          photoSequenceIndex: 0
        )
        let layerSpec = BlurredFillLayerSpec(
          trackID: videoTrack.trackID,
          naturalSize: naturalSize,
          preferredTransform: preferredTransform,
          needsBackgroundFill: false,
          kenBurns: kenBurns
        )
        let instruction = BlurredFillVideoCompositionInstruction(
          timeRange: instructionRange,
          effect: .single(layer: layerSpec)
        )
        let videoComposition = VideoCompositionBuilder.shared.makeVideoComposition(
          renderSize: renderSize,
          frameDuration: CMTime(value: 1, timescale: 30),
          instructions: [instruction],
          customVideoCompositorClass: BlurredFillVideoCompositor.self
        )

        let templateItem = AVPlayerItem(asset: asset)
        templateItem.videoComposition = videoComposition
        templateItem.preferredForwardBufferDuration = 1.0
        if clipToLoad.activeTrimRange != nil {
          self.playerLooper = AVPlayerLooper(
            player: player,
            templateItem: templateItem,
            timeRange: previewRange
          )
        } else {
          self.playerLooper = AVPlayerLooper(player: player, templateItem: templateItem)
        }

        if self.isPlaybackRequested {
          player.play()
        }
      }
    } else if clip.hasTimeScaling || clip.isSpedUp {
      let clipToLoad = clip
      preparationTask = Task { @MainActor [weak self, weak player] in
        let previewAsset = await Self.makePreviewAsset(for: clipToLoad)
        guard !Task.isCancelled, let self, let player, self.queuePlayer === player else {
          return
        }

        let templateItem = AVPlayerItem(asset: previewAsset)
        templateItem.audioTimePitchAlgorithm = .timeDomain
        templateItem.preferredForwardBufferDuration = 1.0
        self.playerLooper = AVPlayerLooper(player: player, templateItem: templateItem)
        if self.isPlaybackRequested {
          player.play()
        }
      }
    } else {
      let asset = AVURLAsset(url: clip.fileURL)
      let templateItem = AVPlayerItem(asset: asset)
      templateItem.preferredForwardBufferDuration = 1.0
      if let loopRange = Self.loopTimeRange(for: clip, sourceRange: clip.sourceVideoTimeRange) {
        self.activeLoopTimeRange = loopRange
        self.playerLooper = AVPlayerLooper(
          player: player,
          templateItem: templateItem,
          timeRange: loopRange
        )
      } else {
        self.activeLoopTimeRange = nil
        self.playerLooper = AVPlayerLooper(player: player, templateItem: templateItem)
      }

      if !clip.sourceVideoTimeRange.isValid
        || CMTimeCompare(clip.sourceVideoTimeRange.start, .zero) <= 0
      {
        let clipToVerify = clip
        let initialLoopRange = self.activeLoopTimeRange
        preparationTask = Task { @MainActor [weak self, weak player] in
          guard
            let resolvedSourceRange = await Self.resolveSourceVideoTimeRange(
              for: clipToVerify,
              in: asset
            ),
            !Task.isCancelled,
            let self,
            let player,
            self.queuePlayer === player,
            let refinedLoopRange = Self.loopTimeRange(
              for: clipToVerify,
              sourceRange: resolvedSourceRange
            )
          else {
            return
          }

          let didChangeLoopBounds: Bool
          if let initialLoopRange {
            let startDiff = abs(refinedLoopRange.start.seconds - initialLoopRange.start.seconds)
            let durationDiff = abs(
              refinedLoopRange.duration.seconds - initialLoopRange.duration.seconds
            )
            if startDiff > 0.01 || durationDiff > 0.01 {
              didChangeLoopBounds = true
            } else {
              didChangeLoopBounds = false
            }
          } else {
            didChangeLoopBounds = true
          }

          guard didChangeLoopBounds else {
            return
          }

          self.playerLooper?.disableLooping()
          player.removeAllItems()
          let refinedTemplate = AVPlayerItem(asset: asset)
          refinedTemplate.preferredForwardBufferDuration = 1.0
          self.activeLoopTimeRange = refinedLoopRange
          self.playerLooper = AVPlayerLooper(
            player: player,
            templateItem: refinedTemplate,
            timeRange: refinedLoopRange
          )
          if self.isPlaybackRequested {
            player.play()
          }
        }
      }
    }
  }

  private func handleReadyForDisplay() {
    guard queuePlayer != nil, playerView.playerLayer.isReadyForDisplay else {
      return
    }

    if playerView.alpha < 1 {
      UIView.animate(withDuration: 0.12) {
        self.playerView.alpha = 1
      }
    }
  }

  /// Registers KVO on `AVPlayerLayer.isReadyForDisplay` from a `nonisolated` context so CoreMedia /
  /// CoreAnimation background-queue KVO notifications never trip `@MainActor` closure assertions
  /// and only hop to `@MainActor` once a frame is actually ready for display.
  private nonisolated static func observeReadyForDisplay(
    on playerLayer: AVPlayerLayer,
    onReady: @escaping @MainActor @Sendable () -> Void
  ) -> NSKeyValueObservation {
    return playerLayer.observe(
      \.isReadyForDisplay,
      options: [.initial, .new]
    ) { _, change in
      guard change.newValue == true else {
        return
      }

      Task { @MainActor in
        onReady()
      }
    }
  }
}

/// `UIView` backed directly by an `AVPlayerLayer` so video bounds stay synchronized with
/// Auto Layout without manual layer-frame updates.
private final class PlayerLayerView: UIView {
  override class var layerClass: AnyClass {
    return AVPlayerLayer.self
  }

  var playerLayer: AVPlayerLayer {
    return layer as! AVPlayerLayer
  }
}
