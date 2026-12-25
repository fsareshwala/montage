import AVFoundation
import CoreAudioTypes
import CoreGraphics
import CoreMedia
import CoreVideo
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Generates real synthetic QuickTime `.mov` video fixtures on disk using `AVAssetWriter`
/// so video merging, transitions, orientation normalization, auto-trim, and Share Extension
/// loading can be verified end-to-end without external binary assets.
enum TestVideoFixtureFactory {
  private static let defaultAudioSampleRate: Double = 44_100
  private static let audioChunkSize = 4_410  // 0.1s chunks at 44.1 kHz
  private static let readinessPollMilliseconds = 15
  private static let readinessPollLeewayMilliseconds = 5
  private static let writeWatchdogSeconds: TimeInterval = 20.0
  private static let cancelGraceSeconds: TimeInterval = 2.0
  private static let maxTimeoutRetries = 1

  struct RGBAColor: Sendable {
    let r: UInt8
    let g: UInt8
    let b: UInt8
    let a: UInt8

    static let red = RGBAColor(r: 220, g: 50, b: 50, a: 255)
    static let blue = RGBAColor(r: 50, g: 100, b: 230, a: 255)
    static let green = RGBAColor(r: 45, g: 190, b: 90, a: 255)
  }

  enum FixtureError: Error {
    case pixelBufferCreationFailed
    case writerFailed(String)
    case writerTimedOut(String)
    case audioFormatFailed
  }

  /// Creates an isolated temporary directory scoped under `suiteName` for test artifacts.
  static func makeTempDirectory(named suiteName: String) throws -> URL {
    let dir = FileManager.default.temporaryDirectory
      .appendingPathComponent(suiteName, isDirectory: true)
      .appendingPathComponent(UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
  }

  @concurrent
  static func makeVideo(
    in directory: URL,
    filename: String = "\(UUID().uuidString).mov",
    size: CGSize = CGSize(width: 160, height: 90),
    duration: TimeInterval = 2.0,
    fps: Int32 = 15,
    color: RGBAColor = .blue,
    transform: CGAffineTransform = .identity,
    includeAudio: Bool = false,
    audioDuration: TimeInterval? = nil,
    audioStartOffsetSamples: Int = 0,
    audioSineAmplitude: Double = 0.0,
    isHDRHLG: Bool = false,
    creationDate: Date? = nil,
    locationISO6709: String? = nil
  ) async throws -> URL {
    let totalFrames = max(1, Int((duration * Double(fps)).rounded()))
    let effectiveAudioDuration = audioDuration ?? duration
    let totalAudioSamples: Int
    if includeAudio {
      totalAudioSamples = max(0, Int((effectiveAudioDuration * defaultAudioSampleRate).rounded()))
    } else {
      totalAudioSamples = 0
    }

    return try await writeVideoFileWithRetry(
      in: directory,
      filename: filename,
      size: size,
      totalFrames: totalFrames,
      frameStep: 1,
      videoTimescale: fps,
      assignExplicitMediaTimeScale: false,
      color: color,
      transform: transform,
      includeAudio: includeAudio,
      audioSampleRate: defaultAudioSampleRate,
      totalAudioSamples: totalAudioSamples,
      audioStartOffsetSamples: max(0, audioStartOffsetSamples),
      audioSineAmplitude: audioSineAmplitude,
      isHDRHLG: isHDRHLG,
      creationDate: creationDate,
      locationISO6709: locationISO6709
    )
  }

  /// Generates a QuickTime `.mov` fixture with explicit video timescale, per-frame step ticks,
  /// and exact audio sample count for testing sub-tick NTSC quantization boundaries.
  @concurrent
  static func makeCustomTimescaleVideo(
    in directory: URL,
    filename: String,
    size: CGSize = CGSize(width: 160, height: 90),
    frameCount: Int,
    frameStep: CMTimeValue,
    videoTimescale: CMTimeScale,
    color: RGBAColor = .blue,
    transform: CGAffineTransform = .identity,
    audioSampleRate: Int,
    audioSampleCount: Int
  ) async throws -> URL {
    let includeAudio = audioSampleCount > 0
    return try await writeVideoFileWithRetry(
      in: directory,
      filename: filename,
      size: size,
      totalFrames: max(1, frameCount),
      frameStep: max(1, frameStep),
      videoTimescale: max(1, videoTimescale),
      assignExplicitMediaTimeScale: true,
      color: color,
      transform: transform,
      includeAudio: includeAudio,
      audioSampleRate: Double(max(8_000, audioSampleRate)),
      totalAudioSamples: max(0, audioSampleCount),
      audioStartOffsetSamples: 0,
      audioSineAmplitude: 0.0,
      isHDRHLG: false,
      creationDate: nil,
      locationISO6709: nil
    )
  }

  @concurrent
  private static func writeVideoFileWithRetry(
    in directory: URL,
    filename: String,
    size: CGSize,
    totalFrames: Int,
    frameStep: CMTimeValue,
    videoTimescale: CMTimeScale,
    assignExplicitMediaTimeScale: Bool,
    color: RGBAColor,
    transform: CGAffineTransform,
    includeAudio: Bool,
    audioSampleRate: Double,
    totalAudioSamples: Int,
    audioStartOffsetSamples: Int,
    audioSineAmplitude: Double,
    isHDRHLG: Bool,
    creationDate: Date?,
    locationISO6709: String?
  ) async throws -> URL {
    let totalAttempts = maxTimeoutRetries + 1
    for attemptIndex in 0..<totalAttempts {
      try Task.checkCancellation()
      do {
        return try await writeVideoFile(
          in: directory,
          filename: filename,
          size: size,
          totalFrames: totalFrames,
          frameStep: frameStep,
          videoTimescale: videoTimescale,
          assignExplicitMediaTimeScale: assignExplicitMediaTimeScale,
          color: color,
          transform: transform,
          includeAudio: includeAudio,
          audioSampleRate: audioSampleRate,
          totalAudioSamples: totalAudioSamples,
          audioStartOffsetSamples: audioStartOffsetSamples,
          audioSineAmplitude: audioSineAmplitude,
          isHDRHLG: isHDRHLG,
          creationDate: creationDate,
          locationISO6709: locationISO6709
        )
      } catch FixtureError.writerTimedOut(let reason) {
        try Task.checkCancellation()
        if attemptIndex < totalAttempts - 1 {
          try await Task.sleep(for: .milliseconds(50))
          continue
        }

        throw FixtureError.writerTimedOut(reason)
      }
    }

    throw FixtureError.writerFailed("Exhausted fixture write attempts")
  }

  @concurrent
  private static func writeVideoFile(
    in directory: URL,
    filename: String,
    size: CGSize,
    totalFrames: Int,
    frameStep: CMTimeValue,
    videoTimescale: CMTimeScale,
    assignExplicitMediaTimeScale: Bool,
    color: RGBAColor,
    transform: CGAffineTransform,
    includeAudio: Bool,
    audioSampleRate: Double,
    totalAudioSamples: Int,
    audioStartOffsetSamples: Int,
    audioSineAmplitude: Double,
    isHDRHLG: Bool,
    creationDate: Date?,
    locationISO6709: String?
  ) async throws -> URL {
    try Task.checkCancellation()
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let outputURL = directory.appendingPathComponent(filename)
    try? FileManager.default.removeItem(at: outputURL)

    let stagingURL = directory.appendingPathComponent(
      ".fixture-tmp-\(UUID().uuidString).mov"
    )
    try? FileManager.default.removeItem(at: stagingURL)

    let writer = try AVAssetWriter(outputURL: stagingURL, fileType: .mov)

    var metadataItems: [AVMetadataItem] = []
    if let creationDate {
      let dateItem = AVMutableMetadataItem()
      dateItem.identifier = .commonIdentifierCreationDate
      dateItem.value = ISO8601DateFormatter().string(from: creationDate) as NSString
      metadataItems.append(dateItem)
    }

    if let locationISO6709 {
      let locItem = AVMutableMetadataItem()
      locItem.identifier = .commonIdentifierLocation
      locItem.value = locationISO6709 as NSString
      metadataItems.append(locItem)
    }

    if !metadataItems.isEmpty {
      writer.metadata = metadataItems
    }

    let width = Int(size.width)
    let height = Int(size.height)

    var videoSettings: [String: Any] = [
      AVVideoWidthKey: width,
      AVVideoHeightKey: height,
      AVVideoCompressionPropertiesKey: [
        AVVideoAllowFrameReorderingKey: false,
      ],
    ]
    if isHDRHLG {
      videoSettings[AVVideoCodecKey] = AVVideoCodecType.hevc
      videoSettings[AVVideoColorPropertiesKey] = [
        AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_2020,
        AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_2100_HLG,
        AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_2020,
      ]
    } else {
      videoSettings[AVVideoCodecKey] = AVVideoCodecType.h264
    }

    let videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
    if assignExplicitMediaTimeScale {
      videoInput.mediaTimeScale = videoTimescale
    }

    videoInput.transform = transform

    let audioInput: AVAssetWriterInput?
    if includeAudio {
      let audioSettings: [String: Any] = [
        AVFormatIDKey: kAudioFormatMPEG4AAC,
        AVNumberOfChannelsKey: 1,
        AVSampleRateKey: Int(audioSampleRate.rounded()),
        AVEncoderBitRateKey: 64_000,
      ]
      audioInput = AVAssetWriterInput(mediaType: .audio, outputSettings: audioSettings)
    } else {
      audioInput = nil
    }

    let pixelBuffer = try makeSolidPixelBuffer(width: width, height: height, color: color)

    do {
      try await writeAndFinishOnSerialQueue(
        writer: writer,
        stagingURL: stagingURL,
        videoInput: videoInput,
        audioInput: audioInput,
        pixelBuffer: pixelBuffer,
        totalFrames: totalFrames,
        frameStep: frameStep,
        videoTimescale: videoTimescale,
        audioSampleRate: audioSampleRate,
        totalAudioSamples: totalAudioSamples,
        audioStartOffsetSamples: audioStartOffsetSamples,
        audioSineAmplitude: audioSineAmplitude
      )

      try Task.checkCancellation()

      if FileManager.default.fileExists(atPath: outputURL.path) {
        _ = try FileManager.default.replaceItemAt(outputURL, withItemAt: stagingURL)
      } else {
        try FileManager.default.moveItem(at: stagingURL, to: outputURL)
      }

      return outputURL
    } catch {
      try? FileManager.default.removeItem(at: stagingURL)
      try? FileManager.default.removeItem(at: outputURL)
      throw error
    }
  }

  private static func writeAndFinishOnSerialQueue(
    writer: AVAssetWriter,
    stagingURL: URL,
    videoInput: AVAssetWriterInput,
    audioInput: AVAssetWriterInput?,
    pixelBuffer: CVPixelBuffer,
    totalFrames: Int,
    frameStep: CMTimeValue,
    videoTimescale: CMTimeScale,
    audioSampleRate: Double,
    totalAudioSamples: Int,
    audioStartOffsetSamples: Int,
    audioSineAmplitude: Double
  ) async throws {
    let audioFormatDescription: CMAudioFormatDescription?
    if audioInput != nil, totalAudioSamples > 0 {
      audioFormatDescription = try makePCMFormatDescription(sampleRate: audioSampleRate)
    } else {
      audioFormatDescription = nil
    }

    let pixelBufferAttributes: [String: Any] = [
      kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_32BGRA),
      kCVPixelBufferWidthKey as String: CVPixelBufferGetWidth(pixelBuffer),
      kCVPixelBufferHeightKey as String: CVPixelBufferGetHeight(pixelBuffer),
      kCVPixelBufferIOSurfacePropertiesKey as String: [:] as [String: Any],
    ]
    let adaptor = AVAssetWriterInputPixelBufferAdaptor(
      assetWriterInput: videoInput,
      sourcePixelBufferAttributes: pixelBufferAttributes
    )
    writer.add(videoInput)
    if let audioInput {
      writer.add(audioInput)
    }

    guard writer.startWriting() else {
      throw FixtureError.writerFailed(writer.error?.localizedDescription ?? "startWriting failed")
    }

    writer.startSession(atSourceTime: .zero)

    let coordinator = SerialWriterCoordinator(
      writer: writer,
      stagingURL: stagingURL,
      videoInput: videoInput,
      adaptor: adaptor,
      audioInput: audioInput,
      pixelBuffer: pixelBuffer,
      totalFrames: totalFrames,
      frameStep: frameStep,
      videoTimescale: videoTimescale,
      audioSampleRate: audioSampleRate,
      totalAudioSamples: totalAudioSamples,
      audioStartOffsetSamples: audioStartOffsetSamples,
      audioSineAmplitude: audioSineAmplitude,
      audioFormatDescription: audioFormatDescription,
      watchdogSeconds: writeWatchdogSeconds,
      cancelGraceSeconds: cancelGraceSeconds
    )

    try await withTaskCancellationHandler {
      try await withCheckedThrowingContinuation {
        (continuation: CheckedContinuation<Void, any Error>) in
        coordinator.start(with: continuation)
      }
    } onCancel: {
      coordinator.cancelFromTaskCancellation()
    }
  }

  fileprivate static func makeAudioChunk(
    formatDescription: CMAudioFormatDescription,
    sampleRate: Double,
    offset: Int,
    startOffsetSamples: Int,
    totalSamples: Int,
    sineAmplitude: Double
  ) throws -> (sampleBuffer: CMSampleBuffer, sampleCount: Int) {
    let sampleCount = min(audioChunkSize, totalSamples - offset)
    let pts = CMTime(
      value: CMTimeValue(startOffsetSamples + offset),
      timescale: CMTimeScale(sampleRate.rounded())
    )
    let sampleBuffer = try makeAudioSampleBuffer(
      formatDescription: formatDescription,
      sampleRate: sampleRate,
      sampleCount: sampleCount,
      sampleOffset: offset,
      sineAmplitude: sineAmplitude,
      presentationTimeStamp: pts
    )
    return (sampleBuffer, sampleCount)
  }

  /// Coordinates `AVAssetWriter` multi-track sample pumping and `finishWriting` finalization on a
  /// single serial dispatch queue, pairing `requestMediaDataWhenReady` with a repeating readiness
  /// poll timer on `queue` (so dropped edge-triggered `AVFCore` KVO notifications never stall
  /// writes) while running overall and cancellation-grace watchdogs on an independent timer queue.
  nonisolated final class SerialWriterCoordinator: @unchecked Sendable {
    private let writer: AVAssetWriter
    private let stagingURL: URL
    private let videoInput: AVAssetWriterInput
    private let adaptor: AVAssetWriterInputPixelBufferAdaptor
    private let audioInput: AVAssetWriterInput?
    private let pixelBuffer: CVPixelBuffer
    private let totalFrames: Int
    private let frameStep: CMTimeValue
    private let videoTimescale: CMTimeScale
    private let audioSampleRate: Double
    private let totalAudioSamples: Int
    private let audioStartOffsetSamples: Int
    private let audioSineAmplitude: Double
    private let audioFormatDescription: CMAudioFormatDescription?
    private let watchdogSeconds: TimeInterval
    private let cancelGraceSeconds: TimeInterval
    private let readinessPollMilliseconds: Int
    private let registerReadinessCallbacks: Bool
    private let finishWritingHook: (@Sendable (@escaping @Sendable () -> Void) -> Void)?
    private let queue = DispatchQueue(label: "TestVideoFixtureFactory.writer")
    private let watchdogQueue = DispatchQueue(label: "TestVideoFixtureFactory.watchdog")

    private let continuationLock = NSLock()
    private var continuation: CheckedContinuation<Void, any Error>?
    private var pendingResult: Result<Void, any Error>?
    private var hasResumed = false
    private var isTaskCancelled = false
    private var lastProgressSummary = "not-started"
    private var overallWatchdogItem: DispatchWorkItem?
    private var cancelGraceItem: DispatchWorkItem?

    // Accessed exclusively on `queue`.
    private var statusObservation: NSKeyValueObservation?
    private var readinessPollTimer: DispatchSourceTimer?
    private var frameIndex = 0
    private var audioOffset = 0
    private var videoMarkedFinished = false
    private var audioMarkedFinished: Bool
    private var pumpStopped = false
    private var hasTerminatedOnQueue = false

    init(
      writer: AVAssetWriter,
      stagingURL: URL,
      videoInput: AVAssetWriterInput,
      adaptor: AVAssetWriterInputPixelBufferAdaptor,
      audioInput: AVAssetWriterInput?,
      pixelBuffer: CVPixelBuffer,
      totalFrames: Int,
      frameStep: CMTimeValue,
      videoTimescale: CMTimeScale,
      audioSampleRate: Double,
      totalAudioSamples: Int,
      audioStartOffsetSamples: Int,
      audioSineAmplitude: Double,
      audioFormatDescription: CMAudioFormatDescription?,
      watchdogSeconds: TimeInterval,
      cancelGraceSeconds: TimeInterval,
      readinessPollMilliseconds: Int = TestVideoFixtureFactory.readinessPollMilliseconds,
      registerReadinessCallbacks: Bool = true,
      finishWritingHook: (@Sendable (@escaping @Sendable () -> Void) -> Void)? = nil
    ) {
      self.writer = writer
      self.stagingURL = stagingURL
      self.videoInput = videoInput
      self.adaptor = adaptor
      self.audioInput = audioInput
      self.pixelBuffer = pixelBuffer
      self.totalFrames = totalFrames
      self.frameStep = frameStep
      self.videoTimescale = videoTimescale
      self.audioSampleRate = audioSampleRate
      self.totalAudioSamples = totalAudioSamples
      self.audioStartOffsetSamples = audioStartOffsetSamples
      self.audioSineAmplitude = audioSineAmplitude
      self.audioFormatDescription = audioFormatDescription
      self.watchdogSeconds = max(0.01, watchdogSeconds)
      self.cancelGraceSeconds = max(0.01, cancelGraceSeconds)
      self.readinessPollMilliseconds = max(1, readinessPollMilliseconds)
      self.registerReadinessCallbacks = registerReadinessCallbacks
      self.finishWritingHook = finishWritingHook
      if audioInput == nil {
        self.audioMarkedFinished = true
      } else {
        self.audioMarkedFinished = false
      }
    }

    deinit {
      readinessPollTimer?.cancel()
      statusObservation?.invalidate()
    }

    func start(with continuation: CheckedContinuation<Void, any Error>) {
      guard bindContinuationAndArmWatchdog(continuation) else {
        return
      }

      queue.async {
        self.startOnQueue()
      }
    }

    func cancelFromTaskCancellation() {
      continuationLock.lock()
      if hasResumed {
        continuationLock.unlock()
        return
      }

      isTaskCancelled = true
      overallWatchdogItem?.cancel()
      overallWatchdogItem = nil
      scheduleCancelGraceTimerLocked()
      continuationLock.unlock()

      queue.async {
        self.stopAndFailOnQueue(CancellationError())
      }
    }

    private func bindContinuationAndArmWatchdog(
      _ continuation: CheckedContinuation<Void, any Error>
    ) -> Bool {
      continuationLock.lock()
      if hasResumed {
        let result = pendingResult
        pendingResult = nil
        continuationLock.unlock()
        if let result {
          continuation.resume(with: result)
        }

        return false
      }

      self.continuation = continuation
      if isTaskCancelled {
        scheduleCancelGraceTimerLocked()
        continuationLock.unlock()
        return false
      }

      scheduleOverallWatchdogLocked()
      continuationLock.unlock()
      return true
    }

    private func scheduleOverallWatchdogLocked() {
      overallWatchdogItem?.cancel()
      let item = DispatchWorkItem { [weak self] in
        self?.handleOverallWatchdogTimeout()
      }
      overallWatchdogItem = item
      watchdogQueue.asyncAfter(deadline: .now() + watchdogSeconds, execute: item)
    }

    private func scheduleCancelGraceTimerLocked() {
      if cancelGraceItem != nil {
        return
      }

      let item = DispatchWorkItem { [weak self] in
        self?.handleCancelGraceTimeout()
      }
      cancelGraceItem = item
      watchdogQueue.asyncAfter(deadline: .now() + cancelGraceSeconds, execute: item)
    }

    private func updateProgressSummary(_ summary: String) {
      continuationLock.lock()
      lastProgressSummary = summary
      continuationLock.unlock()
    }

    private func currentProgressSummary() -> String {
      continuationLock.lock()
      let summary = lastProgressSummary
      continuationLock.unlock()
      return summary
    }

    private func handleOverallWatchdogTimeout() {
      let summary = currentProgressSummary()
      let timeoutError = FixtureError.writerTimedOut(
        "Timed out after \(watchdogSeconds)s waiting for AVAssetWriter (\(summary))"
      )
      let didWin = resumeContinuationOnce(with: .failure(timeoutError))
      if didWin {
        queue.async {
          self.cleanupAbortedWriterOnQueue()
        }
      }
    }

    private func handleCancelGraceTimeout() {
      let didWin = resumeContinuationOnce(with: .failure(CancellationError()))
      if didWin {
        try? FileManager.default.removeItem(at: stagingURL)
        queue.async {
          self.cleanupAbortedWriterOnQueue()
        }
      }
    }

    private func currentTaskIsCancelled() -> Bool {
      continuationLock.lock()
      let cancelled = isTaskCancelled
      continuationLock.unlock()
      return cancelled
    }

    private func startOnQueue() {
      dispatchPrecondition(condition: .onQueue(queue))
      guard !hasTerminatedOnQueue, !pumpStopped else {
        return
      }

      if currentTaskIsCancelled() {
        stopAndFailOnQueue(CancellationError())
        return
      }

      statusObservation = writer.observe(\.status, options: [.new]) { [weak self] _, _ in
        self?.handleWriterStatusChange()
      }

      let currentStatus = writer.status
      guard currentStatus == .writing else {
        let failure =
          writer.error
          ?? FixtureError.writerFailed(
            "AVAssetWriter was not in writing state on start (status \(currentStatus.rawValue))"
          )
        stopAndFailOnQueue(failure)
        return
      }

      startReadinessPollTimerOnQueue()

      if registerReadinessCallbacks {
        videoInput.requestMediaDataWhenReady(on: queue) { [weak self] in
          self?.pumpOnQueue()
        }

        if let audioInput, !audioMarkedFinished {
          audioInput.requestMediaDataWhenReady(on: queue) { [weak self] in
            self?.pumpOnQueue()
          }
        }
      } else {
        pumpOnQueue()
      }
    }

    private func startReadinessPollTimerOnQueue() {
      dispatchPrecondition(condition: .onQueue(queue))
      guard readinessPollTimer == nil else {
        return
      }

      // AVFCore's -[AVAssetWriterInputWritingHelper requestMediaDataWhenReadyOnQueue:usingBlock:]
      // registers its internal KVO observer for "readyForMoreMediaData" asynchronously with
      // options: 0 (edge-triggered, no initial re-check). Keep a lightweight resumed timer on
      // `queue` while pumping so a false -> true readiness edge occurring before KVO registration
      // completes (or coalesced under TSan / CI contention) still re-polls and drains inputs.
      let timer = DispatchSource.makeTimerSource(queue: queue)
      timer.schedule(
        deadline: .now() + .milliseconds(readinessPollMilliseconds),
        repeating: .milliseconds(readinessPollMilliseconds),
        leeway: .milliseconds(TestVideoFixtureFactory.readinessPollLeewayMilliseconds)
      )
      timer.setEventHandler { [weak self] in
        self?.pumpOnQueue()
      }
      readinessPollTimer = timer
      timer.resume()
    }

    private func handleWriterStatusChange() {
      queue.async { [weak self] in
        guard let self else {
          return
        }

        if self.hasTerminatedOnQueue || self.pumpStopped {
          return
        }

        let currentStatus = self.writer.status
        if currentStatus == .failed || currentStatus == .cancelled {
          let failure =
            self.writer.error
            ?? FixtureError.writerFailed(
              "AVAssetWriter terminated early with status \(currentStatus.rawValue)"
            )
          self.stopAndFailOnQueue(failure)
        }
      }
    }

    private func pumpOnQueue() {
      dispatchPrecondition(condition: .onQueue(queue))
      if pumpStopped || hasTerminatedOnQueue {
        return
      }

      while !pumpStopped, !hasTerminatedOnQueue {
        if currentTaskIsCancelled() {
          stopAndFailOnQueue(CancellationError())
          return
        }

        let currentStatus = writer.status
        if currentStatus != .writing {
          let failure =
            writer.error
            ?? FixtureError.writerFailed(
              "AVAssetWriter left writing state with status \(currentStatus.rawValue)"
            )
          stopAndFailOnQueue(failure)
          return
        }

        if frameIndex >= totalFrames, !videoMarkedFinished {
          videoMarkedFinished = true
          videoInput.markAsFinished()
        }

        if audioOffset >= totalAudioSamples, !audioMarkedFinished {
          audioMarkedFinished = true
          audioInput?.markAsFinished()
        }

        if videoMarkedFinished, audioMarkedFinished {
          pumpStopped = true
          invalidateObserversOnQueue()
          beginFinishWritingOnQueue()
          return
        }

        let canAppendVideo: Bool
        if !videoMarkedFinished {
          canAppendVideo = videoInput.isReadyForMoreMediaData
        } else {
          canAppendVideo = false
        }

        let canAppendAudio: Bool
        if !audioMarkedFinished, let audioInput {
          canAppendAudio = audioInput.isReadyForMoreMediaData
        } else {
          canAppendAudio = false
        }

        if !canAppendVideo, !canAppendAudio {
          updateProgressSummary(
            "parked frames=\(frameIndex)/\(totalFrames) audio=\(audioOffset)/\(totalAudioSamples)"
          )
          return
        }

        let shouldAppendVideo: Bool
        if canAppendVideo, canAppendAudio {
          let nextVideoSeconds =
            Double(CMTimeValue(frameIndex) * frameStep) / Double(videoTimescale)
          let nextAudioSeconds =
            Double(audioStartOffsetSamples + audioOffset) / audioSampleRate
          shouldAppendVideo = nextVideoSeconds <= nextAudioSeconds
        } else {
          shouldAppendVideo = canAppendVideo
        }

        if shouldAppendVideo {
          let pts = CMTime(
            value: CMTimeValue(frameIndex) * frameStep,
            timescale: videoTimescale
          )
          let appended = adaptor.append(pixelBuffer, withPresentationTime: pts)
          if !appended {
            if writer.status != .writing {
              stopAndFailOnQueue(
                writer.error ?? FixtureError.writerFailed("Video frame append failed")
              )
            }

            return
          }

          frameIndex += 1
        } else {
          guard let audioInput = self.audioInput, let audioFormatDescription else {
            audioMarkedFinished = true
            self.audioInput?.markAsFinished()
            continue
          }

          do {
            let (sampleBuffer, sampleCount) = try TestVideoFixtureFactory.makeAudioChunk(
              formatDescription: audioFormatDescription,
              sampleRate: audioSampleRate,
              offset: audioOffset,
              startOffsetSamples: audioStartOffsetSamples,
              totalSamples: totalAudioSamples,
              sineAmplitude: audioSineAmplitude
            )
            let appended = audioInput.append(sampleBuffer)
            if !appended {
              if writer.status != .writing {
                stopAndFailOnQueue(
                  writer.error ?? FixtureError.writerFailed("Audio sample append failed")
                )
              }

              return
            }

            audioOffset += sampleCount
          } catch {
            stopAndFailOnQueue(error)
            return
          }
        }
      }
    }

    private func beginFinishWritingOnQueue() {
      dispatchPrecondition(condition: .onQueue(queue))
      updateProgressSummary(
        "finishWriting frames=\(frameIndex)/\(totalFrames) audio=\(audioOffset)/\(totalAudioSamples)"
      )
      if let finishWritingHook {
        finishWritingHook { [weak self] in
          self?.handleFinishWritingCompletion()
        }
      } else {
        writer.finishWriting { [weak self] in
          self?.handleFinishWritingCompletion()
        }
      }
    }

    private func handleFinishWritingCompletion() {
      queue.async { [weak self] in
        self?.completeFinishWritingOnQueue()
      }
    }

    private func completeFinishWritingOnQueue() {
      dispatchPrecondition(condition: .onQueue(queue))
      guard !hasTerminatedOnQueue else {
        return
      }

      hasTerminatedOnQueue = true
      invalidateObserversOnQueue()

      if currentTaskIsCancelled() {
        try? FileManager.default.removeItem(at: stagingURL)
        _ = resumeContinuationOnce(with: .failure(CancellationError()))
        return
      }

      if writer.status == .completed {
        _ = resumeContinuationOnce(with: .success(()))
      } else {
        let failure =
          writer.error
          ?? FixtureError.writerFailed(
            "finishWriting failed with status \(writer.status.rawValue)"
          )
        try? FileManager.default.removeItem(at: stagingURL)
        _ = resumeContinuationOnce(with: .failure(failure))
      }
    }

    private func cleanupAbortedWriterOnQueue() {
      dispatchPrecondition(condition: .onQueue(queue))
      guard !hasTerminatedOnQueue else {
        try? FileManager.default.removeItem(at: stagingURL)
        return
      }

      hasTerminatedOnQueue = true
      pumpStopped = true
      invalidateObserversOnQueue()

      if writer.status == .writing {
        writer.cancelWriting()
      }

      try? FileManager.default.removeItem(at: stagingURL)
    }

    private func stopAndFailOnQueue(_ error: any Error) {
      dispatchPrecondition(condition: .onQueue(queue))
      guard !hasTerminatedOnQueue else {
        return
      }

      hasTerminatedOnQueue = true
      pumpStopped = true
      invalidateObserversOnQueue()

      if writer.status == .writing {
        writer.cancelWriting()
      }

      try? FileManager.default.removeItem(at: stagingURL)

      let effectiveError: any Error
      if currentTaskIsCancelled() {
        effectiveError = CancellationError()
      } else {
        effectiveError = error
      }

      _ = resumeContinuationOnce(with: .failure(effectiveError))
    }

    private func invalidateObserversOnQueue() {
      dispatchPrecondition(condition: .onQueue(queue))
      readinessPollTimer?.cancel()
      readinessPollTimer = nil
      statusObservation?.invalidate()
      statusObservation = nil
    }

    @discardableResult
    private func resumeContinuationOnce(with result: Result<Void, any Error>) -> Bool {
      continuationLock.lock()
      if hasResumed {
        continuationLock.unlock()
        return false
      }

      hasResumed = true
      overallWatchdogItem?.cancel()
      overallWatchdogItem = nil
      cancelGraceItem?.cancel()
      cancelGraceItem = nil

      let activeContinuation = continuation
      continuation = nil
      if activeContinuation == nil {
        pendingResult = result
      }

      continuationLock.unlock()
      activeContinuation?.resume(with: result)
      return true
    }
  }

  private static func makeSolidPixelBuffer(
    width: Int,
    height: Int,
    color: RGBAColor
  ) throws -> CVPixelBuffer {
    var pixelBuffer: CVPixelBuffer?
    let attrs: [CFString: Any] = [
      kCVPixelBufferCGImageCompatibilityKey: true,
      kCVPixelBufferCGBitmapContextCompatibilityKey: true,
      kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary,
    ]
    let status = CVPixelBufferCreate(
      kCFAllocatorDefault,
      width,
      height,
      kCVPixelFormatType_32BGRA,
      attrs as CFDictionary,
      &pixelBuffer
    )
    guard status == kCVReturnSuccess, let buffer = pixelBuffer else {
      throw FixtureError.pixelBufferCreationFailed
    }

    CVPixelBufferLockBaseAddress(buffer, [])
    defer {
      CVPixelBufferUnlockBaseAddress(buffer, [])
    }

    if let baseAddress = CVPixelBufferGetBaseAddress(buffer) {
      let bytesPerRow = CVPixelBufferGetBytesPerRow(buffer)
      let rawPtr = baseAddress.assumingMemoryBound(to: UInt8.self)
      for y in 0..<height {
        let row = rawPtr.advanced(by: y * bytesPerRow)
        for x in 0..<width {
          let pixel = x * 4
          row[pixel + 0] = color.b
          row[pixel + 1] = color.g
          row[pixel + 2] = color.r
          row[pixel + 3] = color.a
        }
      }
    }

    return buffer
  }

  static func makePCMFormatDescription(
    sampleRate: Double
  ) throws -> CMAudioFormatDescription {
    var asbd = AudioStreamBasicDescription(
      mSampleRate: sampleRate,
      mFormatID: kAudioFormatLinearPCM,
      mFormatFlags: kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked,
      mBytesPerPacket: 2,
      mFramesPerPacket: 1,
      mBytesPerFrame: 2,
      mChannelsPerFrame: 1,
      mBitsPerChannel: 16,
      mReserved: 0
    )
    var formatDescription: CMAudioFormatDescription?
    let status = CMAudioFormatDescriptionCreate(
      allocator: kCFAllocatorDefault,
      asbd: &asbd,
      layoutSize: 0,
      layout: nil,
      magicCookieSize: 0,
      magicCookie: nil,
      extensions: nil,
      formatDescriptionOut: &formatDescription
    )
    guard status == noErr, let formatDescription else {
      throw FixtureError.audioFormatFailed
    }

    return formatDescription
  }

  private static func makeAudioSampleBuffer(
    formatDescription: CMAudioFormatDescription,
    sampleRate: Double,
    sampleCount: Int,
    sampleOffset: Int,
    sineAmplitude: Double,
    presentationTimeStamp: CMTime
  ) throws -> CMSampleBuffer {
    let byteCount = sampleCount * MemoryLayout<Int16>.size
    var blockBuffer: CMBlockBuffer?
    let blockStatus = CMBlockBufferCreateWithMemoryBlock(
      allocator: kCFAllocatorDefault,
      memoryBlock: nil,
      blockLength: byteCount,
      blockAllocator: kCFAllocatorDefault,
      customBlockSource: nil,
      offsetToData: 0,
      dataLength: byteCount,
      flags: kCMBlockBufferAssureMemoryNowFlag,
      blockBufferOut: &blockBuffer
    )
    guard blockStatus == kCMBlockBufferNoErr, let blockBuffer else {
      throw FixtureError.audioFormatFailed
    }

    let clampedAmplitude = max(0.0, min(0.98, sineAmplitude))
    if clampedAmplitude > 0 {
      var samples = [Int16](repeating: 0, count: sampleCount)
      let frequency = 440.0
      let angularStep = (2.0 * Double.pi * frequency) / sampleRate
      let scale = Double(Int16.max) * clampedAmplitude
      for index in 0..<sampleCount {
        let phase = Double(sampleOffset + index) * angularStep
        samples[index] = Int16((sin(phase) * scale).rounded())
      }

      let replaceStatus = samples.withUnsafeBytes { rawBuffer -> OSStatus in
        guard let baseAddress = rawBuffer.baseAddress else {
          return -1
        }

        return CMBlockBufferReplaceDataBytes(
          with: baseAddress,
          blockBuffer: blockBuffer,
          offsetIntoDestination: 0,
          dataLength: byteCount
        )
      }
      guard replaceStatus == kCMBlockBufferNoErr else {
        throw FixtureError.audioFormatFailed
      }
    } else {
      let fillStatus = CMBlockBufferFillDataBytes(
        with: 0,
        blockBuffer: blockBuffer,
        offsetIntoDestination: 0,
        dataLength: byteCount
      )
      guard fillStatus == kCMBlockBufferNoErr else {
        throw FixtureError.audioFormatFailed
      }
    }

    var sampleBuffer: CMSampleBuffer?
    let sampleStatus = CMAudioSampleBufferCreateReadyWithPacketDescriptions(
      allocator: kCFAllocatorDefault,
      dataBuffer: blockBuffer,
      formatDescription: formatDescription,
      sampleCount: sampleCount,
      presentationTimeStamp: presentationTimeStamp,
      packetDescriptions: nil,
      sampleBufferOut: &sampleBuffer
    )
    guard sampleStatus == noErr, let sampleBuffer else {
      throw FixtureError.audioFormatFailed
    }

    return sampleBuffer
  }

  /// Generates a valid RIFF MJPEG `.avi` video fixture on disk so extension-sensitive `AVURLAsset`
  /// AVI demuxing can be tested end-to-end without external binary assets.
  @concurrent
  static func makeMJPEGAVIVideo(
    in directory: URL,
    filename: String,
    size: CGSize = CGSize(width: 96, height: 64),
    duration: TimeInterval = 1.0,
    fps: Int32 = 10,
    color: RGBAColor = .blue
  ) async throws -> URL {
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let outputURL = directory.appendingPathComponent(filename)
    try? FileManager.default.removeItem(at: outputURL)

    let width = max(16, Int(size.width))
    let height = max(16, Int(size.height))
    let effectiveFPS = max(1, Int(fps))
    let totalFrames = max(2, Int((duration * Double(effectiveFPS)).rounded()))
    let jpegFrame = try makeSolidJPEGData(width: width, height: height, color: color)
    let frameSize = jpegFrame.count
    let paddedFrameSize: Int
    if frameSize % 2 == 1 {
      paddedFrameSize = frameSize + 1
    } else {
      paddedFrameSize = frameSize
    }

    var avih = Data()
    appendUInt32LE(UInt32(1_000_000 / effectiveFPS), to: &avih)
    appendUInt32LE(UInt32(paddedFrameSize * effectiveFPS), to: &avih)
    appendUInt32LE(0, to: &avih)
    appendUInt32LE(0x10, to: &avih)
    appendUInt32LE(UInt32(totalFrames), to: &avih)
    appendUInt32LE(0, to: &avih)
    appendUInt32LE(1, to: &avih)
    appendUInt32LE(UInt32(paddedFrameSize), to: &avih)
    appendUInt32LE(UInt32(width), to: &avih)
    appendUInt32LE(UInt32(height), to: &avih)
    for _ in 0..<4 {
      appendUInt32LE(0, to: &avih)
    }

    var strh = Data()
    strh.append(contentsOf: "vids".utf8)
    strh.append(contentsOf: "MJPG".utf8)
    appendUInt32LE(0, to: &strh)
    appendUInt16LE(0, to: &strh)
    appendUInt16LE(0, to: &strh)
    appendUInt32LE(0, to: &strh)
    appendUInt32LE(1, to: &strh)
    appendUInt32LE(UInt32(effectiveFPS), to: &strh)
    appendUInt32LE(0, to: &strh)
    appendUInt32LE(UInt32(totalFrames), to: &strh)
    appendUInt32LE(UInt32(paddedFrameSize), to: &strh)
    appendUInt32LE(10_000, to: &strh)
    appendUInt32LE(0, to: &strh)
    appendInt16LE(0, to: &strh)
    appendInt16LE(0, to: &strh)
    appendInt16LE(Int16(width), to: &strh)
    appendInt16LE(Int16(height), to: &strh)

    var strf = Data()
    appendUInt32LE(40, to: &strf)
    appendInt32LE(Int32(width), to: &strf)
    appendInt32LE(Int32(height), to: &strf)
    appendUInt16LE(1, to: &strf)
    appendUInt16LE(24, to: &strf)
    strf.append(contentsOf: "MJPG".utf8)
    appendUInt32LE(UInt32(frameSize), to: &strf)
    appendInt32LE(0, to: &strf)
    appendInt32LE(0, to: &strf)
    appendUInt32LE(0, to: &strf)
    appendUInt32LE(0, to: &strf)

    var strlPayload = Data()
    appendChunk(fourCC: "strh", payload: strh, to: &strlPayload)
    appendChunk(fourCC: "strf", payload: strf, to: &strlPayload)

    var hdrlPayload = Data()
    appendChunk(fourCC: "avih", payload: avih, to: &hdrlPayload)
    appendList(listType: "strl", payload: strlPayload, to: &hdrlPayload)

    var moviPayload = Data()
    var idx1Payload = Data()
    var chunkOffsetFromMoviTag: UInt32 = 4

    for _ in 0..<totalFrames {
      appendChunk(fourCC: "00dc", payload: jpegFrame, to: &moviPayload)
      idx1Payload.append(contentsOf: "00dc".utf8)
      appendUInt32LE(0x10, to: &idx1Payload)
      appendUInt32LE(chunkOffsetFromMoviTag, to: &idx1Payload)
      appendUInt32LE(UInt32(frameSize), to: &idx1Payload)
      chunkOffsetFromMoviTag += UInt32(8 + paddedFrameSize)
    }

    var aviPayload = Data()
    appendList(listType: "hdrl", payload: hdrlPayload, to: &aviPayload)
    appendList(listType: "movi", payload: moviPayload, to: &aviPayload)
    appendChunk(fourCC: "idx1", payload: idx1Payload, to: &aviPayload)

    var riffData = Data()
    riffData.append(contentsOf: "RIFF".utf8)
    appendUInt32LE(UInt32(4 + aviPayload.count), to: &riffData)
    riffData.append(contentsOf: "AVI ".utf8)
    riffData.append(aviPayload)

    try riffData.write(to: outputURL, options: .atomic)
    return outputURL
  }

  private static func makeSolidJPEGData(
    width: Int,
    height: Int,
    color: RGBAColor
  ) throws -> Data {
    let colorSpace = CGColorSpaceCreateDeviceRGB()
    let bitmapInfo = CGImageAlphaInfo.noneSkipLast.rawValue
    guard
      let context = CGContext(
        data: nil,
        width: width,
        height: height,
        bitsPerComponent: 8,
        bytesPerRow: width * 4,
        space: colorSpace,
        bitmapInfo: bitmapInfo
      )
    else {
      throw FixtureError.pixelBufferCreationFailed
    }

    context.setFillColor(
      red: CGFloat(color.r) / 255.0,
      green: CGFloat(color.g) / 255.0,
      blue: CGFloat(color.b) / 255.0,
      alpha: 1.0
    )
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))

    guard let cgImage = context.makeImage() else {
      throw FixtureError.pixelBufferCreationFailed
    }

    let mutableData = NSMutableData()
    guard
      let destination = CGImageDestinationCreateWithData(
        mutableData as CFMutableData,
        UTType.jpeg.identifier as CFString,
        1,
        nil
      )
    else {
      throw FixtureError.pixelBufferCreationFailed
    }

    CGImageDestinationAddImage(destination, cgImage, nil)
    guard CGImageDestinationFinalize(destination) else {
      throw FixtureError.pixelBufferCreationFailed
    }

    return mutableData as Data
  }

  private static func appendUInt16LE(_ value: UInt16, to data: inout Data) {
    var littleEndian = value.littleEndian
    withUnsafeBytes(of: &littleEndian) { rawBytes in
      data.append(contentsOf: rawBytes)
    }
  }

  private static func appendInt16LE(_ value: Int16, to data: inout Data) {
    var littleEndian = value.littleEndian
    withUnsafeBytes(of: &littleEndian) { rawBytes in
      data.append(contentsOf: rawBytes)
    }
  }

  private static func appendUInt32LE(_ value: UInt32, to data: inout Data) {
    var littleEndian = value.littleEndian
    withUnsafeBytes(of: &littleEndian) { rawBytes in
      data.append(contentsOf: rawBytes)
    }
  }

  private static func appendInt32LE(_ value: Int32, to data: inout Data) {
    var littleEndian = value.littleEndian
    withUnsafeBytes(of: &littleEndian) { rawBytes in
      data.append(contentsOf: rawBytes)
    }
  }

  private static func appendChunk(fourCC: String, payload: Data, to data: inout Data) {
    data.append(contentsOf: fourCC.utf8)
    appendUInt32LE(UInt32(payload.count), to: &data)
    data.append(payload)
    if payload.count % 2 == 1 {
      data.append(0)
    }
  }

  private static func appendList(listType: String, payload: Data, to data: inout Data) {
    data.append(contentsOf: "LIST".utf8)
    appendUInt32LE(UInt32(4 + payload.count), to: &data)
    data.append(contentsOf: listType.utf8)
    data.append(payload)
    if payload.count % 2 == 1 {
      data.append(0)
    }
  }
}
