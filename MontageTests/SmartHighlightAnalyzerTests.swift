import AVFoundation
import CoreGraphics
import CoreMedia
import Foundation
import Testing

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
    if audible {
      let frequency = 440.0
      let amplitude = 20_000.0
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
