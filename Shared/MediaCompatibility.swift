import AVFoundation
import CoreGraphics
import CoreLocation
import CoreMedia
import Foundation
import ImageIO
import MapKit
import Photos
import UICompatibility
import UIKit
import UniformTypeIdentifiers
import Vision

// MARK: - Video Asset Exporter Compatibility

/// Protocol abstracting `VideoAssetExporter` so `VideoMergeEngine` export fallback
/// and cancellation paths can be unit tested deterministically.
public nonisolated protocol VideoAssetExporting: Sendable {
  func export(
    composition: AVComposition,
    presetName: String,
    videoComposition: AVVideoComposition?,
    audioMix: AVAudioMix?,
    timeRange: CMTimeRange?,
    outputURL: URL,
    fileType: AVFileType,
    onProgress: @escaping @Sendable (Double) -> Void
  ) async throws

  func export(
    composition: AVComposition,
    presetName: String,
    videoComposition: AVVideoComposition?,
    audioMix: AVAudioMix?,
    timeRange: CMTimeRange?,
    metadata: [AVMetadataItem],
    outputURL: URL,
    fileType: AVFileType,
    onProgress: @escaping @Sendable (Double) -> Void
  ) async throws
}

extension VideoAssetExporting {
  public nonisolated func export(
    composition: AVComposition,
    presetName: String,
    videoComposition: AVVideoComposition?,
    audioMix: AVAudioMix?,
    timeRange: CMTimeRange?,
    metadata: [AVMetadataItem],
    outputURL: URL,
    fileType: AVFileType,
    onProgress: @escaping @Sendable (Double) -> Void
  ) async throws {
    try await export(
      composition: composition,
      presetName: presetName,
      videoComposition: videoComposition,
      audioMix: audioMix,
      timeRange: timeRange,
      outputURL: outputURL,
      fileType: fileType,
      onProgress: onProgress
    )
  }
}

/// Single-API exporter for `AVComposition` assets that hides the difference between
/// iOS 18+'s `states(updateInterval:)` / `export(to:as:)` API and iOS 15–17's `export()` API,
/// serializing non-Sendable `AVAssetExportSession` state access and guarding test runs against
/// wedged simulator media-daemon exports.
public nonisolated final class VideoAssetExporter: VideoAssetExporting {
  struct ExportRequest: @unchecked Sendable {
    let composition: AVComposition
    let presetName: String
    let videoComposition: AVVideoComposition?
    let audioMix: AVAudioMix?
    let timeRange: CMTimeRange?
    let metadata: [AVMetadataItem]
    let outputURL: URL
    let fileType: AVFileType
  }

  typealias SessionRunner =
    @Sendable (
      ExportRequest,
      @escaping @Sendable (Double) -> Void
    ) async throws -> Void

  private struct StallTimeoutError: Error {
    let timeoutSeconds: TimeInterval
  }

  private static let defaultTestInactivityTimeoutSeconds: TimeInterval = 25.0
  private static let defaultTestMaxStallRetries = 1
  private static let defaultCancelGraceSeconds: TimeInterval = 2.0
  private static let defaultRetryBackoffMilliseconds: UInt64 = 50

  public static let shared = VideoAssetExporter()

  private let inactivityTimeoutSeconds: TimeInterval?
  private let maxStallRetries: Int
  private let cancelGraceSeconds: TimeInterval
  private let retryBackoffMilliseconds: UInt64
  private let customSessionRunner: SessionRunner?

  public init() {
    if AppSettings.isRunningInTests {
      self.inactivityTimeoutSeconds = Self.defaultTestInactivityTimeoutSeconds
      self.maxStallRetries = Self.defaultTestMaxStallRetries
    } else {
      self.inactivityTimeoutSeconds = nil
      self.maxStallRetries = 0
    }

    self.cancelGraceSeconds = Self.defaultCancelGraceSeconds
    self.retryBackoffMilliseconds = Self.defaultRetryBackoffMilliseconds
    self.customSessionRunner = nil
  }

  init(
    inactivityTimeoutSeconds: TimeInterval?,
    maxStallRetries: Int = 1,
    cancelGraceSeconds: TimeInterval = 2.0,
    retryBackoffMilliseconds: UInt64 = 50,
    sessionRunner: SessionRunner? = nil
  ) {
    self.inactivityTimeoutSeconds = inactivityTimeoutSeconds
    self.maxStallRetries = max(0, maxStallRetries)
    self.cancelGraceSeconds = max(0.01, cancelGraceSeconds)
    self.retryBackoffMilliseconds = retryBackoffMilliseconds
    self.customSessionRunner = sessionRunner
  }

  public func export(
    composition: AVComposition,
    presetName: String,
    videoComposition: AVVideoComposition?,
    audioMix: AVAudioMix?,
    timeRange: CMTimeRange?,
    outputURL: URL,
    fileType: AVFileType,
    onProgress: @escaping @Sendable (Double) -> Void
  ) async throws {
    try await export(
      composition: composition,
      presetName: presetName,
      videoComposition: videoComposition,
      audioMix: audioMix,
      timeRange: timeRange,
      metadata: [],
      outputURL: outputURL,
      fileType: fileType,
      onProgress: onProgress
    )
  }

  public func export(
    composition: AVComposition,
    presetName: String,
    videoComposition: AVVideoComposition?,
    audioMix: AVAudioMix?,
    timeRange: CMTimeRange?,
    metadata: [AVMetadataItem],
    outputURL: URL,
    fileType: AVFileType,
    onProgress: @escaping @Sendable (Double) -> Void
  ) async throws {
    try Task.checkCancellation()
    let request = ExportRequest(
      composition: composition,
      presetName: presetName,
      videoComposition: videoComposition,
      audioMix: audioMix,
      timeRange: timeRange,
      metadata: metadata,
      outputURL: outputURL,
      fileType: fileType
    )

    guard let inactivityTimeoutSeconds else {
      try await runSingleSession(request: request, onProgress: onProgress)
      return
    }

    let totalAttempts = maxStallRetries + 1
    for attemptIndex in 0..<totalAttempts {
      try Task.checkCancellation()
      if attemptIndex > 0 {
        try? FileManager.default.removeItem(at: outputURL)
      }

      let coordinator = BoundedExportAttemptCoordinator(
        inactivityTimeoutSeconds: inactivityTimeoutSeconds,
        cancelGraceSeconds: cancelGraceSeconds
      )
      do {
        try await withTaskCancellationHandler {
          try await withCheckedThrowingContinuation {
            (continuation: CheckedContinuation<Void, any Error>) in
            coordinator.start(with: continuation) { [self] guardedProgress in
              try await self.runSingleSession(request: request, onProgress: guardedProgress)
            } onProgress: { progress in
              onProgress(progress)
            }
          }
        } onCancel: {
          coordinator.cancelFromCallerTask()
        }
        return
      } catch let stallError as StallTimeoutError {
        try? FileManager.default.removeItem(at: outputURL)
        try Task.checkCancellation()
        if attemptIndex < totalAttempts - 1 {
          if retryBackoffMilliseconds > 0 {
            try await TaskSleepCompatibility.shared.sleep(milliseconds: retryBackoffMilliseconds)
          }

          continue
        }

        throw VideoMergeError.exportFailed(
          "Export timed out after \(stallError.timeoutSeconds)s without progress for preset \(presetName)."
        )
      }
    }
  }

  private func runSingleSession(
    request: ExportRequest,
    onProgress: @escaping @Sendable (Double) -> Void
  ) async throws {
    if let customSessionRunner {
      try await customSessionRunner(request, onProgress)
      return
    }

    if #available(iOS 18, *) {
      let actor = ModernExportSessionActor()
      try await actor.run(request: request, onProgress: onProgress)
    } else {
      try await Self.exportLegacy(request: request, onProgress: onProgress)
    }
  }

  private static func exportLegacy(
    request: ExportRequest,
    onProgress: @escaping @Sendable (Double) -> Void
  ) async throws {
    guard
      let session = AVAssetExportSession(
        asset: request.composition,
        presetName: request.presetName
      )
    else {
      throw VideoMergeError.exportFailed("Preset \(request.presetName) unavailable.")
    }

    session.videoComposition = request.videoComposition
    session.audioMix = request.audioMix
    session.shouldOptimizeForNetworkUse = false
    if !request.metadata.isEmpty {
      session.metadata = request.metadata
    }

    if let timeRange = request.timeRange {
      session.timeRange = timeRange
    }

    session.outputURL = request.outputURL
    session.outputFileType = request.fileType

    // `AVAssetExportSession`'s `progress` and `cancelExport()` are safe to access
    // concurrently while an export is running.
    let sessionBox = UncheckedSendableBox(session)
    let progressTask = Task.detached {
      while !Task.isCancelled {
        let fraction = max(0, min(1, Double(sessionBox.value.progress)))
        onProgress(fraction)
        try? await TaskSleepCompatibility.shared.sleep(milliseconds: 100)
      }
    }

    await withTaskCancellationHandler {
      await sessionBox.value.export()
    } onCancel: {
      sessionBox.value.cancelExport()
    }
    progressTask.cancel()
    _ = await progressTask.result

    switch session.status {
    case .completed:
      onProgress(1.0)
    case .cancelled:
      throw CancellationError()
    case .failed:
      throw session.error ?? VideoMergeError.exportFailed("Unknown export error.")
    default:
      if Task.isCancelled {
        throw CancellationError()
      }

      throw session.error ?? VideoMergeError.exportFailed("Export did not complete.")
    }
  }

  /// Coordinates a single export attempt under an independent inactivity watchdog and a bounded
  /// cancellation grace period so a wedged simulator `AVAssetExportSession` callback never hangs CI.
  private nonisolated final class BoundedExportAttemptCoordinator: @unchecked Sendable {
    private let inactivityTimeoutSeconds: TimeInterval
    private let cancelGraceSeconds: TimeInterval
    private let watchdogQueue = DispatchQueue(label: "VideoAssetExporter.watchdog")
    private let lock = NSLock()

    private var continuation: CheckedContinuation<Void, any Error>?
    private var resolvedResult: Result<Void, any Error>?
    private var hasResolved = false
    private var isCallerCancelled = false
    private var attemptTask: Task<Void, Never>?
    private var inactivityTimer: DispatchWorkItem?
    private var cancelGraceTimer: DispatchWorkItem?
    private var lastReportedProgress: Double = -1.0

    init(inactivityTimeoutSeconds: TimeInterval, cancelGraceSeconds: TimeInterval) {
      self.inactivityTimeoutSeconds = max(0.01, inactivityTimeoutSeconds)
      self.cancelGraceSeconds = max(0.01, cancelGraceSeconds)
    }

    func start(
      with continuation: CheckedContinuation<Void, any Error>,
      operation: @escaping @Sendable (@escaping @Sendable (Double) -> Void) async throws -> Void,
      onProgress: @escaping @Sendable (Double) -> Void
    ) {
      lock.lock()
      if hasResolved {
        let result = resolvedResult
        resolvedResult = nil
        lock.unlock()
        if let result {
          continuation.resume(with: result)
        }

        return
      }

      if isCallerCancelled {
        hasResolved = true
        lock.unlock()
        continuation.resume(throwing: CancellationError())
        return
      }

      self.continuation = continuation
      scheduleInactivityTimerLocked()
      lock.unlock()

      let task = Task.detached { [weak self] in
        guard let coordinator = self else {
          return
        }

        if Task.isCancelled {
          coordinator.finishFromAttempt(with: .failure(CancellationError()))
          return
        }

        do {
          try await operation { progress in
            coordinator.recordProgress(progress, forwardTo: onProgress)
          }
          coordinator.finishFromAttempt(with: .success(()))
        } catch {
          coordinator.finishFromAttempt(with: .failure(error))
        }
      }

      bindAttemptTask(task)
    }

    func cancelFromCallerTask() {
      let pending: CheckedContinuation<Void, any Error>?
      let taskToCancel: Task<Void, Never>?

      lock.lock()
      if hasResolved {
        lock.unlock()
        return
      }

      isCallerCancelled = true
      inactivityTimer?.cancel()
      inactivityTimer = nil
      taskToCancel = attemptTask

      if taskToCancel == nil {
        hasResolved = true
        pending = continuation
        continuation = nil
        if pending == nil {
          resolvedResult = .failure(CancellationError())
        }

        lock.unlock()
        pending?.resume(throwing: CancellationError())
        return
      }

      scheduleCancelGraceTimerLocked()
      lock.unlock()
      taskToCancel?.cancel()
    }

    private func bindAttemptTask(_ task: Task<Void, Never>) {
      var shouldCancelTask = false
      lock.lock()
      if hasResolved || isCallerCancelled {
        shouldCancelTask = true
        if isCallerCancelled, !hasResolved {
          attemptTask = task
          scheduleCancelGraceTimerLocked()
        }
      } else {
        attemptTask = task
      }

      lock.unlock()

      if shouldCancelTask {
        task.cancel()
      }
    }

    private func recordProgress(
      _ progress: Double,
      forwardTo onProgress: @Sendable (Double) -> Void
    ) {
      let clamped = max(0.0, min(1.0, progress))
      lock.lock()
      if hasResolved || isCallerCancelled {
        lock.unlock()
        return
      }

      if clamped > lastReportedProgress {
        lastReportedProgress = clamped
        scheduleInactivityTimerLocked()
      }

      lock.unlock()
      onProgress(clamped)
    }

    private func scheduleInactivityTimerLocked() {
      inactivityTimer?.cancel()
      let timer = DispatchWorkItem { [weak self] in
        self?.handleInactivityTimeout()
      }
      inactivityTimer = timer
      watchdogQueue.asyncAfter(deadline: .now() + inactivityTimeoutSeconds, execute: timer)
    }

    private func scheduleCancelGraceTimerLocked() {
      if cancelGraceTimer != nil {
        return
      }

      let timer = DispatchWorkItem { [weak self] in
        self?.handleCancelGraceTimeout()
      }
      cancelGraceTimer = timer
      watchdogQueue.asyncAfter(deadline: .now() + cancelGraceSeconds, execute: timer)
    }

    private func handleInactivityTimeout() {
      lock.lock()
      if hasResolved {
        lock.unlock()
        return
      }

      hasResolved = true
      inactivityTimer?.cancel()
      inactivityTimer = nil
      cancelGraceTimer?.cancel()
      cancelGraceTimer = nil

      let pending = continuation
      continuation = nil
      let taskToCancel = attemptTask
      attemptTask = nil

      let failure: any Error
      if isCallerCancelled {
        failure = CancellationError()
      } else {
        failure = StallTimeoutError(timeoutSeconds: inactivityTimeoutSeconds)
      }

      if pending == nil {
        resolvedResult = .failure(failure)
      }

      lock.unlock()
      taskToCancel?.cancel()
      pending?.resume(throwing: failure)
    }

    private func handleCancelGraceTimeout() {
      lock.lock()
      if hasResolved {
        lock.unlock()
        return
      }

      hasResolved = true
      inactivityTimer?.cancel()
      inactivityTimer = nil
      cancelGraceTimer?.cancel()
      cancelGraceTimer = nil

      let pending = continuation
      continuation = nil
      let taskToCancel = attemptTask
      attemptTask = nil

      if pending == nil {
        resolvedResult = .failure(CancellationError())
      }

      lock.unlock()
      taskToCancel?.cancel()
      pending?.resume(throwing: CancellationError())
    }

    private func finishFromAttempt(with result: Result<Void, any Error>) {
      lock.lock()
      if hasResolved {
        lock.unlock()
        return
      }

      hasResolved = true
      inactivityTimer?.cancel()
      inactivityTimer = nil
      cancelGraceTimer?.cancel()
      cancelGraceTimer = nil
      attemptTask = nil

      let pending = continuation
      continuation = nil
      let effectiveResult: Result<Void, any Error>
      if isCallerCancelled {
        effectiveResult = .failure(CancellationError())
      } else {
        effectiveResult = result
      }

      if pending == nil {
        resolvedResult = effectiveResult
      }

      lock.unlock()
      pending?.resume(with: effectiveResult)
    }
  }
}

@available(iOS 18, *)
private actor ModernExportSessionActor {
  func run(
    request: VideoAssetExporter.ExportRequest,
    onProgress: @escaping @Sendable (Double) -> Void
  ) async throws {
    try Task.checkCancellation()
    guard
      let session = AVAssetExportSession(
        asset: request.composition,
        presetName: request.presetName
      )
    else {
      throw VideoMergeError.exportFailed("Preset \(request.presetName) unavailable.")
    }

    session.videoComposition = request.videoComposition
    session.audioMix = request.audioMix
    session.shouldOptimizeForNetworkUse = false
    if !request.metadata.isEmpty {
      session.metadata = request.metadata
    }

    if let timeRange = request.timeRange {
      session.timeRange = timeRange
    }

    // Obtain the Sendable `states` sequence synchronously on this actor before spawning the
    // detached progress observer or invoking `export(to:as:)` so non-Sendable
    // `AVAssetExportSession` is never accessed concurrently across tasks.
    let states = session.states(updateInterval: 0.1)
    let progressTask = Task.detached {
      for await state in states {
        if case .exporting(let progress) = state {
          onProgress(progress.fractionCompleted)
        }
      }
    }

    do {
      try await session.export(to: request.outputURL, as: request.fileType)
      progressTask.cancel()
      _ = await progressTask.result
      onProgress(1.0)
    } catch {
      progressTask.cancel()
      _ = await progressTask.result
      throw error
    }
  }
}

// MARK: - Video Thumbnail Generator Compatibility

/// Single-API thumbnail generator that uses `AVAssetImageGenerator.image(at:)` / `images(for:)` on
/// iOS 16+ and `generateCGImagesAsynchronously(forTimes:)` on iOS 15.
public nonisolated final class VideoThumbnailGenerator: Sendable {
  private nonisolated struct RequestedTimeTracker {
    let times: [CMTime]
    var consumed: [Bool]
    var nextExpectedIndex = 0

    init(times: [CMTime]) {
      self.times = times
      self.consumed = Array(repeating: false, count: times.count)
    }

    mutating func claimIndex(for requestedTime: CMTime) -> Int? {
      if nextExpectedIndex < times.count,
        !consumed[nextExpectedIndex],
        CMTimeCompare(requestedTime, times[nextExpectedIndex]) == 0
      {
        let matched = nextExpectedIndex
        consumed[matched] = true
        nextExpectedIndex += 1
        return matched
      }

      for index in times.indices where !consumed[index] {
        if CMTimeCompare(requestedTime, times[index]) == 0 {
          consumed[index] = true
          if index == nextExpectedIndex {
            nextExpectedIndex += 1
          }

          return index
        }
      }

      for index in times.indices where !consumed[index] {
        consumed[index] = true
        if index == nextExpectedIndex {
          nextExpectedIndex += 1
        }

        return index
      }

      return nil
    }
  }

  private nonisolated struct LegacyBatchState {
    var tracker: RequestedTimeTracker
    var remainingCount: Int
    var isCancelled = false
  }

  public static let shared = VideoThumbnailGenerator()

  public init() {}

  func makeConfiguredGenerator(
    for asset: AVAsset,
    maximumSize: CGSize,
    appliesPreferredTrackTransform: Bool,
    requestedTimeToleranceBefore: CMTime,
    requestedTimeToleranceAfter: CMTime
  ) -> AVAssetImageGenerator {
    let generator = AVAssetImageGenerator(asset: asset)
    generator.appliesPreferredTrackTransform = appliesPreferredTrackTransform
    generator.maximumSize = maximumSize
    generator.requestedTimeToleranceBefore = requestedTimeToleranceBefore
    generator.requestedTimeToleranceAfter = requestedTimeToleranceAfter
    return generator
  }

  public func generateCGImage(
    for asset: AVAsset,
    at time: CMTime = .zero,
    maximumSize: CGSize,
    tolerance: TimeInterval = 0.5
  ) async -> CGImage? {
    let toleranceTime = CMTime(seconds: max(0, tolerance), preferredTimescale: 600)
    let generator = makeConfiguredGenerator(
      for: asset,
      maximumSize: maximumSize,
      appliesPreferredTrackTransform: true,
      requestedTimeToleranceBefore: toleranceTime,
      requestedTimeToleranceAfter: toleranceTime
    )

    if #available(iOS 16, *) {
      guard let result = try? await generator.image(at: time) else {
        return nil
      }

      return result.image
    } else {
      let generatorBox = UncheckedSendableBox(generator)
      return await withTaskCancellationHandler {
        await withCheckedContinuation { continuation in
          let once = OnceContinuation(continuation)
          generatorBox.value.generateCGImagesAsynchronously(forTimes: [NSValue(time: time)]) {
            _, image, _, result, _ in
            if result == .succeeded, let image {
              once.resume(returning: image)
            } else {
              once.resume(returning: nil)
            }
          }
        }
      } onCancel: {
        generatorBox.value.cancelAllCGImageGeneration()
      }
    }
  }

  /// Streams thumbnails sequentially from a single `AVAssetImageGenerator` VideoToolbox session so
  /// multi-frame callers reuse one decoder session without buffering all decoded `CGImage`s in RAM.
  /// Individual frame decode errors deliver `nil` to `onFrame` without aborting remaining frames,
  /// while task cancellation immediately cancels image generation and throws `CancellationError`.
  public func generateCGImages(
    for asset: AVAsset,
    at times: [CMTime],
    maximumSize: CGSize,
    appliesPreferredTrackTransform: Bool = true,
    requestedTimeToleranceBefore: CMTime = CMTime(seconds: 0.5, preferredTimescale: 600),
    requestedTimeToleranceAfter: CMTime = CMTime(seconds: 0.5, preferredTimescale: 600),
    onFrame: @escaping @Sendable (Int, CGImage?) -> Void
  ) async throws {
    try Task.checkCancellation()
    guard !times.isEmpty else {
      return
    }

    let generator = makeConfiguredGenerator(
      for: asset,
      maximumSize: maximumSize,
      appliesPreferredTrackTransform: appliesPreferredTrackTransform,
      requestedTimeToleranceBefore: requestedTimeToleranceBefore,
      requestedTimeToleranceAfter: requestedTimeToleranceAfter
    )

    if #available(iOS 16.0, *) {
      let generatorBox = UncheckedSendableBox(generator)
      var tracker = RequestedTimeTracker(times: times)
      try await withTaskCancellationHandler {
        for await element in generatorBox.value.images(for: times) {
          try Task.checkCancellation()
          let cgImage = try? element.image
          try Task.checkCancellation()
          if let frameIndex = tracker.claimIndex(for: element.requestedTime) {
            autoreleasepool {
              onFrame(frameIndex, cgImage)
            }
          }

          try Task.checkCancellation()
        }

        try Task.checkCancellation()
      } onCancel: {
        generatorBox.value.cancelAllCGImageGeneration()
      }
    } else {
      try await generateCGImagesAsynchronouslyLegacy(
        using: generator,
        times: times,
        onFrame: onFrame
      )
    }
  }

  func generateCGImagesAsynchronouslyLegacy(
    using generator: AVAssetImageGenerator,
    times: [CMTime],
    onFrame: @escaping @Sendable (Int, CGImage?) -> Void
  ) async throws {
    try Task.checkCancellation()
    guard !times.isEmpty else {
      return
    }

    let generatorBox = UncheckedSendableBox(generator)
    let stateBox = LockedValue(
      LegacyBatchState(
        tracker: RequestedTimeTracker(times: times),
        remainingCount: times.count
      )
    )
    let continuationBox = LockedValue<OnceThrowingContinuation<Void>?>(nil)
    let requestedValues = times.map { time in
      return NSValue(time: time)
    }

    try await withTaskCancellationHandler {
      try await withCheckedThrowingContinuation {
        (continuation: CheckedContinuation<Void, any Error>) in
        let once = OnceThrowingContinuation(continuation)
        continuationBox.value = once

        let alreadyCancelled = stateBox.withLock { state in
          if state.isCancelled || Task.isCancelled {
            state.isCancelled = true
            return true
          } else {
            return false
          }
        }
        if alreadyCancelled {
          generatorBox.value.cancelAllCGImageGeneration()
          once.resume(throwing: CancellationError())
          return
        }

        generatorBox.value.generateCGImagesAsynchronously(forTimes: requestedValues) {
          requestedTime,
          image,
          _,
          result,
          _ in
          let claim = stateBox.withLock { state -> (index: Int?, isLast: Bool, cancelled: Bool) in
            if state.remainingCount > 0 {
              state.remainingCount -= 1
            }

            if state.isCancelled || result == .cancelled || Task.isCancelled {
              state.isCancelled = true
              return (nil, state.remainingCount == 0, true)
            }

            let claimedIndex = state.tracker.claimIndex(for: requestedTime)
            return (claimedIndex, state.remainingCount == 0, false)
          }

          if claim.cancelled {
            once.resume(throwing: CancellationError())
            return
          }

          let deliveredImage: CGImage?
          if result == .succeeded {
            deliveredImage = image
          } else {
            deliveredImage = nil
          }

          if let frameIndex = claim.index {
            autoreleasepool {
              onFrame(frameIndex, deliveredImage)
            }
          }

          let cancelledAfterCallback = stateBox.withLock { state in
            if state.isCancelled || Task.isCancelled {
              state.isCancelled = true
              return true
            } else {
              return false
            }
          }
          if cancelledAfterCallback {
            generatorBox.value.cancelAllCGImageGeneration()
            once.resume(throwing: CancellationError())
            return
          }

          if claim.isLast {
            once.resume(returning: ())
          }
        }
      }
    } onCancel: {
      stateBox.withLock { state in
        state.isCancelled = true
      }
      generatorBox.value.cancelAllCGImageGeneration()
      continuationBox.value?.resume(throwing: CancellationError())
    }
  }

  public func generateThumbnail(
    for asset: AVAsset,
    at time: CMTime = .zero,
    maximumSize: CGSize
  ) async -> UIImage? {
    guard let cgImage = await generateCGImage(for: asset, at: time, maximumSize: maximumSize) else {
      return nil
    }

    return UIImage(cgImage: cgImage)
  }
}

// MARK: - HDR & Color Space Configuration

/// Color transfer characteristics detected from a video track's format descriptions.
public nonisolated enum VideoColorProfile: String, Sendable, Equatable {
  case sdr
  case hdrHLG
  case hdrPQ

  public var isHDR: Bool {
    switch self {
    case .hdrHLG, .hdrPQ:
      return true
    case .sdr:
      return false
    }
  }

  /// Inspects `CMFormatDescription` transfer-function extensions to classify SDR vs. HDR tracks.
  public static func detect(from formatDescriptions: [CMFormatDescription]) -> VideoColorProfile {
    for description in formatDescriptions {
      let rawTransfer =
        CMFormatDescriptionGetExtension(
          description,
          extensionKey: kCMFormatDescriptionExtension_TransferFunction
        ) as? String
      guard let rawTransfer else {
        continue
      }

      if rawTransfer == (kCMFormatDescriptionTransferFunction_ITU_R_2100_HLG as String)
        || rawTransfer == AVVideoTransferFunction_ITU_R_2100_HLG
      {
        return .hdrHLG
      }

      if rawTransfer == (kCMFormatDescriptionTransferFunction_SMPTE_ST_2084_PQ as String)
        || rawTransfer == AVVideoTransferFunction_SMPTE_ST_2084_PQ
      {
        return .hdrPQ
      }
    }

    return .sdr
  }
}

/// Working color space configuration applied to `AVVideoComposition` during re-encode or preview.
public nonisolated enum VideoColorSpaceConfiguration: Sendable, Equatable {
  /// Leaves color properties unset for standard SDR-only compositions.
  case automatic
  /// Explicit Rec. 709 SDR working space so HDR sources dynamically tone-map cleanly for H.264 presets.
  case sdrBT709
  /// Wide-gamut Rec. 2020 HLG HDR working space preserving HDR highlights while up-mapping SDR clips.
  case hdrHLG

  public var colorPrimaries: String? {
    switch self {
    case .automatic:
      return nil
    case .sdrBT709:
      return AVVideoColorPrimaries_ITU_R_709_2
    case .hdrHLG:
      return AVVideoColorPrimaries_ITU_R_2020
    }
  }

  public var colorTransferFunction: String? {
    switch self {
    case .automatic:
      return nil
    case .sdrBT709:
      return AVVideoTransferFunction_ITU_R_709_2
    case .hdrHLG:
      return AVVideoTransferFunction_ITU_R_2100_HLG
    }
  }

  public var colorYCbCrMatrix: String? {
    switch self {
    case .automatic:
      return nil
    case .sdrBT709:
      return AVVideoYCbCrMatrix_ITU_R_709_2
    case .hdrHLG:
      return AVVideoYCbCrMatrix_ITU_R_2020
    }
  }

  public var propagatesHDRMetadata: Bool {
    switch self {
    case .automatic, .hdrHLG:
      return true
    case .sdrBT709:
      return false
    }
  }
}

// MARK: - Slo-Mo Time-Scaled Segment Model

/// Represents a source media range mapped onto a target playback duration (such as a PhotoKit
/// Slo-Mo 1x -> 0.25x -> 1x speed ramp).
public nonisolated struct TimeScaledSegment: Sendable, Equatable {
  public let sourceRange: CMTimeRange
  public let targetDuration: CMTime

  public init(sourceRange: CMTimeRange, targetDuration: CMTime) {
    self.sourceRange = sourceRange
    self.targetDuration = targetDuration
  }

  /// Indicates whether `targetDuration` stretches or compresses `sourceRange.duration`.
  public var isTimeScaled: Bool {
    let delta = abs(sourceRange.duration.seconds - targetDuration.seconds)
    if delta > 0.002 {
      return true
    } else {
      return false
    }
  }

  /// Extracts non-empty time-scaled segments from a PhotoKit `AVComposition` when at least one
  /// segment scales playback speed.
  public static func extractScaledSegments(from asset: AVAsset) async -> [TimeScaledSegment]? {
    guard
      let composition = asset as? AVComposition,
      let videoTrack = try? await composition.loadTracks(withMediaType: .video).first
    else {
      return nil
    }

    let trackSegments = (try? await videoTrack.load(.segments)) ?? []
    var extracted: [TimeScaledSegment] = []
    extracted.reserveCapacity(trackSegments.count)
    var hasAnyScaledSegment = false

    for segment in trackSegments where !segment.isEmpty {
      let source = segment.timeMapping.source
      let target = segment.timeMapping.target
      guard
        source.isValid,
        target.isValid,
        source.duration.isNumeric,
        target.duration.isNumeric,
        CMTimeCompare(source.duration, .zero) > 0,
        CMTimeCompare(target.duration, .zero) > 0
      else {
        continue
      }

      let item = TimeScaledSegment(sourceRange: source, targetDuration: target.duration)
      if item.isTimeScaled {
        hasAnyScaledSegment = true
      }

      extracted.append(item)
    }

    if hasAnyScaledSegment, !extracted.isEmpty {
      return extracted
    } else {
      return nil
    }
  }

  /// Clamps `segments` against an active source `videoTimeRange`, proportionally scaling each
  /// segment's `targetDuration` when `sourceRange` only partially overlaps `videoTimeRange`.
  public static func clampedSegments(
    _ segments: [TimeScaledSegment],
    to videoTimeRange: CMTimeRange,
    timescale: CMTimeScale = 600
  ) -> [TimeScaledSegment] {
    let shouldClampToVideoRange =
      videoTimeRange.isValid
      && videoTimeRange.duration.isNumeric
      && CMTimeCompare(videoTimeRange.duration, .zero) > 0

    var clamped: [TimeScaledSegment] = []
    clamped.reserveCapacity(segments.count)
    let minimumScaledSeconds = max(0.001, 1.0 / Double(max(1, timescale)))

    for segment in segments {
      guard
        segment.sourceRange.isValid,
        segment.sourceRange.duration.isNumeric,
        CMTimeCompare(segment.sourceRange.duration, .zero) > 0,
        segment.targetDuration.isValid,
        segment.targetDuration.isNumeric,
        CMTimeCompare(segment.targetDuration, .zero) > 0
      else {
        continue
      }

      if shouldClampToVideoRange {
        let intersection = CMTimeRangeGetIntersection(
          segment.sourceRange,
          otherRange: videoTimeRange
        )
        guard
          intersection.isValid,
          !intersection.isEmpty,
          intersection.duration.isNumeric,
          CMTimeCompare(intersection.duration, .zero) > 0
        else {
          continue
        }

        let effectiveTargetDuration: CMTime
        if CMTimeCompare(intersection.duration, segment.sourceRange.duration) == 0 {
          effectiveTargetDuration = segment.targetDuration
        } else {
          let ratio =
            intersection.duration.seconds / max(0.0001, segment.sourceRange.duration.seconds)
          effectiveTargetDuration = CMTime(
            seconds: max(minimumScaledSeconds, segment.targetDuration.seconds * ratio),
            preferredTimescale: timescale
          )
        }

        guard
          effectiveTargetDuration.isValid,
          effectiveTargetDuration.isNumeric,
          CMTimeCompare(effectiveTargetDuration, .zero) > 0
        else {
          continue
        }

        clamped.append(
          TimeScaledSegment(
            sourceRange: intersection,
            targetDuration: effectiveTargetDuration
          )
        )
      } else {
        clamped.append(segment)
      }
    }

    return clamped
  }

  /// Sums the target playback durations of `segments`.
  public static func totalTargetDuration(of segments: [TimeScaledSegment]) -> CMTime {
    var total = CMTime.zero
    for segment in segments {
      if segment.targetDuration.isValid,
        segment.targetDuration.isNumeric,
        CMTimeCompare(segment.targetDuration, .zero) > 0
      {
        total = CMTimeAdd(total, segment.targetDuration)
      }
    }

    return total
  }

  /// Slices `segments` to the target playback window `[startSeconds, endSeconds]`, dropping
  /// segments outside the window and proportionally slicing partially overlapped segments.
  public static func slicedSegments(
    _ segments: [TimeScaledSegment],
    toTargetStart startSeconds: TimeInterval,
    targetEnd endSeconds: TimeInterval,
    timescale: CMTimeScale = 600
  ) -> [TimeScaledSegment] {
    let clampedStart = max(0, startSeconds)
    let clampedEnd = max(clampedStart, endSeconds)
    guard clampedEnd - clampedStart > 0.0005 else {
      return []
    }

    var sliced: [TimeScaledSegment] = []
    sliced.reserveCapacity(segments.count)
    var cursorSeconds: TimeInterval = 0
    let minimumDurationSeconds = max(0.001, 1.0 / Double(max(1, timescale)))
    let epsilon: TimeInterval = 0.0005

    for segment in segments {
      let segmentTargetSeconds = max(0, segment.targetDuration.seconds)
      guard
        segmentTargetSeconds > 0,
        segment.sourceRange.isValid,
        segment.sourceRange.duration.isNumeric,
        CMTimeCompare(segment.sourceRange.duration, .zero) > 0
      else {
        continue
      }

      let segmentStart = cursorSeconds
      let segmentEnd = cursorSeconds + segmentTargetSeconds
      cursorSeconds = segmentEnd

      let overlapStart = max(segmentStart, clampedStart)
      let overlapEnd = min(segmentEnd, clampedEnd)
      let overlapDuration = overlapEnd - overlapStart
      guard overlapDuration > epsilon else {
        continue
      }

      if abs(overlapStart - segmentStart) <= epsilon && abs(overlapEnd - segmentEnd) <= epsilon {
        sliced.append(segment)
        continue
      }

      let sourceDurationSeconds = segment.sourceRange.duration.seconds
      let startFraction = max(0, min(1, (overlapStart - segmentStart) / segmentTargetSeconds))
      let durationFraction = max(0, min(1, overlapDuration / segmentTargetSeconds))
      let slicedSourceStart = CMTimeAdd(
        segment.sourceRange.start,
        CMTime(seconds: sourceDurationSeconds * startFraction, preferredTimescale: timescale)
      )
      let slicedSourceDuration = CMTime(
        seconds: max(minimumDurationSeconds, sourceDurationSeconds * durationFraction),
        preferredTimescale: timescale
      )
      let rawSlicedSource = CMTimeRange(start: slicedSourceStart, duration: slicedSourceDuration)
      let intersection = CMTimeRangeGetIntersection(
        rawSlicedSource,
        otherRange: segment.sourceRange
      )
      guard
        intersection.isValid,
        !intersection.isEmpty,
        intersection.duration.isNumeric,
        CMTimeCompare(intersection.duration, .zero) > 0
      else {
        continue
      }

      let slicedTargetDuration = CMTime(
        seconds: max(0.001, overlapDuration),
        preferredTimescale: timescale
      )
      sliced.append(
        TimeScaledSegment(
          sourceRange: intersection,
          targetDuration: slicedTargetDuration
        )
      )
    }

    return sliced
  }

  /// Maps a raw source offset (measured relative to `segments.first?.sourceRange.start`) onto
  /// the corresponding target playback offset across `segments`.
  public static func targetOffset(
    forSourceOffset sourceOffsetSeconds: TimeInterval,
    in segments: [TimeScaledSegment]
  ) -> TimeInterval {
    let targetOffset = max(0, sourceOffsetSeconds)
    var sourceCursor: TimeInterval = 0
    var targetCursor: TimeInterval = 0

    for segment in segments {
      let segmentSource = max(0, segment.sourceRange.duration.seconds)
      let segmentTarget = max(0, segment.targetDuration.seconds)
      guard segmentSource > 0, segmentTarget > 0 else {
        continue
      }

      if targetOffset <= sourceCursor + segmentSource {
        let fraction = max(0, min(1, (targetOffset - sourceCursor) / segmentSource))
        return targetCursor + (segmentTarget * fraction)
      }

      sourceCursor += segmentSource
      targetCursor += segmentTarget
    }

    return targetCursor
  }

  /// Scales each segment's target playback duration inversely by `speed.multiplier`.
  public static func applyingPlaybackSpeed(
    _ speed: ClipSpeed,
    to segments: [TimeScaledSegment],
    timescale: CMTimeScale = 600
  ) -> [TimeScaledSegment] {
    guard speed.isSpedUp, !segments.isEmpty else {
      return segments
    }

    let safeTimescale = max(1, timescale)
    let minimumSeconds = max(0.001, 1.0 / Double(safeTimescale))
    return segments.map { segment in
      let scaledSeconds = max(minimumSeconds, segment.targetDuration.seconds / speed.multiplier)
      let scaledDuration = CMTime(seconds: scaledSeconds, preferredTimescale: safeTimescale)
      return TimeScaledSegment(
        sourceRange: segment.sourceRange,
        targetDuration: scaledDuration
      )
    }
  }
}

// MARK: - Video Composition Builder Compatibility

/// Single-API builder for `AVVideoComposition` and its instructions, using immutable
/// `.Configuration` APIs on iOS 26+ and `AVMutableVideoComposition*` on iOS 15–25.
public nonisolated final class VideoCompositionBuilder: Sendable {
  public static let shared = VideoCompositionBuilder()

  public init() {}

  public func makeLayerInstruction(
    track: AVAssetTrack,
    transform: CGAffineTransform? = nil,
    at time: CMTime = .zero,
    opacity: Float? = nil,
    opacityRamp: (start: Float, end: Float, range: CMTimeRange)? = nil,
    transformRamp: (start: CGAffineTransform, end: CGAffineTransform, range: CMTimeRange)? = nil
  ) -> AVVideoCompositionLayerInstruction {
    if #available(iOS 26, *) {
      var config = AVVideoCompositionLayerInstruction.Configuration(assetTrack: track)
      if let transform {
        config.setTransform(transform, at: time)
      }

      if let opacity {
        config.setOpacity(opacity, at: time)
      }

      if let opacityRamp {
        config.addOpacityRamp(
          AVVideoCompositionLayerInstruction.OpacityRamp(
            timeRange: opacityRamp.range,
            start: opacityRamp.start,
            end: opacityRamp.end
          )
        )
      }

      if let transformRamp {
        config.addTransformRamp(
          AVVideoCompositionLayerInstruction.TransformRamp(
            timeRange: transformRamp.range,
            start: transformRamp.start,
            end: transformRamp.end
          )
        )
      }

      return AVVideoCompositionLayerInstruction(configuration: config)
    } else {
      let layer = AVMutableVideoCompositionLayerInstruction(assetTrack: track)
      if let transform {
        layer.setTransform(transform, at: time)
      }

      if let opacity {
        layer.setOpacity(opacity, at: time)
      }

      if let opacityRamp {
        layer.setOpacityRamp(
          fromStartOpacity: opacityRamp.start,
          toEndOpacity: opacityRamp.end,
          timeRange: opacityRamp.range
        )
      }

      if let transformRamp {
        layer.setTransformRamp(
          fromStart: transformRamp.start,
          toEnd: transformRamp.end,
          timeRange: transformRamp.range
        )
      }

      return layer
    }
  }

  public func makeVideoInstruction(
    timeRange: CMTimeRange,
    backgroundColor: CGColor,
    layerInstructions: [AVVideoCompositionLayerInstruction]
  ) -> AVVideoCompositionInstruction {
    if #available(iOS 26, *) {
      let config = AVVideoCompositionInstruction.Configuration(
        backgroundColor: backgroundColor,
        enablePostProcessing: true,
        layerInstructions: layerInstructions,
        requiredSourceSampleDataTrackIDs: [],
        timeRange: timeRange
      )
      return AVVideoCompositionInstruction(configuration: config)
    } else {
      let instruction = AVMutableVideoCompositionInstruction()
      instruction.timeRange = timeRange
      instruction.backgroundColor = backgroundColor
      instruction.layerInstructions = layerInstructions
      return instruction
    }
  }

  public func makeVideoComposition(
    renderSize: CGSize,
    frameDuration: CMTime,
    instructions: [any AVVideoCompositionInstructionProtocol],
    colorSpace: VideoColorSpaceConfiguration = .automatic,
    customVideoCompositorClass: (any AVVideoCompositing.Type)? = nil
  ) -> AVVideoComposition {
    if #available(iOS 26, *) {
      let hdrPolicy: AVVideoComposition.PerFrameHDRDisplayMetadataPolicy
      if colorSpace.propagatesHDRMetadata {
        hdrPolicy = .propagate
      } else {
        hdrPolicy = .generate
      }

      let config = AVVideoComposition.Configuration(
        animationTool: nil,
        colorPrimaries: colorSpace.colorPrimaries,
        colorTransferFunction: colorSpace.colorTransferFunction,
        colorYCbCrMatrix: colorSpace.colorYCbCrMatrix,
        customVideoCompositorClass: customVideoCompositorClass,
        frameDuration: frameDuration,
        instructions: instructions,
        outputBufferDescription: nil,
        perFrameHDRDisplayMetadataPolicy: hdrPolicy,
        renderScale: 1.0,
        renderSize: renderSize,
        sourceSampleDataTrackIDs: [],
        sourceTrackIDForFrameTiming: kCMPersistentTrackID_Invalid,
        spatialVideoConfigurations: []
      )
      return AVVideoComposition(configuration: config)
    } else {
      let videoComposition = AVMutableVideoComposition()
      videoComposition.renderSize = renderSize
      videoComposition.frameDuration = frameDuration
      videoComposition.instructions = instructions
      videoComposition.customVideoCompositorClass = customVideoCompositorClass
      videoComposition.colorPrimaries = colorSpace.colorPrimaries
      videoComposition.colorTransferFunction = colorSpace.colorTransferFunction
      videoComposition.colorYCbCrMatrix = colorSpace.colorYCbCrMatrix
      if #available(iOS 17, *) {
        if colorSpace.propagatesHDRMetadata {
          videoComposition.perFrameHDRDisplayMetadataPolicy = .propagate
        } else {
          videoComposition.perFrameHDRDisplayMetadataPolicy = .generate
        }
      }

      return videoComposition
    }
  }
}

// MARK: - PhotoKit Resource & Live Photo Compatibility

/// Extracts the paired QuickTime movie resource from a shared or picked `PHLivePhoto` item.
public nonisolated protocol LivePhotoVideoExtracting: Sendable {
  func isLivePhotoProvider(_ provider: NSItemProvider) -> Bool
  func extractPairedVideo(
    from provider: NSItemProvider,
    assetLocalIdentifier: String?,
    allowPhotoLibraryFallback: Bool,
    index: Int,
    destinationDirectory: URL
  ) async throws -> (copiedURL: URL, originalFilename: String)
}

/// Default `LivePhotoVideoExtracting` implementation backed by `PHLivePhoto` and
/// `PHAssetResourceManager`.
public nonisolated final class LivePhotoVideoExtractor: LivePhotoVideoExtracting {
  struct PairedVideoResourceHandle: Sendable {
    let rawFilename: String?
    let requestData:
      @Sendable (
        @escaping @Sendable (Data) -> Void,
        @escaping @Sendable ((any Error)?) -> Void
      ) -> PHAssetResourceDataRequestID
  }

  typealias ProviderResourceResolver =
    @Sendable (NSItemProvider) async throws -> PairedVideoResourceHandle?
  typealias FallbackAssetResourceResolver =
    @Sendable (String) -> PairedVideoResourceHandle?
  typealias DataRequestCancelHandler =
    @Sendable (PHAssetResourceDataRequestID) -> Void
  typealias ChunkWriteHandler =
    @Sendable (FileHandle, Data) throws -> Void

  public static let shared = LivePhotoVideoExtractor()

  private let customProviderResourceResolver: ProviderResourceResolver?
  private let customFallbackAssetResourceResolver: FallbackAssetResourceResolver?
  private let cancelDataRequestHandler: DataRequestCancelHandler
  private let chunkWriteHandler: ChunkWriteHandler

  public init() {
    self.customProviderResourceResolver = nil
    self.customFallbackAssetResourceResolver = nil
    self.cancelDataRequestHandler = { requestID in
      if requestID != PHInvalidAssetResourceDataRequestID {
        PHAssetResourceManager.default().cancelDataRequest(requestID)
      }
    }
    self.chunkWriteHandler = { fileHandle, chunk in
      try fileHandle.write(contentsOf: chunk)
    }
  }

  init(
    providerResourceResolver: ProviderResourceResolver? = nil,
    fallbackAssetResourceResolver: FallbackAssetResourceResolver? = nil,
    cancelDataRequestHandler: @escaping DataRequestCancelHandler,
    chunkWriteHandler: @escaping ChunkWriteHandler = { fileHandle, chunk in
      try fileHandle.write(contentsOf: chunk)
    }
  ) {
    self.customProviderResourceResolver = providerResourceResolver
    self.customFallbackAssetResourceResolver = fallbackAssetResourceResolver
    self.cancelDataRequestHandler = cancelDataRequestHandler
    self.chunkWriteHandler = chunkWriteHandler
  }

  public func isLivePhotoProvider(_ provider: NSItemProvider) -> Bool {
    if provider.hasItemConformingToTypeIdentifier(UTType.livePhoto.identifier) {
      return true
    }

    if provider.canLoadObject(ofClass: PHLivePhoto.self) {
      return true
    } else {
      return false
    }
  }

  public func extractPairedVideo(
    from provider: NSItemProvider,
    assetLocalIdentifier: String?,
    allowPhotoLibraryFallback: Bool,
    index: Int,
    destinationDirectory: URL
  ) async throws -> (copiedURL: URL, originalFilename: String) {
    do {
      let handle: PairedVideoResourceHandle?
      if let customProviderResourceResolver {
        handle = try await customProviderResourceResolver(provider)
      } else {
        let livePhotoBox = try await loadLivePhotoObject(from: provider)
        let resources = PHAssetResource.assetResources(for: livePhotoBox.value)
        if let resource = Self.preferredPairedVideoResource(from: resources) {
          handle = Self.makeResourceHandle(for: resource)
        } else {
          handle = nil
        }
      }

      if let handle {
        return try await writeVideoResource(
          handle,
          index: index,
          destinationDirectory: destinationDirectory
        )
      }
    } catch is CancellationError {
      throw CancellationError()
    } catch {
      if !allowPhotoLibraryFallback || assetLocalIdentifier == nil {
        throw error
      }
    }

    if allowPhotoLibraryFallback, let assetLocalIdentifier {
      let fallbackHandle: PairedVideoResourceHandle?
      if let customFallbackAssetResourceResolver {
        fallbackHandle = customFallbackAssetResourceResolver(assetLocalIdentifier)
      } else {
        let fetchResult = PHAsset.fetchAssets(
          withLocalIdentifiers: [assetLocalIdentifier],
          options: nil
        )
        if let asset = fetchResult.firstObject {
          let resources = PHAssetResource.assetResources(for: asset)
          if let resource = Self.preferredPairedVideoResource(from: resources) {
            fallbackHandle = Self.makeResourceHandle(for: resource)
          } else {
            fallbackHandle = nil
          }
        } else {
          fallbackHandle = nil
        }
      }

      if let fallbackHandle {
        return try await writeVideoResource(
          fallbackHandle,
          index: index,
          destinationDirectory: destinationDirectory
        )
      }
    }

    throw VideoMergeError.unreadableVideo
  }

  private static func makeResourceHandle(
    for resource: PHAssetResource
  ) -> PairedVideoResourceHandle {
    let rawFilename = PhotoAssetResourceCompatibility.shared.filename(for: resource)
    let resourceBox = UncheckedSendableBox(resource)
    return PairedVideoResourceHandle(
      rawFilename: rawFilename,
      requestData: { dataHandler, completion in
        let options = PHAssetResourceRequestOptions()
        options.isNetworkAccessAllowed = true
        return PHAssetResourceManager.default().requestData(
          for: resourceBox.value,
          options: options,
          dataReceivedHandler: dataHandler,
          completionHandler: completion
        )
      }
    )
  }

  private static func preferredPairedVideoResource(
    from resources: [PHAssetResource]
  ) -> PHAssetResource? {
    if let fullSize = resources.first(where: { $0.type == .fullSizePairedVideo }) {
      return fullSize
    }

    return resources.first(where: { $0.type == .pairedVideo })
  }

  func loadLivePhotoObject(
    from provider: NSItemProvider
  ) async throws -> UncheckedSendableBox<PHLivePhoto> {
    try Task.checkCancellation()
    let progressBox = CancellableProgressBox()
    let continuationBox = LockedValue<OnceThrowingContinuation<UncheckedSendableBox<PHLivePhoto>>?>(
      nil
    )

    return try await withTaskCancellationHandler {
      try await withCheckedThrowingContinuation { continuation in
        let once = OnceThrowingContinuation(continuation)
        continuationBox.value = once
        if progressBox.hasCancelled || Task.isCancelled {
          once.resume(throwing: CancellationError())
          return
        }

        let progress = provider.loadObject(ofClass: PHLivePhoto.self) { object, error in
          if progressBox.hasCancelled {
            once.resume(throwing: CancellationError())
            return
          }

          if let error {
            let nsError = error as NSError
            if nsError.domain == NSCocoaErrorDomain, nsError.code == NSUserCancelledError {
              once.resume(throwing: CancellationError())
            } else {
              once.resume(throwing: error)
            }

            return
          }

          guard let livePhoto = object as? PHLivePhoto else {
            once.resume(throwing: VideoMergeError.unreadableVideo)
            return
          }

          once.resume(returning: UncheckedSendableBox(livePhoto))
        }
        progressBox.bind(progress)
      }
    } onCancel: {
      progressBox.cancel()
      continuationBox.value?.resume(throwing: CancellationError())
    }
  }

  func writeVideoResource(
    _ resource: PairedVideoResourceHandle,
    index: Int,
    destinationDirectory: URL
  ) async throws -> (copiedURL: URL, originalFilename: String) {
    try Task.checkCancellation()
    let sanitizedFilename = PhotoAssetResourceCompatibility.sanitizedFilename(resource.rawFilename)
    let originalFilename = sanitizedFilename ?? ""
    let stagedComponents = PhotoAssetResourceCompatibility.stagedFileComponents(
      for: sanitizedFilename,
      fallbackBaseName: "LivePhoto"
    )
    let destinationFilename = String(
      format: "%02d_%@.%@",
      index,
      stagedComponents.baseName,
      stagedComponents.fileExtension
    )
    let destinationURL = destinationDirectory.appendingPathComponent(destinationFilename)
    let stagingFilename = ".livephoto-tmp-\(UUID().uuidString)-\(destinationFilename)"
    let stagingURL = destinationDirectory.appendingPathComponent(stagingFilename)

    guard FileManager.default.createFile(atPath: stagingURL.path, contents: nil) else {
      throw VideoMergeError.unreadableVideo
    }

    let fileSink: ResourceDataFileSink
    do {
      fileSink = try ResourceDataFileSink(
        stagingURL: stagingURL,
        destinationURL: destinationURL,
        chunkWriteHandler: chunkWriteHandler
      )
    } catch {
      try? FileManager.default.removeItem(at: stagingURL)
      throw error
    }

    let requestBox = CancellableRequestIDBox<PHAssetResourceDataRequestID>(
      cancelHandler: cancelDataRequestHandler
    )
    let continuationBox = LockedValue<OnceThrowingContinuation<Void>?>(nil)

    do {
      try await withTaskCancellationHandler {
        try await withCheckedThrowingContinuation {
          (continuation: CheckedContinuation<Void, Error>) in
          let once = OnceThrowingContinuation(continuation)
          continuationBox.value = once
          if requestBox.hasCancelled || Task.isCancelled {
            requestBox.cancel()
            fileSink.abortAndRemoveFile()
            once.resume(throwing: CancellationError())
            return
          }

          let requestID = resource.requestData(
            { chunk in
              if requestBox.hasCancelled {
                fileSink.abortAndRemoveFile()
                return
              }

              if let writeError = fileSink.append(chunk) {
                requestBox.cancel()
                fileSink.abortAndRemoveFile()
                once.resume(throwing: writeError)
              }
            },
            { error in
              if requestBox.hasCancelled {
                fileSink.abortAndRemoveFile()
                once.resume(throwing: CancellationError())
                return
              }

              if let error {
                requestBox.cancel()
                fileSink.abortAndRemoveFile()
                once.resume(throwing: error)
                return
              }

              do {
                try fileSink.closeWritableHandle()
                once.resume(returning: ())
              } catch {
                fileSink.abortAndRemoveFile()
                once.resume(throwing: error)
              }
            }
          )
          requestBox.bind(requestID)
        }
      } onCancel: {
        requestBox.cancel()
        fileSink.abortAndRemoveFile()
        continuationBox.value?.resume(throwing: CancellationError())
      }

      try Task.checkCancellation()
      try fileSink.finishAndClose()
    } catch {
      fileSink.abortAndRemoveFile()
      throw error
    }

    return (copiedURL: destinationURL, originalFilename: originalFilename)
  }
}

private nonisolated final class ResourceDataFileSink: @unchecked Sendable {
  private let lock = NSLock()
  private let stagingURL: URL
  private let destinationURL: URL
  private let chunkWriteHandler: LivePhotoVideoExtractor.ChunkWriteHandler
  private var fileHandle: FileHandle?
  private var recordedError: (any Error)?
  private var isClosed = false
  private var isAborted = false
  private var hasPromoted = false
  private var hasRemovedStagingFile = false

  init(
    stagingURL: URL,
    destinationURL: URL,
    chunkWriteHandler: @escaping LivePhotoVideoExtractor.ChunkWriteHandler
  ) throws {
    self.stagingURL = stagingURL
    self.destinationURL = destinationURL
    self.chunkWriteHandler = chunkWriteHandler
    self.fileHandle = try FileHandle(forWritingTo: stagingURL)
  }

  func append(_ chunk: Data) -> (any Error)? {
    lock.lock()
    defer {
      lock.unlock()
    }

    if isAborted {
      return CancellationError()
    }

    if isClosed {
      return recordedError
    }

    if let recordedError {
      return recordedError
    }

    guard let activeHandle = fileHandle else {
      return VideoMergeError.unreadableVideo
    }

    do {
      try chunkWriteHandler(activeHandle, chunk)
      return nil
    } catch {
      recordedError = error
      fileHandle = nil
      isClosed = true
      try? activeHandle.close()
      removeStagingFileLocked()
      return error
    }
  }

  func closeWritableHandle() throws {
    lock.lock()
    defer {
      lock.unlock()
    }

    if isAborted {
      throw CancellationError()
    }

    if let recordedError {
      let activeHandle = fileHandle
      fileHandle = nil
      isClosed = true
      try? activeHandle?.close()
      removeStagingFileLocked()
      throw recordedError
    }

    let activeHandle = fileHandle
    fileHandle = nil
    isClosed = true
    do {
      try activeHandle?.close()
    } catch {
      recordedError = error
      removeStagingFileLocked()
      throw error
    }
  }

  func finishAndClose() throws {
    lock.lock()
    defer {
      lock.unlock()
    }

    if isAborted {
      removeStagingFileLocked()
      throw CancellationError()
    }

    if let recordedError {
      let activeHandle = fileHandle
      fileHandle = nil
      isClosed = true
      try? activeHandle?.close()
      removeStagingFileLocked()
      throw recordedError
    }

    if hasPromoted {
      return
    }

    let activeHandle = fileHandle
    fileHandle = nil
    isClosed = true
    do {
      try activeHandle?.close()
      try promoteStagingFileLocked()
      hasPromoted = true
      hasRemovedStagingFile = true
    } catch {
      recordedError = error
      removeStagingFileLocked()
      throw error
    }
  }

  func abortAndRemoveFile() {
    lock.lock()
    isAborted = true
    let activeHandle = fileHandle
    fileHandle = nil
    isClosed = true
    try? activeHandle?.close()
    removeStagingFileLocked()
    lock.unlock()
  }

  private func promoteStagingFileLocked() throws {
    if FileManager.default.fileExists(atPath: destinationURL.path) {
      _ = try FileManager.default.replaceItemAt(destinationURL, withItemAt: stagingURL)
    } else {
      do {
        try FileManager.default.moveItem(at: stagingURL, to: destinationURL)
      } catch let error as NSError
        where error.domain == NSCocoaErrorDomain && error.code == NSFileWriteFileExistsError
      {
        _ = try FileManager.default.replaceItemAt(destinationURL, withItemAt: stagingURL)
      }
    }
  }

  private func removeStagingFileLocked() {
    if hasRemovedStagingFile || hasPromoted {
      return
    }

    hasRemovedStagingFile = true
    try? FileManager.default.removeItem(at: stagingURL)
  }
}

/// Single-API helper for reading and sanitizing `PHAssetResource` filenames across iOS 15–27+.
public nonisolated final class PhotoAssetResourceCompatibility: Sendable {
  public static let shared = PhotoAssetResourceCompatibility()

  public init() {}

  public func filename(for resource: PHAssetResource) -> String? {
    let rawFilename: String?
    if #available(iOS 27, *) {
      rawFilename = resource.filename
    } else {
      rawFilename = resource.originalFilename
    }

    return Self.sanitizedFilename(rawFilename)
  }

  /// Strips leading directory components without calling `URL(fileURLWithPath:)` (which resolves
  /// `""`, `"."`, and `".."` against the process working directory) and rejects empty, dot-only,
  /// path-separator, or NUL-containing values.
  public static func sanitizedFilename(_ rawFilename: String?) -> String? {
    guard let rawFilename else {
      return nil
    }

    if rawFilename.contains("\0") {
      return nil
    }

    let trimmed = rawFilename.trimmingCharacters(in: .whitespacesAndNewlines)
    if trimmed.isEmpty {
      return nil
    }

    let component = (trimmed as NSString).lastPathComponent
      .trimmingCharacters(in: .whitespacesAndNewlines)
    if component.isEmpty
      || component == "/"
      || component == "."
      || component == ".."
      || component.contains("/")
      || component.contains("\\")
    {
      return nil
    }

    let nonDotCharacters = component.trimmingCharacters(in: CharacterSet(charactersIn: "."))
    if nonDotCharacters.isEmpty {
      return nil
    }

    return component
  }

  public static let maxStagedBaseNameUTF16Count = 64
  public static let maxStagedBaseNameUTF8Count = 120
  public static let maxStagedExtensionLength = 16

  private static let knownAudiovisualExtensions: Set<String> = [
    "3g2",
    "3gp",
    "avi",
    "flv",
    "h264",
    "hevc",
    "m2ts",
    "m2v",
    "m4p",
    "m4v",
    "mkv",
    "mov",
    "mp4",
    "mpeg",
    "mpg",
    "mts",
    "mxf",
    "ogv",
    "qt",
    "ts",
    "vob",
    "webm",
    "wmv",
  ]

  private static let knownStillImageSiblingExtensions: Set<String> = [
    "dng",
    "gif",
    "heic",
    "heif",
    "jpeg",
    "jpg",
    "png",
    "tif",
    "tiff",
    "webp",
  ]

  /// Returns `true` when `candidate` is a 1–16 character ASCII alphanumeric extension recognized
  /// as an audiovisual media container or stream, combining `UTType.types(tag:tagClass:conformingTo:)`
  /// with an explicit AVFoundation container allowlist so dual-registered tags like `"ts"` resolve
  /// as MPEG-2 Transport Stream rather than TypeScript.
  public static func isRecognizedAudiovisualExtension(_ candidate: String) -> Bool {
    if !isValidASCIIExtensionToken(candidate) {
      return false
    }

    let lowercased = candidate.lowercased()
    if knownAudiovisualExtensions.contains(lowercased) {
      return true
    }

    let matchingTypes = UTType.types(
      tag: lowercased,
      tagClass: .filenameExtension,
      conformingTo: .audiovisualContent
    )
    return matchingTypes.contains { contentType in
      if contentType.isDynamic {
        return false
      } else {
        return true
      }
    }
  }

  /// Returns `true` when `candidate` is a recognized audiovisual extension or a Live Photo
  /// still-image sibling extension (such as `"heic"` or `"jpg"`), used when normalizing
  /// `PHAssetResource` filename stems for PhotoKit asset matching.
  public static func isRecognizedMediaStemExtension(_ candidate: String) -> Bool {
    if isRecognizedAudiovisualExtension(candidate) {
      return true
    }

    if !isValidASCIIExtensionToken(candidate) {
      return false
    }

    let lowercased = candidate.lowercased()
    return knownStillImageSiblingExtensions.contains(lowercased)
  }

  /// Extracts a safe, length-bounded local base name and extension for staging files inside a flat
  /// directory without splitting Unicode extended grapheme clusters, preserving leading-dot
  /// extension-only audiovisual filenames (such as `".avi"` or `".ts"`) on `fallbackBaseName`,
  /// stripping leading dots from hidden stems, and appending `defaultExtension` when no recognized
  /// audiovisual container extension is present.
  public static func stagedFileComponents(
    for sanitizedFilename: String?,
    fallbackBaseName: String,
    defaultExtension: String = "mov"
  ) -> (baseName: String, fileExtension: String) {
    let safeFallbackBaseName = sanitizedFallbackBaseName(fallbackBaseName)
    let resolvedDefaultExtension = resolvedDefaultStagedExtension(defaultExtension)
    guard let sanitizedFilename else {
      return (baseName: safeFallbackBaseName, fileExtension: resolvedDefaultExtension)
    }

    let trimmedFilename = sanitizedFilename.trimmingCharacters(in: .whitespacesAndNewlines)
    let leadingDotStripped = String(
      trimmedFilename.drop { character in
        return character == "." || character.isWhitespace
      }
    ).trimmingCharacters(in: .whitespacesAndNewlines)
    if leadingDotStripped.isEmpty {
      return (baseName: safeFallbackBaseName, fileExtension: resolvedDefaultExtension)
    }

    if trimmedFilename.hasPrefix("."),
      !leadingDotStripped.contains("."),
      isRecognizedAudiovisualExtension(leadingDotStripped)
    {
      return (baseName: safeFallbackBaseName, fileExtension: leadingDotStripped)
    }

    let nsFilename = leadingDotStripped as NSString
    let rawExtension = nsFilename.pathExtension
      .trimmingCharacters(in: .whitespacesAndNewlines)
    let rawStem: String
    let fileExtension: String
    if isRecognizedAudiovisualExtension(rawExtension) {
      rawStem = nsFilename.deletingPathExtension
        .trimmingCharacters(in: .whitespacesAndNewlines)
      fileExtension = rawExtension
    } else {
      rawStem = leadingDotStripped
      fileExtension = resolvedDefaultExtension
    }

    let baseName = boundedStagedBaseName(
      rawStem,
      fallbackBaseName: safeFallbackBaseName
    )

    return (baseName: baseName, fileExtension: fileExtension)
  }

  private static func sanitizedFallbackBaseName(_ fallbackBaseName: String) -> String {
    let stripped = String(
      fallbackBaseName.drop { character in
        return character == "." || character.isWhitespace
      }
    ).trimmingCharacters(in: .whitespacesAndNewlines)
    if stripped.isEmpty || stripped == "/" {
      return "Video"
    }

    return stripped
  }

  private static func resolvedDefaultStagedExtension(_ defaultExtension: String) -> String {
    let trimmedDefault = String(
      defaultExtension
        .trimmingCharacters(in: .whitespacesAndNewlines)
        .drop { character in
          return character == "."
        }
    )
    if isRecognizedAudiovisualExtension(trimmedDefault) {
      return trimmedDefault
    }

    return "mov"
  }

  private static func isValidASCIIExtensionToken(_ candidate: String) -> Bool {
    if candidate.isEmpty {
      return false
    }

    if candidate.utf16.count > maxStagedExtensionLength
      || candidate.utf8.count > maxStagedExtensionLength
    {
      return false
    }

    for scalar in candidate.unicodeScalars {
      let value = scalar.value
      let isDigit = value >= 0x30 && value <= 0x39
      let isUppercaseASCII = value >= 0x41 && value <= 0x5A
      let isLowercaseASCII = value >= 0x61 && value <= 0x7A
      if !isDigit, !isUppercaseASCII, !isLowercaseASCII {
        return false
      }
    }

    return true
  }

  private static func boundedStagedBaseName(
    _ rawStem: String,
    fallbackBaseName: String
  ) -> String {
    let stemWithoutLeadingDots = String(
      rawStem.drop { character in
        return character == "." || character.isWhitespace
      }
    ).trimmingCharacters(in: .whitespacesAndNewlines)
    if stemWithoutLeadingDots.isEmpty || stemWithoutLeadingDots == "/" {
      return fallbackBaseName
    }

    var truncated = ""
    var utf16Count = 0
    var utf8Count = 0

    for character in stemWithoutLeadingDots {
      let characterUTF16Count = character.utf16.count
      let characterUTF8Count = character.utf8.count
      if utf16Count + characterUTF16Count > maxStagedBaseNameUTF16Count
        || utf8Count + characterUTF8Count > maxStagedBaseNameUTF8Count
      {
        break
      }

      truncated.append(character)
      utf16Count += characterUTF16Count
      utf8Count += characterUTF8Count
    }

    let trimmed = String(
      truncated.drop { character in
        return character == "." || character.isWhitespace
      }
    ).trimmingCharacters(in: .whitespacesAndNewlines)
    let nonDotCharacters = trimmed.trimmingCharacters(in: CharacterSet(charactersIn: "."))
    if trimmed.isEmpty || trimmed == "/" || nonDotCharacters.isEmpty {
      return fallbackBaseName
    }

    return trimmed
  }
}

// MARK: - Reverse Geocoding Compatibility

/// Resolves human-readable place names from `CLLocation` coordinates for optional video stamps.
public nonisolated protocol LocationPlaceResolving: Sendable {
  func resolvePlaceName(for location: CLLocation) async -> String?
}

/// Single-API reverse geocoder using `MKReverseGeocodingRequest` on iOS 26+ and `CLGeocoder` on
/// iOS 15–25 with a bounded `0.01°` coordinate-grid cache and timeout so offline merges never stall.
public nonisolated final class ReverseGeocoderCompatibility: LocationPlaceResolving {
  public static let shared = ReverseGeocoderCompatibility()

  private struct CoordinateGridKey: Hashable, Sendable {
    let latHundredths: Int
    let lonHundredths: Int
  }

  private static let maxCacheEntries = 128

  private let allowLiveLookupInTests: Bool
  private let timeoutSeconds: TimeInterval
  private let cache = LockedValue<[CoordinateGridKey: String]>([:])

  init(allowLiveLookupInTests: Bool = false, timeoutSeconds: TimeInterval = 2.5) {
    self.allowLiveLookupInTests = allowLiveLookupInTests
    self.timeoutSeconds = max(0.05, timeoutSeconds)
  }

  public func resolvePlaceName(for location: CLLocation) async -> String? {
    let coordinate = location.coordinate
    guard
      CLLocationCoordinate2DIsValid(coordinate),
      coordinate.latitude.isFinite,
      coordinate.longitude.isFinite
    else {
      return nil
    }

    let gridKey = CoordinateGridKey(
      latHundredths: Int((coordinate.latitude * 100.0).rounded()),
      lonHundredths: Int((coordinate.longitude * 100.0).rounded())
    )
    if let cached = cache.value[gridKey] {
      return cached
    }

    if AppSettings.isRunningInTests, !allowLiveLookupInTests {
      return nil
    }

    let timeoutMilliseconds = UInt64((timeoutSeconds * 1000.0).rounded())
    let resolved: String? = await withTaskGroup(of: String?.self) { group in
      group.addTask {
        return await Self.performLookup(for: location)
      }
      group.addTask {
        try? await TaskSleepCompatibility.shared.sleep(milliseconds: timeoutMilliseconds)
        return nil
      }

      let firstResult = await group.next() ?? nil
      group.cancelAll()
      return firstResult
    }

    guard let resolved, !resolved.isEmpty else {
      return nil
    }

    cache.withLock { storage in
      if storage.count >= Self.maxCacheEntries {
        storage.removeAll()
      }

      storage[gridKey] = resolved
    }
    return resolved
  }

  /// Formats `CLPlacemark` components into a concise city/region stamp label.
  static func formattedPlaceName(
    locality: String?,
    subLocality: String?,
    administrativeArea: String?,
    country: String?
  ) -> String? {
    let cleanLocality = trimmedNonEmpty(locality)
    let cleanSubLocality = trimmedNonEmpty(subLocality)
    let cleanAdmin = trimmedNonEmpty(administrativeArea)
    let cleanCountry = trimmedNonEmpty(country)

    if let cleanLocality, let cleanAdmin {
      if cleanLocality.caseInsensitiveCompare(cleanAdmin) == .orderedSame {
        return cleanLocality
      } else {
        return "\(cleanLocality), \(cleanAdmin)"
      }
    }

    if let cleanLocality {
      return cleanLocality
    }

    if let cleanSubLocality, let cleanAdmin {
      return "\(cleanSubLocality), \(cleanAdmin)"
    }

    if let cleanSubLocality {
      return cleanSubLocality
    }

    if let cleanAdmin {
      return cleanAdmin
    }

    return cleanCountry
  }

  private static func trimmedNonEmpty(_ value: String?) -> String? {
    guard let value else {
      return nil
    }

    let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
    if trimmed.isEmpty {
      return nil
    } else {
      return trimmed
    }
  }

  private static func performLookup(for location: CLLocation) async -> String? {
    if #available(iOS 26, *) {
      guard let request = MKReverseGeocodingRequest(location: location) else {
        return nil
      }

      guard let item = try? await request.mapItems.first else {
        return nil
      }

      if let cityWithContext = trimmedNonEmpty(item.addressRepresentations?.cityWithContext) {
        return cityWithContext
      }

      if let cityName = trimmedNonEmpty(item.addressRepresentations?.cityName) {
        return cityName
      }

      return trimmedNonEmpty(item.name)
    } else {
      let geocoder = CLGeocoder()
      guard let placemark = try? await geocoder.reverseGeocodeLocation(location).first else {
        return nil
      }

      return formattedPlaceName(
        locality: placemark.locality,
        subLocality: placemark.subLocality,
        administrativeArea: placemark.administrativeArea,
        country: placemark.country
      )
    }
  }
}

// MARK: - Internal Concurrency Helpers

/// Immutable sendable box for thread-safe legacy Apple SDK objects passed across concurrency boundaries.
nonisolated final class UncheckedSendableBox<Value>: @unchecked Sendable {
  let value: Value

  init(_ value: Value) {
    self.value = value
  }
}

/// Lock-protected mutable value container for safely transferring state across `@Sendable` callbacks.
nonisolated final class LockedValue<Value: Sendable>: @unchecked Sendable {
  private let lock = NSLock()
  private var storage: Value

  init(_ initialValue: Value) {
    self.storage = initialValue
  }

  var value: Value {
    get {
      lock.lock()
      defer { lock.unlock() }
      return storage
    }
    set {
      lock.lock()
      storage = newValue
      lock.unlock()
    }
  }

  func withLock<Result>(_ body: (inout Value) throws -> Result) rethrows -> Result {
    lock.lock()
    defer {
      lock.unlock()
    }

    return try body(&storage)
  }
}

nonisolated final class OnceContinuation<Value: Sendable>: @unchecked Sendable {
  private let lock = NSLock()
  private var continuation: CheckedContinuation<Value, Never>?

  init(_ continuation: CheckedContinuation<Value, Never>) {
    self.continuation = continuation
  }

  func resume(returning value: Value) {
    lock.lock()
    let pending = continuation
    continuation = nil
    lock.unlock()
    pending?.resume(returning: value)
  }
}

nonisolated final class OnceThrowingContinuation<Value: Sendable>: @unchecked Sendable {
  private let lock = NSLock()
  private var continuation: CheckedContinuation<Value, Error>?

  init(_ continuation: CheckedContinuation<Value, Error>) {
    self.continuation = continuation
  }

  func resume(returning value: Value) {
    lock.lock()
    let pending = continuation
    continuation = nil
    lock.unlock()
    pending?.resume(returning: value)
  }

  func resume(throwing error: Error) {
    lock.lock()
    let pending = continuation
    continuation = nil
    lock.unlock()
    pending?.resume(throwing: error)
  }
}

/// Lock-protected `Progress` cancellation handle that cancels immediately even when task
/// cancellation races ahead of `NSItemProvider` returning its `Progress` object.
nonisolated final class CancellableProgressBox: @unchecked Sendable {
  private let lock = NSLock()
  private var progress: Progress?
  private var isCancelled = false

  var hasCancelled: Bool {
    lock.lock()
    defer {
      lock.unlock()
    }

    return isCancelled
  }

  func bind(_ newProgress: Progress?) {
    var shouldCancelImmediately = false
    lock.lock()
    if isCancelled {
      shouldCancelImmediately = true
    } else {
      progress = newProgress
    }

    lock.unlock()

    if shouldCancelImmediately {
      newProgress?.cancel()
    }
  }

  func cancel() {
    let activeProgress: Progress?
    lock.lock()
    isCancelled = true
    activeProgress = progress
    progress = nil
    lock.unlock()

    activeProgress?.cancel()
  }
}

/// Lock-protected PhotoKit request-ID cancellation handle supporting both pre-bind and post-bind
/// cancellation without losing the request identifier.
nonisolated final class CancellableRequestIDBox<RequestID: Sendable>: @unchecked Sendable {
  private let lock = NSLock()
  private var requestID: RequestID?
  private var isCancelled = false
  private let cancelHandler: @Sendable (RequestID) -> Void

  init(cancelHandler: @escaping @Sendable (RequestID) -> Void) {
    self.cancelHandler = cancelHandler
  }

  var hasCancelled: Bool {
    lock.lock()
    defer {
      lock.unlock()
    }

    return isCancelled
  }

  func bind(_ newRequestID: RequestID) {
    var idToCancel: RequestID?
    lock.lock()
    if isCancelled {
      idToCancel = newRequestID
    } else {
      requestID = newRequestID
    }

    lock.unlock()

    if let idToCancel {
      cancelHandler(idToCancel)
    }
  }

  func cancel() {
    let idToCancel: RequestID?
    lock.lock()
    isCancelled = true
    idToCancel = requestID
    requestID = nil
    lock.unlock()

    if let idToCancel {
      cancelHandler(idToCancel)
    }
  }
}

// MARK: - Static Photo Vision Framing & Carrier Video Extraction

/// Detects a normalized focal anchor inside an upright still image to guide Ken Burns framing.
public nonisolated protocol PhotoSubjectAnalyzing: Sendable {
  func detectFocalAnchor(in uprightImage: CGImage) -> KenBurnsAnchor?
}

/// On-device Apple `Vision` analyzer prioritizing faces (`VNDetectFaceRectanglesRequest`),
/// falling back to attention-based saliency (`VNGenerateAttentionBasedSaliencyImageRequest`),
/// and returning `nil` when no confident subject region is found.
public nonisolated struct VisionPhotoSubjectAnalyzer: PhotoSubjectAnalyzing {
  public static let shared = VisionPhotoSubjectAnalyzer()

  public init() {}

  public func detectFocalAnchor(in uprightImage: CGImage) -> KenBurnsAnchor? {
    guard uprightImage.width >= 8, uprightImage.height >= 8 else {
      return nil
    }

    if let faceAnchor = detectFaceAnchor(in: uprightImage) {
      return faceAnchor
    }

    return detectAttentionSaliencyAnchor(in: uprightImage)
  }

  private func detectFaceAnchor(in uprightImage: CGImage) -> KenBurnsAnchor? {
    let request = VNDetectFaceRectanglesRequest()
    let handler = VNImageRequestHandler(cgImage: uprightImage, orientation: .up, options: [:])
    do {
      try handler.perform([request])
    } catch {
      return nil
    }

    guard let results = request.results, !results.isEmpty else {
      return nil
    }

    var weightedX: CGFloat = 0
    var weightedY: CGFloat = 0
    var totalWeight: CGFloat = 0

    for observation in results {
      let area = observation.boundingBox.width * observation.boundingBox.height
      guard observation.confidence >= 0.3, area > 0.001 else {
        continue
      }

      weightedX += observation.boundingBox.midX * area
      weightedY += (1.0 - observation.boundingBox.midY) * area
      totalWeight += area
    }

    guard totalWeight > 0 else {
      return nil
    }

    let clampedX = max(0.15, min(0.85, weightedX / totalWeight))
    let clampedY = max(0.15, min(0.85, weightedY / totalWeight))
    return KenBurnsAnchor(x: clampedX, y: clampedY)
  }

  private func detectAttentionSaliencyAnchor(in uprightImage: CGImage) -> KenBurnsAnchor? {
    let request = VNGenerateAttentionBasedSaliencyImageRequest()
    let handler = VNImageRequestHandler(cgImage: uprightImage, orientation: .up, options: [:])
    do {
      try handler.perform([request])
    } catch {
      return nil
    }

    guard
      let observation = request.results?.first,
      let salientObjects = observation.salientObjects,
      !salientObjects.isEmpty
    else {
      return nil
    }

    var weightedX: CGFloat = 0
    var weightedY: CGFloat = 0
    var totalWeight: CGFloat = 0

    for salientObject in salientObjects {
      let area = salientObject.boundingBox.width * salientObject.boundingBox.height
      guard salientObject.confidence >= 0.2, area > 0.001 else {
        continue
      }

      weightedX += salientObject.boundingBox.midX * area
      weightedY += (1.0 - salientObject.boundingBox.midY) * area
      totalWeight += area
    }

    guard totalWeight > 0 else {
      return nil
    }

    let clampedX = max(0.18, min(0.82, weightedX / totalWeight))
    let clampedY = max(0.18, min(0.82, weightedY / totalWeight))
    return KenBurnsAnchor(x: clampedX, y: clampedY)
  }
}

/// Extracted silent carrier `.mov`, metadata, thumbnail, and Vision focal anchor for a static photo.
public nonisolated struct StaticPhotoExtractedSource: Sendable {
  public let videoFileURL: URL
  public let originalFilename: String
  public let carrierSize: CGSize
  public let creationDate: Date?
  public let location: CLLocation?
  public let kenBurnsAnchor: KenBurnsAnchor
  public let thumbnail: UIImage?

  public init(
    videoFileURL: URL,
    originalFilename: String,
    carrierSize: CGSize,
    creationDate: Date?,
    location: CLLocation?,
    kenBurnsAnchor: KenBurnsAnchor,
    thumbnail: UIImage?
  ) {
    self.videoFileURL = videoFileURL
    self.originalFilename = originalFilename
    self.carrierSize = carrierSize
    self.creationDate = creationDate
    self.location = location
    self.kenBurnsAnchor = kenBurnsAnchor
    self.thumbnail = thumbnail
  }
}

/// Converts static photo `NSItemProvider` attachments into low-memory carrier video files.
public nonisolated protocol StaticPhotoVideoExtracting: Sendable {
  func isStaticPhotoProvider(_ provider: NSItemProvider) -> Bool
  func extractStaticPhoto(
    from provider: NSItemProvider,
    index: Int,
    destinationDirectory: URL
  ) async throws -> StaticPhotoExtractedSource?
  func extractStaticPhoto(
    fromImageFileURL imageFileURL: URL,
    originalFilename: String,
    index: Int,
    destinationDirectory: URL
  ) async throws -> StaticPhotoExtractedSource?
}

extension StaticPhotoVideoExtracting {
  public nonisolated func extractStaticPhoto(
    fromImageFileURL imageFileURL: URL,
    originalFilename: String,
    index: Int,
    destinationDirectory: URL
  ) async throws -> StaticPhotoExtractedSource? {
    return nil
  }
}

/// Default `StaticPhotoVideoExtracting` implementation using ImageIO downsampling, EXIF/GPS
/// parsing, Apple `Vision` subject framing, and a compact 4-frame silent H.264 `.mov` carrier so
/// peak heap memory remains well inside the Share Extension ceiling.
public nonisolated final class StaticPhotoVideoExtractor: StaticPhotoVideoExtracting {
  public static let shared = StaticPhotoVideoExtractor()

  public static let maxCarrierLongEdge: CGFloat = 1920
  public static let minCarrierShortEdge: CGFloat = 128
  public static let maxAnalysisLongEdge: Int = 512
  public static let maxThumbnailLongEdge: Int = 240

  private static let knownImageExtensions: Set<String> = [
    "dng",
    "gif",
    "heic",
    "heif",
    "jpeg",
    "jpg",
    "png",
    "tif",
    "tiff",
    "webp",
  ]

  private let subjectAnalyzer: any PhotoSubjectAnalyzing
  private let slideDurationSeconds: TimeInterval

  public init(
    subjectAnalyzer: any PhotoSubjectAnalyzing = VisionPhotoSubjectAnalyzer.shared,
    slideDurationSeconds: TimeInterval = ClipItem.defaultStaticPhotoDuration
  ) {
    self.subjectAnalyzer = subjectAnalyzer
    self.slideDurationSeconds = max(1.0, slideDurationSeconds)
  }

  public func isStaticPhotoProvider(_ provider: NSItemProvider) -> Bool {
    if provider.hasItemConformingToTypeIdentifier(UTType.movie.identifier) {
      return false
    }

    if provider.hasItemConformingToTypeIdentifier(UTType.video.identifier) {
      return false
    }

    if provider.hasItemConformingToTypeIdentifier(UTType.livePhoto.identifier) {
      return false
    }

    if provider.canLoadObject(ofClass: PHLivePhoto.self) {
      return false
    }

    if provider.hasItemConformingToTypeIdentifier(UTType.image.identifier) {
      return true
    } else {
      return false
    }
  }

  public func extractStaticPhoto(
    from provider: NSItemProvider,
    index: Int,
    destinationDirectory: URL
  ) async throws -> StaticPhotoExtractedSource? {
    try Task.checkCancellation()

    let tempSourceURL = destinationDirectory.appendingPathComponent(
      ".photo-src-\(UUID().uuidString)"
    )
    defer {
      try? FileManager.default.removeItem(at: tempSourceURL)
    }

    let originalFilename: String
    do {
      let copied = try await copyImageFileRepresentation(
        from: provider,
        to: tempSourceURL
      )
      originalFilename = copied
    } catch is CancellationError {
      throw CancellationError()
    } catch {
      let loadedData = try await loadImageDataRepresentation(from: provider)
      try Task.checkCancellation()
      try loadedData.write(to: tempSourceURL, options: .atomic)
      originalFilename = PhotoAssetResourceCompatibility.sanitizedFilename(provider.suggestedName) ?? ""
    }

    try Task.checkCancellation()

    return try await encodeCarrierVideo(
      fromImageFileURL: tempSourceURL,
      originalFilename: originalFilename,
      index: index,
      destinationDirectory: destinationDirectory
    )
  }

  public func extractStaticPhoto(
    fromImageFileURL imageFileURL: URL,
    originalFilename: String,
    index: Int,
    destinationDirectory: URL
  ) async throws -> StaticPhotoExtractedSource? {
    return try await encodeCarrierVideo(
      fromImageFileURL: imageFileURL,
      originalFilename: originalFilename,
      index: index,
      destinationDirectory: destinationDirectory
    )
  }

  private nonisolated struct PreparedStaticPhotoCarrier {
    let carrierSize: CGSize
    let pixelBuffer: CVPixelBuffer
    let creationDate: Date?
    let location: CLLocation?
    let kenBurnsAnchor: KenBurnsAnchor
    let thumbnail: UIImage?
  }

  func encodeCarrierVideo(
    fromImageFileURL imageFileURL: URL,
    originalFilename: String,
    index: Int,
    destinationDirectory: URL
  ) async throws -> StaticPhotoExtractedSource? {
    try Task.checkCancellation()

    guard
      let preparedCarrier = try prepareStaticPhotoCarrier(
        fromImageFileURL: imageFileURL
      )
    else {
      return nil
    }

    try Task.checkCancellation()

    let sanitizedName = PhotoAssetResourceCompatibility.sanitizedFilename(originalFilename)
    let stemForStaging = Self.strippingKnownImageExtension(from: sanitizedName)
    let stagedComponents = PhotoAssetResourceCompatibility.stagedFileComponents(
      for: stemForStaging,
      fallbackBaseName: "Photo",
      defaultExtension: "mov"
    )
    let destinationFilename = String(
      format: "%02d_%@.%@",
      index,
      stagedComponents.baseName,
      stagedComponents.fileExtension
    )
    let destinationURL = destinationDirectory.appendingPathComponent(destinationFilename)
    let stagingURL = destinationDirectory.appendingPathComponent(
      ".photo-carrier-tmp-\(UUID().uuidString).mov"
    )
    try? FileManager.default.removeItem(at: stagingURL)

    do {
      try await Self.writeSilentCarrierVideo(
        pixelBuffer: preparedCarrier.pixelBuffer,
        size: preparedCarrier.carrierSize,
        durationSeconds: slideDurationSeconds,
        to: stagingURL
      )
      try Task.checkCancellation()

      if FileManager.default.fileExists(atPath: destinationURL.path) {
        _ = try FileManager.default.replaceItemAt(destinationURL, withItemAt: stagingURL)
      } else {
        try FileManager.default.moveItem(at: stagingURL, to: destinationURL)
      }
    } catch {
      try? FileManager.default.removeItem(at: stagingURL)
      try? FileManager.default.removeItem(at: destinationURL)
      throw error
    }

    return StaticPhotoExtractedSource(
      videoFileURL: destinationURL,
      originalFilename: originalFilename,
      carrierSize: preparedCarrier.carrierSize,
      creationDate: preparedCarrier.creationDate,
      location: preparedCarrier.location,
      kenBurnsAnchor: preparedCarrier.kenBurnsAnchor,
      thumbnail: preparedCarrier.thumbnail
    )
  }

  private func prepareStaticPhotoCarrier(
    fromImageFileURL imageFileURL: URL
  ) throws -> PreparedStaticPhotoCarrier? {
    let sourceOptions: [CFString: Any] = [
      kCGImageSourceShouldCache: false,
    ]
    guard
      let imageSource = CGImageSourceCreateWithURL(
        imageFileURL as CFURL,
        sourceOptions as CFDictionary
      ),
      CGImageSourceGetCount(imageSource) >= 1
    else {
      return nil
    }

    let properties =
      (CGImageSourceCopyPropertiesAtIndex(imageSource, 0, nil) as? [CFString: Any]) ?? [:]
    let creationDate = Self.parseEXIFCreationDate(from: properties)
    let location = Self.parseEXIFLocation(from: properties)

    var preparedCarrier: PreparedStaticPhotoCarrier?
    var preparationError: (any Error)?

    autoreleasepool {
      guard
        let carrierImage = Self.makeUprightThumbnail(
          from: imageSource,
          maxPixelSize: Int(Self.maxCarrierLongEdge)
        ),
        carrierImage.width >= 1,
        carrierImage.height >= 1
      else {
        return
      }

      var uiThumbnail: UIImage?
      if let thumbCG = Self.downscaleUprightImage(
        carrierImage,
        maxPixelSize: Self.maxThumbnailLongEdge,
        fallbackImageSource: imageSource
      ) {
        uiThumbnail = UIImage(cgImage: thumbCG)
      }

      var focalAnchor: KenBurnsAnchor = .center
      autoreleasepool {
        if let analysisCG = Self.downscaleUprightImage(
          carrierImage,
          maxPixelSize: Self.maxAnalysisLongEdge,
          fallbackImageSource: imageSource
        ) {
          focalAnchor = subjectAnalyzer.detectFocalAnchor(in: analysisCG) ?? .center
        }
      }

      if Task.isCancelled {
        preparationError = CancellationError()
        return
      }

      let carrierSize = Self.evenCarrierSize(
        forWidth: carrierImage.width,
        height: carrierImage.height
      )
      do {
        let pixelBuffer = try Self.makePixelBuffer(from: carrierImage, targetSize: carrierSize)
        preparedCarrier = PreparedStaticPhotoCarrier(
          carrierSize: carrierSize,
          pixelBuffer: pixelBuffer,
          creationDate: creationDate,
          location: location,
          kenBurnsAnchor: focalAnchor,
          thumbnail: uiThumbnail
        )
      } catch {
        preparationError = error
      }
    }

    if let preparationError {
      throw preparationError
    }

    return preparedCarrier
  }

  static func evenCarrierSize(forWidth width: Int, height: Int) -> CGSize {
    let rawWidth = max(1.0, CGFloat(width))
    let rawHeight = max(1.0, CGFloat(height))
    let longEdge = max(rawWidth, rawHeight)
    let shortEdge = min(rawWidth, rawHeight)

    var scale: CGFloat = 1.0
    if longEdge > maxCarrierLongEdge {
      scale = maxCarrierLongEdge / longEdge
    } else if shortEdge < minCarrierShortEdge {
      let upscale = minCarrierShortEdge / shortEdge
      let maxAllowedUpscale = maxCarrierLongEdge / longEdge
      scale = min(upscale, maxAllowedUpscale)
    }

    let scaledWidth = max(64, Int((rawWidth * scale).rounded()) & ~1)
    let scaledHeight = max(64, Int((rawHeight * scale).rounded()) & ~1)
    return CGSize(width: scaledWidth, height: scaledHeight)
  }

  static func parseEXIFCreationDate(from properties: [CFString: Any]) -> Date? {
    let exifDict = properties[kCGImagePropertyExifDictionary] as? [CFString: Any]
    let tiffDict = properties[kCGImagePropertyTIFFDictionary] as? [CFString: Any]

    let rawDateString: String?
    let rawOffsetString: String?
    if let original = exifDict?[kCGImagePropertyExifDateTimeOriginal] as? String,
      !original.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    {
      rawDateString = original.trimmingCharacters(in: .whitespacesAndNewlines)
      rawOffsetString = exifDict?[kCGImagePropertyExifOffsetTimeOriginal] as? String
    } else if let digitized = exifDict?[kCGImagePropertyExifDateTimeDigitized] as? String,
      !digitized.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    {
      rawDateString = digitized.trimmingCharacters(in: .whitespacesAndNewlines)
      rawOffsetString = exifDict?[kCGImagePropertyExifOffsetTimeDigitized] as? String
    } else if let tiffDate = tiffDict?[kCGImagePropertyTIFFDateTime] as? String,
      !tiffDate.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    {
      rawDateString = tiffDate.trimmingCharacters(in: .whitespacesAndNewlines)
      rawOffsetString = nil
    } else {
      rawDateString = nil
      rawOffsetString = nil
    }

    guard let rawDateString else {
      return nil
    }

    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.calendar = Calendar(identifier: .gregorian)
    if let offset = rawOffsetString?.trimmingCharacters(in: .whitespacesAndNewlines),
      !offset.isEmpty,
      let parsedZone = parseEXIFTimeZone(offset)
    {
      formatter.timeZone = parsedZone
    } else {
      formatter.timeZone = .current
    }

    formatter.dateFormat = "yyyy:MM:dd HH:mm:ss"
    return formatter.date(from: rawDateString)
  }

  static func parseEXIFLocation(from properties: [CFString: Any]) -> CLLocation? {
    guard
      let gpsDict = properties[kCGImagePropertyGPSDictionary] as? [CFString: Any],
      let rawLat = numericValue(gpsDict[kCGImagePropertyGPSLatitude]),
      let rawLon = numericValue(gpsDict[kCGImagePropertyGPSLongitude]),
      rawLat.isFinite,
      rawLon.isFinite
    else {
      return nil
    }

    var latitude = abs(rawLat)
    if let latRef = gpsDict[kCGImagePropertyGPSLatitudeRef] as? String,
      latRef.uppercased().hasPrefix("S")
    {
      latitude = -latitude
    }

    var longitude = abs(rawLon)
    if let lonRef = gpsDict[kCGImagePropertyGPSLongitudeRef] as? String,
      lonRef.uppercased().hasPrefix("W")
    {
      longitude = -longitude
    }

    guard abs(latitude) <= 90.0, abs(longitude) <= 180.0 else {
      return nil
    }

    let coordinate = CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    guard CLLocationCoordinate2DIsValid(coordinate) else {
      return nil
    }

    if let rawAltitude = numericValue(gpsDict[kCGImagePropertyGPSAltitude]), rawAltitude.isFinite {
      var altitude = abs(rawAltitude)
      if let altRef = numericValue(gpsDict[kCGImagePropertyGPSAltitudeRef]), Int(altRef) == 1 {
        altitude = -altitude
      }

      return CLLocation(
        coordinate: coordinate,
        altitude: altitude,
        horizontalAccuracy: kCLLocationAccuracyBest,
        verticalAccuracy: kCLLocationAccuracyBest,
        timestamp: Date()
      )
    }

    return CLLocation(latitude: latitude, longitude: longitude)
  }

  private static func parseEXIFTimeZone(_ rawOffset: String) -> TimeZone? {
    if rawOffset.uppercased() == "Z" {
      return TimeZone(secondsFromGMT: 0)
    }

    let cleaned = rawOffset.replacingOccurrences(of: ":", with: "")
    guard cleaned.count == 5 else {
      return nil
    }

    let sign: Int
    if cleaned.hasPrefix("-") {
      sign = -1
    } else if cleaned.hasPrefix("+") {
      sign = 1
    } else {
      return nil
    }

    let digits = cleaned.dropFirst()
    guard
      let hours = Int(digits.prefix(2)),
      let minutes = Int(digits.suffix(2)),
      hours <= 18,
      minutes < 60
    else {
      return nil
    }

    return TimeZone(secondsFromGMT: sign * ((hours * 3600) + (minutes * 60)))
  }

  private static func numericValue(_ rawValue: Any?) -> Double? {
    if let number = rawValue as? NSNumber {
      return number.doubleValue
    }

    if let string = rawValue as? String {
      return Double(string.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    return nil
  }

  private static func strippingKnownImageExtension(from sanitizedFilename: String?) -> String? {
    guard let sanitizedFilename else {
      return nil
    }

    let nsName = sanitizedFilename as NSString
    let ext = nsName.pathExtension.lowercased()
    if !ext.isEmpty, knownImageExtensions.contains(ext) {
      let stripped = nsName.deletingPathExtension.trimmingCharacters(in: .whitespacesAndNewlines)
      if stripped.isEmpty {
        return nil
      } else {
        return stripped
      }
    }

    return sanitizedFilename
  }

  static func downscaleUprightImage(
    _ sourceImage: CGImage,
    maxPixelSize: Int,
    fallbackImageSource: CGImageSource? = nil
  ) -> CGImage? {
    let sourceWidth = sourceImage.width
    let sourceHeight = sourceImage.height
    guard sourceWidth >= 1, sourceHeight >= 1 else {
      return nil
    }

    let effectiveMaxPixelSize = max(16, maxPixelSize)
    if sourceWidth <= effectiveMaxPixelSize, sourceHeight <= effectiveMaxPixelSize {
      return sourceImage
    }

    let longEdge = CGFloat(max(sourceWidth, sourceHeight))
    let scale = CGFloat(effectiveMaxPixelSize) / longEdge
    let targetWidth = min(
      effectiveMaxPixelSize,
      max(1, Int((CGFloat(sourceWidth) * scale).rounded()))
    )
    let targetHeight = min(
      effectiveMaxPixelSize,
      max(1, Int((CGFloat(sourceHeight) * scale).rounded()))
    )

    let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
    let bitmapInfo =
      CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
    guard
      let context = CGContext(
        data: nil,
        width: targetWidth,
        height: targetHeight,
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: colorSpace,
        bitmapInfo: bitmapInfo
      )
    else {
      if let fallbackImageSource {
        return makeUprightThumbnail(from: fallbackImageSource, maxPixelSize: effectiveMaxPixelSize)
      }

      return nil
    }

    context.interpolationQuality = .high
    context.draw(
      sourceImage,
      in: CGRect(x: 0, y: 0, width: targetWidth, height: targetHeight)
    )
    if let downscaledImage = context.makeImage() {
      return downscaledImage
    }

    if let fallbackImageSource {
      return makeUprightThumbnail(from: fallbackImageSource, maxPixelSize: effectiveMaxPixelSize)
    }

    return nil
  }

  private static func makeUprightThumbnail(
    from imageSource: CGImageSource,
    maxPixelSize: Int
  ) -> CGImage? {
    let options: [CFString: Any] = [
      kCGImageSourceCreateThumbnailFromImageAlways: true,
      kCGImageSourceCreateThumbnailWithTransform: true,
      kCGImageSourceShouldCacheImmediately: true,
      kCGImageSourceThumbnailMaxPixelSize: max(16, maxPixelSize),
    ]
    return CGImageSourceCreateThumbnailAtIndex(imageSource, 0, options as CFDictionary)
  }

  private static func makePixelBuffer(
    from image: CGImage,
    targetSize: CGSize
  ) throws -> CVPixelBuffer {
    let width = Int(targetSize.width)
    let height = Int(targetSize.height)
    var bufferOut: CVPixelBuffer?
    let attrs: [String: Any] = [
      kCVPixelBufferCGImageCompatibilityKey as String: true,
      kCVPixelBufferCGBitmapContextCompatibilityKey as String: true,
      kCVPixelBufferIOSurfacePropertiesKey as String: [:] as [String: Any],
    ]
    let status = CVPixelBufferCreate(
      kCFAllocatorDefault,
      width,
      height,
      kCVPixelFormatType_32BGRA,
      attrs as CFDictionary,
      &bufferOut
    )
    guard status == kCVReturnSuccess, let pixelBuffer = bufferOut else {
      throw VideoMergeError.unreadableVideo
    }

    CVPixelBufferLockBaseAddress(pixelBuffer, [])
    defer {
      CVPixelBufferUnlockBaseAddress(pixelBuffer, [])
    }

    guard let baseAddress = CVPixelBufferGetBaseAddress(pixelBuffer) else {
      throw VideoMergeError.unreadableVideo
    }

    let bytesPerRow = CVPixelBufferGetBytesPerRow(pixelBuffer)
    let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
    let bitmapInfo =
      CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
    guard
      let context = CGContext(
        data: baseAddress,
        width: width,
        height: height,
        bitsPerComponent: 8,
        bytesPerRow: bytesPerRow,
        space: colorSpace,
        bitmapInfo: bitmapInfo
      )
    else {
      throw VideoMergeError.unreadableVideo
    }

    let fullRect = CGRect(x: 0, y: 0, width: width, height: height)
    context.setFillColor(red: 0, green: 0, blue: 0, alpha: 1)
    context.fill(fullRect)
    context.interpolationQuality = .high
    context.draw(image, in: fullRect)
    return pixelBuffer
  }

  private static func writeSilentCarrierVideo(
    pixelBuffer: CVPixelBuffer,
    size: CGSize,
    durationSeconds: TimeInterval,
    to outputURL: URL
  ) async throws {
    let width = Int(size.width)
    let height = Int(size.height)
    let writer = try AVAssetWriter(outputURL: outputURL, fileType: .mov)
    let averageBitRate = max(4_000_000, width * height * 4)
    let videoSettings: [String: Any] = [
      AVVideoCodecKey: AVVideoCodecType.h264,
      AVVideoWidthKey: width,
      AVVideoHeightKey: height,
      AVVideoCompressionPropertiesKey: [
        AVVideoAllowFrameReorderingKey: false,
        AVVideoAverageBitRateKey: averageBitRate,
      ],
    ]
    let videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
    videoInput.expectsMediaDataInRealTime = false

    let sourceAttrs: [String: Any] = [
      kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_32BGRA),
      kCVPixelBufferWidthKey as String: width,
      kCVPixelBufferHeightKey as String: height,
      kCVPixelBufferIOSurfacePropertiesKey as String: [:] as [String: Any],
    ]
    let adaptor = AVAssetWriterInputPixelBufferAdaptor(
      assetWriterInput: videoInput,
      sourcePixelBufferAttributes: sourceAttrs
    )
    guard writer.canAdd(videoInput) else {
      throw VideoMergeError.compositionFailed("Unable to configure static photo encoder.")
    }

    writer.add(videoInput)
    guard writer.startWriting() else {
      throw writer.error ?? VideoMergeError.compositionFailed("Unable to encode static photo.")
    }

    writer.startSession(atSourceTime: .zero)
    let totalFrames = max(2, Int(durationSeconds.rounded()))
    let coordinator = StaticPhotoCarrierWriterCoordinator(
      writer: writer,
      videoInput: videoInput,
      adaptor: adaptor,
      pixelBuffer: pixelBuffer,
      totalFrames: totalFrames,
      durationSeconds: durationSeconds
    )

    try await withTaskCancellationHandler {
      try await withCheckedThrowingContinuation {
        (continuation: CheckedContinuation<Void, any Error>) in
        coordinator.start(with: continuation)
      }
    } onCancel: {
      coordinator.cancel()
    }
  }

  private func copyImageFileRepresentation(
    from provider: NSItemProvider,
    to destinationURL: URL
  ) async throws -> String {
    try Task.checkCancellation()
    let progressBox = CancellableProgressBox()
    let continuationBox = LockedValue<OnceThrowingContinuation<String>?>(nil)

    return try await withTaskCancellationHandler {
      try await withCheckedThrowingContinuation { continuation in
        let once = OnceThrowingContinuation(continuation)
        continuationBox.value = once
        if progressBox.hasCancelled || Task.isCancelled {
          once.resume(throwing: CancellationError())
          return
        }

        let fallbackSuggestedName = PhotoAssetResourceCompatibility.sanitizedFilename(
          provider.suggestedName
        )
        let progress = provider.loadFileRepresentation(
          forTypeIdentifier: UTType.image.identifier
        ) { sourceURL, error in
          if progressBox.hasCancelled {
            once.resume(throwing: CancellationError())
            return
          }

          if let error {
            let nsError = error as NSError
            if nsError.domain == NSCocoaErrorDomain, nsError.code == NSUserCancelledError {
              once.resume(throwing: CancellationError())
            } else {
              once.resume(throwing: error)
            }

            return
          }

          guard let sourceURL else {
            once.resume(throwing: VideoMergeError.unreadableVideo)
            return
          }

          do {
            if FileManager.default.fileExists(atPath: destinationURL.path) {
              try FileManager.default.removeItem(at: destinationURL)
            }

            try FileManager.default.copyItem(at: sourceURL, to: destinationURL)
            if progressBox.hasCancelled {
              try? FileManager.default.removeItem(at: destinationURL)
              once.resume(throwing: CancellationError())
              return
            }

            let sanitized =
              PhotoAssetResourceCompatibility.sanitizedFilename(sourceURL.lastPathComponent)
              ?? fallbackSuggestedName
              ?? ""
            once.resume(returning: sanitized)
          } catch {
            once.resume(throwing: error)
          }
        }
        progressBox.bind(progress)
      }
    } onCancel: {
      progressBox.cancel()
      continuationBox.value?.resume(throwing: CancellationError())
    }
  }

  private func loadImageDataRepresentation(from provider: NSItemProvider) async throws -> Data {
    try Task.checkCancellation()
    let progressBox = CancellableProgressBox()
    let continuationBox = LockedValue<OnceThrowingContinuation<Data>?>(nil)

    return try await withTaskCancellationHandler {
      try await withCheckedThrowingContinuation { continuation in
        let once = OnceThrowingContinuation(continuation)
        continuationBox.value = once
        if progressBox.hasCancelled || Task.isCancelled {
          once.resume(throwing: CancellationError())
          return
        }

        let progress = provider.loadDataRepresentation(
          forTypeIdentifier: UTType.image.identifier
        ) { data, error in
          if progressBox.hasCancelled {
            once.resume(throwing: CancellationError())
            return
          }

          if let error {
            let nsError = error as NSError
            if nsError.domain == NSCocoaErrorDomain, nsError.code == NSUserCancelledError {
              once.resume(throwing: CancellationError())
            } else {
              once.resume(throwing: error)
            }

            return
          }

          guard let data, !data.isEmpty else {
            once.resume(throwing: VideoMergeError.unreadableVideo)
            return
          }

          once.resume(returning: data)
        }
        progressBox.bind(progress)
      }
    } onCancel: {
      progressBox.cancel()
      continuationBox.value?.resume(throwing: CancellationError())
    }
  }
}

/// Serial-queue coordinator writing a compact 1 fps silent carrier `.mov` for a static photo slide.
private nonisolated final class StaticPhotoCarrierWriterCoordinator: @unchecked Sendable {
  private let writer: AVAssetWriter
  private let videoInput: AVAssetWriterInput
  private let adaptor: AVAssetWriterInputPixelBufferAdaptor
  private let pixelBuffer: CVPixelBuffer
  private let totalFrames: Int
  private let durationSeconds: TimeInterval
  private let queue = DispatchQueue(label: "com.sareshwala.faraaz.montage.photo-carrier-writer")
  private let lock = NSLock()

  private var continuation: CheckedContinuation<Void, any Error>?
  private var hasFinished = false
  private var isCancelled = false
  private var frameIndex = 0
  private var pollTimer: DispatchSourceTimer?

  init(
    writer: AVAssetWriter,
    videoInput: AVAssetWriterInput,
    adaptor: AVAssetWriterInputPixelBufferAdaptor,
    pixelBuffer: CVPixelBuffer,
    totalFrames: Int,
    durationSeconds: TimeInterval
  ) {
    self.writer = writer
    self.videoInput = videoInput
    self.adaptor = adaptor
    self.pixelBuffer = pixelBuffer
    self.totalFrames = totalFrames
    self.durationSeconds = durationSeconds
  }

  func start(with continuation: CheckedContinuation<Void, any Error>) {
    let shouldCancel = lock.withLock { () -> Bool in
      self.continuation = continuation
      return isCancelled
    }
    if shouldCancel {
      finish(with: .failure(CancellationError()))
      return
    }

    videoInput.requestMediaDataWhenReady(on: queue) { [weak self] in
      self?.pumpFramesOnQueue()
    }

    let timer = DispatchSource.makeTimerSource(queue: queue)
    timer.schedule(deadline: .now() + .milliseconds(15), repeating: .milliseconds(15))
    timer.setEventHandler { [weak self] in
      self?.pumpFramesOnQueue()
    }
    lock.withLock {
      pollTimer = timer
    }
    timer.resume()
  }

  func cancel() {
    let wasFinished = lock.withLock { () -> Bool in
      isCancelled = true
      return hasFinished
    }
    if wasFinished {
      return
    }

    queue.async { [weak self] in
      guard let self else {
        return
      }

      self.writer.cancelWriting()
      self.finish(with: .failure(CancellationError()))
    }
  }

  private func pumpFramesOnQueue() {
    let alreadyDone = lock.withLock {
      return hasFinished
    }
    if alreadyDone {
      return
    }

    let cancelled = lock.withLock {
      return isCancelled
    }
    if cancelled {
      writer.cancelWriting()
      finish(with: .failure(CancellationError()))
      return
    }

    while videoInput.isReadyForMoreMediaData && frameIndex < totalFrames {
      let pts = CMTime(value: CMTimeValue(frameIndex), timescale: 1)
      if !adaptor.append(pixelBuffer, withPresentationTime: pts) {
        let error = writer.error ?? VideoMergeError.compositionFailed("Failed to append photo frame.")
        writer.cancelWriting()
        finish(with: .failure(error))
        return
      }

      frameIndex += 1
    }

    if frameIndex >= totalFrames {
      stopTimerLocked()
      videoInput.markAsFinished()
      let endTime = CMTime(
        seconds: durationSeconds,
        preferredTimescale: MergeConfiguration.compositionTimescale
      )
      writer.endSession(atSourceTime: endTime)
      writer.finishWriting { [weak self] in
        guard let self else {
          return
        }

        if self.writer.status == .completed {
          self.finish(with: .success(()))
        } else {
          let error =
            self.writer.error ?? VideoMergeError.compositionFailed("Failed to finalize photo carrier.")
          self.finish(with: .failure(error))
        }
      }
    }
  }

  private func stopTimerLocked() {
    let timer = lock.withLock { () -> DispatchSourceTimer? in
      let active = pollTimer
      pollTimer = nil
      return active
    }
    timer?.cancel()
  }

  private func finish(with result: Result<Void, any Error>) {
    stopTimerLocked()
    let pending = lock.withLock { () -> CheckedContinuation<Void, any Error>? in
      if hasFinished {
        return nil
      }

      hasFinished = true
      let stored = continuation
      continuation = nil
      return stored
    }
    pending?.resume(with: result)
  }
}
