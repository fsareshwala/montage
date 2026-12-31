import AVFoundation
import CoreGraphics
import CoreMedia
import Foundation
import Testing
import Vision

@testable import Montage

@Suite("SmartHighlightAnalyzer")
struct SmartHighlightAnalyzerTests {

  @Test("bestWindow selects the highest-scoring segment inside a clip profile")
  func bestWindowSelectsPeakSegment() {
    // 10s clip -> 20 bins of 0.5s each. Peak from 4.0s to 7.0s (bins 8...13).
    var bins = Array(repeating: 0.2, count: 20)
    for index in 8...13 {
      bins[index] = 0.95
    }

    let profile = ClipHighlightProfile(untrimmedDuration: 10.0, binScores: bins)
    let window = profile.bestWindow(targetDuration: 3.0)

    #expect(window != nil)
    if let window {
      #expect(abs(window.start - 4.0) <= 0.3)
      #expect(abs(window.end - 7.0) <= 0.3)
      #expect(abs(window.duration - 3.0) <= 0.01)
    }
  }

  @Test("bestWindow penalizes leading and trailing boundaries when sufficient slack exists")
  func bestWindowAppliesBoundaryPenalty() {
    // 10s clip, 3s target (7s slack >= 2.0s). Start edge (0...3s) slightly higher raw score (0.75)
    // than interior (4...7s, 0.70), so 0.72 boundary penalty shifts selection inside.
    var bins = Array(repeating: 0.1, count: 20)
    for index in 0..<6 {
      bins[index] = 0.75
    }

    for index in 8..<14 {
      bins[index] = 0.70
    }

    let profileWithSlack = ClipHighlightProfile(untrimmedDuration: 10.0, binScores: bins)
    let interiorWindow = profileWithSlack.bestWindow(targetDuration: 3.0)
    #expect(interiorWindow != nil)
    if let interiorWindow {
      #expect(interiorWindow.start >= 3.5)
      #expect(interiorWindow.end <= 7.5)
    }

    // 4.5s clip, 3s target (1.5s slack < 2.0s): no boundary penalty, so leading peak wins.
    let shortBins: [Double] = [0.95, 0.95, 0.95, 0.95, 0.95, 0.95, 0.2, 0.2, 0.2]
    let shortProfile = ClipHighlightProfile(untrimmedDuration: 4.5, binScores: shortBins)
    let leadingWindow = shortProfile.bestWindow(targetDuration: 3.0)
    #expect(leadingWindow != nil)
    if let leadingWindow {
      #expect(leadingWindow.start < 0.5)
    }
  }

  @Test("bestWindow returns nil for short clips and centers flat equal-score profiles")
  func bestWindowTieBreaksTowardCenterAndSkipsShortClips() {
    let exactMatch = ClipHighlightProfile.neutral(untrimmedDuration: 3.0)
    #expect(exactMatch.bestWindow(targetDuration: 3.0) == nil)

    let shorter = ClipHighlightProfile.neutral(untrimmedDuration: 2.2)
    #expect(shorter.bestWindow(targetDuration: 3.0) == nil)

    let flatTen = ClipHighlightProfile.neutral(untrimmedDuration: 10.0)
    let centered = flatTen.bestWindow(targetDuration: 4.0)
    #expect(centered != nil)
    if let centered {
      #expect(abs(centered.start - 3.0) <= 0.3)
      #expect(abs(centered.end - 7.0) <= 0.3)
    }
  }

  @Test("soundBoost prioritizes laughter and speech while filtering low confidence")
  func soundBoostScoresPriorityKeywordsAndFiltersLowConfidence() {
    let lowConfidence = SmartHighlightAnalyzer.soundBoost(for: "laughter", confidence: 0.08)
    #expect(lowConfidence == 0.0)

    let laughter = SmartHighlightAnalyzer.soundBoost(for: "baby_laughter", confidence: 0.8)
    let speech = SmartHighlightAnalyzer.soundBoost(for: "speech", confidence: 0.8)
    let wind = SmartHighlightAnalyzer.soundBoost(for: "wind_noise", confidence: 0.9)

    #expect(laughter > speech)
    #expect(speech > 0.5)
    #expect(wind == 0.0)
  }

  @Test("SmartHighlightAnalyzer prefers bright audible middle segment over dark silent edges")
  func endToEndSyntheticClipPicksBrightAudibleMiddle() async throws {
    let tempURL = FileManager.default.temporaryDirectory
      .appendingPathComponent("highlight-test-\(UUID().uuidString).mov")
    defer {
      try? FileManager.default.removeItem(at: tempURL)
    }

    try await Self.writeSyntheticThreeSegmentVideo(to: tempURL)

    let clip = ClipItem(
      fileURL: tempURL,
      duration: 9.0,
      naturalSize: CGSize(width: 160, height: 160)
    )
    let profile = await SmartHighlightAnalyzer.shared.analyzeClipProfile(for: clip)
    let best = profile.bestWindow(targetDuration: 3.0)

    #expect(profile.binScores.count >= 18)
    #expect(best != nil)
    if let best {
      let midpoint = (best.start + best.end) * 0.5
      #expect(midpoint >= 3.0 && midpoint <= 6.0)
    }
  }

  @Test("Slo-Mo audio highlight analysis maps playback cap to source range and ignores overhanging post-video audio")
  func sloMoAudioAnalysisClampsToSourceRangeAndIgnoresPostVideoOverhang() async throws {
    let tempURL = FileManager.default.temporaryDirectory
      .appendingPathComponent("highlight-slomo-overhang-\(UUID().uuidString).mov")
    defer {
      try? FileManager.default.removeItem(at: tempURL)
    }

    // 3.0s raw video track (uniform bright visual frames) + 6.0s audio track where 0...3.0s has an
    // interior tone at 1.25...1.75s (quiet at 0...1.0s and 2.0...3.0s) and 3.0...6.0s blasts full-scale
    // overhanging post-video audio.
    try await Self.writeSyntheticSloMoOverhangVideo(to: tempURL)

    let sloMoSegments = [
      TimeScaledSegment(
        sourceRange: CMTimeRange(
          start: .zero,
          duration: CMTime(seconds: 1.0, preferredTimescale: 600)
        ),
        targetDuration: CMTime(seconds: 1.0, preferredTimescale: 600)
      ),
      TimeScaledSegment(
        sourceRange: CMTimeRange(
          start: CMTime(seconds: 1.0, preferredTimescale: 600),
          duration: CMTime(seconds: 1.0, preferredTimescale: 600)
        ),
        targetDuration: CMTime(seconds: 3.8, preferredTimescale: 600)
      ),
      TimeScaledSegment(
        sourceRange: CMTimeRange(
          start: CMTime(seconds: 2.0, preferredTimescale: 600),
          duration: CMTime(seconds: 1.0, preferredTimescale: 600)
        ),
        targetDuration: CMTime(seconds: 1.0, preferredTimescale: 600)
      ),
    ]
    let sloMoClip = ClipItem(
      fileURL: tempURL,
      duration: 3.0,
      sourceVideoTimeRange: CMTimeRange(
        start: .zero,
        duration: CMTime(seconds: 3.0, preferredTimescale: 600)
      ),
      naturalSize: CGSize(width: 160, height: 160),
      nominalFrameRate: 240
    ).updatingScaledSegments(sloMoSegments)

    #expect(sloMoClip.hasTimeScaling == true)
    #expect(abs(sloMoClip.untrimmedDuration - 5.8) <= 0.01)

    let sourceWindow = SmartHighlightAnalyzer.sourceAudioAnalysisRange(
      for: sloMoClip,
      maxPlaybackDuration: SmartHighlightAnalyzer.maxAudioAnalysisDuration
    )
    #expect(abs(sourceWindow.firstSourceSeconds - 0.0) <= 0.001)
    #expect(abs(sourceWindow.cappedSourceEnd - 3.0) <= 0.001)

    // Verify a >120s stretched Slo-Mo clip maps the 120s playback cap back to source seconds (20s)
    // rather than decoding 120s of unscaled source audio.
    let longSegments = [
      TimeScaledSegment(
        sourceRange: CMTimeRange(
          start: .zero,
          duration: CMTime(seconds: 30.0, preferredTimescale: 600)
        ),
        targetDuration: CMTime(seconds: 180.0, preferredTimescale: 600)
      ),
    ]
    let longSloMoClip = ClipItem(
      fileURL: tempURL,
      duration: 30.0,
      sourceVideoTimeRange: CMTimeRange(
        start: .zero,
        duration: CMTime(seconds: 30.0, preferredTimescale: 600)
      ),
      naturalSize: CGSize(width: 160, height: 160),
      nominalFrameRate: 240
    ).updatingScaledSegments(longSegments)
    let longWindow = SmartHighlightAnalyzer.sourceAudioAnalysisRange(
      for: longSloMoClip,
      maxPlaybackDuration: SmartHighlightAnalyzer.maxAudioAnalysisDuration
    )
    #expect(abs((longWindow.cappedSourceEnd - longWindow.firstSourceSeconds) - 20.0) <= 0.01)

    let profile = await SmartHighlightAnalyzer.shared.analyzeClipProfile(for: sloMoClip)
    #expect(profile.binScores.count == 12)

    let openingQuietScore = profile.binScores[0]
    let interiorAudibleScore = profile.binScores[5]
    let finalQuietBinScore = profile.binScores[11]

    // Overhanging 3.0...6.0s blasting audio must not leak into bin 11 (5.5...5.8s playback).
    #expect(abs(finalQuietBinScore - openingQuietScore) <= 0.08)
    #expect(interiorAudibleScore > finalQuietBinScore + 0.12)
  }

  @Test("scoreVisualFrame and scoreFaces produce identical visual scores across non-face and face observations")
  func visualFrameScoringMatchesReferenceOutputsForFaceAndNonFaceFrames() throws {
    let darkImage = try #require(Self.makeTestCGImage(width: 160, height: 160, isBright: false))
    let brightSalientImage = try #require(
      Self.makeTestCGImage(width: 160, height: 160, isBright: true)
    )

    let darkScore = SmartHighlightAnalyzer.scoreVisualFrame(darkImage)
    let brightScore = SmartHighlightAnalyzer.scoreVisualFrame(brightSalientImage)
    let referenceDarkScore = Self.referenceLegacyVisualScore(for: darkImage)
    let referenceBrightScore = Self.referenceLegacyVisualScore(for: brightSalientImage)
    #expect(abs(darkScore - referenceDarkScore) <= 0.005)
    #expect(abs(brightScore - referenceBrightScore) <= 0.005)
    #expect(brightScore > darkScore)

    let darkLuma = SmartHighlightAnalyzer.meanNormalizedLuminance(of: darkImage)
    let brightLuma = SmartHighlightAnalyzer.meanNormalizedLuminance(of: brightSalientImage)
    #expect(darkLuma < 0.10)
    #expect(brightLuma > 0.70)

    // Face scoring depends strictly on VNFaceObservation geometry and capture quality (not frame luma).
    let smallFace = VNFaceObservation(boundingBox: CGRect(x: 0.4, y: 0.4, width: 0.15, height: 0.15))
    let largeFace = VNFaceObservation(boundingBox: CGRect(x: 0.25, y: 0.25, width: 0.45, height: 0.45))
    let smallFaceScore = SmartHighlightAnalyzer.scoreFaces([smallFace])
    let largeFaceScore = SmartHighlightAnalyzer.scoreFaces([smallFace, largeFace])
    let expectedSmall = min(1.0, 0.35 + (0.68 * 0.50) + min(0.20, 0.15 * 0.15 * 1.1))
    let expectedLarge = min(1.0, 0.35 + (0.68 * 0.50) + min(0.20, 0.45 * 0.45 * 1.1))
    #expect(abs(smallFaceScore - expectedSmall) <= 1e-9)
    #expect(abs(largeFaceScore - expectedLarge) <= 1e-9)
    #expect(largeFaceScore > smallFaceScore)
  }

  @Test("SmartHighlightAnalyzer returns neutral profile immediately when task is cancelled")
  func cancelledHighlightAnalysisReturnsNeutralProfile() async throws {
    let tempURL = FileManager.default.temporaryDirectory
      .appendingPathComponent("highlight-cancel-\(UUID().uuidString).mov")
    defer {
      try? FileManager.default.removeItem(at: tempURL)
    }

    try await Self.writeSyntheticThreeSegmentVideo(to: tempURL)
    let clip = ClipItem(
      fileURL: tempURL,
      duration: 9.0,
      naturalSize: CGSize(width: 160, height: 160)
    )

    let task = Task.detached {
      try? await Task.sleep(nanoseconds: 500_000_000)
      return await SmartHighlightAnalyzer.shared.analyzeClipProfile(for: clip)
    }
    task.cancel()
    let cancelledProfile = await task.value
    #expect(cancelledProfile == ClipHighlightProfile.neutral(untrimmedDuration: 9.0))
  }

  private static func makeTestCGImage(width: Int, height: Int, isBright: Bool) -> CGImage? {
    let bytesPerPixel = 4
    let bytesPerRow = width * bytesPerPixel
    var data = [UInt8](repeating: 0, count: height * bytesPerRow)
    for y in 0..<height {
      for x in 0..<width {
        let offset = (y * bytesPerRow) + (x * bytesPerPixel)
        if isBright {
          let isCenterCircle = hypot(Double(x - width / 2), Double(y - height / 2)) < 45.0
          if isCenterCircle {
            data[offset] = 250
            data[offset + 1] = 220
            data[offset + 2] = 80
          } else {
            data[offset] = 220
            data[offset + 1] = 215
            data[offset + 2] = 210
          }
        } else {
          data[offset] = 8
          data[offset + 1] = 8
          data[offset + 2] = 8
        }

        data[offset + 3] = 255
      }
    }

    guard
      let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
      let context = CGContext(
        data: &data,
        width: width,
        height: height,
        bitsPerComponent: 8,
        bytesPerRow: bytesPerRow,
        space: colorSpace,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
      )
    else {
      return nil
    }

    return context.makeImage()
  }

  private static func referenceLegacyVisualScore(for image: CGImage) -> Double {
    let handler = VNImageRequestHandler(cgImage: image, orientation: .up, options: [:])
    let brightness = SmartHighlightAnalyzer.meanNormalizedLuminance(of: image)

    let qualityRequest = VNDetectFaceCaptureQualityRequest()
    do {
      try handler.perform([qualityRequest])
      if let faces = qualityRequest.results, !faces.isEmpty {
        return SmartHighlightAnalyzer.scoreFaces(faces)
      }
    } catch {
    }

    let rectRequest = VNDetectFaceRectanglesRequest()
    do {
      try handler.perform([rectRequest])
      if let faces = rectRequest.results, !faces.isEmpty {
        return SmartHighlightAnalyzer.scoreFaces(faces)
      }
    } catch {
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

    return max(0.0, min(1.0, (0.60 * saliencyScore) + (0.40 * brightness)))
  }

  private static func writeSyntheticSloMoOverhangVideo(to outputURL: URL) async throws {
    let width = 160
    let height = 160
    let fps: Int32 = 10
    let videoSeconds = 3
    let audioSeconds = 6
    let totalVideoFrames = Int(fps) * videoSeconds

    let writer = try AVAssetWriter(outputURL: outputURL, fileType: .mov)

    let videoSettings: [String: Any] = [
      AVVideoCodecKey: AVVideoCodecType.h264,
      AVVideoWidthKey: width,
      AVVideoHeightKey: height,
    ]
    let videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
    videoInput.expectsMediaDataInRealTime = false
    let adaptor = AVAssetWriterInputPixelBufferAdaptor(
      assetWriterInput: videoInput,
      sourcePixelBufferAttributes: [
        kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_32BGRA),
        kCVPixelBufferWidthKey as String: width,
        kCVPixelBufferHeightKey as String: height,
      ]
    )
    writer.add(videoInput)

    let sampleRate = 16_000
    let audioSettings: [String: Any] = [
      AVFormatIDKey: kAudioFormatLinearPCM,
      AVSampleRateKey: sampleRate,
      AVNumberOfChannelsKey: 1,
      AVLinearPCMBitDepthKey: 16,
      AVLinearPCMIsFloatKey: false,
      AVLinearPCMIsNonInterleaved: false,
      AVLinearPCMIsBigEndianKey: false,
    ]
    let audioInput = AVAssetWriterInput(mediaType: .audio, outputSettings: audioSettings)
    audioInput.expectsMediaDataInRealTime = false
    writer.add(audioInput)

    #expect(writer.startWriting())
    writer.startSession(atSourceTime: .zero)

    let samplesPerChunk = sampleRate / Int(fps)
    let totalAudioChunks = Int(fps) * audioSeconds
    var sampleOffset = 0

    for chunkIndex in 0..<totalAudioChunks {
      if chunkIndex < totalVideoFrames {
        while !videoInput.isReadyForMoreMediaData {
          try await Task.sleep(nanoseconds: 2_000_000)
        }

        if let buffer = makeTestPixelBuffer(width: width, height: height, isBright: true) {
          let pts = CMTime(value: Int64(chunkIndex), timescale: fps)
          adaptor.append(buffer, withPresentationTime: pts)
        }

        if chunkIndex == totalVideoFrames - 1 {
          videoInput.markAsFinished()
        }
      }

      while !audioInput.isReadyForMoreMediaData {
        try await Task.sleep(nanoseconds: 2_000_000)
      }

      let sourceTimeSeconds = Double(chunkIndex) / Double(fps)
      let amplitude: Double
      if sourceTimeSeconds >= 3.0 {
        amplitude = 30_000.0
      } else if sourceTimeSeconds >= 1.25 && sourceTimeSeconds < 1.75 {
        amplitude = 8_000.0
      } else {
        amplitude = 80.0
      }

      if let sampleBuffer = makeTestAudioSampleBuffer(
        sampleRate: sampleRate,
        startSample: sampleOffset,
        sampleCount: samplesPerChunk,
        amplitude: amplitude
      ) {
        audioInput.append(sampleBuffer)
      }

      sampleOffset += samplesPerChunk
    }

    audioInput.markAsFinished()

    await withCheckedContinuation { continuation in
      writer.finishWriting {
        continuation.resume()
      }
    }

    if writer.status != .completed {
      throw writer.error ?? VideoMergeError.exportFailed("Synthetic Slo-Mo overhang video failed")
    }
  }

  private static func writeSyntheticThreeSegmentVideo(to outputURL: URL) async throws {
    let width = 160
    let height = 160
    let fps: Int32 = 10
    let totalSeconds = 9
    let totalFrames = Int(fps) * totalSeconds

    let writer = try AVAssetWriter(outputURL: outputURL, fileType: .mov)

    let videoSettings: [String: Any] = [
      AVVideoCodecKey: AVVideoCodecType.h264,
      AVVideoWidthKey: width,
      AVVideoHeightKey: height,
    ]
    let videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
    videoInput.expectsMediaDataInRealTime = false
    let adaptor = AVAssetWriterInputPixelBufferAdaptor(
      assetWriterInput: videoInput,
      sourcePixelBufferAttributes: [
        kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_32BGRA),
        kCVPixelBufferWidthKey as String: width,
        kCVPixelBufferHeightKey as String: height,
      ]
    )
    writer.add(videoInput)

    let sampleRate = 16_000
    let audioSettings: [String: Any] = [
      AVFormatIDKey: kAudioFormatLinearPCM,
      AVSampleRateKey: sampleRate,
      AVNumberOfChannelsKey: 1,
      AVLinearPCMBitDepthKey: 16,
      AVLinearPCMIsFloatKey: false,
      AVLinearPCMIsNonInterleaved: false,
      AVLinearPCMIsBigEndianKey: false,
    ]
    let audioInput = AVAssetWriterInput(mediaType: .audio, outputSettings: audioSettings)
    audioInput.expectsMediaDataInRealTime = false
    writer.add(audioInput)

    #expect(writer.startWriting())
    writer.startSession(atSourceTime: .zero)

    // Interleave video frames and audio chunks in chronological order so AVAssetWriter never
    // stalls waiting on the other media input's interleave buffer.
    let samplesPerFrame = sampleRate / Int(fps)
    let totalSamples = sampleRate * totalSeconds
    var sampleOffset = 0

    for frameIndex in 0..<totalFrames {
      let timeSeconds = Double(frameIndex) / Double(fps)
      let isActiveMiddle = timeSeconds >= 3.0 && timeSeconds < 6.0

      while !videoInput.isReadyForMoreMediaData {
        try await Task.sleep(nanoseconds: 2_000_000)
      }

      if let buffer = makeTestPixelBuffer(
        width: width,
        height: height,
        isBright: isActiveMiddle
      ) {
        let presentationTime = CMTime(value: Int64(frameIndex), timescale: fps)
        adaptor.append(buffer, withPresentationTime: presentationTime)
      }

      let count = min(samplesPerFrame, totalSamples - sampleOffset)
      if count > 0 {
        while !audioInput.isReadyForMoreMediaData {
          try await Task.sleep(nanoseconds: 2_000_000)
        }

        if let sampleBuffer = makeTestAudioSampleBuffer(
          sampleRate: sampleRate,
          startSample: sampleOffset,
          sampleCount: count,
          audible: isActiveMiddle
        ) {
          audioInput.append(sampleBuffer)
        }

        sampleOffset += count
      }
    }

    videoInput.markAsFinished()
    audioInput.markAsFinished()

    await withCheckedContinuation { continuation in
      writer.finishWriting {
        continuation.resume()
      }
    }

    if writer.status != .completed {
      throw writer.error ?? VideoMergeError.exportFailed("Synthetic highlight test video failed")
    }
  }

  private static func makeTestPixelBuffer(
    width: Int,
    height: Int,
    isBright: Bool
  ) -> CVPixelBuffer? {
    var pixelBuffer: CVPixelBuffer?
    let status = CVPixelBufferCreate(
      kCFAllocatorDefault,
      width,
      height,
      kCVPixelFormatType_32BGRA,
      nil,
      &pixelBuffer
    )
    guard status == kCVReturnSuccess, let pixelBuffer else {
      return nil
    }

    CVPixelBufferLockBaseAddress(pixelBuffer, [])
    defer {
      CVPixelBufferUnlockBaseAddress(pixelBuffer, [])
    }

    guard let baseAddress = CVPixelBufferGetBaseAddress(pixelBuffer) else {
      return nil
    }

    let bytesPerRow = CVPixelBufferGetBytesPerRow(pixelBuffer)
    let pointer = baseAddress.assumingMemoryBound(to: UInt8.self)
    for y in 0..<height {
      for x in 0..<width {
        let offset = (y * bytesPerRow) + (x * 4)
        if isBright {
          let isCenterCircle = hypot(Double(x - width / 2), Double(y - height / 2)) < 45.0
          if isCenterCircle {
            pointer[offset] = 80
            pointer[offset + 1] = 220
            pointer[offset + 2] = 250
          } else {
            pointer[offset] = 210
            pointer[offset + 1] = 215
            pointer[offset + 2] = 220
          }
        } else {
          pointer[offset] = 8
          pointer[offset + 1] = 8
          pointer[offset + 2] = 8
        }

        pointer[offset + 3] = 255
      }
    }

    return pixelBuffer
  }

  private static func makeTestAudioSampleBuffer(
    sampleRate: Int,
    startSample: Int,
    sampleCount: Int,
    audible: Bool
  ) -> CMSampleBuffer? {
    let amplitude: Double
    if audible {
      amplitude = 20_000.0
    } else {
      amplitude = 0.0
    }

    return makeTestAudioSampleBuffer(
      sampleRate: sampleRate,
      startSample: startSample,
      sampleCount: sampleCount,
      amplitude: amplitude
    )
  }

  private static func makeTestAudioSampleBuffer(
    sampleRate: Int,
    startSample: Int,
    sampleCount: Int,
    amplitude: Double
  ) -> CMSampleBuffer? {
    var asbd = AudioStreamBasicDescription(
      mSampleRate: Float64(sampleRate),
      mFormatID: kAudioFormatLinearPCM,
      mFormatFlags: kLinearPCMFormatFlagIsSignedInteger | kLinearPCMFormatFlagIsPacked,
      mBytesPerPacket: 2,
      mFramesPerPacket: 1,
      mBytesPerFrame: 2,
      mChannelsPerFrame: 1,
      mBitsPerChannel: 16,
      mReserved: 0
    )

    var formatDescription: CMAudioFormatDescription?
    guard
      CMAudioFormatDescriptionCreate(
        allocator: kCFAllocatorDefault,
        asbd: &asbd,
        layoutSize: 0,
        layout: nil,
        magicCookieSize: 0,
        magicCookie: nil,
        extensions: nil,
        formatDescriptionOut: &formatDescription
      ) == noErr,
      let formatDescription
    else {
      return nil
    }

    var samples = [Int16](repeating: 0, count: sampleCount)
    if amplitude > 0 {
      let frequency = 440.0
      for index in 0..<sampleCount {
        let t = Double(startSample + index) / Double(sampleRate)
        samples[index] = Int16(amplitude * sin(2.0 * .pi * frequency * t))
      }
    }

    let dataSize = sampleCount * MemoryLayout<Int16>.size
    var blockBuffer: CMBlockBuffer?
    guard
      CMBlockBufferCreateWithMemoryBlock(
        allocator: kCFAllocatorDefault,
        memoryBlock: nil,
        blockLength: dataSize,
        blockAllocator: kCFAllocatorDefault,
        customBlockSource: nil,
        offsetToData: 0,
        dataLength: dataSize,
        flags: 0,
        blockBufferOut: &blockBuffer
      ) == kCMBlockBufferNoErr,
      let blockBuffer
    else {
      return nil
    }

    let copyStatus = samples.withUnsafeBytes { bytes -> OSStatus in
      guard let base = bytes.baseAddress else {
        return kCMBlockBufferBadOffsetParameterErr
      }

      return CMBlockBufferReplaceDataBytes(
        with: base,
        blockBuffer: blockBuffer,
        offsetIntoDestination: 0,
        dataLength: dataSize
      )
    }
    guard copyStatus == kCMBlockBufferNoErr else {
      return nil
    }

    var sampleBuffer: CMSampleBuffer?
    let pts = CMTime(value: Int64(startSample), timescale: CMTimeScale(sampleRate))
    let status = CMAudioSampleBufferCreateReadyWithPacketDescriptions(
      allocator: kCFAllocatorDefault,
      dataBuffer: blockBuffer,
      formatDescription: formatDescription,
      sampleCount: sampleCount,
      presentationTimeStamp: pts,
      packetDescriptions: nil,
      sampleBufferOut: &sampleBuffer
    )
    if status == noErr {
      return sampleBuffer
    } else {
      return nil
    }
  }
}
