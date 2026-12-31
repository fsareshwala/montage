import AVFoundation
import CoreGraphics
import CoreMedia
import Foundation
import SoundAnalysis
import Vision

/// Per-clip quality timeline produced by on-device visual, stability, and audio highlight analysis.
public nonisolated struct ClipHighlightProfile: Sendable, Equatable {
  /// Duration in seconds of each scored bin across the untrimmed clip.
  public static let binDuration: TimeInterval = 0.5

  /// Multiplier applied to windows touching the first or last `boundaryGuardSeconds` when the
  /// clip has at least `minimumBoundaryGuardSlack` extra seconds to avoid shaky starts/stops.
  public static let boundaryPenaltyFactor: Double = 0.72
  public static let boundaryGuardSeconds: TimeInterval = 0.75
  public static let minimumBoundaryGuardSlack: TimeInterval = 2.0

  /// Subtle nudge preferring centered windows when candidate scores are essentially tied.
  public static let centerTieBreakWeight: Double = 0.005

  public let untrimmedDuration: TimeInterval
  public let binScores: [Double]

  public init(untrimmedDuration: TimeInterval, binScores: [Double]) {
    if untrimmedDuration.isFinite {
      self.untrimmedDuration = max(0, untrimmedDuration)
    } else {
      self.untrimmedDuration = 0
    }

    self.binScores = binScores.map { score in
      if score.isFinite {
        return max(0.0, min(1.0, score))
      } else {
        return 0.0
      }
    }
  }

  /// Creates a uniform neutral profile used for very short clips or when analysis cannot decode
  /// frames or audio.
  public static func neutral(untrimmedDuration: TimeInterval) -> ClipHighlightProfile {
    let safeDuration: TimeInterval
    if untrimmedDuration.isFinite, untrimmedDuration > 0 {
      safeDuration = untrimmedDuration
    } else {
      safeDuration = 0
    }

    let binCount = max(1, Int(ceil(safeDuration / binDuration)))
    return ClipHighlightProfile(
      untrimmedDuration: safeDuration,
      binScores: Array(repeating: 0.5, count: binCount)
    )
  }

  /// Selects the highest-scoring contiguous window of `targetDuration` seconds, returning `nil`
  /// when the clip is already at or shorter than the target window.
  public func bestWindow(targetDuration: TimeInterval) -> ClipTrimRange? {
    guard
      untrimmedDuration.isFinite,
      targetDuration.isFinite,
      targetDuration >= ClipTrimRange.minimumDuration,
      untrimmedDuration > targetDuration + ClipTrimRange.boundaryTolerance
    else {
      return nil
    }

    let maxStart = untrimmedDuration - targetDuration
    if binScores.isEmpty {
      let centeredStart = maxStart * 0.5
      return ClipTrimRange.normalized(
        start: centeredStart,
        end: centeredStart + targetDuration,
        untrimmedDuration: untrimmedDuration
      )
    }

    var candidates: [TimeInterval] = []
    let step: TimeInterval = 0.25
    var cursor: TimeInterval = 0
    while cursor < maxStart {
      candidates.append(cursor)
      cursor += step
    }

    candidates.append(maxStart * 0.5)
    candidates.append(maxStart)

    let applyBoundaryPenalty: Bool
    if untrimmedDuration >= targetDuration + Self.minimumBoundaryGuardSlack {
      applyBoundaryPenalty = true
    } else {
      applyBoundaryPenalty = false
    }

    let clipMidpoint = untrimmedDuration * 0.5
    let halfDuration = max(0.001, clipMidpoint)

    var bestStart: TimeInterval = maxStart * 0.5
    var bestScore: Double = -Double.greatestFiniteMagnitude

    for start in candidates {
      let end = min(untrimmedDuration, start + targetDuration)
      var score = averageScore(from: start, to: end)

      if applyBoundaryPenalty {
        let touchesStart = start < Self.boundaryGuardSeconds
        let touchesEnd = end > untrimmedDuration - Self.boundaryGuardSeconds
        if touchesStart || touchesEnd {
          score *= Self.boundaryPenaltyFactor
        }
      }

      let windowCenter = (start + end) * 0.5
      let normalizedDistance = min(1.0, abs(windowCenter - clipMidpoint) / halfDuration)
      let adjustedScore = score + (1.0 - normalizedDistance) * Self.centerTieBreakWeight

      if adjustedScore > bestScore {
        bestScore = adjustedScore
        bestStart = start
      }
    }

    return ClipTrimRange.normalized(
      start: bestStart,
      end: bestStart + targetDuration,
      untrimmedDuration: untrimmedDuration
    )
  }

  private func averageScore(from start: TimeInterval, to end: TimeInterval) -> Double {
    let windowLength = end - start
    guard windowLength > 0, !binScores.isEmpty else {
      return 0.5
    }

    let firstIndex = max(0, Int(floor(start / Self.binDuration)))
    let lastIndex = min(binScores.count - 1, Int(floor(max(start, end - 0.0001) / Self.binDuration)))
    guard firstIndex <= lastIndex else {
      return 0.5
    }

    var weightedSum: Double = 0
    var totalWeight: Double = 0
    for index in firstIndex...lastIndex {
      let binStart = Double(index) * Self.binDuration
      let binEnd = binStart + Self.binDuration
      let overlap = min(end, binEnd) - max(start, binStart)
      if overlap > 0 {
        weightedSum += binScores[index] * overlap
        totalWeight += overlap
      }
    }

    if totalWeight > 0 {
      return weightedSum / totalWeight
    } else {
      return 0.5
    }
  }
}

/// Injectable on-device analyzer for ranking highlight moments inside a video clip.
public nonisolated protocol HighlightWindowAnalyzing: Sendable {
  func analyzeClipProfile(for clip: ClipItem) async -> ClipHighlightProfile
}

/// On-device iMovie Magic Movie–style scorer combining Vision face/saliency framing, translational
/// camera stability, 16 kHz mono PCM loudness, and Apple's `SoundAnalysis` classifier.
public nonisolated final class SmartHighlightAnalyzer: HighlightWindowAnalyzing {
  public static let shared = SmartHighlightAnalyzer()

  public static let maxVisualSamples = 24
  public static let visualSampleSize = CGSize(width: 160, height: 160)
  public static let audioSampleRate: Double = 16_000
  public static let audioChunkSampleCount = 4096
  public static let maxAudioAnalysisDuration: TimeInterval = 120.0
  public static let minimumAnalyzableDuration: TimeInterval = 1.05
  public static let minimumSoundConfidence: Double = 0.15

  private static let sRGBColorSpace = CGColorSpace(name: CGColorSpace.sRGB)

  private static let highPrioritySoundKeywords: [String] = [
    "laughter",
    "laugh",
    "giggle",
    "chuckle",
    "cackle",
    "cheering",
    "cheer",
    "applause",
    "clap",
    "singing",
    "sing",
  ]

  private static let mediumPrioritySoundKeywords: [String] = [
    "speech",
    "talking",
    "conversation",
    "babbling",
    "child",
    "kid",
    "baby",
    "shout",
    "yell",
    "whoop",
    "scream",
    "music",
    "song",
    "happy",
    "excitement",
    "gasp",
  ]

  public init() {}

  public func analyzeClipProfile(for clip: ClipItem) async -> ClipHighlightProfile {
    let duration = clip.untrimmedDuration
    if clip.isStaticPhoto || !duration.isFinite || duration <= Self.minimumAnalyzableDuration {
      return ClipHighlightProfile.neutral(untrimmedDuration: duration)
    }

    if Task.isCancelled {
      return ClipHighlightProfile.neutral(untrimmedDuration: duration)
    }

    let binCount = max(1, Int(ceil(duration / ClipHighlightProfile.binDuration)))
    let asset = AVURLAsset(url: clip.fileURL)

    let visualResult = await analyzeVisualTimeline(
      asset: asset,
      clip: clip,
      duration: duration,
      binCount: binCount
    )

    if Task.isCancelled {
      return ClipHighlightProfile.neutral(untrimmedDuration: duration)
    }

    let audioBins: [Double]?
    if clip.isMuted {
      audioBins = nil
    } else {
      audioBins = await analyzeAudioTimeline(
        asset: asset,
        clip: clip,
        duration: duration,
        binCount: binCount
      )
    }

    var combined: [Double] = []
    combined.reserveCapacity(binCount)
    for index in 0..<binCount {
      let visual = visualResult.visualScores[index]
      let stability = visualResult.stabilityScores[index]
      let score: Double
      if let audioBins {
        score = (0.48 * visual) + (0.22 * stability) + (0.30 * audioBins[index])
      } else {
        score = (0.68 * visual) + (0.32 * stability)
      }

      combined.append(max(0.0, min(1.0, score)))
    }

    return ClipHighlightProfile(untrimmedDuration: duration, binScores: combined)
  }

  // MARK: - Visual & Stability Analysis

  private nonisolated struct VisualTimelineResult {
    let visualScores: [Double]
    let stabilityScores: [Double]
  }

  private nonisolated struct VisualSample {
    let time: TimeInterval
    let visualScore: Double
    let stabilityScore: Double
  }

  private nonisolated struct VisualSamplingAccumulator {
    var previousImage: CGImage?
    var samples: [VisualSample]

    init(capacity: Int) {
      self.previousImage = nil
      var reserved: [VisualSample] = []
      reserved.reserveCapacity(capacity)
      self.samples = reserved
    }
  }

  private func analyzeVisualTimeline(
    asset: AVAsset,
    clip: ClipItem,
    duration: TimeInterval,
    binCount: Int
  ) async -> VisualTimelineResult {
    let sampleCount = min(Self.maxVisualSamples, max(2, binCount))
    let edgeInset = min(0.05, duration * 0.05)

    var playbackTimes: [TimeInterval] = []
    playbackTimes.reserveCapacity(sampleCount)
    var sampleCMTimes: [CMTime] = []
    sampleCMTimes.reserveCapacity(sampleCount)

    for index in 0..<sampleCount {
      let fraction: Double
      if sampleCount == 1 {
        fraction = 0.5
      } else {
        fraction = (Double(index) + 0.5) / Double(sampleCount)
      }

      let playbackTime = max(edgeInset, min(duration - edgeInset, duration * fraction))
      let sourceSeconds = Self.sourceSeconds(forPlaybackOffset: playbackTime, clip: clip)
      let sampleCMTime = CMTime(
        seconds: sourceSeconds,
        preferredTimescale: MergeConfiguration.compositionTimescale
      )
      playbackTimes.append(playbackTime)
      sampleCMTimes.append(sampleCMTime)
    }

    let accumulator = LockedValue(VisualSamplingAccumulator(capacity: sampleCount))
    let toleranceTime = CMTime(
      seconds: 0.25,
      preferredTimescale: MergeConfiguration.compositionTimescale
    )
    try? await VideoThumbnailGenerator.shared.generateCGImages(
      for: asset,
      at: sampleCMTimes,
      maximumSize: Self.visualSampleSize,
      appliesPreferredTrackTransform: true,
      requestedTimeToleranceBefore: toleranceTime,
      requestedTimeToleranceAfter: toleranceTime
    ) { [playbackTimes] sampleIndex, cgImage in
      guard sampleIndex >= 0, sampleIndex < playbackTimes.count, let cgImage else {
        return
      }

      let playbackTime = playbackTimes[sampleIndex]
      accumulator.withLock { state in
        let previousImage = state.previousImage
        let evaluated = autoreleasepool { () -> (visual: Double, stability: Double) in
          let visual = Self.scoreVisualFrame(cgImage)
          let stability: Double
          if let previousImage {
            stability = Self.scoreStability(from: previousImage, to: cgImage)
          } else {
            stability = 0.65
          }

          return (visual, stability)
        }

        state.previousImage = cgImage
        state.samples.append(
          VisualSample(
            time: playbackTime,
            visualScore: evaluated.visual,
            stabilityScore: evaluated.stability
          )
        )
      }
    }

    var samples = accumulator.withLock { state -> [VisualSample] in
      state.previousImage = nil
      return state.samples
    }

    guard !samples.isEmpty else {
      return VisualTimelineResult(
        visualScores: Array(repeating: 0.5, count: binCount),
        stabilityScores: Array(repeating: 0.5, count: binCount)
      )
    }

    samples.sort { lhs, rhs in
      return lhs.time < rhs.time
    }

    return VisualTimelineResult(
      visualScores: Self.interpolateSamples(samples, valuePath: \.visualScore, binCount: binCount),
      stabilityScores: Self.interpolateSamples(
        samples,
        valuePath: \.stabilityScore,
        binCount: binCount
      )
    )
  }

  static func scoreVisualFrame(_ image: CGImage) -> Double {
    let handler = VNImageRequestHandler(cgImage: image, orientation: .up, options: [:])

    let qualityRequest = VNDetectFaceCaptureQualityRequest()
    do {
      try handler.perform([qualityRequest])
      if let faces = qualityRequest.results, !faces.isEmpty {
        return scoreFaces(faces)
      }
    } catch {
      let rectRequest = VNDetectFaceRectanglesRequest()
      do {
        try handler.perform([rectRequest])
        if let faces = rectRequest.results, !faces.isEmpty {
          return scoreFaces(faces)
        }
      } catch {
        // Fall through to saliency below.
      }
    }

    let saliencyRequest = VNGenerateAttentionBasedSaliencyImageRequest()
    var saliencyScore = 0.0
    do {
      try handler.perform([saliencyRequest])
      if let observation = saliencyRequest.results?.first {
        let salientObjects = observation.salientObjects ?? []
        if let best = salientObjects.max(by: { $0.confidence < $1.confidence }) {
          let area = Double(max(0, best.boundingBox.width * best.boundingBox.height))
          let coverageBonus = min(0.25, area * 0.6)
          saliencyScore = min(1.0, (Double(best.confidence) * 0.75) + coverageBonus)
        }
      }
    } catch {
      saliencyScore = 0.0
    }

    let brightness = meanNormalizedLuminance(of: image)
    return max(0.0, min(1.0, (0.60 * saliencyScore) + (0.40 * brightness)))
  }

  static func scoreFaces(_ faces: [VNFaceObservation]) -> Double {
    var bestScore = 0.0
    for face in faces {
      let quality: Double
      if let captureQuality = face.faceCaptureQuality, captureQuality.isFinite {
        quality = Double(max(0, min(1, captureQuality)))
      } else {
        quality = 0.68
      }

      let area = Double(max(0, face.boundingBox.width * face.boundingBox.height))
      let sizeBonus = min(0.20, area * 1.1)
      let candidate = min(1.0, 0.35 + (quality * 0.50) + sizeBonus)
      if candidate > bestScore {
        bestScore = candidate
      }
    }

    return bestScore
  }

  private static func scoreStability(from previous: CGImage, to current: CGImage) -> Double {
    let request = VNTranslationalImageRegistrationRequest(targetedCGImage: previous, options: [:])
    let handler = VNImageRequestHandler(cgImage: current, orientation: .up, options: [:])
    do {
      try handler.perform([request])
      guard let observation = request.results?.first else {
        return 0.55
      }

      let transform = observation.alignmentTransform
      let magnitude = hypot(Double(transform.tx), Double(transform.ty))
      let referenceWidth = Double(max(1, current.width))
      let normalizedShift = magnitude / referenceWidth

      // Small natural motion stays high; rapid whip pans and shake drop quickly.
      if normalizedShift <= 0.03 {
        return 1.0
      } else if normalizedShift >= 0.45 {
        return 0.12
      } else {
        let progress = (normalizedShift - 0.03) / 0.42
        return 1.0 - (progress * 0.88)
      }
    } catch {
      return 0.55
    }
  }

  static func meanNormalizedLuminance(of image: CGImage) -> Double {
    let sampleSide = 16
    let bytesPerPixel = 4
    let bytesPerRow = sampleSide * bytesPerPixel
    var buffer = [UInt8](repeating: 0, count: sampleSide * bytesPerRow)

    guard
      let colorSpace = sRGBColorSpace,
      let context = CGContext(
        data: &buffer,
        width: sampleSide,
        height: sampleSide,
        bitsPerComponent: 8,
        bytesPerRow: bytesPerRow,
        space: colorSpace,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
      )
    else {
      return 0.5
    }

    context.interpolationQuality = .low
    context.draw(image, in: CGRect(x: 0, y: 0, width: sampleSide, height: sampleSide))

    var totalLuma: Double = 0
    let pixelCount = sampleSide * sampleSide
    for pixel in 0..<pixelCount {
      let base = pixel * bytesPerPixel
      let r = Double(buffer[base]) / 255.0
      let g = Double(buffer[base + 1]) / 255.0
      let b = Double(buffer[base + 2]) / 255.0
      totalLuma += (0.2126 * r) + (0.7152 * g) + (0.0722 * b)
    }

    return max(0.0, min(1.0, totalLuma / Double(pixelCount)))
  }

  private static func interpolateSamples(
    _ samples: [VisualSample],
    valuePath: KeyPath<VisualSample, Double>,
    binCount: Int
  ) -> [Double] {
    var result: [Double] = []
    result.reserveCapacity(binCount)

    for index in 0..<binCount {
      let binCenter = (Double(index) + 0.5) * ClipHighlightProfile.binDuration
      if binCenter <= samples[0].time {
        result.append(samples[0][keyPath: valuePath])
        continue
      }

      if let last = samples.last, binCenter >= last.time {
        result.append(last[keyPath: valuePath])
        continue
      }

      var lower = samples[0]
      var upper = samples[samples.count - 1]
      for sampleIndex in 0..<(samples.count - 1) {
        let candidateLow = samples[sampleIndex]
        let candidateHigh = samples[sampleIndex + 1]
        if binCenter >= candidateLow.time && binCenter <= candidateHigh.time {
          lower = candidateLow
          upper = candidateHigh
          break
        }
      }

      let span = upper.time - lower.time
      if span <= 0.0001 {
        result.append(lower[keyPath: valuePath])
      } else {
        let t = (binCenter - lower.time) / span
        let interpolated = lower[keyPath: valuePath] + ((upper[keyPath: valuePath] - lower[keyPath: valuePath]) * t)
        result.append(max(0.0, min(1.0, interpolated)))
      }
    }

    return result
  }

  // MARK: - Audio & SoundAnalysis Timeline

  private func analyzeAudioTimeline(
    asset: AVAsset,
    clip: ClipItem,
    duration: TimeInterval,
    binCount: Int
  ) async -> [Double]? {
    guard let audioTrack = try? await asset.loadTracks(withMediaType: .audio).first else {
      return nil
    }

    guard let reader = try? AVAssetReader(asset: asset) else {
      return nil
    }

    let analysisDuration = min(duration, Self.maxAudioAnalysisDuration)
    let sourceWindow = Self.sourceAudioAnalysisRange(
      for: clip,
      maxPlaybackDuration: analysisDuration
    )
    let firstSourceSeconds = sourceWindow.firstSourceSeconds
    let cappedSourceEnd = sourceWindow.cappedSourceEnd
    let maxSourceOffsetSeconds = max(0, cappedSourceEnd - firstSourceSeconds)
    guard maxSourceOffsetSeconds > 0 else {
      return nil
    }

    reader.timeRange = CMTimeRange(
      start: sourceWindow.start,
      duration: CMTime(
        seconds: maxSourceOffsetSeconds,
        preferredTimescale: MergeConfiguration.compositionTimescale
      )
    )

    let outputSettings: [String: Any] = [
      AVFormatIDKey: kAudioFormatLinearPCM,
      AVSampleRateKey: Self.audioSampleRate,
      AVNumberOfChannelsKey: 1,
      AVLinearPCMBitDepthKey: 32,
      AVLinearPCMIsFloatKey: true,
      AVLinearPCMIsNonInterleaved: false,
      AVLinearPCMIsBigEndianKey: false,
    ]
    let trackOutput = AVAssetReaderTrackOutput(track: audioTrack, outputSettings: outputSettings)
    trackOutput.alwaysCopiesSampleData = false
    guard reader.canAdd(trackOutput) else {
      return nil
    }

    reader.add(trackOutput)
    guard reader.startReading() else {
      return nil
    }

    guard
      let analysisFormat = AVAudioFormat(
        commonFormat: .pcmFormatFloat32,
        sampleRate: Self.audioSampleRate,
        channels: 1,
        interleaved: false
      )
    else {
      reader.cancelReading()
      return nil
    }

    let maxPlaybackDuration = min(clip.untrimmedDuration, analysisDuration)
    let analyzer = SNAudioStreamAnalyzer(format: analysisFormat)
    let observer = HighlightSoundObserver(
      binCount: binCount,
      clip: clip,
      firstSourceSeconds: firstSourceSeconds,
      cappedSourceEnd: cappedSourceEnd,
      maxPlaybackDuration: maxPlaybackDuration
    )
    var hasSoundRequest = false
    if let request = try? SNClassifySoundRequest(classifierIdentifier: .version1) {
      request.windowDuration = CMTime(seconds: 1.0, preferredTimescale: 600)
      request.overlapFactor = 0.5
      if (try? analyzer.add(request, withObserver: observer)) != nil {
        hasSoundRequest = true
      }
    }

    let rmsSums = UnsafeMutablePointer<Double>.allocate(capacity: binCount)
    let rmsCounts = UnsafeMutablePointer<Int>.allocate(capacity: binCount)
    rmsSums.initialize(repeating: 0, count: binCount)
    rmsCounts.initialize(repeating: 0, count: binCount)
    defer {
      rmsSums.deinitialize(count: binCount)
      rmsSums.deallocate()
      rmsCounts.deinitialize(count: binCount)
      rmsCounts.deallocate()
    }

    var chunkBuffer: [Float] = []
    chunkBuffer.reserveCapacity(Self.audioChunkSampleCount)
    var totalFramesProcessed: AVAudioFramePosition = 0
    var maxEnergySamplesObserved = false
    let maxSourceFrames = AVAudioFramePosition(
      max(1, Int64(ceil(maxSourceOffsetSeconds * Self.audioSampleRate)))
    )

    let processChunk: ([Float], AVAudioFramePosition) -> Void = { samples, startFrame in
      guard !samples.isEmpty else {
        return
      }

      var validSampleCount = 0
      var sampleOffset = 0
      while sampleOffset < samples.count {
        let frameIndex = startFrame + AVAudioFramePosition(sampleOffset)
        let sourceSeconds = Double(frameIndex) / Self.audioSampleRate
        let absoluteSourceSeconds = firstSourceSeconds + sourceSeconds
        guard absoluteSourceSeconds < cappedSourceEnd else {
          break
        }

        let playbackSeconds = Self.playbackOffset(forSourceSeconds: sourceSeconds, clip: clip)
        guard playbackSeconds < clip.untrimmedDuration, playbackSeconds < maxPlaybackDuration else {
          break
        }

        maxEnergySamplesObserved = true
        let binIndex = min(
          binCount - 1,
          max(0, Int(floor(playbackSeconds / ClipHighlightProfile.binDuration)))
        )

        let remainingInSample = samples.count - sampleOffset
        let remainingBeforeCap = Int(
          max(
            1,
            Int64(ceil((cappedSourceEnd - absoluteSourceSeconds) * Self.audioSampleRate))
          )
        )
        let take = min(remainingInSample, min(512, remainingBeforeCap))
        var sumSquares: Double = 0
        for local in 0..<take {
          let sample = Double(samples[sampleOffset + local])
          sumSquares += sample * sample
        }

        rmsSums[binIndex] += sumSquares
        rmsCounts[binIndex] += take
        sampleOffset += take
        validSampleCount = sampleOffset
      }

      if hasSoundRequest && validSampleCount > 0 {
        let frameCount = AVAudioFrameCount(validSampleCount)
        if let pcmBuffer = AVAudioPCMBuffer(pcmFormat: analysisFormat, frameCapacity: frameCount),
          let channelData = pcmBuffer.floatChannelData?[0]
        {
          pcmBuffer.frameLength = frameCount
          samples.withUnsafeBufferPointer { pointer in
            if let base = pointer.baseAddress {
              channelData.update(from: base, count: validSampleCount)
            }
          }
          analyzer.analyze(pcmBuffer, atAudioFramePosition: startFrame)
        }
      }
    }

    withExtendedLifetime(observer) {
      while reader.status == .reading {
        if Task.isCancelled {
          reader.cancelReading()
          break
        }

        let didRead = autoreleasepool { () -> Bool in
          guard let sampleBuffer = trackOutput.copyNextSampleBuffer() else {
            return false
          }

          guard let blockBuffer = CMSampleBufferGetDataBuffer(sampleBuffer) else {
            return true
          }

          var length = 0
          var dataPointer: UnsafeMutablePointer<Int8>?
          let status = CMBlockBufferGetDataPointer(
            blockBuffer,
            atOffset: 0,
            lengthAtOffsetOut: nil,
            totalLengthOut: &length,
            dataPointerOut: &dataPointer
          )
          guard status == kCMBlockBufferNoErr, let dataPointer, length >= MemoryLayout<Float>.size
          else {
            return true
          }

          let floatCount = length / MemoryLayout<Float>.size
          var reachedSourceCap = false
          dataPointer.withMemoryRebound(to: Float.self, capacity: floatCount) { floatPointer in
            var index = 0
            while index < floatCount {
              let queuedFrames = totalFramesProcessed + AVAudioFramePosition(chunkBuffer.count)
              let remainingAllowed = Int(max(0, maxSourceFrames - queuedFrames))
              if remainingAllowed == 0 {
                reachedSourceCap = true
                break
              }

              let needed = Self.audioChunkSampleCount - chunkBuffer.count
              let available = min(floatCount - index, remainingAllowed)
              let copyCount = min(needed, available)
              let slice = UnsafeBufferPointer(
                start: floatPointer.advanced(by: index),
                count: copyCount
              )
              chunkBuffer.append(contentsOf: slice)
              index += copyCount

              if chunkBuffer.count == Self.audioChunkSampleCount {
                processChunk(chunkBuffer, totalFramesProcessed)
                totalFramesProcessed += AVAudioFramePosition(chunkBuffer.count)
                chunkBuffer.removeAll(keepingCapacity: true)
              }
            }
          }

          if reachedSourceCap {
            return false
          } else {
            return true
          }
        }

        if !didRead {
          break
        }
      }

      if !Task.isCancelled && !chunkBuffer.isEmpty {
        processChunk(chunkBuffer, totalFramesProcessed)
        chunkBuffer.removeAll(keepingCapacity: false)
      }

      if hasSoundRequest {
        analyzer.completeAnalysis()
        analyzer.removeAllRequests()
      }
    }

    if reader.status == .reading {
      reader.cancelReading()
    }

    guard maxEnergySamplesObserved else {
      return nil
    }

    let soundBoosts = observer.snapshotScores()
    var scores: [Double] = []
    scores.reserveCapacity(binCount)
    for index in 0..<binCount {
      let rmsScore: Double
      let count = rmsCounts[index]
      if count > 0 {
        let rms = sqrt(rmsSums[index] / Double(count))
        let dbfs = 20.0 * log10(max(1e-6, rms))
        // Map -52 dBFS (quiet room) through -6 dBFS (loud speech/laughter) onto 0...1.
        rmsScore = max(0.0, min(1.0, (dbfs + 52.0) / 46.0))
      } else {
        rmsScore = 0.0
      }

      let soundBoost = soundBoosts[index]
      let combined: Double
      if soundBoost > 0 {
        combined = max(rmsScore * 0.9, (0.50 * rmsScore) + (0.50 * soundBoost))
      } else {
        combined = rmsScore * 0.9
      }

      scores.append(max(0.0, min(1.0, combined)))
    }

    return scores
  }

  // MARK: - Helpers

  static func soundBoost(for identifier: String, confidence: Double) -> Double {
    guard confidence.isFinite, confidence >= minimumSoundConfidence else {
      return 0.0
    }

    let normalized = identifier.lowercased()
    for keyword in highPrioritySoundKeywords {
      if normalized.contains(keyword) {
        return min(1.0, 0.70 + (confidence * 0.30))
      }
    }

    for keyword in mediumPrioritySoundKeywords {
      if normalized.contains(keyword) {
        return min(0.75, 0.45 + (confidence * 0.30))
      }
    }

    return 0.0
  }

  static func sourceAudioAnalysisRange(
    for clip: ClipItem,
    maxPlaybackDuration: TimeInterval
  ) -> (start: CMTime, firstSourceSeconds: TimeInterval, cappedSourceEnd: TimeInterval) {
    let clampedPlayback = max(0, min(clip.untrimmedDuration, maxPlaybackDuration))
    if clip.hasTimeScaling,
      let segments = clip.scaledSegments,
      let firstSegment = segments.first,
      let lastSegment = segments.last
    {
      let firstSource = firstSegment.sourceRange.start
      let firstSourceSeconds = max(0, firstSource.seconds)
      let lastSourceEnd = max(firstSourceSeconds, lastSegment.sourceRange.end.seconds)
      let requestedSourceEnd = sourceSeconds(
        forPlaybackOffset: clampedPlayback,
        clip: clip
      )
      let cappedSourceEnd = min(lastSourceEnd, max(firstSourceSeconds, requestedSourceEnd))
      return (firstSource, firstSourceSeconds, cappedSourceEnd)
    } else if clip.sourceVideoTimeRange.isValid {
      let firstSourceSeconds = max(0, clip.sourceVideoTimeRange.start.seconds)
      let clampedLength = min(
        clampedPlayback,
        max(0, clip.sourceVideoTimeRange.duration.seconds)
      )
      return (
        clip.sourceVideoTimeRange.start,
        firstSourceSeconds,
        firstSourceSeconds + clampedLength
      )
    } else {
      return (.zero, 0, clampedPlayback)
    }
  }

  private static func sourceSeconds(forPlaybackOffset playbackOffset: TimeInterval, clip: ClipItem)
    -> TimeInterval
  {
    let baseStart: TimeInterval
    if clip.sourceVideoTimeRange.isValid {
      baseStart = max(0, clip.sourceVideoTimeRange.start.seconds)
    } else {
      baseStart = 0
    }

    guard let segments = clip.scaledSegments, !segments.isEmpty else {
      return baseStart + max(0, playbackOffset)
    }

    var targetCursor: TimeInterval = 0
    for segment in segments {
      let segmentSource = max(0, segment.sourceRange.duration.seconds)
      let segmentTarget = max(0, segment.targetDuration.seconds)
      guard segmentSource > 0, segmentTarget > 0 else {
        continue
      }

      if playbackOffset <= targetCursor + segmentTarget {
        let fraction = max(0, min(1, (playbackOffset - targetCursor) / segmentTarget))
        return max(0, segment.sourceRange.start.seconds) + (segmentSource * fraction)
      }

      targetCursor += segmentTarget
    }

    if let last = segments.last {
      return max(0, last.sourceRange.end.seconds)
    } else {
      return baseStart + max(0, playbackOffset)
    }
  }

  fileprivate static func playbackOffset(forSourceSeconds sourceSeconds: TimeInterval, clip: ClipItem)
    -> TimeInterval
  {
    guard let segments = clip.scaledSegments, !segments.isEmpty else {
      return max(0, sourceSeconds)
    }

    return TimeScaledSegment.targetOffset(forSourceOffset: sourceSeconds, in: segments)
  }
}

private nonisolated final class HighlightSoundObserver: NSObject, SNResultsObserving,
  @unchecked Sendable
{
  private let lock = NSLock()
  private let binCount: Int
  private let clip: ClipItem
  private let firstSourceSeconds: TimeInterval
  private let cappedSourceEnd: TimeInterval
  private let maxPlaybackDuration: TimeInterval
  private var binBoosts: [Double]

  init(
    binCount: Int,
    clip: ClipItem,
    firstSourceSeconds: TimeInterval,
    cappedSourceEnd: TimeInterval,
    maxPlaybackDuration: TimeInterval
  ) {
    self.binCount = max(1, binCount)
    self.clip = clip
    self.firstSourceSeconds = firstSourceSeconds
    self.cappedSourceEnd = cappedSourceEnd
    self.maxPlaybackDuration = maxPlaybackDuration
    self.binBoosts = Array(repeating: 0.0, count: max(1, binCount))
    super.init()
  }

  func request(_ request: SNRequest, didProduce result: SNResult) {
    guard let classificationResult = result as? SNClassificationResult else {
      return
    }

    var bestBoost = 0.0
    for classification in classificationResult.classifications {
      let boost = SmartHighlightAnalyzer.soundBoost(
        for: classification.identifier,
        confidence: classification.confidence
      )
      if boost > bestBoost {
        bestBoost = boost
      }
    }

    guard bestBoost > 0 else {
      return
    }

    let range = classificationResult.timeRange
    let startSource = max(0, range.start.seconds)
    guard firstSourceSeconds + startSource < cappedSourceEnd else {
      return
    }

    let maxSourceOffset = max(0, cappedSourceEnd - firstSourceSeconds)
    let endSource = min(maxSourceOffset, max(startSource, range.end.seconds))
    guard endSource > startSource else {
      return
    }

    let startPlayback = SmartHighlightAnalyzer.playbackOffset(
      forSourceSeconds: startSource,
      clip: clip
    )
    guard startPlayback < clip.untrimmedDuration, startPlayback < maxPlaybackDuration else {
      return
    }

    let rawEndPlayback = SmartHighlightAnalyzer.playbackOffset(
      forSourceSeconds: endSource,
      clip: clip
    )
    let playbackCap = min(clip.untrimmedDuration, maxPlaybackDuration)
    let endPlayback = min(playbackCap, max(startPlayback, rawEndPlayback))
    guard endPlayback > startPlayback else {
      return
    }

    let firstIndex = max(0, Int(floor(startPlayback / ClipHighlightProfile.binDuration)))
    let lastIndex = min(
      binCount - 1,
      Int(floor(max(startPlayback, endPlayback - 0.0001) / ClipHighlightProfile.binDuration))
    )
    guard firstIndex <= lastIndex else {
      return
    }

    lock.withLock {
      for index in firstIndex...lastIndex {
        if bestBoost > binBoosts[index] {
          binBoosts[index] = bestBoost
        }
      }
    }
  }

  func request(_ request: SNRequest, didFailWithError error: Error) {
    // Gracefully fall back to RMS loudness and visual signals.
  }

  func requestDidComplete(_ request: SNRequest) {
    // No action needed.
  }

  func snapshotScores() -> [Double] {
    return lock.withLock {
      return binBoosts
    }
  }
}
