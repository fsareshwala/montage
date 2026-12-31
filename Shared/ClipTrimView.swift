import AVFoundation
import Combine
import CoreGraphics
import CoreMedia
import Foundation
import SwiftUI
import UICompatibility
import UIKit

/// Pure coordinate and clamping calculations backing the Quick Trim dual-handle scrubber.
public nonisolated enum ClipTrimScrubberMath {
  public static let maxThumbnailCount = 8
  public static let thumbnailMaxSize = CGSize(width: 120, height: 120)

  public static func clampedStart(
    _ proposedStart: TimeInterval,
    currentEnd: TimeInterval,
    untrimmedDuration: TimeInterval,
    minimumDuration: TimeInterval = ClipTrimRange.minimumDuration
  ) -> TimeInterval {
    guard untrimmedDuration.isFinite, untrimmedDuration > 0 else {
      return 0
    }

    let maxStart = max(0, min(untrimmedDuration, currentEnd) - minimumDuration)
    return max(0, min(proposedStart, maxStart))
  }

  public static func clampedEnd(
    _ proposedEnd: TimeInterval,
    currentStart: TimeInterval,
    untrimmedDuration: TimeInterval,
    minimumDuration: TimeInterval = ClipTrimRange.minimumDuration
  ) -> TimeInterval {
    guard untrimmedDuration.isFinite, untrimmedDuration > 0 else {
      return 0
    }

    let minEnd = min(untrimmedDuration, max(0, currentStart) + minimumDuration)
    return max(minEnd, min(proposedEnd, untrimmedDuration))
  }

  public static func time(
    forHorizontalOffset x: CGFloat,
    trackWidth: CGFloat,
    untrimmedDuration: TimeInterval
  ) -> TimeInterval {
    guard trackWidth > 0, untrimmedDuration.isFinite, untrimmedDuration > 0 else {
      return 0
    }

    let fraction = max(0.0, min(1.0, Double(x / trackWidth)))
    return fraction * untrimmedDuration
  }

  public static func horizontalOffset(
    forTime time: TimeInterval,
    trackWidth: CGFloat,
    untrimmedDuration: TimeInterval
  ) -> CGFloat {
    guard trackWidth > 0, untrimmedDuration.isFinite, untrimmedDuration > 0 else {
      return 0
    }

    let fraction = max(0.0, min(1.0, time / untrimmedDuration))
    return CGFloat(fraction) * trackWidth
  }

  public static func sampleTimes(
    count: Int = maxThumbnailCount,
    untrimmedDuration: TimeInterval,
    startOffset: CMTime = .zero
  ) -> [CMTime] {
    guard count > 0, untrimmedDuration.isFinite, untrimmedDuration > 0 else {
      return []
    }

    let resolvedOffset: CMTime
    if startOffset.isValid, startOffset.isNumeric, CMTimeCompare(startOffset, .zero) > 0 {
      resolvedOffset = startOffset
    } else {
      resolvedOffset = .zero
    }

    let clampedCount = min(maxThumbnailCount, count)
    if clampedCount == 1 {
      return [
        CMTimeAdd(
          resolvedOffset,
          CMTime(seconds: 0, preferredTimescale: MergeConfiguration.compositionTimescale)
        ),
      ]
    }

    var times: [CMTime] = []
    times.reserveCapacity(clampedCount)
    for index in 0..<clampedCount {
      let fraction = (Double(index) + 0.5) / Double(clampedCount)
      let seconds = max(0, min(untrimmedDuration - 0.01, untrimmedDuration * fraction))
      let localTime = CMTime(
        seconds: seconds,
        preferredTimescale: MergeConfiguration.compositionTimescale
      )
      times.append(CMTimeAdd(resolvedOffset, localTime))
    }

    return times
  }
}

/// Isolates 30 Hz periodic playhead position updates so only `TrimPlayheadCapsuleView` inside
/// `ClipTrimRangeBar` re-evaluates during playback instead of diffing the entire `ClipTrimView`.
@MainActor
final class ClipTrimPlayheadModel: ObservableObject {
  @Published var seconds: TimeInterval

  init(seconds: TimeInterval) {
    self.seconds = seconds
  }
}

/// Manages single-clip playback, coalesced frame scrubbing, low-memory filmstrip thumbnails, and
/// deterministic teardown for `ClipTrimView`.
@MainActor
final class ClipTrimViewModel: ObservableObject {
  let clip: ClipItem
  let playheadModel: ClipTrimPlayheadModel

  @Published private(set) var startSeconds: TimeInterval
  @Published private(set) var endSeconds: TimeInterval
  @Published private(set) var playbackSpeed: ClipSpeed
  @Published private(set) var isPlaying = false
  @Published private(set) var thumbnails: [UIImage] = []
  @Published private(set) var player: AVPlayer?

  private(set) var playheadSeconds: TimeInterval {
    get {
      return playheadModel.seconds
    }
    set {
      if playheadModel.seconds != newValue {
        playheadModel.seconds = newValue
      }
    }
  }

  private var mediaTask: Task<Void, Never>?
  private var thumbnailTask: Task<Void, Never>?
  private var timeObserverToken: Any?
  private var isSeekInFlight = false
  private var pendingSeekSeconds: TimeInterval?
  private var isScrubbing = false
  private var wasPlayingBeforeScrub = false
  private var hasManualTrimOverride: Bool
  private let automaticTrimProvider: ((ClipSpeed) -> ClipTrimRange?)?
  private var isStopped = false
  private(set) var resolvedSourceStartOffset: CMTime
  private(set) var playerTimelineOrigin: CMTime
  private(set) var lastSeekPlayerTime: CMTime?

  private nonisolated let mediaTaskBox = LockedValue<Task<Void, Never>?>(nil)
  private nonisolated let thumbnailTaskBox = LockedValue<Task<Void, Never>?>(nil)
  private nonisolated let playerBox = LockedValue<AVPlayer?>(nil)
  private nonisolated let timeObserverBox = LockedValue<UncheckedSendableBox<Any>?>(nil)

  init(
    clip: ClipItem,
    automaticTrimProvider: ((ClipSpeed) -> ClipTrimRange?)? = nil
  ) {
    self.clip = clip
    self.automaticTrimProvider = automaticTrimProvider
    self.hasManualTrimOverride = clip.hasManualTrimOverride
    let initialStart = clip.activeTrimRange?.start ?? 0
    let initialEnd = clip.activeTrimRange?.end ?? clip.untrimmedDuration
    self.playheadModel = ClipTrimPlayheadModel(seconds: initialStart)
    self.startSeconds = initialStart
    self.endSeconds = initialEnd
    self.playbackSpeed = clip.playbackSpeed
    let sourceStart: CMTime
    if clip.sourceVideoTimeRange.isValid,
      clip.sourceVideoTimeRange.start.isNumeric,
      CMTimeCompare(clip.sourceVideoTimeRange.start, .zero) > 0
    {
      sourceStart = clip.sourceVideoTimeRange.start
    } else {
      sourceStart = .zero
    }

    self.resolvedSourceStartOffset = sourceStart
    if clip.hasTimeScaling {
      self.playerTimelineOrigin = .zero
    } else {
      self.playerTimelineOrigin = sourceStart
    }
  }

  deinit {
    mediaTaskBox.value?.cancel()
    thumbnailTaskBox.value?.cancel()
    let existingPlayer = playerBox.value
    if let observer = timeObserverBox.value {
      existingPlayer?.removeTimeObserver(observer.value)
    }

    existingPlayer?.pause()
    existingPlayer?.replaceCurrentItem(with: nil)
  }

  var untrimmedDuration: TimeInterval {
    return clip.untrimmedDuration
  }

  var keptDuration: TimeInterval {
    return max(0, endSeconds - startSeconds)
  }

  var keptOutputDuration: TimeInterval {
    return keptDuration / playbackSpeed.multiplier
  }

  private func automaticTrimRange(for speed: ClipSpeed) -> ClipTrimRange? {
    if let automaticTrimProvider {
      guard let provided = automaticTrimProvider(speed) else {
        return nil
      }

      if provided.start >= 0, provided.end <= untrimmedDuration {
        return ClipTrimRange.normalized(
          start: provided.start,
          end: provided.end,
          untrimmedDuration: untrimmedDuration
        )
      }

      let providedCenter = (provided.start + provided.end) * 0.5
      return ClipTrimRange.centeredWindow(
        around: providedCenter,
        duration: provided.duration,
        untrimmedDuration: untrimmedDuration
      )
    }

    guard let existing = clip.highlightTrimRange else {
      return nil
    }

    if speed == clip.playbackSpeed {
      return existing
    }

    let scaledDuration =
      existing.duration * (speed.multiplier / clip.playbackSpeed.multiplier)
    let existingCenter = (existing.start + existing.end) * 0.5
    return ClipTrimRange.centeredWindow(
      around: existingCenter,
      duration: scaledDuration,
      untrimmedDuration: untrimmedDuration
    )
  }

  private var resolvedStandardTrimRange: ClipTrimRange? {
    return ClipTrimRange.normalized(
      start: startSeconds,
      end: endSeconds,
      untrimmedDuration: clip.untrimmedDuration
    )
  }

  var hasActiveTrim: Bool {
    let hasAutomaticHighlight = automaticTrimRange(for: playbackSpeed) != nil
    if hasManualTrimOverride {
      if hasAutomaticHighlight {
        return true
      }

      if resolvedStandardTrimRange != nil {
        return true
      } else {
        return false
      }
    }

    if hasAutomaticHighlight {
      return false
    }

    if resolvedStandardTrimRange != nil {
      return true
    } else {
      return false
    }
  }

  var resolvedTrimRange: ClipTrimRange? {
    let allowsFullSpan: Bool
    if hasManualTrimOverride,
      automaticTrimRange(for: playbackSpeed) != nil || clip.suppressesHighlightTrim
    {
      allowsFullSpan = true
    } else {
      allowsFullSpan = false
    }

    return ClipTrimRange.normalized(
      start: startSeconds,
      end: endSeconds,
      untrimmedDuration: clip.untrimmedDuration,
      allowsFullSpan: allowsFullSpan
    )
  }

  /// Returns `nil` when no manual trim override is active (such as speed-only edits on a
  /// Highlight-trimmed clip or after tapping Reset Trim), while persisting an explicit full-span
  /// `0...untrimmedDuration` manual override whenever the user expands a Highlight-trimmed clip.
  var resolvedManualTrimRange: ClipTrimRange? {
    if !hasManualTrimOverride {
      return nil
    }

    let allowsFullSpan =
      automaticTrimRange(for: playbackSpeed) != nil || clip.suppressesHighlightTrim
    return ClipTrimRange.normalized(
      start: startSeconds,
      end: endSeconds,
      untrimmedDuration: clip.untrimmedDuration,
      allowsFullSpan: allowsFullSpan
    )
  }

  func prepareMediaIfNeeded() {
    guard !isStopped, player == nil, mediaTask == nil else {
      return
    }

    let untrimmedClip = clip
      .withManualTrim(nil)
      .withHighlightTrim(nil)
      .withPlaybackSpeed(.normal)
    let task = Task { @MainActor [weak self] in
      let sourceAsset = AVURLAsset(url: untrimmedClip.fileURL)
      let sourceMetadata = await ClipPreviewViewController.loadSourceVideoMetadata(
        for: untrimmedClip,
        in: sourceAsset
      )
      let resolvedSourceRange = sourceMetadata?.resolvedTimeRange
      let previewAsset: AVAsset
      if let sourceMetadata {
        previewAsset = await ClipPreviewViewController.makePreviewAsset(
          for: untrimmedClip,
          sourceAsset: sourceAsset,
          resolvedSourceVideoTimeRange: resolvedSourceRange,
          preloadedVideoTrack: sourceMetadata.videoTrack,
          preloadedAssetDuration: sourceMetadata.assetDuration
        )
      } else {
        previewAsset = sourceAsset
      }

      guard let self, !Task.isCancelled, !self.isStopped else {
        return
      }

      if let resolvedSourceRange,
        resolvedSourceRange.isValid,
        resolvedSourceRange.start.isNumeric,
        CMTimeCompare(resolvedSourceRange.start, .zero) > 0
      {
        self.resolvedSourceStartOffset = resolvedSourceRange.start
      } else {
        self.resolvedSourceStartOffset = .zero
      }

      if previewAsset is AVURLAsset {
        self.playerTimelineOrigin = self.resolvedSourceStartOffset
      } else {
        self.playerTimelineOrigin = .zero
      }

      self.installPlayer(for: previewAsset)
      self.startThumbnailGeneration(for: previewAsset)
    }
    mediaTask = task
    mediaTaskBox.value = task
  }

  func setPlaybackSpeed(_ speed: ClipSpeed) {
    guard playbackSpeed != speed else {
      return
    }

    playbackSpeed = speed
    if !hasManualTrimOverride,
      automaticTrimProvider != nil || clip.highlightTrimRange != nil
    {
      let previousStart = startSeconds
      let previousEnd = endSeconds
      let previousPlayhead = playheadSeconds
      let automaticRange = automaticTrimRange(for: speed)
      let updatedStart = automaticRange?.start ?? 0
      let updatedEnd = automaticRange?.end ?? untrimmedDuration
      let didChangeWindow =
        abs(updatedStart - previousStart) > 0.001
        || abs(updatedEnd - previousEnd) > 0.001
      startSeconds = updatedStart
      endSeconds = updatedEnd

      let targetPlayhead: TimeInterval
      if didChangeWindow, abs(previousPlayhead - previousStart) <= 0.001 {
        targetPlayhead = updatedStart
      } else if previousPlayhead < updatedStart {
        targetPlayhead = updatedStart
      } else if isPlaying, previousPlayhead >= updatedEnd - 0.05 {
        targetPlayhead = updatedStart
      } else if previousPlayhead > updatedEnd {
        targetPlayhead = updatedEnd
      } else {
        targetPlayhead = previousPlayhead
      }

      if abs(targetPlayhead - previousPlayhead) > 0.001 || pendingSeekSeconds != nil {
        playheadSeconds = targetPlayhead
        scheduleCoalescedSeek(to: targetPlayhead)
      }
    }

    if isPlaying, let player {
      playAtCurrentSpeed(player)
    }
  }

  func togglePlayback() {
    guard let player else {
      return
    }

    if isPlaying {
      player.pause()
      isPlaying = false
    } else {
      if playheadSeconds >= endSeconds - 0.05 || playheadSeconds < startSeconds {
        seek(to: startSeconds)
      }

      playAtCurrentSpeed(player)
      isPlaying = true
    }
  }

  func beginScrubbing() {
    guard !isScrubbing else {
      return
    }

    isScrubbing = true
    wasPlayingBeforeScrub = isPlaying
    if isPlaying {
      player?.pause()
      isPlaying = false
    }
  }

  func updateStart(_ proposedStart: TimeInterval) {
    let clamped = ClipTrimScrubberMath.clampedStart(
      proposedStart,
      currentEnd: endSeconds,
      untrimmedDuration: untrimmedDuration
    )
    if abs(clamped - startSeconds) <= 0.001 {
      return
    }

    hasManualTrimOverride = true
    startSeconds = clamped
    playheadSeconds = clamped
    scheduleCoalescedSeek(to: clamped)
  }

  func updateEnd(_ proposedEnd: TimeInterval) {
    let clamped = ClipTrimScrubberMath.clampedEnd(
      proposedEnd,
      currentStart: startSeconds,
      untrimmedDuration: untrimmedDuration
    )
    if abs(clamped - endSeconds) <= 0.001 {
      return
    }

    hasManualTrimOverride = true
    endSeconds = clamped
    playheadSeconds = clamped
    scheduleCoalescedSeek(to: clamped)
  }

  func endScrubbing(resumingFromStart: Bool = true) {
    guard isScrubbing else {
      return
    }

    isScrubbing = false
    if wasPlayingBeforeScrub {
      wasPlayingBeforeScrub = false
      if resumingFromStart {
        playheadSeconds = startSeconds
        scheduleCoalescedSeek(to: startSeconds)
      }

      if let player {
        playAtCurrentSpeed(player)
      }

      isPlaying = true
    }
  }

  func resetTrim() {
    hasManualTrimOverride = false
    let automaticRange = automaticTrimRange(for: playbackSpeed)
    let resetStart = automaticRange?.start ?? 0
    let resetEnd = automaticRange?.end ?? untrimmedDuration
    startSeconds = resetStart
    endSeconds = resetEnd
    playheadSeconds = resetStart
    scheduleCoalescedSeek(to: resetStart)
  }

  func stopAndReleasePlayer() {
    isStopped = true
    isPlaying = false
    isScrubbing = false
    wasPlayingBeforeScrub = false
    pendingSeekSeconds = nil
    isSeekInFlight = false

    mediaTask?.cancel()
    mediaTask = nil
    mediaTaskBox.value = nil

    thumbnailTask?.cancel()
    thumbnailTask = nil
    thumbnailTaskBox.value = nil

    let activePlayer = player ?? playerBox.value
    if let token = timeObserverToken {
      activePlayer?.removeTimeObserver(token)
      timeObserverToken = nil
      timeObserverBox.value = nil
    }

    activePlayer?.pause()
    activePlayer?.replaceCurrentItem(with: nil)
    playerBox.value = nil
    player = nil
  }

  // MARK: - Private Helpers

  private func playAtCurrentSpeed(_ player: AVPlayer) {
    player.playImmediately(atRate: Float(playbackSpeed.multiplier))
  }

  private func installPlayer(for asset: AVAsset) {
    let item = AVPlayerItem(asset: asset)
    item.audioTimePitchAlgorithm = .timeDomain
    item.preferredForwardBufferDuration = 1.0

    let newPlayer = AVPlayer(playerItem: item)
    newPlayer.automaticallyWaitsToMinimizeStalling = false
    newPlayer.actionAtItemEnd = .pause
    newPlayer.isMuted = clip.isMuted

    player = newPlayer
    playerBox.value = newPlayer

    let interval = CMTime(seconds: 1.0 / 30.0, preferredTimescale: 600)
    let observer = newPlayer.addPeriodicTimeObserver(forInterval: interval, queue: .main) {
      [weak self] time in
      MainActor.assumeIsolated {
        self?.handlePlaybackTick(time)
      }
    }
    timeObserverToken = observer
    timeObserverBox.value = UncheckedSendableBox(observer)

    seek(to: startSeconds)
    playAtCurrentSpeed(newPlayer)
    isPlaying = true
  }

  func playerTime(forClipOffset seconds: TimeInterval) -> CMTime {
    let clampedSeconds = max(0, min(untrimmedDuration, seconds))
    let localTime = CMTime(
      seconds: clampedSeconds,
      preferredTimescale: MergeConfiguration.compositionTimescale
    )
    return CMTimeAdd(playerTimelineOrigin, localTime)
  }

  func clipOffset(forPlayerTime time: CMTime) -> TimeInterval {
    let relativeSeconds = CMTimeSubtract(time, playerTimelineOrigin).seconds
    return max(0, min(untrimmedDuration, relativeSeconds))
  }

  func sourceMediaTime(forClipOffset seconds: TimeInterval) -> CMTime {
    let clampedSeconds = max(0, min(untrimmedDuration, seconds))
    if let segments = clip.scaledSegments, !segments.isEmpty {
      var targetCursor: TimeInterval = 0
      for segment in segments {
        let segmentSource = max(0, segment.sourceRange.duration.seconds)
        let segmentTarget = max(0, segment.targetDuration.seconds)
        guard segmentSource > 0, segmentTarget > 0 else {
          continue
        }

        if clampedSeconds <= targetCursor + segmentTarget {
          let fraction = max(0, min(1, (clampedSeconds - targetCursor) / segmentTarget))
          let sourceSeconds = max(0, segment.sourceRange.start.seconds) + (segmentSource * fraction)
          return CMTime(
            seconds: sourceSeconds,
            preferredTimescale: MergeConfiguration.compositionTimescale
          )
        }

        targetCursor += segmentTarget
      }

      if let lastSegment = segments.last {
        return lastSegment.sourceRange.end
      }
    }

    let localTime = CMTime(
      seconds: clampedSeconds,
      preferredTimescale: MergeConfiguration.compositionTimescale
    )
    return CMTimeAdd(resolvedSourceStartOffset, localTime)
  }

  var filmstripSourceTimes: [CMTime] {
    let localSamples = ClipTrimScrubberMath.sampleTimes(
      count: ClipTrimScrubberMath.maxThumbnailCount,
      untrimmedDuration: untrimmedDuration
    )
    return localSamples.map { sample in
      return sourceMediaTime(forClipOffset: sample.seconds)
    }
  }

  func handlePlaybackTick(_ time: CMTime) {
    guard !isStopped, !isScrubbing, time.isValid, time.isNumeric else {
      return
    }

    let seconds = clipOffset(forPlayerTime: time)
    playheadSeconds = seconds

    if isPlaying, seconds >= endSeconds - 0.02 {
      playheadSeconds = startSeconds
      seek(to: startSeconds)
      if let player {
        playAtCurrentSpeed(player)
      }
    }
  }

  private func seek(to seconds: TimeInterval) {
    let target = playerTime(forClipOffset: seconds)
    lastSeekPlayerTime = target
    guard let player else {
      return
    }

    player.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero)
  }

  private func scheduleCoalescedSeek(to seconds: TimeInterval) {
    let target = playerTime(forClipOffset: seconds)
    lastSeekPlayerTime = target
    guard let player else {
      return
    }

    if isSeekInFlight {
      pendingSeekSeconds = seconds
      return
    }

    isSeekInFlight = true
    player.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
      Task { @MainActor [weak self] in
        guard let self, !self.isStopped else {
          return
        }

        self.isSeekInFlight = false
        if let queued = self.pendingSeekSeconds {
          self.pendingSeekSeconds = nil
          self.scheduleCoalescedSeek(to: queued)
        }
      }
    }
  }

  private func startThumbnailGeneration(for asset: AVAsset) {
    let times = ClipTrimScrubberMath.sampleTimes(
      count: ClipTrimScrubberMath.maxThumbnailCount,
      untrimmedDuration: untrimmedDuration,
      startOffset: playerTimelineOrigin
    )
    guard !times.isEmpty else {
      return
    }

    let assetBox = UncheckedSendableBox(asset)
    let toleranceTime = CMTime(
      seconds: 0.5,
      preferredTimescale: MergeConfiguration.compositionTimescale
    )
    let slotCount = times.count
    let task = Task { @MainActor [weak self] in
      let loadedSlots = LockedValue<[UIImage?]>(Array(repeating: nil, count: slotCount))
      do {
        try await VideoThumbnailGenerator.shared.generateCGImages(
          for: assetBox.value,
          at: times,
          maximumSize: ClipTrimScrubberMath.thumbnailMaxSize,
          appliesPreferredTrackTransform: true,
          requestedTimeToleranceBefore: toleranceTime,
          requestedTimeToleranceAfter: toleranceTime
        ) { frameIndex, cgImage in
          guard frameIndex >= 0, frameIndex < slotCount, let cgImage else {
            return
          }

          let thumbnail = UIImage(cgImage: cgImage)
          loadedSlots.withLock { slots in
            slots[frameIndex] = thumbnail
          }
        }
      } catch {
        return
      }

      guard let self, !Task.isCancelled, !self.isStopped else {
        return
      }

      self.thumbnails = loadedSlots.value.compactMap { $0 }
    }
    thumbnailTask = task
    thumbnailTaskBox.value = task
  }
}

/// Focused modal sheet for trimming the start and end of a single clip without a timeline editor.
struct ClipTrimView: View {
  @StateObject private var trimModel: ClipTrimViewModel
  private let onCancel: () -> Void
  private let onApply: (ClipTrimRange?, ClipSpeed) -> Void

  init(
    clip: ClipItem,
    automaticTrimProvider: ((ClipSpeed) -> ClipTrimRange?)? = nil,
    onCancel: @escaping () -> Void,
    onApply: @escaping (ClipTrimRange?, ClipSpeed) -> Void
  ) {
    _trimModel = StateObject(
      wrappedValue: ClipTrimViewModel(
        clip: clip,
        automaticTrimProvider: automaticTrimProvider
      )
    )
    self.onCancel = onCancel
    self.onApply = onApply
  }

  init(
    clip: ClipItem,
    onCancel: @escaping () -> Void,
    onApply: @escaping (ClipTrimRange?) -> Void
  ) {
    self.init(
      clip: clip,
      automaticTrimProvider: nil,
      onCancel: onCancel
    ) { trimRange, _ in
      onApply(trimRange)
    }
  }

  var body: some View {
    CompatibleNavigationContainer {
      VStack(spacing: 20) {
        videoPreviewSection
        timingReadoutSection
        scrubberSection
        speedPickerSection
        resetButtonSection
        Spacer(minLength: 0)
      }
      .padding(.horizontal, 16)
      .padding(.top, 12)
      .padding(.bottom, 16)
      .frame(maxWidth: .infinity, maxHeight: .infinity)
      .background(Color(.systemGroupedBackground))
      .navigationTitle("Trim Clip")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button("Cancel") {
            trimModel.stopAndReleasePlayer()
            onCancel()
          }
        }

        ToolbarItem(placement: .confirmationAction) {
          Button("Done") {
            let trimResult = trimModel.resolvedManualTrimRange
            let speedResult = trimModel.playbackSpeed
            trimModel.stopAndReleasePlayer()
            onApply(trimResult, speedResult)
          }
          .font(.body.weight(.semibold))
        }
      }
    }
    .onAppear {
      trimModel.prepareMediaIfNeeded()
    }
    .onDisappear {
      trimModel.stopAndReleasePlayer()
    }
  }

  private var posterOpacity: Double {
    if trimModel.player == nil {
      return 1
    } else {
      return 0
    }
  }

  private var playbackAccessibilityLabel: String {
    if trimModel.isPlaying {
      return "Pause preview"
    } else {
      return "Play preview"
    }
  }

  private var videoPreviewSection: some View {
    ZStack {
      Color.black

      if let poster = trimModel.clip.thumbnail {
        Image(uiImage: poster)
          .resizable()
          .scaledToFit()
          .opacity(posterOpacity)
      }

      if let activePlayer = trimModel.player {
        TrimPlayerLayerRepresentable(player: activePlayer)
      }

      if !trimModel.isPlaying {
        Image(systemName: "play.fill")
          .font(.title2)
          .foregroundStyle(.white)
          .frame(width: 52, height: 52)
          .background(Color.black.opacity(0.55), in: Circle())
          .accessibilityHidden(true)
      }
    }
    .aspectRatio(previewAspectRatio, contentMode: .fit)
    .frame(maxWidth: .infinity, maxHeight: 380)
    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    .contentShape(Rectangle())
    .onTapGesture {
      trimModel.togglePlayback()
    }
    .accessibilityElement(children: .ignore)
    .accessibilityAddTraits(.isButton)
    .accessibilityLabel(playbackAccessibilityLabel)
  }

  private var previewAspectRatio: CGFloat {
    let size = trimModel.clip.orientedSize
    if size.width > 0, size.height > 0 {
      return size.width / size.height
    } else {
      return 16.0 / 9.0
    }
  }

  private var timingReadoutSection: some View {
    HStack {
      timingColumn(
        title: "Start",
        value: DurationFormatter.formatTenths(trimModel.startSeconds),
        alignment: .leading
      )

      Spacer()

      timingColumn(
        title: "Duration",
        value: DurationFormatter.formatTenths(trimModel.keptOutputDuration),
        alignment: .center
      )

      Spacer()

      timingColumn(
        title: "End",
        value: DurationFormatter.formatTenths(trimModel.endSeconds),
        alignment: .trailing
      )
    }
    .padding(.horizontal, 4)
  }

  private func timingColumn(
    title: String,
    value: String,
    alignment: HorizontalAlignment
  ) -> some View {
    VStack(alignment: alignment, spacing: 2) {
      Text(title)
        .font(.caption)
        .foregroundStyle(.secondary)

      Text(value)
        .font(.callout.weight(.semibold))
        .monospacedDigit()
        .foregroundStyle(.primary)
    }
  }

  private var scrubberSection: some View {
    ClipTrimRangeBar(
      thumbnails: trimModel.thumbnails,
      placeholderThumbnail: trimModel.clip.thumbnail,
      untrimmedDuration: trimModel.untrimmedDuration,
      startSeconds: trimModel.startSeconds,
      endSeconds: trimModel.endSeconds,
      playheadModel: trimModel.playheadModel,
      onBeginScrub: {
        trimModel.beginScrubbing()
      },
      onStartChange: { updated in
        trimModel.updateStart(updated)
      },
      onEndChange: { updated in
        trimModel.updateEnd(updated)
      },
      onEndScrub: {
        trimModel.endScrubbing()
      }
    )
    .frame(height: 56)
  }

  private var speedPickerBinding: Binding<ClipSpeed> {
    Binding(
      get: { trimModel.playbackSpeed },
      set: { updatedSpeed in
        trimModel.setPlaybackSpeed(updatedSpeed)
      }
    )
  }

  private var speedPickerSection: some View {
    VStack(alignment: .leading, spacing: 8) {
      Label("Playback Speed", systemImage: SystemSymbolCompatibility.shared.playbackSpeed)
        .font(.caption.weight(.semibold))
        .foregroundStyle(.secondary)

      Picker("Playback Speed", selection: speedPickerBinding) {
        ForEach(ClipSpeed.allCases) { speed in
          Text(speed.displayName).tag(speed)
        }
      }
      .pickerStyle(.segmented)
      .accessibilityLabel("Playback Speed")
    }
    .padding(.horizontal, 4)
  }

  @ViewBuilder
  private var resetButtonSection: some View {
    if trimModel.hasActiveTrim {
      Button {
        trimModel.resetTrim()
      } label: {
        Label("Reset Trim", systemImage: "arrow.counterclockwise")
          .font(.subheadline.weight(.semibold))
          .frame(minHeight: 44)
      }
      .buttonStyle(.borderless)
    }
  }
}

private struct ClipTrimRangeBar: View {
  private static let handleWidth: CGFloat = 16
  private static let handleHitWidth: CGFloat = 44
  private static let frameHeight: CGFloat = 52
  private static let borderWidth: CGFloat = 3
  private static let trackCoordinateSpace = "ClipTrimTrack"

  let thumbnails: [UIImage]
  let placeholderThumbnail: UIImage?
  let untrimmedDuration: TimeInterval
  let startSeconds: TimeInterval
  let endSeconds: TimeInterval
  let playheadModel: ClipTrimPlayheadModel
  let onBeginScrub: () -> Void
  let onStartChange: (TimeInterval) -> Void
  let onEndChange: (TimeInterval) -> Void
  let onEndScrub: () -> Void

  @State private var dragBaselineStart: TimeInterval?
  @State private var dragBaselineEnd: TimeInterval?

  var body: some View {
    GeometryReader { geometry in
      let trackWidth = max(1, geometry.size.width - (Self.handleWidth * 2))
      let startX = ClipTrimScrubberMath.horizontalOffset(
        forTime: startSeconds,
        trackWidth: trackWidth,
        untrimmedDuration: untrimmedDuration
      )
      let endX = ClipTrimScrubberMath.horizontalOffset(
        forTime: endSeconds,
        trackWidth: trackWidth,
        untrimmedDuration: untrimmedDuration
      )

      ZStack(alignment: .leading) {
        ZStack(alignment: .leading) {
          filmstripBackground(width: trackWidth)
            .frame(width: trackWidth, height: Self.frameHeight)

          // Dim leading trimmed-out portion.
          if startX > 0 {
            Color.black.opacity(0.58)
              .frame(width: startX, height: Self.frameHeight)
          }

          // Dim trailing trimmed-out portion.
          let trailingWidth = max(0, trackWidth - endX)
          if trailingWidth > 0 {
            Color.black.opacity(0.58)
              .frame(width: trailingWidth, height: Self.frameHeight)
              .offset(x: endX)
          }
        }
        .frame(width: trackWidth, height: Self.frameHeight)
        .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
        .offset(x: Self.handleWidth)

        // Playhead indicator inside the active window (isolated 30 Hz observer).
        TrimPlayheadCapsuleView(
          playheadModel: playheadModel,
          trackWidth: trackWidth,
          untrimmedDuration: untrimmedDuration,
          handleWidth: Self.handleWidth,
          frameHeight: Self.frameHeight
        )

        // Active yellow selection border.
        VStack(spacing: 0) {
          Color(.systemYellow).frame(height: Self.borderWidth)
          Spacer(minLength: 0)
          Color(.systemYellow).frame(height: Self.borderWidth)
        }
        .frame(width: max(0, endX - startX), height: Self.frameHeight)
        .offset(x: Self.handleWidth + startX)
        .allowsHitTesting(false)

        // Left start handle with 44pt minimum hit width, aligned identically on the ZStack's
        // vertical center axis with the filmstrip and top/bottom selection bars.
        trimHandle(symbolName: "chevron.compact.left", roundsLeft: true)
          .frame(width: Self.handleHitWidth, height: Self.frameHeight)
          .contentShape(Rectangle())
          .offset(x: startX + ((Self.handleWidth - Self.handleHitWidth) / 2))
          .gesture(
            DragGesture(minimumDistance: 0, coordinateSpace: .named(Self.trackCoordinateSpace))
              .onChanged { value in
                if dragBaselineStart == nil {
                  dragBaselineStart = startSeconds
                  onBeginScrub()
                }

                let baseline = dragBaselineStart ?? startSeconds
                let deltaSeconds = ClipTrimScrubberMath.time(
                  forHorizontalOffset: abs(value.translation.width),
                  trackWidth: trackWidth,
                  untrimmedDuration: untrimmedDuration
                )
                let signedDelta: TimeInterval
                if value.translation.width >= 0 {
                  signedDelta = deltaSeconds
                } else {
                  signedDelta = -deltaSeconds
                }

                onStartChange(baseline + signedDelta)
              }
              .onEnded { _ in
                dragBaselineStart = nil
                onEndScrub()
              }
          )
          .accessibilityElement(children: .ignore)
          .accessibilityLabel("Trim Start")
          .accessibilityValue(DurationFormatter.formatTenths(startSeconds))
          .accessibilityAdjustableAction { direction in
            onBeginScrub()
            switch direction {
            case .increment:
              onStartChange(startSeconds + 0.5)
            case .decrement:
              onStartChange(startSeconds - 0.5)
            @unknown default:
              break
            }

            onEndScrub()
          }

        // Right end handle with 44pt minimum hit width, aligned identically on the ZStack's
        // vertical center axis with the filmstrip and top/bottom selection bars.
        trimHandle(symbolName: "chevron.compact.right", roundsLeft: false)
          .frame(width: Self.handleHitWidth, height: Self.frameHeight)
          .contentShape(Rectangle())
          .offset(x: Self.handleWidth + endX + ((Self.handleWidth - Self.handleHitWidth) / 2))
          .gesture(
            DragGesture(minimumDistance: 0, coordinateSpace: .named(Self.trackCoordinateSpace))
              .onChanged { value in
                if dragBaselineEnd == nil {
                  dragBaselineEnd = endSeconds
                  onBeginScrub()
                }

                let baseline = dragBaselineEnd ?? endSeconds
                let deltaSeconds = ClipTrimScrubberMath.time(
                  forHorizontalOffset: abs(value.translation.width),
                  trackWidth: trackWidth,
                  untrimmedDuration: untrimmedDuration
                )
                let signedDelta: TimeInterval
                if value.translation.width >= 0 {
                  signedDelta = deltaSeconds
                } else {
                  signedDelta = -deltaSeconds
                }

                onEndChange(baseline + signedDelta)
              }
              .onEnded { _ in
                dragBaselineEnd = nil
                onEndScrub()
              }
          )
          .accessibilityElement(children: .ignore)
          .accessibilityLabel("Trim End")
          .accessibilityValue(DurationFormatter.formatTenths(endSeconds))
          .accessibilityAdjustableAction { direction in
            onBeginScrub()
            switch direction {
            case .increment:
              onEndChange(endSeconds + 0.5)
            case .decrement:
              onEndChange(endSeconds - 0.5)
            @unknown default:
              break
            }

            onEndScrub()
          }
      }
      .coordinateSpace(name: Self.trackCoordinateSpace)
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }
  }

  @ViewBuilder
  private func filmstripBackground(width: CGFloat) -> some View {
    if !thumbnails.isEmpty {
      HStack(spacing: 0) {
        ForEach(Array(thumbnails.enumerated()), id: \.offset) { _, image in
          Image(uiImage: image)
            .resizable()
            .scaledToFill()
            .frame(width: width / CGFloat(thumbnails.count), height: Self.frameHeight)
            .clipped()
        }
      }
    } else if let placeholderThumbnail {
      Image(uiImage: placeholderThumbnail)
        .resizable()
        .scaledToFill()
        .frame(width: width, height: Self.frameHeight)
        .clipped()
    } else {
      Color(.secondarySystemFill)
    }
  }

  private func trimHandle(symbolName: String, roundsLeft: Bool) -> some View {
    let corners: UIRectCorner
    if roundsLeft {
      corners = [.topLeft, .bottomLeft]
    } else {
      corners = [.topRight, .bottomRight]
    }

    return ZStack {
      TrimHandleShape(corners: corners, radius: 6)
        .fill(Color(.systemYellow))
        .frame(width: Self.handleWidth, height: Self.frameHeight)

      Image(systemName: symbolName)
        .font(.caption.weight(.bold))
        .foregroundStyle(.black.opacity(0.75))
    }
  }
}

private struct TrimPlayheadCapsuleView: View {
  @ObservedObject var playheadModel: ClipTrimPlayheadModel
  let trackWidth: CGFloat
  let untrimmedDuration: TimeInterval
  let handleWidth: CGFloat
  let frameHeight: CGFloat

  var body: some View {
    let playheadX = ClipTrimScrubberMath.horizontalOffset(
      forTime: playheadModel.seconds,
      trackWidth: trackWidth,
      untrimmedDuration: untrimmedDuration
    )

    RoundedRectangle(cornerRadius: 1.5, style: .continuous)
      .fill(Color.white)
      .shadow(color: .black.opacity(0.4), radius: 1)
      .frame(width: 3, height: frameHeight + 4)
      .offset(x: handleWidth + playheadX - 1.5)
      .accessibilityHidden(true)
  }
}

private struct TrimHandleShape: Shape {
  let corners: UIRectCorner
  let radius: CGFloat

  func path(in rect: CGRect) -> Path {
    let bezier = UIBezierPath(
      roundedRect: rect,
      byRoundingCorners: corners,
      cornerRadii: CGSize(width: radius, height: radius)
    )
    return Path(bezier.cgPath)
  }
}

private struct TrimPlayerLayerRepresentable: UIViewRepresentable {
  let player: AVPlayer

  func makeUIView(context: Context) -> TrimPlayerContainerView {
    let view = TrimPlayerContainerView()
    view.playerLayer.videoGravity = .resizeAspect
    view.playerLayer.player = player
    return view
  }

  func updateUIView(_ uiView: TrimPlayerContainerView, context: Context) {
    if uiView.playerLayer.player !== player {
      uiView.playerLayer.player = player
    }
  }
}

private final class TrimPlayerContainerView: UIView {
  override class var layerClass: AnyClass {
    return AVPlayerLayer.self
  }

  var playerLayer: AVPlayerLayer {
    return layer as! AVPlayerLayer
  }
}
