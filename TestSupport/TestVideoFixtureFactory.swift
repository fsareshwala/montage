import AVFoundation
import CoreAudioTypes
import CoreGraphics
import CoreMedia
import CoreVideo
import Foundation

/// Generates real synthetic QuickTime `.mov` video fixtures on disk using `AVAssetWriter`
/// so video merging, transitions, orientation normalization, auto-trim, and Share Extension
/// loading can be verified end-to-end without external binary assets.
enum TestVideoFixtureFactory {
  private static let audioSampleRate: Double = 44_100
  private static let audioChunkSize = 4_410  // 0.1s chunks at 44.1 kHz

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
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let outputURL = directory.appendingPathComponent(filename)
    try? FileManager.default.removeItem(at: outputURL)

    let writer = try AVAssetWriter(outputURL: outputURL, fileType: .mov)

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
    videoInput.transform = transform

    let audioInput: AVAssetWriterInput?
    if includeAudio {
      let audioSettings: [String: Any] = [
        AVFormatIDKey: kAudioFormatMPEG4AAC,
        AVNumberOfChannelsKey: 1,
        AVSampleRateKey: Int(audioSampleRate),
        AVEncoderBitRateKey: 64_000,
      ]
      audioInput = AVAssetWriterInput(mediaType: .audio, outputSettings: audioSettings)
    } else {
      audioInput = nil
    }

    let pixelBuffer = try makeSolidPixelBuffer(width: width, height: height, color: color)
    let totalFrames = max(1, Int((duration * Double(fps)).rounded()))
    let effectiveAudioDuration = audioDuration ?? duration

    if #available(iOS 27, *) {
      try await writeModern(
        writer: writer,
        videoInput: videoInput,
        audioInput: audioInput,
        pixelBuffer: pixelBuffer,
        totalFrames: totalFrames,
        fps: fps,
        duration: effectiveAudioDuration,
        audioStartOffsetSamples: max(0, audioStartOffsetSamples),
        audioSineAmplitude: audioSineAmplitude
      )
    } else {
      try await writeLegacy(
        writer: writer,
        videoInput: videoInput,
        audioInput: audioInput,
        pixelBuffer: pixelBuffer,
        totalFrames: totalFrames,
        fps: fps,
        duration: effectiveAudioDuration,
        audioStartOffsetSamples: max(0, audioStartOffsetSamples),
        audioSineAmplitude: audioSineAmplitude
      )
    }

    await writer.finishWriting()
    if writer.status != .completed {
      throw FixtureError.writerFailed(writer.error?.localizedDescription ?? "finishWriting failed")
    }

    return outputURL
  }

  @available(iOS 27, *)
  private static func writeModern(
    writer: AVAssetWriter,
    videoInput: AVAssetWriterInput,
    audioInput: AVAssetWriterInput?,
    pixelBuffer: CVPixelBuffer,
    totalFrames: Int,
    fps: Int32,
    duration: TimeInterval,
    audioStartOffsetSamples: Int,
    audioSineAmplitude: Double
  ) async throws {
    let videoReceiver = writer.inputPixelBufferReceiver(
      for: videoInput,
      pixelBufferAttributes: nil
    )
    let audioReceiver = audioInput.map { writer.inputReceiver(for: $0) }

    try writer.start()
    writer.startSession(atSourceTime: .zero)

    let readOnlyFrame = CVReadOnlyPixelBuffer(unsafeBuffer: pixelBuffer)

    if let audioReceiver {
      let totalSamples = Int((duration * audioSampleRate).rounded())
      let formatDescription = try makePCMFormatDescription(sampleRate: audioSampleRate)
      var frameIndex = 0
      var audioOffset = 0

      // Interleave video frames and audio chunks in presentation-time order on one task so
      // neither receiver outruns AVAssetWriter's interleave buffer or races on readiness wakeups.
      while frameIndex < totalFrames || audioOffset < totalSamples {
        let nextVideoSeconds: Double
        if frameIndex < totalFrames {
          nextVideoSeconds = Double(frameIndex) / Double(fps)
        } else {
          nextVideoSeconds = .infinity
        }

        let nextAudioSeconds: Double
        if audioOffset < totalSamples {
          nextAudioSeconds = Double(audioStartOffsetSamples + audioOffset) / audioSampleRate
        } else {
          nextAudioSeconds = .infinity
        }

        if nextVideoSeconds <= nextAudioSeconds {
          let pts = CMTime(value: CMTimeValue(frameIndex), timescale: fps)
          try await videoReceiver.append(readOnlyFrame, with: pts)
          frameIndex += 1
        } else {
          let (sampleBuffer, sampleCount) = try makeAudioChunk(
            formatDescription: formatDescription,
            offset: audioOffset,
            startOffsetSamples: audioStartOffsetSamples,
            totalSamples: totalSamples,
            sineAmplitude: audioSineAmplitude
          )
          let readySample = CMReadySampleBuffer(unsafeBuffer: sampleBuffer)
          try await audioReceiver.append(readySample)
          audioOffset += sampleCount
        }
      }

      videoReceiver.finish()
      audioReceiver.finish()
    } else {
      for frameIndex in 0..<totalFrames {
        let pts = CMTime(value: CMTimeValue(frameIndex), timescale: fps)
        try await videoReceiver.append(readOnlyFrame, with: pts)
      }

      videoReceiver.finish()
    }
  }

  private static func writeLegacy(
    writer: AVAssetWriter,
    videoInput: AVAssetWriterInput,
    audioInput: AVAssetWriterInput?,
    pixelBuffer: CVPixelBuffer,
    totalFrames: Int,
    fps: Int32,
    duration: TimeInterval,
    audioStartOffsetSamples: Int,
    audioSineAmplitude: Double
  ) async throws {
    let adaptor = AVAssetWriterInputPixelBufferAdaptor(
      assetWriterInput: videoInput,
      sourcePixelBufferAttributes: nil
    )
    writer.add(videoInput)
    if let audioInput {
      writer.add(audioInput)
    }

    guard writer.startWriting() else {
      throw FixtureError.writerFailed(writer.error?.localizedDescription ?? "startWriting failed")
    }

    writer.startSession(atSourceTime: .zero)

    let videoBox = LegacySendableBox(videoInput)
    let adaptorBox = LegacySendableBox(adaptor)
    let bufferBox = LegacySendableBox(pixelBuffer)

    try await withThrowingTaskGroup(of: Void.self) { group in
      group.addTask {
        let queue = DispatchQueue(label: "TestVideoFixtureFactory.video")
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
          var frameIndex = 0
          var finished = false
          videoBox.value.requestMediaDataWhenReady(on: queue) {
            while videoBox.value.isReadyForMoreMediaData && frameIndex < totalFrames {
              let pts = CMTime(value: CMTimeValue(frameIndex), timescale: fps)
              _ = adaptorBox.value.append(bufferBox.value, withPresentationTime: pts)
              frameIndex += 1
            }

            if frameIndex >= totalFrames, !finished {
              finished = true
              videoBox.value.markAsFinished()
              continuation.resume()
            }
          }
        }
      }

      if let audioInput {
        let audioBox = LegacySendableBox(audioInput)
        group.addTask {
          let totalSamples = Int((duration * audioSampleRate).rounded())
          let formatDescription = try makePCMFormatDescription(sampleRate: audioSampleRate)
          let queue = DispatchQueue(label: "TestVideoFixtureFactory.audio")

          try await withCheckedThrowingContinuation {
            (continuation: CheckedContinuation<Void, Error>) in
            var offset = 0
            var finished = false
            audioBox.value.requestMediaDataWhenReady(on: queue) {
              do {
                while audioBox.value.isReadyForMoreMediaData && offset < totalSamples {
                  let (sampleBuffer, sampleCount) = try makeAudioChunk(
                    formatDescription: formatDescription,
                    offset: offset,
                    startOffsetSamples: audioStartOffsetSamples,
                    totalSamples: totalSamples,
                    sineAmplitude: audioSineAmplitude
                  )
                  _ = audioBox.value.append(sampleBuffer)
                  offset += sampleCount
                }

                if offset >= totalSamples, !finished {
                  finished = true
                  audioBox.value.markAsFinished()
                  continuation.resume()
                }
              } catch {
                if !finished {
                  finished = true
                  audioBox.value.markAsFinished()
                  continuation.resume(throwing: error)
                }
              }
            }
          }
        }
      }

      try await group.waitForAll()
    }
  }

  private static func makeAudioChunk(
    formatDescription: CMAudioFormatDescription,
    offset: Int,
    startOffsetSamples: Int,
    totalSamples: Int,
    sineAmplitude: Double
  ) throws -> (sampleBuffer: CMSampleBuffer, sampleCount: Int) {
    let sampleCount = min(audioChunkSize, totalSamples - offset)
    let pts = CMTime(
      value: CMTimeValue(startOffsetSamples + offset),
      timescale: CMTimeScale(audioSampleRate)
    )
    let sampleBuffer = try makeAudioSampleBuffer(
      formatDescription: formatDescription,
      sampleCount: sampleCount,
      sampleOffset: offset,
      sineAmplitude: sineAmplitude,
      presentationTimeStamp: pts
    )
    return (sampleBuffer, sampleCount)
  }

  private final class LegacySendableBox<Value>: @unchecked Sendable {
    let value: Value

    init(_ value: Value) {
      self.value = value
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
    defer { CVPixelBufferUnlockBaseAddress(buffer, []) }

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

  private static func makePCMFormatDescription(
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
      let angularStep = (2.0 * Double.pi * frequency) / audioSampleRate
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
}
