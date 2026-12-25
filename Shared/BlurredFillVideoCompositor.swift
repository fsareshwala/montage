import AVFoundation
import CoreGraphics
import CoreImage
import CoreMedia
import CoreVideo
import Foundation

/// Per-track geometry metadata consumed by `BlurredFillVideoCompositor`.
nonisolated struct BlurredFillLayerSpec: Sendable, Equatable {
  let trackID: CMPersistentTrackID
  let naturalSize: CGSize
  let preferredTransform: CGAffineTransform
  let needsBackgroundFill: Bool
}

/// Visual operation executed across an instruction's timeline span.
nonisolated enum BlurredFillInstructionEffect: Sendable, Equatable {
  case single(layer: BlurredFillLayerSpec)
  case dipToBlack(layer: BlurredFillLayerSpec, startOpacity: Float, endOpacity: Float)
  case crossDissolve(fromLayer: BlurredFillLayerSpec, toLayer: BlurredFillLayerSpec)
  case slide(fromLayer: BlurredFillLayerSpec, toLayer: BlurredFillLayerSpec)
}

/// Custom `AVVideoCompositionInstructionProtocol` carrying track geometry, effect timing, and
/// working color space for `BlurredFillVideoCompositor`.
nonisolated final class BlurredFillVideoCompositionInstruction: NSObject,
  AVVideoCompositionInstructionProtocol,
  @unchecked Sendable
{
  let timeRange: CMTimeRange
  let effectTimeRange: CMTimeRange
  let effect: BlurredFillInstructionEffect
  let colorSpace: VideoColorSpaceConfiguration
  let enablePostProcessing: Bool = false
  let containsTweening: Bool
  let requiredSourceTrackIDs: [NSValue]?
  let passthroughTrackID: CMPersistentTrackID = kCMPersistentTrackID_Invalid

  init(
    timeRange: CMTimeRange,
    effectTimeRange: CMTimeRange? = nil,
    effect: BlurredFillInstructionEffect,
    colorSpace: VideoColorSpaceConfiguration = .automatic
  ) {
    self.timeRange = timeRange
    self.effectTimeRange = effectTimeRange ?? timeRange
    self.effect = effect
    self.colorSpace = colorSpace

    let trackIDs: [CMPersistentTrackID]
    switch effect {
    case .single(let layer):
      self.containsTweening = false
      trackIDs = [layer.trackID]

    case .dipToBlack(let layer, _, _):
      self.containsTweening = true
      trackIDs = [layer.trackID]

    case .crossDissolve(let fromLayer, let toLayer), .slide(let fromLayer, let toLayer):
      self.containsTweening = true
      if fromLayer.trackID == toLayer.trackID {
        trackIDs = [fromLayer.trackID]
      } else {
        trackIDs = [fromLayer.trackID, toLayer.trackID]
      }
    }

    self.requiredSourceTrackIDs = trackIDs.map { trackID in
      return NSNumber(value: trackID)
    }
    super.init()
  }

  /// Returns a copy clamped to `newTimeRange` while preserving `effectTimeRange` so truncated
  /// transition instructions still interpolate at the exact original ramp progress.
  func withTimeRange(_ newTimeRange: CMTimeRange) -> BlurredFillVideoCompositionInstruction {
    return BlurredFillVideoCompositionInstruction(
      timeRange: newTimeRange,
      effectTimeRange: effectTimeRange,
      effect: effect,
      colorSpace: colorSpace
    )
  }

  /// Returns a copy targeting `newColorSpace` (for example, Rec. 709 SDR fallback).
  func withColorSpace(
    _ newColorSpace: VideoColorSpaceConfiguration
  ) -> BlurredFillVideoCompositionInstruction {
    return BlurredFillVideoCompositionInstruction(
      timeRange: timeRange,
      effectTimeRange: effectTimeRange,
      effect: effect,
      colorSpace: newColorSpace
    )
  }
}

/// Memory-bounded Core Image compositor that fills letterbox/pillarbox regions of mismatched clips
/// with a downscaled, dimmed Gaussian-blurred version of the clip itself while keeping centered
/// foreground frames sharp across cuts, transitions, HDR/SDR, and live previews.
nonisolated final class BlurredFillVideoCompositor: NSObject,
  AVVideoCompositing,
  @unchecked Sendable
{
  private static let maxBlurWorkingDimension: CGFloat = 320.0
  private static let blurRadiusFraction: CGFloat = 0.045
  private static let backgroundDimFactor: CGFloat = 0.78

  private static let sharedCIContext = CIContext(options: [
    .cacheIntermediates: false,
    .workingFormat: CIFormat.RGBAh,
  ])

  private static let pixelFormatList: [OSType] = [
    kCVPixelFormatType_64RGBAHalf,
    kCVPixelFormatType_32BGRA,
  ]

  private let renderQueue = DispatchQueue(
    label: "com.sareshwala.faraaz.montage.blurred-fill-compositor",
    qos: .userInitiated
  )
  private let cancellationGeneration = LockedValue<UInt64>(0)
  private let renderContextStorage = LockedValue<AVVideoCompositionRenderContext?>(nil)

  var sourcePixelBufferAttributes: [String: any Sendable]? {
    return [
      kCVPixelBufferPixelFormatTypeKey as String: Self.pixelFormatList,
    ]
  }

  var requiredPixelBufferAttributesForRenderContext: [String: any Sendable] {
    return [
      kCVPixelBufferPixelFormatTypeKey as String: Self.pixelFormatList,
    ]
  }

  var supportsWideColorSourceFrames: Bool {
    return true
  }

  var supportsHDRSourceFrames: Bool {
    return true
  }

  func renderContextChanged(_ newRenderContext: AVVideoCompositionRenderContext) {
    renderContextStorage.value = newRenderContext
  }

  func startRequest(_ asyncVideoCompositionRequest: AVAsynchronousVideoCompositionRequest) {
    let expectedGeneration = cancellationGeneration.value
    let requestBox = UncheckedSendableBox(asyncVideoCompositionRequest)

    renderQueue.async { [weak self] in
      guard let self else {
        requestBox.value.finishCancelledRequest()
        return
      }

      autoreleasepool {
        if self.cancellationGeneration.value != expectedGeneration {
          requestBox.value.finishCancelledRequest()
          return
        }

        self.processRequest(requestBox.value, expectedGeneration: expectedGeneration)
      }
    }
  }

  func cancelAllPendingVideoCompositionRequests() {
    cancellationGeneration.withLock { generation in
      generation &+= 1
    }
  }

  /// Converts an affine transform authored in top-left video coordinates (`+Y` down) into Core
  /// Image's bottom-left coordinate space (`+Y` up).
  static func topLeftToCoreImageTransform(
    _ topLeftTransform: CGAffineTransform,
    sourceSize: CGSize,
    destinationSize: CGSize
  ) -> CGAffineTransform {
    let sourceFlip = CGAffineTransform(scaleX: 1, y: -1)
      .concatenating(CGAffineTransform(translationX: 0, y: sourceSize.height))
    let destinationFlip = CGAffineTransform(scaleX: 1, y: -1)
      .concatenating(CGAffineTransform(translationX: 0, y: destinationSize.height))
    return sourceFlip
      .concatenating(topLeftTransform)
      .concatenating(destinationFlip)
  }

  // MARK: - Private Rendering

  private func processRequest(
    _ request: AVAsynchronousVideoCompositionRequest,
    expectedGeneration: UInt64
  ) {
    guard
      let instruction = request.videoCompositionInstruction
        as? BlurredFillVideoCompositionInstruction
    else {
      request.finish(
        with: VideoMergeError.compositionFailed("Invalid video composition instruction.")
      )
      return
    }

    guard
      let renderContext = renderContextStorage.value,
      let outputBuffer = renderContext.newPixelBuffer()
    else {
      request.finish(
        with: VideoMergeError.compositionFailed("Unable to allocate output pixel buffer.")
      )
      return
    }

    if cancellationGeneration.value != expectedGeneration {
      request.finishCancelledRequest()
      return
    }

    let outputSize = CGSize(
      width: CVPixelBufferGetWidth(outputBuffer),
      height: CVPixelBufferGetHeight(outputBuffer)
    )
    let renderRect = CGRect(origin: .zero, size: outputSize)
    let progress = Self.effectProgress(
      at: request.compositionTime,
      in: instruction.effectTimeRange
    )

    let finalImage: CIImage
    switch instruction.effect {
    case .single(let layer):
      finalImage = renderClipCard(
        for: layer,
        request: request,
        outputSize: outputSize,
        renderRect: renderRect
      )

    case .dipToBlack(let layer, let startOpacity, let endOpacity):
      let card = renderClipCard(
        for: layer,
        request: request,
        outputSize: outputSize,
        renderRect: renderRect
      )
      let opacity = CGFloat(startOpacity + ((endOpacity - startOpacity) * Float(progress)))
      finalImage = Self.applyBrightnessScale(to: card, factor: opacity, cropTo: renderRect)

    case .crossDissolve(let fromLayer, let toLayer):
      let outgoing = renderClipCard(
        for: fromLayer,
        request: request,
        outputSize: outputSize,
        renderRect: renderRect
      )
      let incoming = renderClipCard(
        for: toLayer,
        request: request,
        outputSize: outputSize,
        renderRect: renderRect
      )
      let outgoingOpacity = max(0.0, min(1.0, 1.0 - progress))
      let fadedOutgoing = Self.applyOpacity(
        to: outgoing,
        opacity: outgoingOpacity,
        cropTo: renderRect
      )
      finalImage = fadedOutgoing.composited(over: incoming).cropped(to: renderRect)

    case .slide(let fromLayer, let toLayer):
      let outgoing = renderClipCard(
        for: fromLayer,
        request: request,
        outputSize: outputSize,
        renderRect: renderRect
      )
      let incoming = renderClipCard(
        for: toLayer,
        request: request,
        outputSize: outputSize,
        renderRect: renderRect
      )
      let shiftedOutgoing = outgoing.transformed(
        by: CGAffineTransform(translationX: -progress * outputSize.width, y: 0)
      )
      let shiftedIncoming = incoming.transformed(
        by: CGAffineTransform(translationX: (1.0 - progress) * outputSize.width, y: 0)
      )
      let blackCanvas = CIImage(color: .black).cropped(to: renderRect)
      finalImage = shiftedOutgoing
        .composited(over: shiftedIncoming)
        .composited(over: blackCanvas)
        .cropped(to: renderRect)
    }

    if cancellationGeneration.value != expectedGeneration {
      request.finishCancelledRequest()
      return
    }

    let targetColorSpace = Self.outputColorSpace(for: instruction.colorSpace)
    Self.sharedCIContext.render(
      finalImage,
      to: outputBuffer,
      bounds: renderRect,
      colorSpace: targetColorSpace
    )
    request.finish(withComposedVideoFrame: outputBuffer)
  }

  private func renderClipCard(
    for layer: BlurredFillLayerSpec,
    request: AVAsynchronousVideoCompositionRequest,
    outputSize: CGSize,
    renderRect: CGRect
  ) -> CIImage {
    let blackCanvas = CIImage(color: .black).cropped(to: renderRect)
    guard let sourceBuffer = request.sourceFrame(byTrackID: layer.trackID) else {
      return blackCanvas
    }

    let sourceSize = CGSize(
      width: CVPixelBufferGetWidth(sourceBuffer),
      height: CVPixelBufferGetHeight(sourceBuffer)
    )
    guard sourceSize.width > 0, sourceSize.height > 0 else {
      return blackCanvas
    }

    let sourceImage = CIImage(cvPixelBuffer: sourceBuffer)
    let clampedSource = sourceImage.clampedToExtent()

    let foregroundTopLeft = VideoMergeEngine.normalizedTransform(
      naturalSize: sourceSize,
      preferredTransform: layer.preferredTransform,
      renderSize: outputSize
    )
    let foregroundCI = Self.topLeftToCoreImageTransform(
      foregroundTopLeft,
      sourceSize: sourceSize,
      destinationSize: outputSize
    )
    let rawForegroundBounds = CGRect(origin: .zero, size: sourceSize)
      .applying(foregroundCI)
      .standardized
      .intersection(renderRect)
    let foregroundBounds: CGRect
    if rawForegroundBounds.isNull || rawForegroundBounds.isEmpty {
      foregroundBounds = renderRect
    } else {
      foregroundBounds = rawForegroundBounds
    }

    let foreground = clampedSource.transformed(by: foregroundCI).cropped(to: foregroundBounds)

    if !layer.needsBackgroundFill {
      return foreground.composited(over: blackCanvas).cropped(to: renderRect)
    }

    let maxDimension = max(outputSize.width, outputSize.height)
    let blurScale = min(1.0, max(0.05, Self.maxBlurWorkingDimension / max(1.0, maxDimension)))
    let blurSize = CGSize(
      width: max(2.0, (outputSize.width * blurScale).rounded()),
      height: max(2.0, (outputSize.height * blurScale).rounded())
    )
    let blurRect = CGRect(origin: .zero, size: blurSize)

    let backgroundTopLeft = VideoMergeEngine.aspectFillTransform(
      naturalSize: sourceSize,
      preferredTransform: layer.preferredTransform,
      renderSize: blurSize
    )
    let backgroundCI = Self.topLeftToCoreImageTransform(
      backgroundTopLeft,
      sourceSize: sourceSize,
      destinationSize: blurSize
    )
    let downscaledBackground = clampedSource.transformed(by: backgroundCI).cropped(to: blurRect)
    let blurRadius = max(2.0, max(blurSize.width, blurSize.height) * Self.blurRadiusFraction)
    let blurredDownscaled = downscaledBackground
      .clampedToExtent()
      .applyingFilter(
        "CIGaussianBlur",
        parameters: [kCIInputRadiusKey: blurRadius]
      )
      .cropped(to: blurRect)
    let dimmedBackground = Self.applyBrightnessScale(
      to: blurredDownscaled,
      factor: Self.backgroundDimFactor,
      cropTo: blurRect
    )

    let upscale = CGAffineTransform(
      scaleX: outputSize.width / blurSize.width,
      y: outputSize.height / blurSize.height
    )
    let background = dimmedBackground
      .clampedToExtent()
      .samplingLinear()
      .transformed(by: upscale)
      .cropped(to: renderRect)

    return foreground.composited(over: background).cropped(to: renderRect)
  }

  private static func effectProgress(
    at compositionTime: CMTime,
    in timeRange: CMTimeRange
  ) -> CGFloat {
    let durationSeconds = timeRange.duration.seconds
    guard durationSeconds > 0 else {
      return 0.0
    }

    let elapsedSeconds = CMTimeSubtract(compositionTime, timeRange.start).seconds
    return CGFloat(max(0.0, min(1.0, elapsedSeconds / durationSeconds)))
  }

  private static func applyBrightnessScale(
    to image: CIImage,
    factor: CGFloat,
    cropTo bounds: CGRect
  ) -> CIImage {
    let clampedFactor = max(0.0, min(1.0, factor))
    let scaled = image.applyingFilter(
      "CIColorMatrix",
      parameters: [
        "inputRVector": CIVector(x: clampedFactor, y: 0, z: 0, w: 0),
        "inputGVector": CIVector(x: 0, y: clampedFactor, z: 0, w: 0),
        "inputBVector": CIVector(x: 0, y: 0, z: clampedFactor, w: 0),
        "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 1),
        "inputBiasVector": CIVector(x: 0, y: 0, z: 0, w: 0),
      ]
    )
    return scaled.cropped(to: bounds)
  }

  private static func applyOpacity(
    to image: CIImage,
    opacity: CGFloat,
    cropTo bounds: CGRect
  ) -> CIImage {
    let clampedOpacity = max(0.0, min(1.0, opacity))
    // Scale RGB alongside alpha because Core Image blends premultiplied RGBA buffers.
    let faded = image.applyingFilter(
      "CIColorMatrix",
      parameters: [
        "inputRVector": CIVector(x: clampedOpacity, y: 0, z: 0, w: 0),
        "inputGVector": CIVector(x: 0, y: clampedOpacity, z: 0, w: 0),
        "inputBVector": CIVector(x: 0, y: 0, z: clampedOpacity, w: 0),
        "inputAVector": CIVector(x: 0, y: 0, z: 0, w: clampedOpacity),
        "inputBiasVector": CIVector(x: 0, y: 0, z: 0, w: 0),
      ]
    )
    return faded.cropped(to: bounds)
  }

  private static func outputColorSpace(
    for configuration: VideoColorSpaceConfiguration
  ) -> CGColorSpace {
    switch configuration {
    case .hdrHLG:
      return CGColorSpace(name: CGColorSpace.itur_2100_HLG) ?? CGColorSpaceCreateDeviceRGB()

    case .automatic, .sdrBT709:
      return CGColorSpace(name: CGColorSpace.itur_709) ?? CGColorSpaceCreateDeviceRGB()
    }
  }
}
