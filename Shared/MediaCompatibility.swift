import AVFoundation
import CoreGraphics
import CoreMedia
import Foundation
import Photos
import UICompatibility
import UIKit
import UniformTypeIdentifiers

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
}

/// Single-API exporter for `AVComposition` assets that hides the difference between
/// iOS 18+'s `states(updateInterval:)` / `export(to:as:)` API and iOS 15–17's `export()` API.
public nonisolated final class VideoAssetExporter: VideoAssetExporting {
  public static let shared = VideoAssetExporter()

  public init() {}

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
    guard let session = AVAssetExportSession(asset: composition, presetName: presetName) else {
      throw VideoMergeError.exportFailed("Preset \(presetName) unavailable.")
    }

    session.videoComposition = videoComposition
    session.audioMix = audioMix
    session.shouldOptimizeForNetworkUse = false
    if let timeRange {
      session.timeRange = timeRange
    }

    if #available(iOS 18, *) {
      try await exportModern(
        session: session,
        outputURL: outputURL,
        fileType: fileType,
        onProgress: onProgress
      )
    } else {
      try await exportLegacy(
        session: session,
        outputURL: outputURL,
        fileType: fileType,
        onProgress: onProgress
      )
    }
  }

  @available(iOS 18, *)
  private func exportModern(
    session: AVAssetExportSession,
    outputURL: URL,
    fileType: AVFileType,
    onProgress: @escaping @Sendable (Double) -> Void
  ) async throws {
    let progressTask = Task {
      for await state in session.states(updateInterval: 0.1) {
        if case .exporting(let progress) = state {
          onProgress(progress.fractionCompleted)
        }
      }
    }

    do {
      try await session.export(to: outputURL, as: fileType)
      progressTask.cancel()
      onProgress(1.0)
    } catch {
      progressTask.cancel()
      throw error
    }
  }

  private func exportLegacy(
    session: AVAssetExportSession,
    outputURL: URL,
    fileType: AVFileType,
    onProgress: @escaping @Sendable (Double) -> Void
  ) async throws {
    session.outputURL = outputURL
    session.outputFileType = fileType

    // `AVAssetExportSession`'s `progress` and `cancelExport()` are safe to access
    // concurrently while an export is running.
    let sessionBox = UncheckedSendableBox(session)
    let progressTask = Task {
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
}

// MARK: - Video Thumbnail Generator Compatibility

/// Single-API thumbnail generator that uses `AVAssetImageGenerator.image(at:)` on iOS 16+
/// and `generateCGImagesAsynchronously(forTimes:)` on iOS 15.
public nonisolated final class VideoThumbnailGenerator: Sendable {
  public static let shared = VideoThumbnailGenerator()

  public init() {}

  public func generateThumbnail(
    for asset: AVAsset,
    at time: CMTime = .zero,
    maximumSize: CGSize
  ) async -> UIImage? {
    let generator = AVAssetImageGenerator(asset: asset)
    generator.appliesPreferredTrackTransform = true
    generator.maximumSize = maximumSize
    generator.requestedTimeToleranceBefore = CMTime(seconds: 0.5, preferredTimescale: 600)
    generator.requestedTimeToleranceAfter = CMTime(seconds: 0.5, preferredTimescale: 600)

    if #available(iOS 16, *) {
      guard let result = try? await generator.image(at: time) else {
        return nil
      }

      return UIImage(cgImage: result.image)
    } else {
      let generatorBox = UncheckedSendableBox(generator)
      let cgImage: CGImage? = await withTaskCancellationHandler {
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
      return cgImage.map(UIImage.init(cgImage:))
    }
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
    instructions: [AVVideoCompositionInstruction],
    colorSpace: VideoColorSpaceConfiguration = .automatic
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
        customVideoCompositorClass: nil,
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
    "heic",
    "heif",
    "jpeg",
    "jpg",
    "png",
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
