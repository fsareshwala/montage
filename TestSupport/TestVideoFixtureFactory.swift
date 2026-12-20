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
