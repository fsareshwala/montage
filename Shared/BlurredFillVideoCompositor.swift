import AVFoundation
import CoreGraphics
import CoreImage
import CoreMedia
import CoreVideo
import Foundation
import UIKit

/// Formatted per-clip date and optional reverse-geocoded location text overlaid in the corner.
public nonisolated struct ClipStampContent: Sendable, Equatable, Hashable {
  public let dateLine: String?
  public let locationLine: String?

  public init?(
    creationDate: Date?,
    placeName: String?,
    locale: Locale = .autoupdatingCurrent
  ) {
    let resolvedDateLine: String?
    if let creationDate {
      let formatted = creationDate.formatted(
        Date.FormatStyle(date: .abbreviated, time: .omitted).locale(locale)
      ).trimmingCharacters(in: .whitespacesAndNewlines)
      if formatted.isEmpty {
        resolvedDateLine = nil
      } else {
        resolvedDateLine = formatted
      }
    } else {
      resolvedDateLine = nil
    }

    let resolvedLocationLine: String?
    if let placeName {
      let trimmed = placeName.trimmingCharacters(in: .whitespacesAndNewlines)
      if trimmed.isEmpty {
        resolvedLocationLine = nil
      } else {
        resolvedLocationLine = trimmed
      }
    } else {
      resolvedLocationLine = nil
    }

    guard resolvedDateLine != nil || resolvedLocationLine != nil else {
      return nil
    }

    self.dateLine = resolvedDateLine
    self.locationLine = resolvedLocationLine
  }
}

/// Renders resolution-independent corner stamp overlays at `1.0` pixel scale with a bounded cache
/// so Share Extension memory remains well under 120 MB across repeated frames.
nonisolated enum ClipStampRenderer {
  private struct StampCacheKey: Hashable, Sendable {
    let stamp: ClipStampContent
    let canvasWidth: Int
    let canvasHeight: Int
  }

  private static let maxCacheEntries = 32
  private static let imageCache = LockedValue<[StampCacheKey: CIImage]>([:])

  static func overlayImage(
    for stamp: ClipStampContent,
    outputSize: CGSize
  ) -> CIImage? {
    guard outputSize.width >= 16, outputSize.height >= 16 else {
      return nil
    }

    let referenceDimension = min(outputSize.width, outputSize.height)
    let margin = max(6.0, (referenceDimension * 0.042).rounded())
    let cacheKey = StampCacheKey(
      stamp: stamp,
      canvasWidth: Int(outputSize.width.rounded()),
      canvasHeight: Int(outputSize.height.rounded())
    )

    if let cached = imageCache.value[cacheKey] {
      return cached.transformed(by: CGAffineTransform(translationX: margin, y: margin))
    }

    guard let rendered = renderStampImage(for: stamp, outputSize: outputSize, margin: margin) else {
      return nil
    }

    imageCache.withLock { storage in
      if storage.count >= maxCacheEntries {
        storage.removeAll()
      }

      storage[cacheKey] = rendered
    }
    return rendered.transformed(by: CGAffineTransform(translationX: margin, y: margin))
  }

  private static func renderStampImage(
    for stamp: ClipStampContent,
    outputSize: CGSize,
    margin: CGFloat
  ) -> CIImage? {
    let referenceDimension = min(outputSize.width, outputSize.height)
    let dateFontSize = max(9.0, (referenceDimension * 0.032).rounded())
    let locationFontSize = max(8.0, (dateFontSize * 0.85).rounded())
    let horizontalPadding = max(5.0, (dateFontSize * 0.45).rounded())
    let verticalPadding = max(3.0, (dateFontSize * 0.28).rounded())
    let lineSpacing = max(1.0, (dateFontSize * 0.12).rounded())
    let cornerRadius = max(4.0, (dateFontSize * 0.34).rounded())
    let maxContentWidth = max(
      24.0,
      outputSize.width - (margin * 2.0) - (horizontalPadding * 2.0)
    )

    let paragraphStyle = NSMutableParagraphStyle()
    paragraphStyle.lineBreakMode = .byTruncatingTail

    let shadow = NSShadow()
    shadow.shadowColor = UIColor(white: 0.0, alpha: 0.55)
    shadow.shadowBlurRadius = max(1.5, dateFontSize * 0.12)
    shadow.shadowOffset = CGSize(width: 0, height: 1)

    let primaryFont = roundedFont(ofSize: dateFontSize, weight: .semibold)
    let secondaryFont = roundedFont(ofSize: locationFontSize, weight: .medium)

    var lines: [NSAttributedString] = []
    if let dateLine = stamp.dateLine {
      lines.append(
        NSAttributedString(
          string: dateLine,
          attributes: [
            .font: primaryFont,
            .foregroundColor: UIColor.white,
            .paragraphStyle: paragraphStyle,
            .shadow: shadow,
          ]
        )
      )
    }

    if let locationLine = stamp.locationLine {
      let font: UIFont
      let color: UIColor
      if lines.isEmpty {
        font = primaryFont
        color = UIColor.white
      } else {
        font = secondaryFont
        color = UIColor(white: 1.0, alpha: 0.90)
      }

      lines.append(
        NSAttributedString(
          string: locationLine,
          attributes: [
            .font: font,
            .foregroundColor: color,
            .paragraphStyle: paragraphStyle,
            .shadow: shadow,
          ]
        )
      )
    }

    guard !lines.isEmpty else {
      return nil
    }

    var measuredSizes: [CGSize] = []
    measuredSizes.reserveCapacity(lines.count)
    var widestLine: CGFloat = 0
    var totalTextHeight: CGFloat = 0

    for (index, line) in lines.enumerated() {
      let bounds = line.boundingRect(
        with: CGSize(width: maxContentWidth, height: dateFontSize * 2.0),
        options: [.usesLineFragmentOrigin, .usesFontLeading],
        context: nil
      ).integral
      let lineSize = CGSize(
        width: min(maxContentWidth, max(1.0, bounds.width)),
        height: max(1.0, bounds.height)
      )
      measuredSizes.append(lineSize)
      widestLine = max(widestLine, lineSize.width)
      totalTextHeight += lineSize.height
      if index > 0 {
        totalTextHeight += lineSpacing
      }
    }

    let boxWidth = ceil(widestLine + (horizontalPadding * 2.0))
    let boxHeight = ceil(totalTextHeight + (verticalPadding * 2.0))
    let boxSize = CGSize(width: boxWidth, height: boxHeight)

    let format = UIGraphicsImageRendererFormat()
    format.scale = 1.0
    format.opaque = false

    let renderer = UIGraphicsImageRenderer(size: boxSize, format: format)
    let uiImage = renderer.image { _ in
      let pillRect = CGRect(origin: .zero, size: boxSize)
      UIColor(white: 0.0, alpha: 0.36).setFill()
      UIBezierPath(roundedRect: pillRect, cornerRadius: cornerRadius).fill()

      var cursorY = verticalPadding
      for (index, line) in lines.enumerated() {
        let size = measuredSizes[index]
        line.draw(in: CGRect(x: horizontalPadding, y: cursorY, width: size.width, height: size.height))
        cursorY += size.height + lineSpacing
      }
    }

    guard let cgImage = uiImage.cgImage else {
      return nil
    }

    return CIImage(cgImage: cgImage)
  }

  private static func roundedFont(ofSize size: CGFloat, weight: UIFont.Weight) -> UIFont {
    let baseFont = UIFont.systemFont(ofSize: size, weight: weight)
    if let descriptor = baseFont.fontDescriptor.withDesign(.rounded) {
      return UIFont(descriptor: descriptor, size: size)
    } else {
      return baseFont
    }
  }
}

/// Direction of subtle Ken Burns pan/zoom motion applied across a static photo slide.
nonisolated enum KenBurnsDirection: Sendable, Equatable {
  case zoomIn
  case zoomOut
}

/// Time-interpolated Ken Burns framing transform applied inside `BlurredFillVideoCompositor`
/// so static photo slides glide gently toward detected faces/subjects without black edges.
nonisolated struct KenBurnsMotionSpec: Sendable, Equatable {
  let clipTimeRange: CMTimeRange
  let startScale: CGFloat
  let endScale: CGFloat
  let startFocus: CGPoint
  let endFocus: CGPoint

  static func make(
    clipTimeRange: CMTimeRange,
    anchor: KenBurnsAnchor,
    photoSequenceIndex: Int
  ) -> KenBurnsMotionSpec {
    let direction: KenBurnsDirection
    if photoSequenceIndex % 2 == 0 {
      direction = .zoomIn
    } else {
      direction = .zoomOut
    }

    let startScale: CGFloat
    let endScale: CGFloat
    if direction == .zoomIn {
      startScale = 1.01
      endScale = 1.09
    } else {
      startScale = 1.09
      endScale = 1.01
    }

    let dx = anchor.x - 0.5
    let dy = anchor.y - 0.5
    let startFocus: CGPoint
    let endFocus: CGPoint
    if hypot(dx, dy) >= 0.04 {
      let nearCenter = CGPoint(x: 0.5 + (dx * 0.35), y: 0.5 + (dy * 0.35))
      let subject = CGPoint(x: anchor.x, y: anchor.y)
      if direction == .zoomIn {
        startFocus = nearCenter
        endFocus = subject
      } else {
        startFocus = subject
        endFocus = nearCenter
      }
    } else {
      let sign: CGFloat
      if (photoSequenceIndex / 2) % 2 == 0 {
        sign = 1.0
      } else {
        sign = -1.0
      }

      let driftX: CGFloat = 0.06 * sign
      let driftY: CGFloat = -0.03
      startFocus = CGPoint(x: 0.5 - driftX, y: 0.5 - driftY)
      endFocus = CGPoint(x: 0.5 + driftX, y: 0.5 + driftY)
    }

    return KenBurnsMotionSpec(
      clipTimeRange: clipTimeRange,
      startScale: startScale,
      endScale: endScale,
      startFocus: startFocus,
      endFocus: endFocus
    )
  }

  /// Returns a Core Image bottom-left transform zooming and panning within `foregroundBounds`.
  func transform(in foregroundBounds: CGRect, at compositionTime: CMTime) -> CGAffineTransform {
    let rawProgress: CGFloat
    let durationSeconds = clipTimeRange.duration.seconds
    if durationSeconds > 0 {
      let elapsedSeconds = CMTimeSubtract(compositionTime, clipTimeRange.start).seconds
      rawProgress = CGFloat(max(0.0, min(1.0, elapsedSeconds / durationSeconds)))
    } else {
      rawProgress = 0.0
    }

    let smooth = rawProgress * rawProgress * (3.0 - (2.0 * rawProgress))
    let u = (0.65 * rawProgress) + (0.35 * smooth)
    let scale = startScale + ((endScale - startScale) * u)
    let focusX = max(0.0, min(1.0, startFocus.x + ((endFocus.x - startFocus.x) * u)))
    let focusY = max(0.0, min(1.0, startFocus.y + ((endFocus.y - startFocus.y) * u)))

    let pivotX = foregroundBounds.minX + (focusX * foregroundBounds.width)
    let pivotY = foregroundBounds.minY + ((1.0 - focusY) * foregroundBounds.height)

    return CGAffineTransform(translationX: -pivotX, y: -pivotY)
      .concatenating(CGAffineTransform(scaleX: scale, y: scale))
      .concatenating(CGAffineTransform(translationX: pivotX, y: pivotY))
  }
}

/// Per-track geometry and optional corner stamp or Ken Burns metadata consumed by
/// `BlurredFillVideoCompositor`.
nonisolated struct BlurredFillLayerSpec: Sendable, Equatable {
  let trackID: CMPersistentTrackID
  let naturalSize: CGSize
  let preferredTransform: CGAffineTransform
  let needsBackgroundFill: Bool
  let stamp: ClipStampContent?
  let kenBurns: KenBurnsMotionSpec?
  let backgroundCacheID: UUID?

  init(
    trackID: CMPersistentTrackID,
    naturalSize: CGSize,
    preferredTransform: CGAffineTransform,
    needsBackgroundFill: Bool,
    stamp: ClipStampContent? = nil,
    kenBurns: KenBurnsMotionSpec? = nil,
    backgroundCacheID: UUID? = nil
  ) {
    self.trackID = trackID
    self.naturalSize = naturalSize
    self.preferredTransform = preferredTransform
    self.needsBackgroundFill = needsBackgroundFill
    self.stamp = stamp
    self.kenBurns = kenBurns
    self.backgroundCacheID = backgroundCacheID
  }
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
      if layer.kenBurns != nil {
        self.containsTweening = true
      } else {
        self.containsTweening = false
      }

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
  private static let maxBlurredBackgroundCacheEntries = 4
  private static let fullFrameCoverageEpsilon: CGFloat = 0.001

  private static let hlgColorSpace: CGColorSpace =
    CGColorSpace(name: CGColorSpace.itur_2100_HLG) ?? CGColorSpaceCreateDeviceRGB()
  private static let rec709ColorSpace: CGColorSpace =
    CGColorSpace(name: CGColorSpace.itur_709) ?? CGColorSpaceCreateDeviceRGB()

  static let sharedCIContext = CIContext(options: [
    .cacheIntermediates: false,
    .workingFormat: CIFormat.RGBAh,
  ])

  static let sourcePixelFormatList: [OSType] = [
    kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange,
    kCVPixelFormatType_420YpCbCr10BiPlanarFullRange,
    kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
    kCVPixelFormatType_420YpCbCr8BiPlanarFullRange,
    kCVPixelFormatType_64RGBAHalf,
    kCVPixelFormatType_32BGRA,
  ]

  static let renderContextPixelFormatList: [OSType] = [
    kCVPixelFormatType_64RGBAHalf,
    kCVPixelFormatType_32BGRA,
  ]

  private nonisolated struct BlurredBackgroundCacheKey: Hashable, Sendable {
    let backgroundCacheID: UUID
    let renderWidth: Int
    let renderHeight: Int
    let isHDR: Bool
  }

  private nonisolated struct BlurredBackgroundLRUState {
    var imagesByKey: [BlurredBackgroundCacheKey: CIImage] = [:]
    var accessOrder: [BlurredBackgroundCacheKey] = []

    mutating func value(for key: BlurredBackgroundCacheKey) -> CIImage? {
      guard let cached = imagesByKey[key] else {
        return nil
      }

      if let existingIndex = accessOrder.firstIndex(of: key) {
        accessOrder.remove(at: existingIndex)
      }

      accessOrder.append(key)
      return cached
    }

    mutating func insert(
      _ image: CIImage,
      for key: BlurredBackgroundCacheKey,
      maxEntries: Int
    ) {
      if let existingIndex = accessOrder.firstIndex(of: key) {
        accessOrder.remove(at: existingIndex)
      } else if accessOrder.count >= maxEntries, !accessOrder.isEmpty {
        let evictedKey = accessOrder.removeFirst()
        imagesByKey.removeValue(forKey: evictedKey)
      }

      imagesByKey[key] = image
      accessOrder.append(key)
    }

    mutating func removeAll() {
      imagesByKey.removeAll()
      accessOrder.removeAll()
    }
  }

  private let renderQueue = DispatchQueue(
    label: "com.sareshwala.faraaz.montage.blurred-fill-compositor",
    qos: .userInitiated
  )
  private let cancellationGeneration = LockedValue<UInt64>(0)
  private let renderContextStorage = LockedValue<AVVideoCompositionRenderContext?>(nil)
  private let observedSourcePixelFormatsStorage = LockedValue<Set<OSType>>([])
  private let blurredBackgroundCacheLock = NSLock()
  private var blurredBackgroundCache = BlurredBackgroundLRUState()
  private var blurredBackgroundRasterizeCounter = 0

  var cachedBlurredBackgroundCount: Int {
    return blurredBackgroundCacheLock.withLock {
      return blurredBackgroundCache.imagesByKey.count
    }
  }

  var blurredBackgroundRasterizeCount: Int {
    return blurredBackgroundCacheLock.withLock {
      return blurredBackgroundRasterizeCounter
    }
  }

  var observedSourcePixelFormats: Set<OSType> {
    return observedSourcePixelFormatsStorage.value
  }

  func clearBlurredBackgroundCache() {
    blurredBackgroundCacheLock.withLock {
      blurredBackgroundCache.removeAll()
    }
  }

  var sourcePixelBufferAttributes: [String: any Sendable]? {
    return [
      kCVPixelBufferPixelFormatTypeKey as String: Self.sourcePixelFormatList,
    ]
  }

  var requiredPixelBufferAttributesForRenderContext: [String: any Sendable] {
    return [
      kCVPixelBufferPixelFormatTypeKey as String: Self.renderContextPixelFormatList,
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
    clearBlurredBackgroundCache()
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
        colorSpace: instruction.colorSpace,
        outputSize: outputSize,
        renderRect: renderRect
      )

    case .dipToBlack(let layer, let startOpacity, let endOpacity):
      let card = renderClipCard(
        for: layer,
        request: request,
        colorSpace: instruction.colorSpace,
        outputSize: outputSize,
        renderRect: renderRect
      )
      let opacity = CGFloat(startOpacity + ((endOpacity - startOpacity) * Float(progress)))
      finalImage = Self.applyBrightnessScale(to: card, factor: opacity, cropTo: renderRect)

    case .crossDissolve(let fromLayer, let toLayer):
      let outgoing = renderClipCard(
        for: fromLayer,
        request: request,
        colorSpace: instruction.colorSpace,
        outputSize: outputSize,
        renderRect: renderRect
      )
      let incoming = renderClipCard(
        for: toLayer,
        request: request,
        colorSpace: instruction.colorSpace,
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
        colorSpace: instruction.colorSpace,
        outputSize: outputSize,
        renderRect: renderRect
      )
      let incoming = renderClipCard(
        for: toLayer,
        request: request,
        colorSpace: instruction.colorSpace,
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
    colorSpace: VideoColorSpaceConfiguration,
    outputSize: CGSize,
    renderRect: CGRect
  ) -> CIImage {
    guard let sourceBuffer = request.sourceFrame(byTrackID: layer.trackID) else {
      return CIImage(color: .black).cropped(to: renderRect)
    }

    let sourcePixelFormat = CVPixelBufferGetPixelFormatType(sourceBuffer)
    observedSourcePixelFormatsStorage.withLock { formats in
      _ = formats.insert(sourcePixelFormat)
    }

    return renderClipCard(
      for: layer,
      sourceBuffer: sourceBuffer,
      compositionTime: request.compositionTime,
      colorSpace: colorSpace,
      outputSize: outputSize,
      renderRect: renderRect
    )
  }

  func renderClipCard(
    for layer: BlurredFillLayerSpec,
    sourceBuffer: CVPixelBuffer,
    compositionTime: CMTime,
    colorSpace: VideoColorSpaceConfiguration,
    outputSize: CGSize,
    renderRect: CGRect
  ) -> CIImage {
    let sourceSize = CGSize(
      width: CVPixelBufferGetWidth(sourceBuffer),
      height: CVPixelBufferGetHeight(sourceBuffer)
    )
    guard sourceSize.width > 0, sourceSize.height > 0 else {
      return CIImage(color: .black).cropped(to: renderRect)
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
    let foregroundBounds = Self.resolvedForegroundBounds(
      rawForegroundBounds: rawForegroundBounds,
      renderRect: renderRect
    )

    let fittedForeground = clampedSource.transformed(by: foregroundCI).cropped(to: foregroundBounds)
    let foreground: CIImage
    if let kenBurns = layer.kenBurns {
      let kbTransform = kenBurns.transform(
        in: foregroundBounds,
        at: compositionTime
      )
      foreground = fittedForeground
        .clampedToExtent()
        .samplingLinear()
        .transformed(by: kbTransform)
        .cropped(to: foregroundBounds)
    } else {
      foreground = fittedForeground
    }

    let baseCard: CIImage
    if !layer.needsBackgroundFill {
      let sourcePixelFormat = CVPixelBufferGetPixelFormatType(sourceBuffer)
      let opaqueForegroundExtent = foregroundBounds.intersection(foreground.extent)
      if Self.shouldSkipBlackCanvasComposite(
        sourcePixelFormat: sourcePixelFormat,
        foregroundExtent: opaqueForegroundExtent,
        renderRect: renderRect
      ) {
        baseCard = foreground.cropped(to: renderRect)
      } else {
        let blackCanvas = CIImage(color: .black).cropped(to: renderRect)
        baseCard = foreground.composited(over: blackCanvas).cropped(to: renderRect)
      }
    } else {
      let maxDimension = max(outputSize.width, outputSize.height)
      let blurScale = min(1.0, max(0.05, Self.maxBlurWorkingDimension / max(1.0, maxDimension)))
      let blurSize = CGSize(
        width: max(2.0, (outputSize.width * blurScale).rounded()),
        height: max(2.0, (outputSize.height * blurScale).rounded())
      )
      let blurRect = CGRect(origin: .zero, size: blurSize)
      let dimmedBackground = dimmedBlurredBackgroundImage(
        for: layer,
        clampedSource: clampedSource,
        sourceSize: sourceSize,
        blurSize: blurSize,
        blurRect: blurRect,
        outputSize: outputSize,
        colorSpace: colorSpace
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

      baseCard = foreground.composited(over: background).cropped(to: renderRect)
    }

    if let stamp = layer.stamp,
      let stampOverlay = ClipStampRenderer.overlayImage(for: stamp, outputSize: outputSize)
    {
      return stampOverlay.composited(over: baseCard).cropped(to: renderRect)
    }

    return baseCard
  }

  private func dimmedBlurredBackgroundImage(
    for layer: BlurredFillLayerSpec,
    clampedSource: CIImage,
    sourceSize: CGSize,
    blurSize: CGSize,
    blurRect: CGRect,
    outputSize: CGSize,
    colorSpace: VideoColorSpaceConfiguration
  ) -> CIImage {
    let isHDR: Bool
    switch colorSpace {
    case .hdrHLG:
      isHDR = true

    case .automatic, .sdrBT709:
      isHDR = false
    }

    var cacheKey: BlurredBackgroundCacheKey?
    if let backgroundCacheID = layer.backgroundCacheID {
      let resolvedKey = BlurredBackgroundCacheKey(
        backgroundCacheID: backgroundCacheID,
        renderWidth: Int(outputSize.width.rounded()),
        renderHeight: Int(outputSize.height.rounded()),
        isHDR: isHDR
      )
      if let cached = blurredBackgroundCacheLock.withLock({
        return blurredBackgroundCache.value(for: resolvedKey)
      }) {
        return cached
      }

      cacheKey = resolvedKey
    }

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

    guard let cacheKey else {
      return dimmedBackground
    }

    let bitmapFormat: CIFormat
    if isHDR {
      bitmapFormat = .RGBAh
    } else {
      bitmapFormat = .RGBA8
    }

    let targetColorSpace = Self.outputColorSpace(for: colorSpace)
    guard
      let rasterizedCGImage = Self.sharedCIContext.createCGImage(
        dimmedBackground,
        from: blurRect,
        format: bitmapFormat,
        colorSpace: targetColorSpace
      )
    else {
      return dimmedBackground
    }

    let cachedImage = CIImage(cgImage: rasterizedCGImage)
    blurredBackgroundCacheLock.withLock {
      blurredBackgroundRasterizeCounter += 1
      blurredBackgroundCache.insert(
        cachedImage,
        for: cacheKey,
        maxEntries: Self.maxBlurredBackgroundCacheEntries
      )
    }
    return cachedImage
  }

  static func resolvedForegroundBounds(
    rawForegroundBounds: CGRect,
    renderRect: CGRect
  ) -> CGRect {
    let clippedForegroundBounds = rawForegroundBounds.intersection(renderRect)
    if clippedForegroundBounds.isNull || clippedForegroundBounds.isEmpty {
      return renderRect
    }

    if !renderRect.isNull,
      !renderRect.isEmpty,
      rawForegroundBounds.insetBy(
        dx: -fullFrameCoverageEpsilon,
        dy: -fullFrameCoverageEpsilon
      ).contains(renderRect)
    {
      return renderRect
    }

    return clippedForegroundBounds
  }

  static func shouldSkipBlackCanvasComposite(
    sourcePixelFormat: OSType,
    foregroundExtent: CGRect,
    renderRect: CGRect
  ) -> Bool {
    guard
      isOpaquePixelFormat(sourcePixelFormat),
      !foregroundExtent.isNull,
      !foregroundExtent.isEmpty,
      !renderRect.isNull,
      !renderRect.isEmpty
    else {
      return false
    }

    if foregroundExtent.insetBy(
      dx: -fullFrameCoverageEpsilon,
      dy: -fullFrameCoverageEpsilon
    ).contains(renderRect) {
      return true
    } else {
      return false
    }
  }

  static func isOpaquePixelFormat(_ pixelFormat: OSType) -> Bool {
    switch pixelFormat {
    case kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
      kCVPixelFormatType_420YpCbCr8BiPlanarFullRange,
      kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange,
      kCVPixelFormatType_420YpCbCr10BiPlanarFullRange:
      return true

    default:
      return false
    }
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

  static func outputColorSpace(
    for configuration: VideoColorSpaceConfiguration
  ) -> CGColorSpace {
    switch configuration {
    case .hdrHLG:
      return hlgColorSpace

    case .automatic, .sdrBT709:
      return rec709ColorSpace
    }
  }
}
