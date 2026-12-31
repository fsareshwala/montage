import AVFoundation
import CoreAudioTypes
import CoreGraphics
import CoreImage
import CoreLocation
import CoreMedia
import CoreVideo
import Foundation
import Photos
import Testing
import UniformTypeIdentifiers

@testable import Montage

extension MediaPipelineTests.VideoMergeEngineTests {

  private func makeTempDirectory() throws -> URL {
    try TestVideoFixtureFactory.makeTempDirectory(named: "MontageEngineTests")
  }

  private func makeClipItem(
    from url: URL,
    duration: TimeInterval,
    size: CGSize = CGSize(width: 160, height: 90),
    transform: CGAffineTransform = .identity
  ) -> ClipItem {
    ClipItem(
      fileURL: url,
      duration: duration,
      naturalSize: size,
      preferredTransform: transform
    )
  }

  // MARK: - Transform Normalization

  @Test("normalizedTransform preserves matching landscape dimensions exactly")
  func normalizedTransformMatchingLandscape() {
    let natural = CGSize(width: 1920, height: 1080)
    let render = CGSize(width: 1920, height: 1080)
    let transform = VideoMergeEngine.normalizedTransform(
      naturalSize: natural,
      preferredTransform: .identity,
      renderSize: render
    )

    let resultRect = CGRect(origin: .zero, size: natural).applying(transform)
    #expect(abs(resultRect.minX) < 0.5)
    #expect(abs(resultRect.minY) < 0.5)
    #expect(abs(resultRect.width - 1920) < 0.5)
    #expect(abs(resultRect.height - 1080) < 0.5)
  }

  @Test(
    "normalizedTransform normalizes 90-degree rotated iPhone portrait video onto portrait canvas")
  func normalizedTransformPortraitRotation() {
    let natural = CGSize(width: 1920, height: 1080)
    let preferred = CGAffineTransform(rotationAngle: .pi / 2)
    let render = CGSize(width: 1080, height: 1920)

    let transform = VideoMergeEngine.normalizedTransform(
      naturalSize: natural,
      preferredTransform: preferred,
      renderSize: render
    )

    let resultRect = CGRect(origin: .zero, size: natural).applying(transform)
    #expect(abs(resultRect.minX) < 0.5)
    #expect(abs(resultRect.minY) < 0.5)
    #expect(abs(resultRect.width - 1080) < 0.5)
    #expect(abs(resultRect.height - 1920) < 0.5)
  }

  @Test("normalizedTransform letterboxes landscape clip centered inside portrait canvas")
  func normalizedTransformLandscapeInsidePortrait() {
    let natural = CGSize(width: 1920, height: 1080)
    let render = CGSize(width: 1080, height: 1920)

    let transform = VideoMergeEngine.normalizedTransform(
      naturalSize: natural,
      preferredTransform: .identity,
      renderSize: render
    )

    let resultRect = CGRect(origin: .zero, size: natural).applying(transform)
    let expectedHeight = 1080.0 * (1080.0 / 1920.0)  // 607.5
    let expectedMinY = (1920.0 - expectedHeight) / 2.0  // 656.25

    #expect(abs(resultRect.minX) < 0.5)
    #expect(abs(resultRect.minY - expectedMinY) < 0.5)
    #expect(abs(resultRect.width - 1080) < 0.5)
    #expect(abs(resultRect.height - expectedHeight) < 0.5)
  }

  @Test("normalizedTransform pillarboxes portrait clip centered inside landscape canvas")
  func normalizedTransformPortraitInsideLandscape() {
    let natural = CGSize(width: 1080, height: 1920)
    let render = CGSize(width: 1920, height: 1080)

    let transform = VideoMergeEngine.normalizedTransform(
      naturalSize: natural,
      preferredTransform: .identity,
      renderSize: render
    )

    let resultRect = CGRect(origin: .zero, size: natural).applying(transform)
    let expectedWidth = 1080.0 * (1080.0 / 1920.0)  // 607.5
    let expectedMinX = (1920.0 - expectedWidth) / 2.0  // 656.25

    #expect(abs(resultRect.minX - expectedMinX) < 0.5)
    #expect(abs(resultRect.minY) < 0.5)
    #expect(abs(resultRect.width - expectedWidth) < 0.5)
    #expect(abs(resultRect.height - 1080) < 0.5)
  }

  @Test("normalizedTransform handles 180-degree rotation and zero-size inputs safely")
  func normalizedTransform180AndZeroSize() {
    let natural = CGSize(width: 1280, height: 720)
    let render = CGSize(width: 1280, height: 720)
    let rotated = VideoMergeEngine.normalizedTransform(
      naturalSize: natural,
      preferredTransform: CGAffineTransform(rotationAngle: .pi),
      renderSize: render
    )
    let rect = CGRect(origin: .zero, size: natural).applying(rotated)
    #expect(abs(rect.minX) < 0.5)
    #expect(abs(rect.minY) < 0.5)
    #expect(abs(rect.width - 1280) < 0.5)
    #expect(abs(rect.height - 720) < 0.5)

    let zeroTransform = VideoMergeEngine.normalizedTransform(
      naturalSize: .zero,
      preferredTransform: .identity,
      renderSize: render
    )
    #expect(zeroTransform == .identity)
  }

  // MARK: - ISO 6709 GPS Location Parsing

  @Test("parseISO6709Location parses coordinates with and without altitude")
  func parseISO6709ValidCoordinates() throws {
    let withAltitude = try #require(
      VideoMergeEngine.parseISO6709Location("+37.7749-122.4194+015.500/")
    )
    #expect(abs(withAltitude.coordinate.latitude - 37.7749) < 0.0001)
    #expect(abs(withAltitude.coordinate.longitude - (-122.4194)) < 0.0001)
    #expect(abs(withAltitude.altitude - 15.5) < 0.01)

    let withoutAltitude = try #require(
      VideoMergeEngine.parseISO6709Location("-33.8688+151.2093/")
    )
    #expect(abs(withoutAltitude.coordinate.latitude - (-33.8688)) < 0.0001)
    #expect(abs(withoutAltitude.coordinate.longitude - 151.2093) < 0.0001)

    let withWhitespace = try #require(
      VideoMergeEngine.parseISO6709Location("  +40.7128-074.0060/ \n")
    )
    #expect(abs(withWhitespace.coordinate.latitude - 40.7128) < 0.0001)
    #expect(abs(withWhitespace.coordinate.longitude - (-74.0060)) < 0.0001)

    let degreesMinutes = try #require(
      VideoMergeEngine.parseISO6709Location("+3746.494-12225.164/")
    )
    #expect(abs(degreesMinutes.coordinate.latitude - 37.7749) < 0.0002)
    #expect(abs(degreesMinutes.coordinate.longitude - (-122.4194)) < 0.0002)

    let degreesMinutesSeconds = try #require(
      VideoMergeEngine.parseISO6709Location("+374629.64-1222509.84+015.500CRSWGS_84/")
    )
    #expect(abs(degreesMinutesSeconds.coordinate.latitude - 37.7749) < 0.0002)
    #expect(abs(degreesMinutesSeconds.coordinate.longitude - (-122.4194)) < 0.0002)
    #expect(abs(degreesMinutesSeconds.altitude - 15.5) < 0.01)
  }

  @Test(
    "parseISO6709Location returns nil for invalid or out-of-range strings",
    arguments: [
      "",
      "invalid",
      "+37.7749",
      "37.7749, -122.4194",
      "+95.0000-122.4194/",
      "+37.7749-185.0000/",
      "+3765.00-12225.00/",
      "+374699.00-1222509.00/",
      "prefix+37.7749-122.4194/",
      "+37.7749-122.4194suffix/",
    ]
  )
  func parseISO6709InvalidStrings(input: String) {
    #expect(VideoMergeEngine.parseISO6709Location(input) == nil)
  }

  // MARK: - End-to-End Video Merging

  @Test("Instant cut merges two clips with audio into a single valid movie")
  func mergeInstantCutWithAudio() async throws {
    let dir = try makeTempDirectory()
    defer { try? FileManager.default.removeItem(at: dir) }

    let url1 = try await TestVideoFixtureFactory.makeVideo(
      in: dir, filename: "clip1.mov", size: CGSize(width: 160, height: 90),
      duration: 2.0, color: .red, includeAudio: true
    )
    let url2 = try await TestVideoFixtureFactory.makeVideo(
      in: dir, filename: "clip2.mov", size: CGSize(width: 160, height: 90),
      duration: 2.0, color: .blue, includeAudio: true
    )

    let engine = VideoMergeEngine()
    let clips = [makeClipItem(from: url1, duration: 2.0), makeClipItem(from: url2, duration: 2.0)]
    let config = MergeConfiguration()

    let outputURL = dir.appendingPathComponent("merged_none.mov")
    let phaseRecorder = LockedRecorder<MergePhase>()

    let reportedDuration = try await engine.mergeToFile(
      clips: clips,
      configuration: config,
      outputURL: outputURL,
      onPhaseChange: { phase in
        phaseRecorder.record(phase)
      }
    )

    #expect(FileManager.default.fileExists(atPath: outputURL.path))
    #expect(abs(reportedDuration - 4.0) < 0.25)

    let exportedAsset = AVURLAsset(url: outputURL)
    let exportedDuration = try await exportedAsset.load(.duration).seconds
    let videoTracks = try await exportedAsset.loadTracks(withMediaType: .video)
    let audioTracks = try await exportedAsset.loadTracks(withMediaType: .audio)

    #expect(videoTracks.count == 1)
    #expect(audioTracks.count == 1)
    #expect(abs(exportedDuration - 4.0) < 0.25)

    let videoTrack = try #require(videoTracks.first)
    let naturalSize = try await videoTrack.load(.naturalSize)
    #expect(Int(naturalSize.width) % 2 == 0)
    #expect(Int(naturalSize.height) % 2 == 0)
    #expect(abs(naturalSize.width - 160) < 1)
    #expect(abs(naturalSize.height - 90) < 1)

    let phases = phaseRecorder.snapshot()
    #expect(phases.contains(.preparing))
    #expect(phases.contains(.merging(1.0)))
  }

  @Test("Passthrough fast path activates for homogeneous clips and preserves rotated portrait output")
  func passthroughEligibilityAndRotatedPortraitMerge() async throws {
    let dir = try makeTempDirectory()
    defer { try? FileManager.default.removeItem(at: dir) }

    let portraitTransform = CGAffineTransform(rotationAngle: .pi / 2)
    let portrait1 = try await TestVideoFixtureFactory.makeVideo(
      in: dir,
      filename: "p1.mov",
      size: CGSize(width: 160, height: 90),
      duration: 2.0,
      color: .red,
      transform: portraitTransform,
      includeAudio: true
    )
    let portrait2 = try await TestVideoFixtureFactory.makeVideo(
      in: dir,
      filename: "p2.mov",
      size: CGSize(width: 160, height: 90),
      duration: 2.0,
      color: .blue,
      transform: portraitTransform,
      includeAudio: true
    )
    let landscape = try await TestVideoFixtureFactory.makeVideo(
      in: dir,
      filename: "l1.mov",
      size: CGSize(width: 160, height: 90),
      duration: 2.0,
      color: .green,
      transform: .identity,
      includeAudio: true
    )
    let smallerPortrait = try await TestVideoFixtureFactory.makeVideo(
      in: dir,
      filename: "p_small.mov",
      size: CGSize(width: 96, height: 64),
      duration: 2.0,
      color: .red,
      transform: portraitTransform,
      includeAudio: true
    )
    let silentPortrait = try await TestVideoFixtureFactory.makeVideo(
      in: dir,
      filename: "p_silent.mov",
      size: CGSize(width: 160, height: 90),
      duration: 2.0,
      color: .blue,
      transform: portraitTransform,
      includeAudio: false
    )

    let p1Clip = makeClipItem(
      from: portrait1,
      duration: 2.0,
      size: CGSize(width: 160, height: 90),
      transform: portraitTransform
    )
    let p2Clip = makeClipItem(
      from: portrait2,
      duration: 2.0,
      size: CGSize(width: 160, height: 90),
      transform: portraitTransform
    )
    let landscapeClip = makeClipItem(
      from: landscape,
      duration: 2.0,
      size: CGSize(width: 160, height: 90),
      transform: .identity
    )
    let smallerClip = makeClipItem(
      from: smallerPortrait,
      duration: 2.0,
      size: CGSize(width: 96, height: 64),
      transform: portraitTransform
    )
    let silentClip = makeClipItem(
      from: silentPortrait,
      duration: 2.0,
      size: CGSize(width: 160, height: 90),
      transform: portraitTransform
    )

    let engine = VideoMergeEngine()
    let instantConfig = MergeConfiguration()

    // Homogeneous portrait clips with instant cut and no trim -> passthrough eligible.
    #expect(
      try await engine.canUsePassthroughExport(
        clips: [p1Clip, p2Clip],
        configuration: instantConfig
      ) == true
    )

    // Animated transitions -> requires video composition re-encode.
    #expect(
      try await engine.canUsePassthroughExport(
        clips: [p1Clip, p2Clip],
        configuration: MergeConfiguration(transitionStyle: .crossDissolve)
      ) == false
    )

    // Mixed orientations -> requires orientation normalization re-encode.
    #expect(
      try await engine.canUsePassthroughExport(
        clips: [p1Clip, landscapeClip],
        configuration: instantConfig
      ) == false
    )

    // Mismatched dimensions -> requires scaling re-encode.
    #expect(
      try await engine.canUsePassthroughExport(
        clips: [p1Clip, smallerClip],
        configuration: instantConfig
      ) == false
    )

    // Mixed audio presence -> requires re-encode for uniform audio track layout.
    #expect(
      try await engine.canUsePassthroughExport(
        clips: [p1Clip, silentClip],
        configuration: instantConfig
      ) == false
    )

    // Auto-trim cut -> requires re-encode for frame-accurate cut and audio fade-out.
    let long1 = try await TestVideoFixtureFactory.makeVideo(
      in: dir, filename: "long_p1.mov", size: CGSize(width: 96, height: 64),
      duration: 9.0, fps: 10, color: .red, includeAudio: true
    )
    let long2 = try await TestVideoFixtureFactory.makeVideo(
      in: dir, filename: "long_p2.mov", size: CGSize(width: 96, height: 64),
      duration: 9.0, fps: 10, color: .blue, includeAudio: true
    )
    #expect(
      try await engine.canUsePassthroughExport(
        clips: [
          makeClipItem(from: long1, duration: 9.0, size: CGSize(width: 96, height: 64)),
          makeClipItem(from: long2, duration: 9.0, size: CGSize(width: 96, height: 64)),
        ],
        configuration: MergeConfiguration(autoTrimEnabled: true, autoTrimInterval: .fifteenSeconds)
      ) == false
    )

    // Export the homogeneous rotated portrait clips and verify oriented size stays portrait.
    let outputURL = dir.appendingPathComponent("passthrough_portrait.mov")
    let reportedDuration = try await engine.mergeToFile(
      clips: [p1Clip, p2Clip],
      configuration: instantConfig,
      outputURL: outputURL
    )
    #expect(abs(reportedDuration - 4.0) < 0.25)

    let exportedAsset = AVURLAsset(url: outputURL)
    let exportedDuration = try await exportedAsset.load(.duration).seconds
    let videoTrack = try #require(try await exportedAsset.loadTracks(withMediaType: .video).first)
    let audioTracks = try await exportedAsset.loadTracks(withMediaType: .audio)
    let naturalSize = try await videoTrack.load(.naturalSize)
    let preferredTransform = try await videoTrack.load(.preferredTransform)
    let orientedSize = ClipItem.orientedSize(
      naturalSize: naturalSize,
      preferredTransform: preferredTransform
    )

    #expect(abs(exportedDuration - 4.0) < 0.25)
    #expect(audioTracks.count == 1)
    #expect(orientedSize.height > orientedSize.width)
    #expect(abs(orientedSize.width - 90) < 1)
    #expect(abs(orientedSize.height - 160) < 1)
  }

  @Test(
    "All animated transition styles export with overlapped duration and audio crossfade",
    arguments: [TransitionStyle.crossDissolve, .dipToBlack, .slide]
  )
  func mergeAnimatedTransitions(style: TransitionStyle) async throws {
    let dir = try makeTempDirectory()
    defer { try? FileManager.default.removeItem(at: dir) }

    let url1 = try await TestVideoFixtureFactory.makeVideo(
      in: dir, filename: "clip1.mov", duration: 2.0, color: .red, includeAudio: true
    )
    let url2 = try await TestVideoFixtureFactory.makeVideo(
      in: dir, filename: "clip2.mov", duration: 2.0, color: .blue, includeAudio: true
    )

    let engine = VideoMergeEngine()
    let clips = [makeClipItem(from: url1, duration: 2.0), makeClipItem(from: url2, duration: 2.0)]
    let config = MergeConfiguration(transitionStyle: style)

    let outputURL = dir.appendingPathComponent("merged_\(style.rawValue).mov")
    let reportedDuration = try await engine.mergeToFile(
      clips: clips,
      configuration: config,
      outputURL: outputURL
    )

    let expected = config.estimatedOutputDuration(for: [2.0, 2.0])  // 3.5s
    #expect(abs(reportedDuration - expected) < 0.25)

    let exportedAsset = AVURLAsset(url: outputURL)
    let exportedDuration = try await exportedAsset.load(.duration).seconds
    #expect(abs(exportedDuration - expected) < 0.25)
    #expect(try await exportedAsset.loadTracks(withMediaType: .video).count == 1)
    #expect(try await exportedAsset.loadTracks(withMediaType: .audio).count == 1)
  }

  @Test("Cross Dissolve preserves full brightness at transition midpoint without dipping toward black")
  func crossDissolvePreservesMidpointBrightness() async throws {
    let dir = try makeTempDirectory()
    defer {
      try? FileManager.default.removeItem(at: dir)
    }

    let brightWhite = TestVideoFixtureFactory.RGBAColor(r: 235, g: 235, b: 235, a: 255)
    let url1 = try await TestVideoFixtureFactory.makeVideo(
      in: dir,
      filename: "bright1.mov",
      size: CGSize(width: 160, height: 90),
      duration: 2.0,
      fps: 30,
      color: brightWhite
    )
    let url2 = try await TestVideoFixtureFactory.makeVideo(
      in: dir,
      filename: "bright2.mov",
      size: CGSize(width: 160, height: 90),
      duration: 2.0,
      fps: 30,
      color: brightWhite
    )

    let outputURL = dir.appendingPathComponent("bright_cross_dissolve.mov")
    _ = try await VideoMergeEngine().mergeToFile(
      clips: [
        makeClipItem(from: url1, duration: 2.0),
        makeClipItem(from: url2, duration: 2.0),
      ],
      configuration: MergeConfiguration(transitionStyle: .crossDissolve),
      outputURL: outputURL
    )

    let generator = AVAssetImageGenerator(asset: AVURLAsset(url: outputURL))
    generator.requestedTimeToleranceBefore = CMTime.zero
    generator.requestedTimeToleranceAfter = CMTime.zero

    let steadyFrame = try await generator.image(
      at: CMTime(seconds: 0.5, preferredTimescale: 600)
    ).image
    let midpointFrame = try await generator.image(
      at: CMTime(seconds: 1.75, preferredTimescale: 600)
    ).image

    let steadyLuma = try #require(Self.centerGreenChannel(of: steadyFrame))
    let midpointLuma = try #require(Self.centerGreenChannel(of: midpointFrame))
    #expect(steadyLuma > 200)
    #expect(abs(Int(midpointLuma) - Int(steadyLuma)) <= 12)
  }

  private static func centerGreenChannel(of image: CGImage) -> UInt8? {
    guard let rgb = centerRGB(of: image) else {
      return nil
    }

    return rgb.g
  }

  private static func centerRGB(of image: CGImage) -> (r: UInt8, g: UInt8, b: UInt8)? {
    var pixel = [UInt8](repeating: 0, count: 4)
    let colorSpace = CGColorSpaceCreateDeviceRGB()
    guard
      let context = CGContext(
        data: &pixel,
        width: 1,
        height: 1,
        bitsPerComponent: 8,
        bytesPerRow: 4,
        space: colorSpace,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
      )
    else {
      return nil
    }

    context.draw(
      image,
      in: CGRect(
        x: -CGFloat(image.width / 2),
        y: -CGFloat(image.height / 2),
        width: CGFloat(image.width),
        height: CGFloat(image.height)
      )
    )
    return (pixel[0], pixel[1], pixel[2])
  }

  @Test("Three-clip merge with cross dissolve handles alternating A/B lanes accurately")
  func mergeThreeClipsPingPongLanes() async throws {
    let dir = try makeTempDirectory()
    defer { try? FileManager.default.removeItem(at: dir) }

    let url1 = try await TestVideoFixtureFactory.makeVideo(
      in: dir, filename: "c1.mov", duration: 2.0, color: .red
    )
    let url2 = try await TestVideoFixtureFactory.makeVideo(
      in: dir, filename: "c2.mov", duration: 2.0, color: .green
    )
    let url3 = try await TestVideoFixtureFactory.makeVideo(
      in: dir, filename: "c3.mov", duration: 2.0, color: .blue
    )

    let engine = VideoMergeEngine()
    let clips = [
      makeClipItem(from: url1, duration: 2.0),
      makeClipItem(from: url2, duration: 2.0),
      makeClipItem(from: url3, duration: 2.0),
    ]
    let config = MergeConfiguration(transitionStyle: .crossDissolve)

    let outputURL = dir.appendingPathComponent("merged_3clips.mov")
    let reportedDuration = try await engine.mergeToFile(
      clips: clips,
      configuration: config,
      outputURL: outputURL
    )

    // 2 + 2 + 2 - 0.5 - 0.5 = 5.0s
    #expect(abs(reportedDuration - 5.0) < 0.25)
    let exportedDuration = try await AVURLAsset(url: outputURL).load(.duration).seconds
    #expect(abs(exportedDuration - 5.0) < 0.25)
  }

  @Test(
    "Animated transitions preserve exact instruction contiguity across non-integer VFR and NTSC timescales",
    arguments: [TransitionStyle.crossDissolve, .dipToBlack, .slide]
  )
  func mergeAnimatedTransitionsNonDivisibleTimescales(style: TransitionStyle) async throws {
    let dir = try makeTempDirectory()
    defer {
      try? FileManager.default.removeItem(at: dir)
    }

    // fps = 29 and 17 produce 600-timescale / prime-timescale durations not divisible by 3 or 6
    // (such as 1201/600 VFR ticks), which previously overflowed CMTime LCM arithmetic in dipToBlack.
    let vfrFirst = try await TestVideoFixtureFactory.makeVideo(
      in: dir,
      filename: "vfr_first.mov",
      duration: 1.82,
      fps: 17,
      color: .red,
      includeAudio: true
    )
    let vfrShortSecond = try await TestVideoFixtureFactory.makeVideo(
      in: dir,
      filename: "vfr_short_second.mov",
      duration: 0.412,
      fps: 17,
      color: .green,
      includeAudio: true
    )
    let vfrThird = try await TestVideoFixtureFactory.makeVideo(
      in: dir,
      filename: "vfr_third.mov",
      duration: 1.765,
      fps: 17,
      color: .blue,
      includeAudio: true
    )

    let firstDuration = try await AVURLAsset(url: vfrFirst).load(.duration).seconds
    let secondDuration = try await AVURLAsset(url: vfrShortSecond).load(.duration).seconds
    let thirdDuration = try await AVURLAsset(url: vfrThird).load(.duration).seconds

    let clips = [
      makeClipItem(from: vfrFirst, duration: firstDuration),
      makeClipItem(from: vfrShortSecond, duration: secondDuration),
      makeClipItem(from: vfrThird, duration: thirdDuration),
    ]
    let config = MergeConfiguration(transitionStyle: style)
    let outputURL = dir.appendingPathComponent("merged_vfr_\(style.rawValue).mov")

    let reportedDuration = try await VideoMergeEngine().mergeToFile(
      clips: clips,
      configuration: config,
      outputURL: outputURL
    )
    let expected = config.estimatedOutputDuration(
      for: [firstDuration, secondDuration, thirdDuration]
    )
    #expect(abs(reportedDuration - expected) < 0.25)

    let exportedDuration = try await AVURLAsset(url: outputURL).load(.duration).seconds
    #expect(abs(exportedDuration - expected) < 0.25)
  }

  @Test("frameDuration preserves 24, 25, 30, 50, and 60 fps camera rates on re-encoded exports")
  func palAndStandardFrameRatesPreservedOnReencode() async throws {
    #expect(VideoMergeEngine.frameDuration(forMaxNominalFrameRate: 60.0).timescale == 60)
    #expect(VideoMergeEngine.frameDuration(forMaxNominalFrameRate: 59.94).timescale == 60)
    #expect(VideoMergeEngine.frameDuration(forMaxNominalFrameRate: 50.0).timescale == 50)
    #expect(VideoMergeEngine.frameDuration(forMaxNominalFrameRate: 49.9).timescale == 50)
    #expect(VideoMergeEngine.frameDuration(forMaxNominalFrameRate: 30.0).timescale == 30)
    #expect(VideoMergeEngine.frameDuration(forMaxNominalFrameRate: 29.97).timescale == 30)
    #expect(VideoMergeEngine.frameDuration(forMaxNominalFrameRate: 25.0).timescale == 25)
    #expect(VideoMergeEngine.frameDuration(forMaxNominalFrameRate: 24.9).timescale == 25)
    #expect(VideoMergeEngine.frameDuration(forMaxNominalFrameRate: 24.0).timescale == 24)
    #expect(VideoMergeEngine.frameDuration(forMaxNominalFrameRate: 23.976).timescale == 24)
    #expect(VideoMergeEngine.frameDuration(forMaxNominalFrameRate: 15.0).timescale == 30)

    let dir = try makeTempDirectory()
    defer {
      try? FileManager.default.removeItem(at: dir)
    }

    let pal25First = try await TestVideoFixtureFactory.makeVideo(
      in: dir,
      filename: "pal25_1.mov",
      duration: 1.6,
      fps: 25,
      color: .red
    )
    let pal25Second = try await TestVideoFixtureFactory.makeVideo(
      in: dir,
      filename: "pal25_2.mov",
      duration: 1.6,
      fps: 25,
      color: .blue
    )

    let pal25Output = dir.appendingPathComponent("merged_pal25.mov")
    _ = try await VideoMergeEngine().mergeToFile(
      clips: [
        makeClipItem(from: pal25First, duration: 1.6),
        makeClipItem(from: pal25Second, duration: 1.6),
      ],
      configuration: MergeConfiguration(transitionStyle: .crossDissolve),
      outputURL: pal25Output
    )

    let exportedTrack = try #require(
      try await AVURLAsset(url: pal25Output).loadTracks(withMediaType: .video).first
    )
    let exportedFPS = try await exportedTrack.load(.nominalFrameRate)
    #expect(abs(exportedFPS - 25.0) < 0.6)
  }

  @Test("Mixed portrait and landscape clips adopt the first clip's oriented canvas size")
  func mergeMixedOrientationsFollowsClipOrder() async throws {
    let dir = try makeTempDirectory()
    defer { try? FileManager.default.removeItem(at: dir) }

    let portraitTransform = CGAffineTransform(rotationAngle: .pi / 2)
    let portraitURL = try await TestVideoFixtureFactory.makeVideo(
      in: dir,
      filename: "portrait.mov",
      size: CGSize(width: 160, height: 90),
      duration: 1.5,
      color: .red,
      transform: portraitTransform
    )
    let landscapeURL = try await TestVideoFixtureFactory.makeVideo(
      in: dir,
      filename: "landscape.mov",
      size: CGSize(width: 160, height: 90),
      duration: 1.5,
      color: .blue,
      transform: .identity
    )

    let portraitClip = makeClipItem(
      from: portraitURL, duration: 1.5, size: CGSize(width: 160, height: 90),
      transform: portraitTransform
    )
    let landscapeClip = makeClipItem(
      from: landscapeURL, duration: 1.5, size: CGSize(width: 160, height: 90),
      transform: .identity
    )

    let config = MergeConfiguration()
    let engine = VideoMergeEngine()

    // Portrait first -> portrait output (90x160)
    let portraitFirstURL = dir.appendingPathComponent("portrait_first.mov")
    _ = try await engine.mergeToFile(
      clips: [portraitClip, landscapeClip],
      configuration: config,
      outputURL: portraitFirstURL
    )
    let pfTrack = try #require(
      try await AVURLAsset(url: portraitFirstURL).loadTracks(withMediaType: .video).first
    )
    let pfSize = try await pfTrack.load(.naturalSize)
    #expect(pfSize.height > pfSize.width)
    #expect(abs(pfSize.width - 90) < 1)
    #expect(abs(pfSize.height - 160) < 1)

    // Reordered landscape first -> landscape output (160x90)
    let landscapeFirstURL = dir.appendingPathComponent("landscape_first.mov")
    _ = try await engine.mergeToFile(
      clips: [landscapeClip, portraitClip],
      configuration: config,
      outputURL: landscapeFirstURL
    )
    let lfTrack = try #require(
      try await AVURLAsset(url: landscapeFirstURL).loadTracks(withMediaType: .video).first
    )
    let lfSize = try await lfTrack.load(.naturalSize)
    #expect(lfSize.width > lfSize.height)
    #expect(abs(lfSize.width - 160) < 1)
    #expect(abs(lfSize.height - 90) < 1)
  }

  @Test("Auto-trim cuts output over 30s down to 30.0s and leaves shorter outputs untouched")
  func mergeAutoTrimThirtySeconds() async throws {
    let dir = try makeTempDirectory()
    defer { try? FileManager.default.removeItem(at: dir) }

    let config = MergeConfiguration(autoTrimEnabled: true, autoTrimInterval: .thirtySeconds)
    let engine = VideoMergeEngine()

    // Case 1: 16s + 16s = 32s -> trimmed to 30.0s (with audio fade-out)
    let long1 = try await TestVideoFixtureFactory.makeVideo(
      in: dir, filename: "long1.mov", size: CGSize(width: 96, height: 64),
      duration: 16.0, fps: 10, color: .red, includeAudio: true
    )
    let long2 = try await TestVideoFixtureFactory.makeVideo(
      in: dir, filename: "long2.mov", size: CGSize(width: 96, height: 64),
      duration: 16.0, fps: 10, color: .blue, includeAudio: true
    )
    let trimmedURL = dir.appendingPathComponent("trimmed_30s.mov")
    let trimmedReported = try await engine.mergeToFile(
      clips: [
        makeClipItem(from: long1, duration: 16.0, size: CGSize(width: 96, height: 64)),
        makeClipItem(from: long2, duration: 16.0, size: CGSize(width: 96, height: 64)),
      ],
      configuration: config,
      outputURL: trimmedURL
    )
    let trimmedActual = try await AVURLAsset(url: trimmedURL).load(.duration).seconds
    #expect(abs(trimmedReported - 30.0) < 0.1)
    #expect(abs(trimmedActual - 30.0) < 0.35)

    // Case 2: 2s + 2s = 4s (< 30s) -> left untouched at ~4.0s
    let short1 = try await TestVideoFixtureFactory.makeVideo(
      in: dir, filename: "short1.mov", duration: 2.0, color: .green
    )
    let short2 = try await TestVideoFixtureFactory.makeVideo(
      in: dir, filename: "short2.mov", duration: 2.0, color: .blue
    )
    let untouchedURL = dir.appendingPathComponent("untouched_4s.mov")
    let untouchedReported = try await engine.mergeToFile(
      clips: [
        makeClipItem(from: short1, duration: 2.0), makeClipItem(from: short2, duration: 2.0),
      ],
      configuration: config,
      outputURL: untouchedURL
    )
    let untouchedActual = try await AVURLAsset(url: untouchedURL).load(.duration).seconds
    #expect(abs(untouchedReported - 4.0) < 0.25)
    #expect(abs(untouchedActual - 4.0) < 0.25)
  }

  @Test("Auto-trim fade-out truncates and replaces overlapping transition audio crossfades cleanly")
  func mergeAutoTrimOverlappingTransitionAudioCrossfades() async throws {
    let dir = try makeTempDirectory()
    defer {
      try? FileManager.default.removeItem(at: dir)
    }

    let config = MergeConfiguration(
      transitionStyle: .crossDissolve,
      autoTrimEnabled: true,
      autoTrimInterval: .fiveSeconds
    )
    let engine = VideoMergeEngine()
    let clipSize = CGSize(width: 96, height: 64)

    // Case 1: Transition [4.4, 4.9] straddles fadeStart (4.7) of the [4.7, 5.0] auto-trim fade.
    let straddleFirst = try await TestVideoFixtureFactory.makeVideo(
      in: dir,
      filename: "straddle_4_9s.mov",
      size: clipSize,
      duration: 4.9,
      fps: 10,
      color: .red,
      includeAudio: true
    )
    let tailClip = try await TestVideoFixtureFactory.makeVideo(
      in: dir,
      filename: "tail_2s.mov",
      size: clipSize,
      duration: 2.0,
      fps: 10,
      color: .blue,
      includeAudio: true
    )

    let straddleOutputURL = dir.appendingPathComponent("trimmed_straddle_5s.mov")
    let straddleReported = try await engine.mergeToFile(
      clips: [
        makeClipItem(from: straddleFirst, duration: 4.9, size: clipSize),
        makeClipItem(from: tailClip, duration: 2.0, size: clipSize),
      ],
      configuration: config,
      outputURL: straddleOutputURL
    )
    let straddleAsset = AVURLAsset(url: straddleOutputURL)
    let straddleActual = try await straddleAsset.load(.duration).seconds
    #expect(abs(straddleReported - 5.0) < 0.1)
    #expect(abs(straddleActual - 5.0) < 0.35)
    #expect(try await straddleAsset.loadTracks(withMediaType: .audio).count == 1)

    // Case 2: Transition [4.8, 5.3] starts inside the [4.7, 5.0] auto-trim fade window.
    let lateFirst = try await TestVideoFixtureFactory.makeVideo(
      in: dir,
      filename: "late_5_3s.mov",
      size: clipSize,
      duration: 5.3,
      fps: 10,
      color: .green,
      includeAudio: true
    )
    let lateOutputURL = dir.appendingPathComponent("trimmed_late_5s.mov")
    let lateReported = try await engine.mergeToFile(
      clips: [
        makeClipItem(from: lateFirst, duration: 5.3, size: clipSize),
        makeClipItem(from: tailClip, duration: 2.0, size: clipSize),
      ],
      configuration: config,
      outputURL: lateOutputURL
    )
    let lateAsset = AVURLAsset(url: lateOutputURL)
    let lateActual = try await lateAsset.load(.duration).seconds
    #expect(abs(lateReported - 5.0) < 0.1)
    #expect(abs(lateActual - 5.0) < 0.35)
    #expect(try await lateAsset.loadTracks(withMediaType: .audio).count == 1)
  }

  @Test("Single clip trims excess footage when auto-trim is enabled and rejects ineligible clips")
  func mergeSingleClipAutoTrim() async throws {
    let dir = try makeTempDirectory()
    defer { try? FileManager.default.removeItem(at: dir) }

    let singleURL = try await TestVideoFixtureFactory.makeVideo(
      in: dir,
      filename: "single_18s.mov",
      size: CGSize(width: 96, height: 64),
      duration: 18.0,
      fps: 10,
      color: .green,
      includeAudio: true
    )
    let singleClip = makeClipItem(
      from: singleURL,
      duration: 18.0,
      size: CGSize(width: 96, height: 64)
    )

    let engine = VideoMergeEngine()

    // Eligible 18s clip with 15s auto-trim (even when an animated transition style is configured)
    // trims cleanly to 15.0s with video and audio tracks preserved.
    let trim15Config = MergeConfiguration(
      transitionStyle: .crossDissolve,
      autoTrimEnabled: true,
      autoTrimInterval: .fifteenSeconds
    )
    let outputURL = dir.appendingPathComponent("single_trimmed_15s.mov")
    let reportedDuration = try await engine.mergeToFile(
      clips: [singleClip],
      configuration: trim15Config,
      outputURL: outputURL
    )

    let exportedAsset = AVURLAsset(url: outputURL)
    let exportedDuration = try await exportedAsset.load(.duration).seconds
    #expect(abs(reportedDuration - 15.0) < 0.1)
    #expect(abs(exportedDuration - 15.0) < 0.35)
    #expect(try await exportedAsset.loadTracks(withMediaType: .video).count == 1)
    #expect(try await exportedAsset.loadTracks(withMediaType: .audio).count == 1)

    // Same 18s clip with 30s interval (shorter than one interval) -> insufficientClips.
    let trim30Config = MergeConfiguration(autoTrimEnabled: true, autoTrimInterval: .thirtySeconds)
    do {
      _ = try await engine.mergeToFile(
        clips: [singleClip],
        configuration: trim30Config,
        outputURL: dir.appendingPathComponent("ineligible_short.mov")
      )
      Issue.record("Expected insufficientClips error for single clip shorter than trim interval")
    } catch VideoMergeError.insufficientClips {
      // Expected
    }

    // Same 18s clip with Auto-Trim OFF -> insufficientClips.
    let disabledConfig = MergeConfiguration(autoTrimEnabled: false, autoTrimInterval: .fifteenSeconds)
    do {
      _ = try await engine.mergeToFile(
        clips: [singleClip],
        configuration: disabledConfig,
        outputURL: dir.appendingPathComponent("ineligible_disabled.mov")
      )
      Issue.record("Expected insufficientClips error when auto-trim is disabled")
    } catch VideoMergeError.insufficientClips {
      // Expected
    }
  }

  @Test("mergeToFile validates minimum clip count and rejects unreadable files")
  func mergeErrorHandling() async throws {
    let dir = try makeTempDirectory()
    defer { try? FileManager.default.removeItem(at: dir) }

    let engine = VideoMergeEngine()
    let config = MergeConfiguration()
    let outputURL = dir.appendingPathComponent("out.mov")

    // 0 clips -> insufficientClips
    await #expect(throws: VideoMergeError.self) {
      _ = try await engine.mergeToFile(clips: [], configuration: config, outputURL: outputURL)
    }

    // 1 clip -> insufficientClips
    let validURL = try await TestVideoFixtureFactory.makeVideo(
      in: dir, filename: "single.mov", duration: 1.0
    )
    do {
      _ = try await engine.mergeToFile(
        clips: [makeClipItem(from: validURL, duration: 1.0)],
        configuration: config,
        outputURL: outputURL
      )
      Issue.record("Expected insufficientClips error")
    } catch VideoMergeError.insufficientClips {
      // Expected
    }

    // Corrupt/non-video second file -> unreadableVideo
    let corruptURL = dir.appendingPathComponent("not_a_video.mov")
    try Data("not a valid quicktime file".utf8).write(to: corruptURL)
    do {
      _ = try await engine.mergeToFile(
        clips: [
          makeClipItem(from: validURL, duration: 1.0),
          makeClipItem(from: corruptURL, duration: 1.0),
        ],
        configuration: config,
        outputURL: outputURL
      )
      Issue.record("Expected unreadableVideo or AVFoundation error")
    } catch {
      // Expected failure on invalid movie file
    }
  }

  // MARK: - Share Extension Clip Loading and Cleanup

  @Test("loadClips extracts movie attachments, metadata, thumbnails, and cleans up temp files")
  func loadClipsFromSingleExtensionItemAndCleanup() async throws {
    let dir = try makeTempDirectory()
    defer { try? FileManager.default.removeItem(at: dir) }

    let captureDate = Date(timeIntervalSince1970: 1_735_689_600)  // 2025-01-01T00:00:00Z
    let url1 = try await TestVideoFixtureFactory.makeVideo(
      in: dir,
      filename: "IMG_0001.mov",
      duration: 1.5,
      color: .red,
      creationDate: captureDate,
      locationISO6709: "+37.7749-122.4194+015.000/"
    )
    let url2 = try await TestVideoFixtureFactory.makeVideo(
      in: dir,
      filename: "IMG_0002.mov",
      duration: 2.0,
      color: .blue
    )

    let provider1 = makeMovieItemProvider(url: url1, suggestedName: "IMG_0001")
    let provider2 = makeMovieItemProvider(url: url2, suggestedName: "IMG_0002")

    // Non-video attachment should be ignored cleanly.
    let textProvider = NSItemProvider(object: "ignored caption" as NSString)

    // Photos shares multiple selected videos as multiple attachments on one NSExtensionItem.
    let item = NSExtensionItem()
    item.attachments = [provider1, textProvider, provider2]

    let progressRecorder = LockedRecorder<(Int, Int)>()
    let engine = VideoMergeEngine()
    let loaded = try await engine.loadClips(from: [item]) { current, total in
      progressRecorder.record((current, total))
    }

    #expect(loaded.count == 2)
    #expect(abs(loaded[0].duration - 1.5) < 0.25)
    #expect(abs(loaded[1].duration - 2.0) < 0.25)
    #expect(loaded[0].thumbnail != nil)
    #expect(loaded[1].thumbnail != nil)

    // Verify metadata extracted from the first clip's QuickTime container.
    let loadedDate = try #require(loaded[0].creationDate)
    #expect(abs(loadedDate.timeIntervalSince(captureDate)) < 2.0)
    let loadedLocation = try #require(loaded[0].location)
    #expect(abs(loadedLocation.coordinate.latitude - 37.7749) < 0.001)
    #expect(abs(loadedLocation.coordinate.longitude - (-122.4194)) < 0.001)

    // Verify progress callbacks fired for (1, 2) and (2, 2).
    let recordedProgress = progressRecorder.snapshot()
    #expect(recordedProgress.count == 2)
    #expect(recordedProgress[0].0 == 1 && recordedProgress[0].1 == 2)
    #expect(recordedProgress[1].0 == 2 && recordedProgress[1].1 == 2)

    // Verify copied temp files exist and cleanupTemporaryFiles removes them and their session dir.
    let sessionDir = loaded[0].fileURL.deletingLastPathComponent()
    #expect(FileManager.default.fileExists(atPath: loaded[0].fileURL.path))
    #expect(FileManager.default.fileExists(atPath: loaded[1].fileURL.path))

    engine.cleanupTemporaryFiles(for: loaded)

    #expect(!FileManager.default.fileExists(atPath: loaded[0].fileURL.path))
    #expect(!FileManager.default.fileExists(atPath: loaded[1].fileURL.path))
    #expect(!FileManager.default.fileExists(atPath: sessionDir.path))
  }

  @Test("loadClips supports multiple NSExtensionItems and returns empty for non-video items")
  func loadClipsMultipleExtensionItemsAndEmpty() async throws {
    let dir = try makeTempDirectory()
    defer { try? FileManager.default.removeItem(at: dir) }

    let engine = VideoMergeEngine()

    let emptyItem = NSExtensionItem()
    emptyItem.attachments = [NSItemProvider(object: "just text" as NSString)]
    let emptyLoaded = try await engine.loadClips(from: [emptyItem])
    #expect(emptyLoaded.isEmpty)

    let url1 = try await TestVideoFixtureFactory.makeVideo(
      in: dir, filename: "a.mov", duration: 1.0)
    let url2 = try await TestVideoFixtureFactory.makeVideo(
      in: dir, filename: "b.mov", duration: 1.5)

    let item1 = NSExtensionItem()
    item1.attachments = [makeMovieItemProvider(url: url1)]

    let item2 = NSExtensionItem()
    item2.attachments = [makeMovieItemProvider(url: url2)]

    let loaded = try await engine.loadClips(from: [item1, item2])
    defer { engine.cleanupTemporaryFiles(for: loaded) }

    #expect(loaded.count == 2)
    #expect(abs(loaded[0].duration - 1.0) < 0.25)
    #expect(abs(loaded[1].duration - 1.5) < 0.25)
    #expect(loaded[0].fileURL.lastPathComponent == "00_a.mov")
    #expect(loaded[1].fileURL.lastPathComponent == "01_b.mov")
    #expect(loaded[0].filename == "a.mov")
    #expect(loaded[1].filename == "b.mov")
  }

  @Test("loadClips(from providers:) imports picker videos, ignores non-videos, and carries asset IDs")
  func loadClipsFromProvidersPreservesAssetIdentifiers() async throws {
    let dir = try makeTempDirectory()
    defer { try? FileManager.default.removeItem(at: dir) }

    let url = try await TestVideoFixtureFactory.makeVideo(
      in: dir,
      filename: "picked.mov",
      duration: 1.5,
      color: .green
    )

    let providers = [
      NSItemProvider(object: "not a video" as NSString),
      makeMovieItemProvider(url: url, suggestedName: "picked"),
    ]
    let identifiers: [String?] = [nil, "TEST-ASSET-ID-123"]

    let engine = VideoMergeEngine()
    let loaded = try await engine.loadClips(from: providers, assetIdentifiers: identifiers)
    defer { engine.cleanupTemporaryFiles(for: loaded) }

    #expect(loaded.count == 1)
    #expect(loaded[0].assetLocalIdentifier == "TEST-ASSET-ID-123")
    #expect(abs(loaded[0].duration - 1.5) < 0.25)
    #expect(loaded[0].thumbnail != nil)
  }

  @Test("loadClips removes its staging directory when a later attachment in the batch fails")
  func loadClipsCleansUpStagingDirectoryOnMidBatchFailure() async throws {
    let dir = try makeTempDirectory()
    defer {
      try? FileManager.default.removeItem(at: dir)
    }

    let validURL = try await TestVideoFixtureFactory.makeVideo(
      in: dir,
      filename: "first_valid.mov",
      duration: 1.0,
      color: .red
    )
    let missingURL = dir.appendingPathComponent("missing_second.mov")

    let inputRoot = VideoMergeEngine.inputStagingRootURL
    let beforeEntries = Set(
      (try? FileManager.default.contentsOfDirectory(atPath: inputRoot.path)) ?? []
    )

    let item = NSExtensionItem()
    item.attachments = [
      makeMovieItemProvider(url: validURL),
      makeMovieItemProvider(url: missingURL),
    ]

    let engine = VideoMergeEngine()
    do {
      _ = try await engine.loadClips(from: [item])
      Issue.record("Expected loadClips to fail on missing second attachment")
    } catch {
      // Expected failure after first clip was already copied into sessionDir
    }

    let afterEntries = Set(
      (try? FileManager.default.contentsOfDirectory(atPath: inputRoot.path)) ?? []
    )
    let leakedDirectories = afterEntries.subtracting(beforeEntries)
    #expect(leakedDirectories.isEmpty)

    // Cancelling during the final clip's load must also remove the newly created staging directory.
    let beforeCancelEntries = Set(
      (try? FileManager.default.contentsOfDirectory(atPath: inputRoot.path)) ?? []
    )
    let cancelHolder = LockedValue<Task<[ClipItem], Error>?>(nil)
    let cancellingProvider = NSItemProvider()
    cancellingProvider.registerFileRepresentation(
      forTypeIdentifier: UTType.movie.identifier,
      fileOptions: [],
      visibility: .all
    ) { completion in
      cancelHolder.value?.cancel()
      completion(validURL, false, nil)
      return nil
    }

    let cancelItem = NSExtensionItem()
    cancelItem.attachments = [cancellingProvider]
    let cancelledTask = Task {
      return try await engine.loadClips(from: [cancelItem])
    }
    cancelHolder.value = cancelledTask

    do {
      _ = try await cancelledTask.value
      Issue.record("Expected loadClips to throw CancellationError when cancelled on final clip")
    } catch is CancellationError {
      // Expected
    }

    let afterCancelEntries = Set(
      (try? FileManager.default.contentsOfDirectory(atPath: inputRoot.path)) ?? []
    )
    #expect(afterCancelEntries.subtracting(beforeCancelEntries).isEmpty)
  }

  @Test("loadClips clamps ClipItem duration to the video track when audio extends past an interval")
  func loadClipsAlignsDurationWithVideoTrackWhenAudioExtendsPastVideo() async throws {
    let dir = try makeTempDirectory()
    defer {
      try? FileManager.default.removeItem(at: dir)
    }

    let overhangingAudioURL = try await TestVideoFixtureFactory.makeVideo(
      in: dir,
      filename: "overhanging_audio.mov",
      size: CGSize(width: 96, height: 64),
      duration: 4.8,
      fps: 10,
      color: .blue,
      includeAudio: true,
      audioDuration: 5.4
    )

    let rawContainerDuration = try await AVURLAsset(url: overhangingAudioURL).load(.duration).seconds
    #expect(rawContainerDuration > 5.2)

    let item = NSExtensionItem()
    item.attachments = [makeMovieItemProvider(url: overhangingAudioURL)]

    let engine = VideoMergeEngine()
    let loaded = try await engine.loadClips(from: [item])
    defer {
      engine.cleanupTemporaryFiles(for: loaded)
    }

    let clip = try #require(loaded.first)
    #expect(abs(clip.duration - 4.8) < 0.15)
    #expect(clip.duration < 5.0)

    let fiveSecondTrim = MergeConfiguration(autoTrimEnabled: true, autoTrimInterval: .fiveSeconds)
    #expect(fiveSecondTrim.singleClipTrimPlan(for: clip.duration) == nil)
    #expect(fiveSecondTrim.canProcess(clipDurations: [clip.duration]) == false)
  }

  @Test("loadClips and mergeToFile honor non-zero video and audio track start times")
  func loadAndMergeClipsWithNonZeroTrackStartAndDelayedAudio() async throws {
    let dir = try makeTempDirectory()
    defer {
      try? FileManager.default.removeItem(at: dir)
    }

    let rawSourceURL = try await TestVideoFixtureFactory.makeVideo(
      in: dir,
      filename: "raw_source.mov",
      size: CGSize(width: 160, height: 90),
      duration: 2.0,
      color: .red,
      includeAudio: true
    )
    let normalSecondURL = try await TestVideoFixtureFactory.makeVideo(
      in: dir,
      filename: "normal_second.mov",
      size: CGSize(width: 160, height: 90),
      duration: 2.0,
      color: .blue,
      includeAudio: true
    )

    // Stage an edit-list .mov whose video track starts at 1.2s (duration 2.0s -> [1.2, 3.2])
    // and whose audio track starts 0.3s later at 1.5s (duration 1.7s -> [1.5, 3.2]).
    let rawAsset = AVURLAsset(url: rawSourceURL)
    let rawVideo = try #require(try await rawAsset.loadTracks(withMediaType: .video).first)
    let rawAudio = try #require(try await rawAsset.loadTracks(withMediaType: .audio).first)

    let stagedComposition = AVMutableComposition()
    let stagedVideo = try #require(
      stagedComposition.addMutableTrack(
        withMediaType: .video,
        preferredTrackID: kCMPersistentTrackID_Invalid
      )
    )
    let stagedAudio = try #require(
      stagedComposition.addMutableTrack(
        withMediaType: .audio,
        preferredTrackID: kCMPersistentTrackID_Invalid
      )
    )
    try stagedVideo.insertTimeRange(
      CMTimeRange(start: .zero, duration: CMTime(seconds: 2.0, preferredTimescale: 600)),
      of: rawVideo,
      at: CMTime(seconds: 1.2, preferredTimescale: 600)
    )
    try stagedAudio.insertTimeRange(
      CMTimeRange(start: .zero, duration: CMTime(seconds: 1.7, preferredTimescale: 600)),
      of: rawAudio,
      at: CMTime(seconds: 1.5, preferredTimescale: 600)
    )

    let offsetClipURL = dir.appendingPathComponent("offset_clip.mov")
    try await VideoAssetExporter.shared.export(
      composition: stagedComposition,
      presetName: AVAssetExportPresetPassthrough,
      videoComposition: nil,
      audioMix: nil,
      timeRange: nil,
      outputURL: offsetClipURL,
      fileType: .mov,
      onProgress: { _ in }
    )

    let offsetAsset = AVURLAsset(url: offsetClipURL)
    let offsetVideoTrack = try #require(
      try await offsetAsset.loadTracks(withMediaType: .video).first
    )
    let offsetSegments = try await offsetVideoTrack.load(.segments)
    #expect(offsetSegments.first?.isEmpty == true)

    let item = NSExtensionItem()
    item.attachments = [
      makeMovieItemProvider(url: offsetClipURL),
      makeMovieItemProvider(url: normalSecondURL),
    ]

    let engine = VideoMergeEngine()
    let loaded = try await engine.loadClips(from: [item])
    defer {
      engine.cleanupTemporaryFiles(for: loaded)
    }

    #expect(loaded.count == 2)
    #expect(loaded[0].thumbnail != nil)
    #expect(abs(loaded[0].duration - 2.0) < 0.25)

    // Verify both sequential (instant-cut) and animated transition merges strip the 1.2s empty
    // lead-in and preserve the full 2.0s active media span without tail truncation.
    let sequentialURL = dir.appendingPathComponent("merged_offset_sequential.mov")
    let sequentialDuration = try await engine.mergeToFile(
      clips: loaded,
      configuration: MergeConfiguration(),
      outputURL: sequentialURL
    )
    let sequentialExported = try await AVURLAsset(url: sequentialURL).load(.duration).seconds
    #expect(abs(sequentialDuration - 4.0) < 0.25)
    #expect(abs(sequentialExported - 4.0) < 0.25)

    let transitionURL = dir.appendingPathComponent("merged_offset_transition.mov")
    let transitionDuration = try await engine.mergeToFile(
      clips: loaded,
      configuration: MergeConfiguration(transitionStyle: .crossDissolve),
      outputURL: transitionURL
    )
    let transitionExported = try await AVURLAsset(url: transitionURL).load(.duration).seconds
    #expect(abs(transitionDuration - 3.5) < 0.25)
    #expect(abs(transitionExported - 3.5) < 0.25)
  }

  @Test("Clips with non-overlapping audio tracks prune empty composition audio lanes and export cleanly")
  func mergeClipsWithDisjointAudioTrackPrunesEmptyAudioLanes() async throws {
    let dir = try makeTempDirectory()
    defer {
      try? FileManager.default.removeItem(at: dir)
    }

    let rawSourceURL = try await TestVideoFixtureFactory.makeVideo(
      in: dir,
      filename: "disjoint_raw.mov",
      size: CGSize(width: 160, height: 90),
      duration: 3.0,
      color: .red,
      includeAudio: true
    )

    // Stage a clip whose audio track occupies [0.0s, 1.0s] while the active video track
    // starts at 2.0s ([2.0s, 5.0s]), yielding zero audio/video intersection.
    let rawAsset = AVURLAsset(url: rawSourceURL)
    let rawVideo = try #require(try await rawAsset.loadTracks(withMediaType: .video).first)
    let rawAudio = try #require(try await rawAsset.loadTracks(withMediaType: .audio).first)

    let stagedComposition = AVMutableComposition()
    let stagedVideo = try #require(
      stagedComposition.addMutableTrack(
        withMediaType: .video,
        preferredTrackID: kCMPersistentTrackID_Invalid
      )
    )
    let stagedAudio = try #require(
      stagedComposition.addMutableTrack(
        withMediaType: .audio,
        preferredTrackID: kCMPersistentTrackID_Invalid
      )
    )
    try stagedVideo.insertTimeRange(
      CMTimeRange(start: .zero, duration: CMTime(seconds: 3.0, preferredTimescale: 600)),
      of: rawVideo,
      at: CMTime(seconds: 2.0, preferredTimescale: 600)
    )
    try stagedAudio.insertTimeRange(
      CMTimeRange(start: .zero, duration: CMTime(seconds: 1.0, preferredTimescale: 600)),
      of: rawAudio,
      at: .zero
    )

    let disjointURL = dir.appendingPathComponent("disjoint_audio.mov")
    try await VideoAssetExporter.shared.export(
      composition: stagedComposition,
      presetName: AVAssetExportPresetPassthrough,
      videoComposition: nil,
      audioMix: nil,
      timeRange: nil,
      outputURL: disjointURL,
      fileType: .mov,
      onProgress: { _ in }
    )

    let clip1 = makeClipItem(from: disjointURL, duration: 3.0)
    let clip2 = makeClipItem(from: disjointURL, duration: 3.0)
    let outputURL = dir.appendingPathComponent("merged_disjoint_audio.mov")
    let config = MergeConfiguration(
      transitionStyle: .crossDissolve,
      autoTrimEnabled: true,
      autoTrimInterval: .fiveSeconds
    )

    let outputDuration = try await VideoMergeEngine().mergeToFile(
      clips: [clip1, clip2],
      configuration: config,
      outputURL: outputURL
    )
    let exportedAsset = AVURLAsset(url: outputURL)
    #expect(abs(outputDuration - 5.0) < 0.25)
    #expect(try await exportedAsset.loadTracks(withMediaType: .video).count == 1)
    #expect(try await exportedAsset.loadTracks(withMediaType: .audio).isEmpty)
  }

  @Test("loadClips preserves track transforms so ClipOrientationAudit flags mixed orientations")
  func loadClipsDetectsMixedOrientationsAndUpdatesAuditOnReorder() async throws {
    let dir = try makeTempDirectory()
    defer { try? FileManager.default.removeItem(at: dir) }

    let portraitURL = try await TestVideoFixtureFactory.makeVideo(
      in: dir,
      filename: "portrait.mov",
      size: CGSize(width: 160, height: 90),
      duration: 1.0,
      color: .red,
      transform: CGAffineTransform(rotationAngle: .pi / 2)
    )
    let landscapeURL = try await TestVideoFixtureFactory.makeVideo(
      in: dir,
      filename: "landscape.mov",
      size: CGSize(width: 160, height: 90),
      duration: 1.0,
      color: .blue,
      transform: .identity
    )
    let portraitSecondURL = try await TestVideoFixtureFactory.makeVideo(
      in: dir,
      filename: "portrait_2.mov",
      size: CGSize(width: 90, height: 160),
      duration: 1.0,
      color: .green,
      transform: .identity
    )

    let item = NSExtensionItem()
    item.attachments = [
      makeMovieItemProvider(url: portraitURL),
      makeMovieItemProvider(url: landscapeURL),
      makeMovieItemProvider(url: portraitSecondURL),
    ]

    let engine = VideoMergeEngine()
    let loaded = try await engine.loadClips(from: [item])
    defer { engine.cleanupTemporaryFiles(for: loaded) }

    #expect(loaded.count == 3)
    #expect(loaded[0].orientation == .portrait)
    #expect(loaded[1].orientation == .landscape)
    #expect(loaded[2].orientation == .portrait)

    let initialAudit = try #require(ClipOrientationAudit(clips: loaded))
    #expect(initialAudit.referenceOrientation == .portrait)
    #expect(initialAudit.hasMismatches == true)
    #expect(initialAudit.mismatchCount == 1)
    #expect(initialAudit.isMismatched(loaded[0]) == false)
    #expect(initialAudit.isMismatched(loaded[1]) == true)
    #expect(initialAudit.isMismatched(loaded[2]) == false)

    // Reordering so the landscape clip is first flips the reference orientation and mismatches.
    let reordered = [loaded[1], loaded[0], loaded[2]]
    let reorderedAudit = try #require(ClipOrientationAudit(clips: reordered))
    #expect(reorderedAudit.referenceOrientation == .landscape)
    #expect(reorderedAudit.hasMismatches == true)
    #expect(reorderedAudit.mismatchCount == 2)
    #expect(reorderedAudit.isMismatched(loaded[1]) == false)
    #expect(reorderedAudit.isMismatched(loaded[0]) == true)
    #expect(reorderedAudit.isMismatched(loaded[2]) == true)
  }

  @Test("cleanupTemporaryFile removes only the target clip inside MontageInput")
  func cleanupTemporaryFilePreservesSiblingClips() throws {
    let sessionDir = FileManager.default.temporaryDirectory
      .appendingPathComponent("MontageInput", isDirectory: true)
      .appendingPathComponent(UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: sessionDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: sessionDir) }

    let removedURL = sessionDir.appendingPathComponent("clip_0.mov")
    let remainingURL = sessionDir.appendingPathComponent("clip_1.mov")
    try Data("a".utf8).write(to: removedURL)
    try Data("b".utf8).write(to: remainingURL)

    let outsideDir = try makeTempDirectory()
    defer { try? FileManager.default.removeItem(at: outsideDir) }

    let outsideURL = outsideDir.appendingPathComponent("keep.mov")
    try Data("c".utf8).write(to: outsideURL)

    let removedClip = makeClipItem(from: removedURL, duration: 2.0)
    let remainingClip = makeClipItem(from: remainingURL, duration: 2.0)
    let outsideClip = makeClipItem(from: outsideURL, duration: 2.0)

    let engine = VideoMergeEngine()
    engine.cleanupTemporaryFile(for: removedClip)

    #expect(!FileManager.default.fileExists(atPath: removedURL.path))
    #expect(FileManager.default.fileExists(atPath: remainingURL.path))
    #expect(FileManager.default.fileExists(atPath: sessionDir.path))

    // Files outside MontageInput are untouched by single-clip cleanup.
    engine.cleanupTemporaryFile(for: outsideClip)
    #expect(FileManager.default.fileExists(atPath: outsideURL.path))

    // Full session cleanup removes remaining files and the MontageInput session directory
    // while leaving any files outside MontageInput untouched.
    engine.cleanupTemporaryFiles(for: [removedClip, remainingClip, outsideClip])
    #expect(!FileManager.default.fileExists(atPath: remainingURL.path))
    #expect(!FileManager.default.fileExists(atPath: sessionDir.path))
    #expect(FileManager.default.fileExists(atPath: outsideURL.path))
    #expect(FileManager.default.fileExists(atPath: outsideDir.path))
  }

  @Test("cleanupStaleTemporaryFiles removes abandoned items older than cutoff and keeps fresh ones")
  func cleanupStaleTemporaryFilesRemovesOnlyStaleItems() throws {
    let dir = try makeTempDirectory()
    defer { try? FileManager.default.removeItem(at: dir) }

    let staleExport = dir.appendingPathComponent("Montage-stale.mov")
    let freshExport = dir.appendingPathComponent("Montage-fresh.mov")
    let staleSessionDir = dir.appendingPathComponent("stale-session", isDirectory: true)
    let freshSessionDir = dir.appendingPathComponent("fresh-session", isDirectory: true)

    try Data("old".utf8).write(to: staleExport)
    try Data("new".utf8).write(to: freshExport)
    try FileManager.default.createDirectory(at: staleSessionDir, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: freshSessionDir, withIntermediateDirectories: true)
    try Data("nested".utf8).write(to: staleSessionDir.appendingPathComponent("clip.mov"))

    let now = Date()
    let twoHoursAgo = now.addingTimeInterval(-7200)
    let fiveMinutesAgo = now.addingTimeInterval(-300)

    try FileManager.default.setAttributes(
      [.modificationDate: twoHoursAgo],
      ofItemAtPath: staleExport.path
    )
    try FileManager.default.setAttributes(
      [.modificationDate: twoHoursAgo],
      ofItemAtPath: staleSessionDir.path
    )
    try FileManager.default.setAttributes(
      [.modificationDate: fiveMinutesAgo],
      ofItemAtPath: freshExport.path
    )
    try FileManager.default.setAttributes(
      [.modificationDate: fiveMinutesAgo],
      ofItemAtPath: freshSessionDir.path
    )

    VideoMergeEngine.cleanupStaleTemporaryFiles(
      olderThan: 3600,
      now: now,
      directories: [dir]
    )

    #expect(!FileManager.default.fileExists(atPath: staleExport.path))
    #expect(!FileManager.default.fileExists(atPath: staleSessionDir.path))
    #expect(FileManager.default.fileExists(atPath: freshExport.path))
    #expect(FileManager.default.fileExists(atPath: freshSessionDir.path))
  }

  @Test("cleanupStaleTemporaryFiles preserves cross-process live sessions with fresh lock-free heartbeats and sweeps expired crashed sessions")
  func cleanupStaleTemporaryFilesRespectsCrossProcessHeartbeats() throws {
    let rootDir = try makeTempDirectory()
    defer {
      try? FileManager.default.removeItem(at: rootDir)
    }

    let inputRoot = rootDir.appendingPathComponent(
      VideoMergeEngine.inputDirectoryName,
      isDirectory: true
    )
    try FileManager.default.createDirectory(at: inputRoot, withIntermediateDirectories: true)

    let siblingLiveSessionDir = inputRoot.appendingPathComponent(
      "sibling-live-session",
      isDirectory: true
    )
    let siblingCrashedSessionDir = inputRoot.appendingPathComponent(
      "sibling-crashed-session",
      isDirectory: true
    )
    try FileManager.default.createDirectory(
      at: siblingLiveSessionDir,
      withIntermediateDirectories: true
    )
    try FileManager.default.createDirectory(
      at: siblingCrashedSessionDir,
      withIntermediateDirectories: true
    )

    let liveClipURL = siblingLiveSessionDir.appendingPathComponent("00_IMG_1001.MOV")
    let crashedClipURL = siblingCrashedSessionDir.appendingPathComponent("00_IMG_1002.MOV")
    try Data("live-video".utf8).write(to: liveClipURL)
    try Data("crashed-video".utf8).write(to: crashedClipURL)

    let now = Date()
    let twoHoursAgo = now.addingTimeInterval(-7200)
    let twoMinutesAgo = now.addingTimeInterval(-120)

    // Both session directories were created 2 hours ago in a sibling process (not registered in
    // this process's activeSessionDirectories), but the live session refreshed its heartbeat 2
    // minutes ago while the crashed session stopped updating 2 hours ago.
    let liveClip = ClipItem(
      fileURL: liveClipURL,
      duration: 5.0,
      naturalSize: CGSize(width: 1080, height: 1920)
    )
    VideoMergeEngine.refreshSessionHeartbeats(for: [liveClip], at: twoMinutesAgo)
    VideoMergeEngine.writeSessionHeartbeat(in: siblingCrashedSessionDir, at: twoHoursAgo)

    try FileManager.default.setAttributes(
      [.modificationDate: twoHoursAgo],
      ofItemAtPath: liveClipURL.path
    )
    try FileManager.default.setAttributes(
      [.modificationDate: twoHoursAgo],
      ofItemAtPath: siblingLiveSessionDir.path
    )
    try FileManager.default.setAttributes(
      [.modificationDate: twoHoursAgo],
      ofItemAtPath: siblingCrashedSessionDir.path
    )

    VideoMergeEngine.cleanupStaleTemporaryFiles(
      olderThan: 3600,
      now: now,
      directories: [inputRoot]
    )

    #expect(FileManager.default.fileExists(atPath: siblingLiveSessionDir.path) == true)
    #expect(FileManager.default.fileExists(atPath: liveClipURL.path) == true)
    #expect(FileManager.default.fileExists(atPath: siblingCrashedSessionDir.path) == false)

    let engine = VideoMergeEngine()
    engine.cleanupTemporaryFiles(for: [liveClip])
    #expect(FileManager.default.fileExists(atPath: siblingLiveSessionDir.path) == false)
  }

  @Test("writeSessionHeartbeat coalesces rapid back-to-back writes while flushing explicit historical, future, and unregistered timestamps immediately")
  func writeSessionHeartbeatCoalescesRapidWritesAndFlushesExplicitTimestamps() throws {
    let sandboxRoot = try makeTempDirectory()
    defer {
      try? FileManager.default.removeItem(at: sandboxRoot)
    }

    let sessionDir = sandboxRoot.appendingPathComponent(
      "\(VideoMergeEngine.inputDirectoryName)/coalesce-\(UUID().uuidString)",
      isDirectory: true
    )
    try FileManager.default.createDirectory(at: sessionDir, withIntermediateDirectories: true)
    defer {
      VideoMergeEngine.unregisterActiveSessionDirectory(sessionDir)
    }

    let baseDate = Date()
    VideoMergeEngine.writeSessionHeartbeat(in: sessionDir, at: baseDate)
    let firstRead = try #require(
      VideoMergeEngine.readSessionHeartbeatDate(in: sessionDir, now: baseDate)
    )
    #expect(abs(firstRead.timeIntervalSince(baseDate)) < 0.01)

    // Back-to-back write within < 5.0s skips the redundant synchronous .atomic rewrite.
    let rapidFollowUp = baseDate.addingTimeInterval(1.5)
    VideoMergeEngine.writeSessionHeartbeat(in: sessionDir, at: rapidFollowUp)
    let coalescedRead = try #require(
      VideoMergeEngine.readSessionHeartbeatDate(in: sessionDir, now: rapidFollowUp)
    )
    #expect(abs(coalescedRead.timeIntervalSince(baseDate)) < 0.01)

    // Explicit historical timestamp (>= 5.0s delta) flushes immediately for sweep tests.
    let historicalDate = baseDate.addingTimeInterval(-120.0)
    VideoMergeEngine.writeSessionHeartbeat(in: sessionDir, at: historicalDate)
    let historicalRead = try #require(
      VideoMergeEngine.readSessionHeartbeatDate(in: sessionDir, now: baseDate)
    )
    #expect(abs(historicalRead.timeIntervalSince(historicalDate)) < 0.01)

    // Periodic timer tick (>= 5.0s forward delta) flushes immediately.
    let nextTickDate = baseDate.addingTimeInterval(60.0)
    let observerNow = baseDate.addingTimeInterval(65.0)
    VideoMergeEngine.writeSessionHeartbeat(in: sessionDir, at: nextTickDate)
    let nextTickRead = try #require(
      VideoMergeEngine.readSessionHeartbeatDate(in: sessionDir, now: observerNow)
    )
    #expect(abs(nextTickRead.timeIntervalSince(nextTickDate)) < 0.01)

    // Unregistering clears cached write state and deletes the marker so a fresh write at a nearby
    // timestamp recreates the heartbeat immediately.
    VideoMergeEngine.unregisterActiveSessionDirectory(sessionDir)
    #expect(VideoMergeEngine.readSessionHeartbeatDate(in: sessionDir, now: observerNow) == nil)

    let recreatedDate = nextTickDate.addingTimeInterval(1.0)
    VideoMergeEngine.writeSessionHeartbeat(in: sessionDir, at: recreatedDate)
    let recreatedRead = try #require(
      VideoMergeEngine.readSessionHeartbeatDate(in: sessionDir, now: observerNow)
    )
    #expect(abs(recreatedRead.timeIntervalSince(recreatedDate)) < 0.01)
  }

  @Test("loadClips stages in shared App Group container and protects active sessions from stale sweeps")
  func loadClipsStagesInSharedContainerAndProtectsActiveSessions() async throws {
    let dir = try makeTempDirectory()
    defer { try? FileManager.default.removeItem(at: dir) }

    #expect(
      VideoMergeEngine.inputStagingRootURL.standardizedFileURL.path.hasPrefix(
        AppSettings.sharedContainerURL.standardizedFileURL.path
      )
    )

    let firstURL = try await TestVideoFixtureFactory.makeVideo(
      in: dir,
      filename: "initial_clip.mov",
      duration: 1.0,
      color: .blue
    )
    let secondURL = try await TestVideoFixtureFactory.makeVideo(
      in: dir,
      filename: "added_later.mov",
      duration: 1.0,
      color: .green
    )

    let engine = VideoMergeEngine()
    let initialItem = NSExtensionItem()
    initialItem.attachments = [makeMovieItemProvider(url: firstURL, suggestedName: "IMG_7001")]

    var initialClips: [ClipItem] = []
    var addedClips: [ClipItem] = []
    let orphanDir = VideoMergeEngine.inputStagingRootURL
      .appendingPathComponent("orphan-\(UUID().uuidString)", isDirectory: true)
    defer {
      engine.cleanupTemporaryFiles(for: initialClips + addedClips)
      try? FileManager.default.removeItem(at: orphanDir)
    }

    initialClips = try await engine.loadClips(from: [initialItem])
    let initialClip = try #require(initialClips.first)
    let activeSessionDir = initialClip.fileURL.deletingLastPathComponent()
    #expect(
      activeSessionDir.standardizedFileURL.path.hasPrefix(
        VideoMergeEngine.inputStagingRootURL.standardizedFileURL.path
      )
    )

    // Simulate a Share Sheet left open for 2 hours (> staleTemporaryFileAge) alongside an
    // orphaned directory from a prior crashed extension process, then adding a clip via PHPicker.
    try FileManager.default.createDirectory(at: orphanDir, withIntermediateDirectories: true)
    try Data("orphan".utf8).write(to: orphanDir.appendingPathComponent("orphan.mov"))

    let twoHoursAgo = Date().addingTimeInterval(-7200)
    try FileManager.default.setAttributes(
      [.modificationDate: twoHoursAgo],
      ofItemAtPath: activeSessionDir.path
    )
    try FileManager.default.setAttributes(
      [.modificationDate: twoHoursAgo],
      ofItemAtPath: orphanDir.path
    )

    addedClips = try await engine.loadClips(
      from: [makeMovieItemProvider(url: secondURL, suggestedName: "IMG_7002")],
      assetIdentifiers: [nil]
    )

    #expect(addedClips.count == 1)
    #expect(!FileManager.default.fileExists(atPath: orphanDir.path))
    #expect(FileManager.default.fileExists(atPath: initialClip.fileURL.path))
  }

  // MARK: - Passthrough Priority, Re-encode Fallback, and Export Cancellation

  @Test("Passthrough handles homogeneous silent clips and rejects fewer than 2 clips")
  func passthroughSilentClipsAndMinimumCount() async throws {
    let dir = try makeTempDirectory()
    defer { try? FileManager.default.removeItem(at: dir) }

    let silent1 = try await TestVideoFixtureFactory.makeVideo(
      in: dir,
      filename: "silent1.mov",
      size: CGSize(width: 160, height: 90),
      duration: 1.5,
      color: .red,
      includeAudio: false
    )
    let silent2 = try await TestVideoFixtureFactory.makeVideo(
      in: dir,
      filename: "silent2.mov",
      size: CGSize(width: 160, height: 90),
      duration: 1.5,
      color: .blue,
      includeAudio: false
    )

    let clip1 = makeClipItem(from: silent1, duration: 1.5)
    let clip2 = makeClipItem(from: silent2, duration: 1.5)
    let engine = VideoMergeEngine()
    let config = MergeConfiguration()

    #expect(try await engine.canUsePassthroughExport(clips: [], configuration: config) == false)
    #expect(
      try await engine.canUsePassthroughExport(clips: [clip1], configuration: config) == false
    )
    #expect(
      try await engine.canUsePassthroughExport(clips: [clip1, clip2], configuration: config) == true
    )

    let outputURL = dir.appendingPathComponent("passthrough_silent.mov")
    let reportedDuration = try await engine.mergeToFile(
      clips: [clip1, clip2],
      configuration: config,
      outputURL: outputURL
    )
    #expect(abs(reportedDuration - 3.0) < 0.25)

    let exportedAsset = AVURLAsset(url: outputURL)
    #expect(try await exportedAsset.loadTracks(withMediaType: .video).count == 1)
    #expect(try await exportedAsset.loadTracks(withMediaType: .audio).isEmpty)
  }

  @Test("exportComposition prioritizes passthrough, falls back through re-encode presets, and surfaces final error")
  func exportPresetPriorityAndFallbackChain() async throws {
    let dir = try makeTempDirectory()
    defer { try? FileManager.default.removeItem(at: dir) }

    let url1 = try await TestVideoFixtureFactory.makeVideo(
      in: dir,
      filename: "h1.mov",
      size: CGSize(width: 160, height: 90),
      duration: 1.5,
      color: .red,
      includeAudio: true
    )
    let url2 = try await TestVideoFixtureFactory.makeVideo(
      in: dir,
      filename: "h2.mov",
      size: CGSize(width: 160, height: 90),
      duration: 1.5,
      color: .blue,
      includeAudio: true
    )
    let clips = [makeClipItem(from: url1, duration: 1.5), makeClipItem(from: url2, duration: 1.5)]
    let instantConfig = MergeConfiguration()
    let outputURL = dir.appendingPathComponent("mock_out.mov")

    // Case 1: Homogeneous merge tries passthrough first with nil videoComposition & nil audioMix.
    let passthroughExporter = MockVideoAssetExporter(results: [.success])
    let passthroughEngine = VideoMergeEngine(assetExporter: passthroughExporter)
    _ = try await passthroughEngine.mergeToFile(
      clips: clips,
      configuration: instantConfig,
      outputURL: outputURL
    )

    let passthroughAttempts = passthroughExporter.recordedAttempts
    #expect(passthroughAttempts.count == 1)
    #expect(passthroughAttempts[0].presetName == AVAssetExportPresetPassthrough)
    #expect(passthroughAttempts[0].hasVideoComposition == false)
    #expect(passthroughAttempts[0].hasAudioMix == false)

    // Case 2: Passthrough fails -> falls back to HighestQuality (with videoComposition) and succeeds.
    let fallbackToHighestExporter = MockVideoAssetExporter(results: [
      .failure(VideoMergeError.exportFailed("Passthrough unsupported")),
      .success,
    ])
    let fallbackToHighestEngine = VideoMergeEngine(assetExporter: fallbackToHighestExporter)
    _ = try await fallbackToHighestEngine.mergeToFile(
      clips: clips,
      configuration: instantConfig,
      outputURL: outputURL
    )

    let highestFallbackAttempts = fallbackToHighestExporter.recordedAttempts
    #expect(highestFallbackAttempts.map(\.presetName) == [
      AVAssetExportPresetPassthrough,
      AVAssetExportPresetHighestQuality,
    ])
    #expect(highestFallbackAttempts[0].hasVideoComposition == false)
    #expect(highestFallbackAttempts[1].hasVideoComposition == true)

    // Case 3: Passthrough + HighestQuality fail -> falls back to 1080p and succeeds.
    let fallbackTo1080Exporter = MockVideoAssetExporter(results: [
      .failure(VideoMergeError.exportFailed("Passthrough unsupported")),
      .failure(VideoMergeError.exportFailed("Highest quality OOM")),
      .success,
    ])
    let fallbackTo1080Engine = VideoMergeEngine(assetExporter: fallbackTo1080Exporter)
    _ = try await fallbackTo1080Engine.mergeToFile(
      clips: clips,
      configuration: instantConfig,
      outputURL: outputURL
    )

    let fallback1080Attempts = fallbackTo1080Exporter.recordedAttempts
    #expect(fallback1080Attempts.map(\.presetName) == [
      AVAssetExportPresetPassthrough,
      AVAssetExportPresetHighestQuality,
      AVAssetExportPreset1920x1080,
    ])
    #expect(fallback1080Attempts[2].hasVideoComposition == true)

    // Case 4: All presets fail -> throws VideoMergeError.exportFailed with last failure reason.
    let allFailExporter = MockVideoAssetExporter(results: [
      .failure(VideoMergeError.exportFailed("Passthrough failed")),
      .failure(VideoMergeError.exportFailed("Highest failed")),
      .failure(VideoMergeError.exportFailed("1080p failed")),
    ])
    let allFailEngine = VideoMergeEngine(assetExporter: allFailExporter)
    do {
      _ = try await allFailEngine.mergeToFile(
        clips: clips,
        configuration: instantConfig,
        outputURL: outputURL
      )
      Issue.record("Expected VideoMergeError.exportFailed when every preset fails")
    } catch VideoMergeError.exportFailed(let reason) {
      #expect(reason.contains("1080p failed"))
    }

    // Case 5: Animated transitions skip passthrough and start directly with HighestQuality + audioMix.
    let transitionExporter = MockVideoAssetExporter(results: [.success])
    let transitionEngine = VideoMergeEngine(assetExporter: transitionExporter)
    _ = try await transitionEngine.mergeToFile(
      clips: clips,
      configuration: MergeConfiguration(transitionStyle: .crossDissolve),
      outputURL: outputURL
    )

    let transitionAttempts = transitionExporter.recordedAttempts
    #expect(transitionAttempts.count == 1)
    #expect(transitionAttempts[0].presetName == AVAssetExportPresetHighestQuality)
    #expect(transitionAttempts[0].hasVideoComposition == true)
    #expect(transitionAttempts[0].hasAudioMix == true)
  }

  @Test("exportComposition maps CancellationError to VideoMergeError.cancelled without retrying fallbacks")
  func exportCancellationStopsImmediately() async throws {
    let dir = try makeTempDirectory()
    defer { try? FileManager.default.removeItem(at: dir) }

    let url1 = try await TestVideoFixtureFactory.makeVideo(
      in: dir,
      filename: "c1.mov",
      size: CGSize(width: 160, height: 90),
      duration: 1.5,
      color: .red,
      includeAudio: true
    )
    let url2 = try await TestVideoFixtureFactory.makeVideo(
      in: dir,
      filename: "c2.mov",
      size: CGSize(width: 160, height: 90),
      duration: 1.5,
      color: .blue,
      includeAudio: true
    )
    let clips = [makeClipItem(from: url1, duration: 1.5), makeClipItem(from: url2, duration: 1.5)]
    let outputURL = dir.appendingPathComponent("cancelled_out.mov")

    let cancellingExporter = MockVideoAssetExporter(results: [
      .failure(CancellationError()),
      .success,
    ])
    let engine = VideoMergeEngine(assetExporter: cancellingExporter)

    do {
      _ = try await engine.mergeToFile(
        clips: clips,
        configuration: MergeConfiguration(),
        outputURL: outputURL
      )
      Issue.record("Expected VideoMergeError.cancelled")
    } catch VideoMergeError.cancelled {
      // Expected
    }

    // Must not fall back to HighestQuality after CancellationError.
    #expect(cancellingExporter.recordedAttempts.count == 1)
    #expect(cancellingExporter.recordedAttempts[0].presetName == AVAssetExportPresetPassthrough)
  }

  @Test("mergeAndSave resolves PHAsset metadata and identifiers after a save-time permission grant")
  func mergeAndSaveResolvesAssetsAfterSaveTimeAuthorizationGrant() async throws {
    let dir = try makeTempDirectory()
    defer {
      try? FileManager.default.removeItem(at: dir)
    }

    let url1 = try await TestVideoFixtureFactory.makeVideo(
      in: dir,
      filename: "first_no_container_meta.mov",
      size: CGSize(width: 160, height: 90),
      duration: 1.5,
      color: .red,
      includeAudio: true
    )
    let url2 = try await TestVideoFixtureFactory.makeVideo(
      in: dir,
      filename: "second_no_container_meta.mov",
      size: CGSize(width: 160, height: 90),
      duration: 1.5,
      color: .blue,
      includeAudio: true
    )

    let resolvedDate = Date(timeIntervalSince1970: 1_735_689_600)
    let resolvedLocation = CLLocation(latitude: 37.7749, longitude: -122.4194)
    let mockPhotoLibrary = MockPhotoLibraryController(
      initialStatus: .notDetermined,
      promptResult: .authorized
    ) { clips in
      return clips.enumerated().map { index, clip in
        let resolvedID: String
        if let existingID = clip.assetLocalIdentifier {
          resolvedID = existingID
        } else if index == 0 {
          resolvedID = "ASSET-FIRST"
        } else {
          resolvedID = "ASSET-SECOND"
        }

        if resolvedID == "ASSET-FIRST" {
          return clip.updatingPhotoAsset(
            localIdentifier: resolvedID,
            creationDate: resolvedDate,
            location: resolvedLocation
          )
        } else {
          return clip.updatingPhotoAsset(
            localIdentifier: resolvedID,
            creationDate: nil,
            location: nil
          )
        }
      }
    }

    let engine = VideoMergeEngine(
      assetExporter: MockVideoAssetExporter(results: [.success]),
      photoLibrary: mockPhotoLibrary
    )

    let item = NSExtensionItem()
    item.attachments = [
      makeMovieItemProvider(url: url1, suggestedName: "IMG_1001"),
      makeMovieItemProvider(url: url2, suggestedName: "IMG_1002"),
    ]

    // 1. While authorization is .notDetermined, loadClips must not prompt or resolve PHAssets.
    let loadedClips = try await engine.loadClips(from: [item])
    defer {
      engine.cleanupTemporaryFiles(for: loadedClips)
    }

    #expect(loadedClips.count == 2)
    #expect(mockPhotoLibrary.resolveCallCount == 0)
    #expect(loadedClips[0].assetLocalIdentifier == nil)
    #expect(loadedClips[1].assetLocalIdentifier == nil)

    // 2. Granting Photo Library access during mergeAndSave resolves PHAssets before saving.
    let mergeResult = try await engine.mergeAndSave(
      clips: loadedClips,
      configuration: MergeConfiguration(deleteSourceClipsAfterMerge: true)
    )

    #expect(mockPhotoLibrary.resolveCallCount == 1)
    #expect(mergeResult.savedAssetIdentifier == "SAVED-ASSET-ID")
    #expect(mergeResult.sourceAssetIdentifiers == ["ASSET-FIRST", "ASSET-SECOND"])
    #expect(mergeResult.preservedCreationDate == true)
    #expect(mergeResult.preservedLocation == true)
    #expect(mockPhotoLibrary.lastSavedCreationDate == resolvedDate)
    #expect(mockPhotoLibrary.lastSavedLocation?.coordinate.latitude == 37.7749)
    #expect(mockPhotoLibrary.lastSavedLocation?.coordinate.longitude == -122.4194)

    if let stagedExportURL = mockPhotoLibrary.lastSavedFileURL {
      #expect(!FileManager.default.fileExists(atPath: stagedExportURL.path))
    } else {
      Issue.record("Expected saveVideo to receive a temporary export URL")
    }

    // 3. Retrying mergeAndSave for PHPicker clips carrying assetLocalIdentifier without resolved
    // metadata still resolves Clip 1's date and GPS even after authorization is already granted,
    // and deduplicates repeated source asset IDs.
    let pickerDuplicateClips = [
      ClipItem(
        fileURL: loadedClips[0].fileURL,
        assetLocalIdentifier: "ASSET-FIRST",
        duration: loadedClips[0].duration,
        naturalSize: loadedClips[0].naturalSize
      ),
      ClipItem(
        fileURL: loadedClips[1].fileURL,
        assetLocalIdentifier: "ASSET-FIRST",
        duration: loadedClips[1].duration,
        naturalSize: loadedClips[1].naturalSize
      ),
    ]
    let retryResult = try await engine.mergeAndSave(
      clips: pickerDuplicateClips,
      configuration: MergeConfiguration()
    )
    #expect(mockPhotoLibrary.resolveCallCount == 2)
    #expect(retryResult.preservedCreationDate == true)
    #expect(retryResult.preservedLocation == true)
    #expect(retryResult.sourceAssetIdentifiers == ["ASSET-FIRST"])

    // Already-resolved clips skip redundant PhotoKit resolution calls.
    let alreadyResolvedClips = [
      pickerDuplicateClips[0].updatingPhotoAsset(
        localIdentifier: "ASSET-FIRST",
        creationDate: resolvedDate,
        location: resolvedLocation
      ),
      pickerDuplicateClips[1].updatingPhotoAsset(
        localIdentifier: "ASSET-SECOND",
        creationDate: nil,
        location: nil
      ),
    ]
    _ = try await engine.mergeAndSave(
      clips: alreadyResolvedClips,
      configuration: MergeConfiguration()
    )
    #expect(mockPhotoLibrary.resolveCallCount == 2)

    // 4. Under Limited Photo Access, a PHPicker clip whose assetLocalIdentifier cannot be resolved
    // in PhotoKit (hasResolvedPhotoAsset == false) must be omitted from sourceAssetIdentifiers so
    // cleanup does not enter .cleaningUp, fail deletion silently, or log false declined telemetry.
    let limitedPhotoLibrary = MockPhotoLibraryController(
      initialStatus: .limited,
      promptResult: .limited
    ) { clips in
      return VideoMergeEngine.matchClipsToCandidates(
        clips: clips,
        directCandidatesByID: [
          "ASSET-VISIBLE": VideoMergeEngine.PhotoAssetCandidate(
            localIdentifier: "ASSET-VISIBLE",
            duration: loadedClips[0].duration,
            pixelWidth: 160,
            pixelHeight: 90,
            creationDate: resolvedDate,
            location: nil
          ) {
            ["IMG_1001.MOV"]
          }
        ],
        timestampedCandidates: [],
        fallbackCandidatesLoader: { _ in
          return []
        }
      )
    }
    let limitedEngine = VideoMergeEngine(
      assetExporter: MockVideoAssetExporter(results: [.success]),
      photoLibrary: limitedPhotoLibrary
    )
    let limitedPickerClips = [
      ClipItem(
        fileURL: loadedClips[0].fileURL,
        assetLocalIdentifier: "ASSET-VISIBLE",
        duration: loadedClips[0].duration,
        naturalSize: loadedClips[0].naturalSize
      ),
      ClipItem(
        fileURL: loadedClips[1].fileURL,
        assetLocalIdentifier: "ASSET-OUTSIDE-LIMITED",
        duration: loadedClips[1].duration,
        naturalSize: loadedClips[1].naturalSize
      ),
    ]
    let limitedResult = try await limitedEngine.mergeAndSave(
      clips: limitedPickerClips,
      configuration: MergeConfiguration(deleteSourceClipsAfterMerge: true)
    )
    #expect(limitedResult.sourceAssetIdentifiers == ["ASSET-VISIBLE"])

    let allOutsideLimitedResult = try await limitedEngine.mergeAndSave(
      clips: [
        limitedPickerClips[1],
        ClipItem(
          fileURL: loadedClips[0].fileURL,
          assetLocalIdentifier: "ASSET-OUTSIDE-LIMITED-2",
          duration: loadedClips[0].duration,
          naturalSize: loadedClips[0].naturalSize
        ),
      ],
      configuration: MergeConfiguration(deleteSourceClipsAfterMerge: true)
    )
    #expect(allOutsideLimitedResult.sourceAssetIdentifiers.isEmpty)

    // 5. Denied Photo Library authorization fails early before exporting.
    let deniedExporter = MockVideoAssetExporter(results: [.success])
    let deniedEngine = VideoMergeEngine(
      assetExporter: deniedExporter,
      photoLibrary: MockPhotoLibraryController(
        initialStatus: .denied,
        promptResult: .denied
      ) { clips in
        return clips
      }
    )

    do {
      _ = try await deniedEngine.mergeAndSave(
        clips: loadedClips,
        configuration: MergeConfiguration()
      )
      Issue.record("Expected photoLibraryAccessDenied error")
    } catch VideoMergeError.photoLibraryAccessDenied {
      #expect(deniedExporter.recordedAttempts.isEmpty)
    }
  }

  @Test("matchClipsToCandidates resolves mixed timestamp batches and Photos-adjusted dates safely")
  func matchClipsToCandidatesHandlesMixedTimestampsAndAdjustedDates() {
    let rawCameraDate = Date(timeIntervalSince1970: 1_720_000_000)
    let adjustedPhotosDate = Date(timeIntervalSince1970: 1_719_900_000)  // Adjusted ~27h earlier
    let olderClipDate = Date(timeIntervalSince1970: 1_690_000_000)
    let adjustedLocation = CLLocation(latitude: 34.0522, longitude: -118.2437)

    // Clip 1: Has container creationDate, but user adjusted PHAsset.creationDate in Apple Photos.
    let adjustedDateClip = ClipItem(
      fileURL: URL(fileURLWithPath: "/tmp/00_IMG_4821.MOV"),
      duration: 14.2,
      naturalSize: CGSize(width: 1080, height: 1920),
      creationDate: rawCameraDate,
      filename: "IMG_4821.MOV"
    )
    // Clip 2: Older camera clip with exact matching creationDate.
    let olderTimestampedClip = ClipItem(
      fileURL: URL(fileURLWithPath: "/tmp/01_IMG_1020.MOV"),
      duration: 8.5,
      naturalSize: CGSize(width: 1080, height: 1920),
      creationDate: olderClipDate,
      filename: "IMG_1020.MOV"
    )
    // Clip 3: Messaging-app clip with no embedded container creationDate.
    let untimestampedClip = ClipItem(
      fileURL: URL(fileURLWithPath: "/tmp/02_chat_video.mp4"),
      duration: 6.1,
      naturalSize: CGSize(width: 720, height: 1280),
      creationDate: nil,
      filename: "chat_video.mp4"
    )
    // Clip 4: Clip with adjusted date whose filename does NOT match an unrelated same-length video.
    let unrelatedDateMismatchClip = ClipItem(
      fileURL: URL(fileURLWithPath: "/tmp/03_IMG_9999.MOV"),
      duration: 11.0,
      naturalSize: CGSize(width: 1080, height: 1920),
      creationDate: rawCameraDate,
      filename: "IMG_9999.MOV"
    )
    // Clip 5: Untimestamped clip (or Limited Photo Access clip absent from visible PHAssets)
    // whose duration and 1080p dimensions match an unrelated library video, but filename does not.
    let untimestampedUnrelatedClip = ClipItem(
      fileURL: URL(fileURLWithPath: "/tmp/04_forwarded_clip.mp4"),
      duration: 11.05,
      naturalSize: CGSize(width: 1080, height: 1920),
      creationDate: nil,
      filename: "forwarded_clip.mp4"
    )

    let olderCandidate = VideoMergeEngine.PhotoAssetCandidate(
      localIdentifier: "ASSET-OLDER",
      duration: 8.5,
      pixelWidth: 1080,
      pixelHeight: 1920,
      creationDate: olderClipDate,
      location: nil
    ) {
      ["IMG_1020.MOV"]
    }

    let adjustedCandidate = VideoMergeEngine.PhotoAssetCandidate(
      localIdentifier: "ASSET-ADJUSTED",
      duration: 14.25,
      pixelWidth: 1080,
      pixelHeight: 1920,
      creationDate: adjustedPhotosDate,
      location: adjustedLocation
    ) {
      ["IMG_4821.MOV"]
    }

    let chatCandidate = VideoMergeEngine.PhotoAssetCandidate(
      localIdentifier: "ASSET-CHAT",
      duration: 6.2,
      pixelWidth: 720,
      pixelHeight: 1280,
      creationDate: rawCameraDate,
      location: nil
    ) {
      ["chat_video.mp4"]
    }

    let unrelatedSameLengthCandidate = VideoMergeEngine.PhotoAssetCandidate(
      localIdentifier: "ASSET-UNRELATED",
      duration: 11.0,
      pixelWidth: 1080,
      pixelHeight: 1920,
      creationDate: adjustedPhotosDate,
      location: adjustedLocation
    ) {
      ["IMG_3109.MOV"]
    }

    var fallbackRequestedIDs: [UUID] = []
    let resolved = VideoMergeEngine.matchClipsToCandidates(
      clips: [
        adjustedDateClip,
        olderTimestampedClip,
        untimestampedClip,
        unrelatedDateMismatchClip,
        untimestampedUnrelatedClip,
      ],
      directCandidatesByID: [:],
      timestampedCandidates: [olderCandidate],
      fallbackCandidatesLoader: { remaining in
        fallbackRequestedIDs = remaining.map(\.id)
        return [adjustedCandidate, chatCandidate, unrelatedSameLengthCandidate]
      }
    )

    // Older timestamped clip matched in Phase 1, so only the 4 remaining clips enter fallback.
    #expect(!fallbackRequestedIDs.contains(olderTimestampedClip.id))
    #expect(fallbackRequestedIDs.count == 4)

    // Clip 1 adopts the Photos-adjusted date and GPS location.
    #expect(resolved[0].assetLocalIdentifier == "ASSET-ADJUSTED")
    #expect(resolved[0].creationDate == adjustedPhotosDate)
    #expect(resolved[0].location?.coordinate.latitude == 34.0522)

    // Clip 2 keeps its exact timestamp match even alongside an untimestamped clip.
    #expect(resolved[1].assetLocalIdentifier == "ASSET-OLDER")
    #expect(resolved[1].creationDate == olderClipDate)

    // Clip 3 matches via duration + dimensions + unprefixed filename despite nil container date.
    #expect(resolved[2].assetLocalIdentifier == "ASSET-CHAT")
    #expect(resolved[2].creationDate == rawCameraDate)

    // Clip 4 must NOT false-match an unrelated video of identical duration/dimensions when dates differ.
    #expect(resolved[3].assetLocalIdentifier == nil)
    #expect(resolved[3].creationDate == rawCameraDate)

    // Clip 5 must NOT false-match an unrelated 1080p video of identical duration when untimestamped.
    #expect(resolved[4].assetLocalIdentifier == nil)
    #expect(resolved[4].creationDate == nil)
    #expect(resolved[4].location == nil)

    // Duplicate-clip case: Clip 1 shared while .notDetermined (assetLocalIdentifier == nil)
    // alongside the same video picked via Add Video (assetLocalIdentifier == "ASSET-ADJUSTED")
    // still enriches Clip 1 with its Photos-adjusted creationDate and GPS location.
    let pickerCopyOfAdjustedClip = ClipItem(
      fileURL: URL(fileURLWithPath: "/tmp/05_IMG_4821.MOV"),
      assetLocalIdentifier: "ASSET-ADJUSTED",
      duration: 14.2,
      naturalSize: CGSize(width: 1080, height: 1920),
      creationDate: rawCameraDate,
      filename: "IMG_4821.MOV"
    )
    let duplicateResolved = VideoMergeEngine.matchClipsToCandidates(
      clips: [adjustedDateClip, olderTimestampedClip, pickerCopyOfAdjustedClip],
      directCandidatesByID: ["ASSET-ADJUSTED": adjustedCandidate],
      timestampedCandidates: [olderCandidate],
      fallbackCandidatesLoader: { _ in
        return []
      }
    )
    #expect(duplicateResolved[0].assetLocalIdentifier == "ASSET-ADJUSTED")
    #expect(duplicateResolved[0].creationDate == adjustedPhotosDate)
    #expect(duplicateResolved[0].location?.coordinate.latitude == 34.0522)
    #expect(duplicateResolved[2].assetLocalIdentifier == "ASSET-ADJUSTED")

    // Unbaked high-frame-rate Slo-Mo Share Sheet file (e.g. 4.0s raw 240fps capture vs 14.0s
    // slowed PHAsset.duration) matches its .videoHighFrameRate PHAsset while normal 30fps clips
    // continue to reject mismatched durations.
    let unbakedSloMoClip = ClipItem(
      fileURL: URL(fileURLWithPath: "/tmp/06_IMG_7700.MOV"),
      duration: 4.0,
      naturalSize: CGSize(width: 1920, height: 1080),
      creationDate: adjustedPhotosDate,
      filename: "IMG_7700.MOV",
      nominalFrameRate: 240
    )
    let normalSameStemWrongDurationClip = ClipItem(
      fileURL: URL(fileURLWithPath: "/tmp/07_IMG_7700.MOV"),
      duration: 4.0,
      naturalSize: CGSize(width: 1920, height: 1080),
      creationDate: adjustedPhotosDate,
      filename: "IMG_7700.MOV",
      nominalFrameRate: 30
    )
    let sloMoCandidate = VideoMergeEngine.PhotoAssetCandidate(
      localIdentifier: "ASSET-SLOMO",
      duration: 14.0,
      pixelWidth: 1920,
      pixelHeight: 1080,
      creationDate: adjustedPhotosDate,
      location: adjustedLocation,
      isHighFrameRateVideo: true
    ) {
      ["IMG_7700.MOV"]
    }
    let sloMoResolved = VideoMergeEngine.matchClipsToCandidates(
      clips: [normalSameStemWrongDurationClip, unbakedSloMoClip],
      directCandidatesByID: [:],
      timestampedCandidates: [sloMoCandidate],
      fallbackCandidatesLoader: { _ in [sloMoCandidate] }
    )
    #expect(sloMoResolved[0].assetLocalIdentifier == nil)
    #expect(sloMoResolved[1].assetLocalIdentifier == "ASSET-SLOMO")
    #expect(sloMoResolved[1].location?.coordinate.latitude == 34.0522)
  }

  @Test("matchClipsToCandidates preserves dotted suggestedName stems for trimmed and dated filenames")
  func matchClipsToCandidatesPreservesDottedSuggestedNameStems() {
    let rawDate = Date(timeIntervalSince1970: 1_715_000_000)
    let adjustedDateA = Date(timeIntervalSince1970: 1_710_000_000)
    let adjustedDateB = Date(timeIntervalSince1970: 1_711_000_000)
    let venueLocation = CLLocation(latitude: 37.7749, longitude: -122.4194)

    #expect(
      VideoMergeEngine.normalizedMediaStem(for: "trim.A1B2C3D4-E5F6-7890")
        == "trim.a1b2c3d4-e5f6-7890"
    )
    #expect(
      VideoMergeEngine.normalizedMediaStem(for: "trim.A1B2C3D4-E5F6-7890.MOV")
        == "trim.a1b2c3d4-e5f6-7890"
    )
    #expect(
      VideoMergeEngine.normalizedMediaStem(for: "2026.12.08_party")
        == "2026.12.08_party"
    )
    #expect(
      VideoMergeEngine.normalizedMediaStem(for: "2026.12.08_party.mp4")
        == "2026.12.08_party"
    )

    // Extensionless NSItemProvider.suggestedName values containing dots (Apple Photos trimmed
    // exports and date-dotted filenames) must match their .MOV/.mp4 PHAssetResource counterparts
    // and disambiguate sibling trim.<UUID> clips of identical duration and dimensions.
    let trimmedClipB = ClipItem(
      fileURL: URL(fileURLWithPath: "/tmp/00_trim.MOV"),
      duration: 9.0,
      naturalSize: CGSize(width: 1080, height: 1920),
      creationDate: rawDate,
      filename: "trim.BBBB2222-CCCC-3333"
    )
    let trimmedClipA = ClipItem(
      fileURL: URL(fileURLWithPath: "/tmp/01_trim.MOV"),
      duration: 9.0,
      naturalSize: CGSize(width: 1080, height: 1920),
      creationDate: rawDate,
      filename: "trim.AAAA1111-BBBB-2222"
    )
    let dottedDateClip = ClipItem(
      fileURL: URL(fileURLWithPath: "/tmp/02_party.mp4"),
      duration: 7.4,
      naturalSize: CGSize(width: 1920, height: 1080),
      creationDate: nil,
      filename: "2026.12.08_party"
    )

    let candidateTrimA = VideoMergeEngine.PhotoAssetCandidate(
      localIdentifier: "ASSET-TRIM-A",
      duration: 9.0,
      pixelWidth: 1080,
      pixelHeight: 1920,
      creationDate: adjustedDateA,
      location: venueLocation
    ) {
      ["trim.AAAA1111-BBBB-2222.MOV"]
    }
    let candidateTrimB = VideoMergeEngine.PhotoAssetCandidate(
      localIdentifier: "ASSET-TRIM-B",
      duration: 9.0,
      pixelWidth: 1080,
      pixelHeight: 1920,
      creationDate: adjustedDateB,
      location: nil
    ) {
      ["trim.BBBB2222-CCCC-3333.MOV"]
    }
    let candidateDottedDate = VideoMergeEngine.PhotoAssetCandidate(
      localIdentifier: "ASSET-DOTTED-DATE",
      duration: 7.45,
      pixelWidth: 1920,
      pixelHeight: 1080,
      creationDate: adjustedDateA,
      location: venueLocation
    ) {
      ["2026.12.08_party.mp4"]
    }

    let resolved = VideoMergeEngine.matchClipsToCandidates(
      clips: [trimmedClipB, trimmedClipA, dottedDateClip],
      directCandidatesByID: [:],
      timestampedCandidates: [],
      fallbackCandidatesLoader: { _ in
        return [candidateTrimA, candidateTrimB, candidateDottedDate]
      }
    )

    #expect(resolved[0].assetLocalIdentifier == "ASSET-TRIM-B")
    #expect(resolved[0].creationDate == adjustedDateB)
    #expect(resolved[1].assetLocalIdentifier == "ASSET-TRIM-A")
    #expect(resolved[1].creationDate == adjustedDateA)
    #expect(resolved[1].location?.coordinate.latitude == 37.7749)
    #expect(resolved[2].assetLocalIdentifier == "ASSET-DOTTED-DATE")
    #expect(resolved[2].creationDate == adjustedDateA)
  }

  @Test("matchClipsToCandidates rejects conflicting filenames and protects claimed sibling assets")
  func matchClipsToCandidatesRejectsConflictingFilenamesUnderLimitedAccess() {
    let baseDate = Date(timeIntervalSince1970: 1_725_000_000)
    let secondClipDate = baseDate.addingTimeInterval(1.5)
    let nearbyUnnamedDate = baseDate.addingTimeInterval(6.0)
    let parkLocation = CLLocation(latitude: 40.7829, longitude: -73.9654)

    // Under Limited Photo Access, IMG_5001.MOV is visible in PhotoKit while IMG_5002.MOV (recorded
    // 1.5s later with nearly identical duration and 1080p dimensions) is outside the limited set.
    let visibleClip = ClipItem(
      fileURL: URL(fileURLWithPath: "/tmp/00_IMG_5001.MOV"),
      duration: 10.0,
      naturalSize: CGSize(width: 1080, height: 1920),
      creationDate: baseDate,
      filename: "IMG_5001.MOV"
    )
    let inaccessibleSiblingClip = ClipItem(
      fileURL: URL(fileURLWithPath: "/tmp/01_IMG_5002.MOV"),
      duration: 10.05,
      naturalSize: CGSize(width: 1080, height: 1920),
      creationDate: secondClipDate,
      filename: "IMG_5002.MOV"
    )
    let nearbyUnnamedClip = ClipItem(
      fileURL: URL(fileURLWithPath: "/tmp/02_unnamed.MOV"),
      duration: 10.05,
      naturalSize: CGSize(width: 1080, height: 1920),
      creationDate: nearbyUnnamedDate,
      filename: nil
    )

    let candidate5001 = VideoMergeEngine.PhotoAssetCandidate(
      localIdentifier: "ASSET-5001",
      duration: 10.0,
      pixelWidth: 1080,
      pixelHeight: 1920,
      creationDate: baseDate,
      location: parkLocation
    ) {
      ["IMG_5001.MOV"]
    }

    // Order 1 ([IMG_5002, IMG_5001]): IMG_5002 must not steal ASSET-5001 in Pass 1.
    let reverseOrderResolved = VideoMergeEngine.matchClipsToCandidates(
      clips: [inaccessibleSiblingClip, visibleClip],
      directCandidatesByID: [:],
      timestampedCandidates: [candidate5001],
      fallbackCandidatesLoader: { _ in
        return [candidate5001]
      }
    )
    #expect(reverseOrderResolved[0].assetLocalIdentifier == nil)
    #expect(reverseOrderResolved[0].creationDate == secondClipDate)
    #expect(reverseOrderResolved[0].location == nil)
    #expect(reverseOrderResolved[1].assetLocalIdentifier == "ASSET-5001")
    #expect(reverseOrderResolved[1].location?.coordinate.latitude == 40.7829)

    // Order 2 ([IMG_5001, IMG_5002, unnamed]): neither IMG_5002 nor a nearby unnamed clip may
    // reuse already-claimed ASSET-5001 in Pass 2's duplicate-clip fallback.
    let forwardOrderResolved = VideoMergeEngine.matchClipsToCandidates(
      clips: [visibleClip, inaccessibleSiblingClip, nearbyUnnamedClip],
      directCandidatesByID: [:],
      timestampedCandidates: [candidate5001],
      authorizationStatus: .limited,
      fallbackCandidatesLoader: { _ in
        return [candidate5001]
      }
    )
    #expect(forwardOrderResolved[0].assetLocalIdentifier == "ASSET-5001")
    #expect(forwardOrderResolved[1].assetLocalIdentifier == nil)
    #expect(forwardOrderResolved[2].assetLocalIdentifier == nil)
  }

  @Test("matchClipsToCandidates preserves chronological unnamed burst identities under Full Access and prevents unnamed cross-claiming under Limited Access")
  func matchClipsToCandidatesPreservesBurstIdentitiesAndLimitedAccessIsolation() async throws {
    let dir = try makeTempDirectory()
    defer {
      try? FileManager.default.removeItem(at: dir)
    }

    let baseDate = Date(timeIntervalSince1970: 1_760_000_000)
    let burstSecondDate = baseDate.addingTimeInterval(1.4)
    let firstLocation = CLLocation(latitude: 37.7749, longitude: -122.4194)
    let secondLocation = CLLocation(latitude: 37.8044, longitude: -122.2712)

    // 1. Chronological unnamed burst Live Photos (1.4s apart) under .authorized must resolve to
    // their exact respective PHAssets even when timestampedCandidates arrives newest-first.
    let unnamedBurstLiveClip1 = ClipItem(
      fileURL: URL(fileURLWithPath: "/tmp/00_LivePhoto.mov"),
      duration: 2.1,
      naturalSize: CGSize(width: 1440, height: 1080),
      creationDate: baseDate,
      filename: nil
    )
    let unnamedBurstLiveClip2 = ClipItem(
      fileURL: URL(fileURLWithPath: "/tmp/01_LivePhoto.mov"),
      duration: 2.3,
      naturalSize: CGSize(width: 1440, height: 1080),
      creationDate: burstSecondDate,
      filename: nil
    )

    let liveBurstAsset1 = VideoMergeEngine.PhotoAssetCandidate(
      localIdentifier: "LIVE-BURST-1",
      duration: 0,
      pixelWidth: 4032,
      pixelHeight: 3024,
      creationDate: baseDate,
      location: firstLocation,
      isLivePhoto: true
    ) {
      ["IMG_9101.HEIC", "IMG_9101.MOV"]
    }
    let liveBurstAsset2 = VideoMergeEngine.PhotoAssetCandidate(
      localIdentifier: "LIVE-BURST-2",
      duration: 0,
      pixelWidth: 4032,
      pixelHeight: 3024,
      creationDate: burstSecondDate,
      location: secondLocation,
      isLivePhoto: true
    ) {
      ["IMG_9102.HEIC", "IMG_9102.MOV"]
    }

    let resolvedBurstLive = VideoMergeEngine.matchClipsToCandidates(
      clips: [unnamedBurstLiveClip1, unnamedBurstLiveClip2],
      directCandidatesByID: [:],
      timestampedCandidates: [liveBurstAsset2, liveBurstAsset1],
      authorizationStatus: .authorized,
      fallbackCandidatesLoader: { _ in
        return []
      }
    )
    #expect(resolvedBurstLive[0].assetLocalIdentifier == "LIVE-BURST-1")
    #expect(resolvedBurstLive[0].creationDate == baseDate)
    #expect(resolvedBurstLive[0].location?.coordinate.latitude == 37.7749)
    #expect(resolvedBurstLive[1].assetLocalIdentifier == "LIVE-BURST-2")
    #expect(resolvedBurstLive[1].creationDate == burstSecondDate)
    #expect(resolvedBurstLive[1].location?.coordinate.latitude == 37.8044)

    let chronologicallySortedLive = ClipOrder.chronological.sorted(resolvedBurstLive)
    #expect(chronologicallySortedLive.map(\.id) == [unnamedBurstLiveClip1.id, unnamedBurstLiveClip2.id])

    // 2. Chronological unnamed burst Slo-Mo videos (1.3s apart) under .authorized must resolve to
    // their exact PHAssets without swapping creationDate, location, or Slo-Mo speed-ramp segments.
    let rawHFRBurstURL1 = try await TestVideoFixtureFactory.makeVideo(
      in: dir,
      filename: "burst_hfr_1.mov",
      size: CGSize(width: 160, height: 90),
      duration: 4.0,
      fps: 120,
      color: .red,
      includeAudio: true,
      creationDate: baseDate
    )
    let rawHFRBurstURL2 = try await TestVideoFixtureFactory.makeVideo(
      in: dir,
      filename: "burst_hfr_2.mov",
      size: CGSize(width: 160, height: 90),
      duration: 4.0,
      fps: 120,
      color: .blue,
      includeAudio: true,
      creationDate: baseDate.addingTimeInterval(1.3)
    )

    let unnamedHFRBurstClip1 = ClipItem(
      fileURL: rawHFRBurstURL1,
      duration: 4.0,
      naturalSize: CGSize(width: 160, height: 90),
      creationDate: baseDate,
      filename: nil,
      nominalFrameRate: 120
    )
    let unnamedHFRBurstClip2 = ClipItem(
      fileURL: rawHFRBurstURL2,
      duration: 4.0,
      naturalSize: CGSize(width: 160, height: 90),
      creationDate: baseDate.addingTimeInterval(1.3),
      filename: nil,
      nominalFrameRate: 120
    )

    let hfrBurstAsset1 = VideoMergeEngine.PhotoAssetCandidate(
      localIdentifier: "HFR-BURST-1",
      duration: 10.0,
      pixelWidth: 160,
      pixelHeight: 90,
      creationDate: baseDate,
      location: firstLocation,
      isHighFrameRateVideo: true
    ) {
      ["IMG_9201.MOV"]
    }
    let hfrBurstAsset2 = VideoMergeEngine.PhotoAssetCandidate(
      localIdentifier: "HFR-BURST-2",
      duration: 14.0,
      pixelWidth: 160,
      pixelHeight: 90,
      creationDate: baseDate.addingTimeInterval(1.3),
      location: secondLocation,
      isHighFrameRateVideo: true
    ) {
      ["IMG_9202.MOV"]
    }

    let burstSegments1 = [
      TimeScaledSegment(
        sourceRange: CMTimeRange(
          start: .zero,
          duration: CMTime(seconds: 4.0, preferredTimescale: 600)
        ),
        targetDuration: CMTime(seconds: 10.0, preferredTimescale: 600)
      ),
    ]
    let burstSegments2 = [
      TimeScaledSegment(
        sourceRange: CMTimeRange(
          start: .zero,
          duration: CMTime(seconds: 4.0, preferredTimescale: 600)
        ),
        targetDuration: CMTime(seconds: 14.0, preferredTimescale: 600)
      ),
    ]

    let burstAuthorizedPhotoLib = MockPhotoLibraryController(
      initialStatus: .authorized,
      promptResult: .authorized,
      resolver: { clips in
        return VideoMergeEngine.matchClipsToCandidates(
          clips: clips,
          directCandidatesByID: [:],
          timestampedCandidates: [hfrBurstAsset2, hfrBurstAsset1],
          authorizationStatus: .authorized,
          fallbackCandidatesLoader: { _ in
            return []
          }
        )
      },
      sloMoSegmentsByIdentifier: [
        "HFR-BURST-1": burstSegments1,
        "HFR-BURST-2": burstSegments2,
      ]
    )
    let burstEngine = VideoMergeEngine(photoLibrary: burstAuthorizedPhotoLib)
    let preparedHFRBurst = try await burstEngine.prepareClipsForMerge(
      clips: [unnamedHFRBurstClip1, unnamedHFRBurstClip2]
    )
    #expect(preparedHFRBurst[0].assetLocalIdentifier == "HFR-BURST-1")
    #expect(preparedHFRBurst[0].creationDate == baseDate)
    #expect(preparedHFRBurst[0].location?.coordinate.latitude == 37.7749)
    #expect(abs(preparedHFRBurst[0].duration - 10.0) < 0.05)
    #expect(preparedHFRBurst[1].assetLocalIdentifier == "HFR-BURST-2")
    #expect(preparedHFRBurst[1].creationDate == baseDate.addingTimeInterval(1.3))
    #expect(preparedHFRBurst[1].location?.coordinate.latitude == 37.8044)
    #expect(abs(preparedHFRBurst[1].duration - 14.0) < 0.05)

    // Also verify standard unnamed burst videos (1.2s apart) and Full Access unnamed Pass-2
    // duplicate behavior (QuickTime <= 1.0s rounding allowed, 1.4s distinct burst shot rejected).
    let unnamedBurstVideo1 = ClipItem(
      fileURL: URL(fileURLWithPath: "/tmp/00_Video.mov"),
      duration: 5.02,
      naturalSize: CGSize(width: 1080, height: 1920),
      creationDate: baseDate,
      filename: nil
    )
    let unnamedBurstVideo2 = ClipItem(
      fileURL: URL(fileURLWithPath: "/tmp/01_Video.mov"),
      duration: 5.10,
      naturalSize: CGSize(width: 1080, height: 1920),
      creationDate: baseDate.addingTimeInterval(1.2),
      filename: nil
    )
    let videoBurstAsset1 = VideoMergeEngine.PhotoAssetCandidate(
      localIdentifier: "VIDEO-BURST-1",
      duration: 5.02,
      pixelWidth: 1080,
      pixelHeight: 1920,
      creationDate: baseDate,
      location: firstLocation
    ) {
      ["IMG_9301.MOV"]
    }
    let videoBurstAsset2 = VideoMergeEngine.PhotoAssetCandidate(
      localIdentifier: "VIDEO-BURST-2",
      duration: 5.10,
      pixelWidth: 1080,
      pixelHeight: 1920,
      creationDate: baseDate.addingTimeInterval(1.2),
      location: secondLocation
    ) {
      ["IMG_9302.MOV"]
    }

    let resolvedBurstVideos = VideoMergeEngine.matchClipsToCandidates(
      clips: [unnamedBurstVideo1, unnamedBurstVideo2],
      directCandidatesByID: [:],
      timestampedCandidates: [videoBurstAsset2, videoBurstAsset1],
      authorizationStatus: .authorized,
      fallbackCandidatesLoader: { _ in
        return []
      }
    )
    #expect(resolvedBurstVideos[0].assetLocalIdentifier == "VIDEO-BURST-1")
    #expect(resolvedBurstVideos[1].assetLocalIdentifier == "VIDEO-BURST-2")

    // Under .authorized, a true unnamed duplicate within <= 1.0s QuickTime rounding of an
    // already-claimed PHPicker asset still resolves, whereas a 1.4s-apart burst shot whose own
    // asset is missing must not duplicate-claim VIDEO-BURST-1.
    let pickerClaimedVideo1 = ClipItem(
      fileURL: URL(fileURLWithPath: "/tmp/02_Video.mov"),
      assetLocalIdentifier: "VIDEO-BURST-1",
      duration: 5.02,
      naturalSize: CGSize(width: 1080, height: 1920),
      creationDate: baseDate,
      filename: nil
    )
    let quickTimeRoundedDuplicateVideo1 = ClipItem(
      fileURL: URL(fileURLWithPath: "/tmp/03_Video.mov"),
      duration: 5.04,
      naturalSize: CGSize(width: 1080, height: 1920),
      creationDate: baseDate.addingTimeInterval(-0.6),
      filename: nil
    )
    let distinctBurstShotMissingAsset = ClipItem(
      fileURL: URL(fileURLWithPath: "/tmp/04_Video.mov"),
      duration: 5.04,
      naturalSize: CGSize(width: 1080, height: 1920),
      creationDate: baseDate.addingTimeInterval(1.4),
      filename: nil
    )
    let authorizedDuplicateCheck = VideoMergeEngine.matchClipsToCandidates(
      clips: [pickerClaimedVideo1, quickTimeRoundedDuplicateVideo1, distinctBurstShotMissingAsset],
      directCandidatesByID: ["VIDEO-BURST-1": videoBurstAsset1],
      timestampedCandidates: [videoBurstAsset1],
      authorizationStatus: .authorized,
      fallbackCandidatesLoader: { _ in
        return [videoBurstAsset1]
      }
    )
    #expect(authorizedDuplicateCheck[0].assetLocalIdentifier == "VIDEO-BURST-1")
    #expect(authorizedDuplicateCheck[1].assetLocalIdentifier == "VIDEO-BURST-1")
    #expect(authorizedDuplicateCheck[2].assetLocalIdentifier == nil)

    // 3. Limited Access (.limited): [UnnamedOutOfScopeClip (t=+6s), NamedVisibleClip (t=0s)]
    // must assign ASSET-VISIBLE-5001 exclusively to NamedVisibleClip without letting the preceding
    // unnamed out-of-scope clip steal it in Pass 1.
    let unnamedOutOfScope6sClip = ClipItem(
      fileURL: URL(fileURLWithPath: "/tmp/00_Video.mov"),
      duration: 8.0,
      naturalSize: CGSize(width: 1080, height: 1920),
      creationDate: baseDate.addingTimeInterval(6.0),
      filename: nil
    )
    let namedVisibleClip = ClipItem(
      fileURL: URL(fileURLWithPath: "/tmp/01_IMG_5001.MOV"),
      duration: 8.0,
      naturalSize: CGSize(width: 1080, height: 1920),
      creationDate: baseDate,
      filename: "IMG_5001.MOV"
    )
    let visibleAsset5001 = VideoMergeEngine.PhotoAssetCandidate(
      localIdentifier: "ASSET-VISIBLE-5001",
      duration: 8.0,
      pixelWidth: 1080,
      pixelHeight: 1920,
      creationDate: baseDate,
      location: firstLocation
    ) {
      ["IMG_5001.MOV"]
    }

    let limitedNamedBatch = VideoMergeEngine.matchClipsToCandidates(
      clips: [unnamedOutOfScope6sClip, namedVisibleClip],
      directCandidatesByID: [:],
      timestampedCandidates: [visibleAsset5001],
      authorizationStatus: .limited,
      fallbackCandidatesLoader: { _ in
        return [visibleAsset5001]
      }
    )
    #expect(limitedNamedBatch[0].assetLocalIdentifier == nil)
    #expect(limitedNamedBatch[0].hasResolvedPhotoAsset == false)
    #expect(limitedNamedBatch[1].assetLocalIdentifier == "ASSET-VISIBLE-5001")
    #expect(limitedNamedBatch[1].hasResolvedPhotoAsset == true)

    // 4. Limited Access (.limited): [VisibleBurstClip (t=0s), UnnamedOutOfScopeBurstClip (t=+1.2s)]
    // (and the reverse input order, plus a sub-second +0.4s out-of-scope burst sibling) must
    // resolve ONLY VisibleBurstClip while keeping out-of-scope unnamed siblings unresolved.
    let visibleUnnamedBurstClip = ClipItem(
      fileURL: URL(fileURLWithPath: "/tmp/00_LivePhoto.mov"),
      duration: 2.2,
      naturalSize: CGSize(width: 1440, height: 1080),
      creationDate: baseDate,
      filename: nil
    )
    let unnamedOutOfScopeBurstClip = ClipItem(
      fileURL: URL(fileURLWithPath: "/tmp/01_LivePhoto.mov"),
      duration: 2.2,
      naturalSize: CGSize(width: 1440, height: 1080),
      creationDate: baseDate.addingTimeInterval(1.2),
      filename: nil
    )
    let unnamedSubSecondOutOfScopeBurstClip = ClipItem(
      fileURL: URL(fileURLWithPath: "/tmp/02_LivePhoto.mov"),
      duration: 2.2,
      naturalSize: CGSize(width: 1440, height: 1080),
      creationDate: baseDate.addingTimeInterval(0.4),
      filename: nil
    )

    let limitedBurstForward = VideoMergeEngine.matchClipsToCandidates(
      clips: [
        visibleUnnamedBurstClip,
        unnamedOutOfScopeBurstClip,
        unnamedSubSecondOutOfScopeBurstClip,
      ],
      directCandidatesByID: [:],
      timestampedCandidates: [liveBurstAsset1],
      authorizationStatus: .limited,
      fallbackCandidatesLoader: { _ in
        return [liveBurstAsset1]
      }
    )
    #expect(limitedBurstForward[0].assetLocalIdentifier == "LIVE-BURST-1")
    #expect(limitedBurstForward[0].hasResolvedPhotoAsset == true)
    #expect(limitedBurstForward[1].assetLocalIdentifier == nil)
    #expect(limitedBurstForward[1].hasResolvedPhotoAsset == false)
    #expect(limitedBurstForward[2].assetLocalIdentifier == nil)
    #expect(limitedBurstForward[2].hasResolvedPhotoAsset == false)

    let limitedBurstReverse = VideoMergeEngine.matchClipsToCandidates(
      clips: [unnamedOutOfScopeBurstClip, visibleUnnamedBurstClip],
      directCandidatesByID: [:],
      timestampedCandidates: [liveBurstAsset1],
      authorizationStatus: .limited,
      fallbackCandidatesLoader: { _ in
        return [liveBurstAsset1]
      }
    )
    #expect(limitedBurstReverse[0].assetLocalIdentifier == nil)
    #expect(limitedBurstReverse[0].hasResolvedPhotoAsset == false)
    #expect(limitedBurstReverse[1].assetLocalIdentifier == "LIVE-BURST-1")
    #expect(limitedBurstReverse[1].hasResolvedPhotoAsset == true)
  }

  @Test("Duration-scoped fallback separates video and Live Photo fetches so >250 newer Live Photos never starve older short-video metadata matching")
  func durationScopedFallbackSeparatesVideoAndLivePhotoFetchesWithoutStarvation() {
    let baseRecentDate = Date(timeIntervalSince1970: 1_750_000_000)
    let olderAdjustedVideoDate = Date(timeIntervalSince1970: 1_700_000_000)
    let recentLivePhotoDate = baseRecentDate.addingTimeInterval(-120)
    let beachLocation = CLLocation(latitude: 36.9641, longitude: -122.0177)

    // Populate a simulated PhotoKit catalog containing 300 newer Live Photos (> 250 fetchLimit),
    // one older 3.2s video whose date was adjusted in Apple Photos, and one recent Live Photo.
    var catalog: [SimulatedFallbackAssetRecord] = []
    catalog.reserveCapacity(302)

    for index in 0..<300 {
      let creationDate = baseRecentDate.addingTimeInterval(TimeInterval(-index))
      let identifier = "LIVE-NOISE-\(index)"
      let filename = String(format: "IMG_%04d.HEIC", 8000 + index)
      let pairedFilename = String(format: "IMG_%04d.MOV", 8000 + index)
      let candidate = VideoMergeEngine.PhotoAssetCandidate(
        localIdentifier: identifier,
        duration: 0,
        pixelWidth: 4032,
        pixelHeight: 3024,
        creationDate: creationDate,
        location: nil,
        isLivePhoto: true
      ) {
        [filename, pairedFilename]
      }
      catalog.append(
        SimulatedFallbackAssetRecord(
          mediaType: PHAssetMediaType.image.rawValue,
          mediaSubtype: PHAssetMediaSubtype.photoLive.rawValue,
          duration: 0,
          creationDate: creationDate,
          candidate: candidate
        )
      )
    }

    let targetShortVideoCandidate = VideoMergeEngine.PhotoAssetCandidate(
      localIdentifier: "ASSET-OLD-SHORT-VIDEO",
      duration: 3.2,
      pixelWidth: 1080,
      pixelHeight: 1920,
      creationDate: olderAdjustedVideoDate,
      location: beachLocation
    ) {
      ["IMG_3020.MOV"]
    }
    catalog.append(
      SimulatedFallbackAssetRecord(
        mediaType: PHAssetMediaType.video.rawValue,
        mediaSubtype: 0,
        duration: 3.2,
        creationDate: olderAdjustedVideoDate,
        candidate: targetShortVideoCandidate
      )
    )

    let targetLivePhotoCandidate = VideoMergeEngine.PhotoAssetCandidate(
      localIdentifier: "ASSET-MATCHED-LIVE-PHOTO",
      duration: 0,
      pixelWidth: 4032,
      pixelHeight: 3024,
      creationDate: recentLivePhotoDate,
      location: beachLocation,
      isLivePhoto: true
    ) {
      ["IMG_7777.HEIC", "IMG_7777.MOV"]
    }
    catalog.append(
      SimulatedFallbackAssetRecord(
        mediaType: PHAssetMediaType.image.rawValue,
        mediaSubtype: PHAssetMediaSubtype.photoLive.rawValue,
        duration: 0,
        creationDate: recentLivePhotoDate,
        candidate: targetLivePhotoCandidate
      )
    )

    let executeSimulatedFetch = { (options: PHFetchOptions) -> [VideoMergeEngine.PhotoAssetCandidate] in
      let matching: [SimulatedFallbackAssetRecord]
      if let predicate = options.predicate {
        matching = catalog.filter { record in
          return predicate.evaluate(with: record)
        }
      } else {
        matching = catalog
      }

      let sorted: [SimulatedFallbackAssetRecord]
      if let descriptors = options.sortDescriptors, !descriptors.isEmpty {
        sorted =
          ((matching as NSArray).sortedArray(using: descriptors)
          as? [SimulatedFallbackAssetRecord]) ?? matching
      } else {
        sorted = matching
      }

      let limited: ArraySlice<SimulatedFallbackAssetRecord>
      if options.fetchLimit > 0 {
        limited = sorted.prefix(options.fetchLimit)
      } else {
        limited = sorted[...]
      }

      return limited.map(\.candidate)
    }

    // 1. Short 3.2s video whose container lacks a timestamp (or had its Photos date adjusted)
    // paired with a 2.4s extracted Live Photo clip: both resolve accurately despite 300 newer
    // Live Photos exceeding the 250-item fetchLimit.
    let shortVideoClip = ClipItem(
      fileURL: URL(fileURLWithPath: "/tmp/00_IMG_3020.MOV"),
      duration: 3.2,
      naturalSize: CGSize(width: 1080, height: 1920),
      creationDate: nil,
      filename: "IMG_3020.MOV"
    )
    let livePhotoClip = ClipItem(
      fileURL: URL(fileURLWithPath: "/tmp/01_IMG_7777.MOV"),
      duration: 2.4,
      naturalSize: CGSize(width: 1440, height: 1080),
      creationDate: nil,
      filename: "IMG_7777.MOV"
    )

    var fetchQueryCount = 0
    let resolvedShortAndLive = VideoMergeEngine.matchClipsToCandidates(
      clips: [shortVideoClip, livePhotoClip],
      directCandidatesByID: [:],
      timestampedCandidates: [],
      fallbackCandidatesLoader: { unresolved in
        return VideoMergeEngine.loadDurationScopedFallbackCandidates(
          for: unresolved,
          fetchLimit: 250
        ) { options in
          fetchQueryCount += 1
          return executeSimulatedFetch(options)
        }
      }
    )

    #expect(fetchQueryCount == 2)
    #expect(resolvedShortAndLive[0].assetLocalIdentifier == "ASSET-OLD-SHORT-VIDEO")
    #expect(resolvedShortAndLive[0].hasResolvedPhotoAsset == true)
    #expect(resolvedShortAndLive[0].creationDate == olderAdjustedVideoDate)
    #expect(resolvedShortAndLive[0].location?.coordinate.latitude == 36.9641)
    #expect(resolvedShortAndLive[1].assetLocalIdentifier == "ASSET-MATCHED-LIVE-PHOTO")
    #expect(resolvedShortAndLive[1].hasResolvedPhotoAsset == true)

    // 2. When all unresolved clips exceed 6.0s, only the duration-scoped .video query runs.
    let longVideoClip = ClipItem(
      fileURL: URL(fileURLWithPath: "/tmp/00_IMG_9000.MOV"),
      duration: 12.0,
      naturalSize: CGSize(width: 1080, height: 1920),
      creationDate: nil,
      filename: "IMG_9000.MOV"
    )
    var longClipQueryCount = 0
    _ = VideoMergeEngine.loadDurationScopedFallbackCandidates(
      for: [longVideoClip],
      fetchLimit: 250
    ) { options in
      longClipQueryCount += 1
      return executeSimulatedFetch(options)
    }
    #expect(longClipQueryCount == 1)
  }

  @Test(
    "Sequential re-encode merge covers full composition duration across high-LCM video and audio timescales"
  )
  func mergeSequentialHighLCMTimescalesCoversCompositionDuration() async throws {
    let dir = try makeTempDirectory()
    defer { try? FileManager.default.removeItem(at: dir) }

    // Prime/coprime video and audio timescales (2997, 1_000_000, 44_100, and 48_000) push the
    // composition's least common multiple past kCMTimeMaxTimescale (1e9), exercising segment-end
    // cursor tracking and full composition.duration instruction coverage.
    let clip1URL = try await Self.makeCustomTimescaleFixture(
      in: dir,
      filename: "ntsc_44k.mov",
      frameCount: 12,
      frameStep: 100,
      videoTimescale: 2_997,
      transform: CGAffineTransform(rotationAngle: .pi / 2),
      audioSampleRate: 44_100,
      audioSampleCount: 17_657
    )
    let clip2URL = try await Self.makeCustomTimescaleFixture(
      in: dir,
      filename: "usec_48k.mov",
      frameCount: 12,
      frameStep: 33_333,
      videoTimescale: 1_000_000,
      transform: .identity,
      audioSampleRate: 48_000,
      audioSampleCount: 19_199
    )
    let clip3URL = try await Self.makeCustomTimescaleFixture(
      in: dir,
      filename: "ntsc_tail_48k.mov",
      frameCount: 12,
      frameStep: 100,
      videoTimescale: 2_997,
      transform: .identity,
      audioSampleRate: 48_000,
      audioSampleCount: 19_219
    )

    let clip1 = makeClipItem(
      from: clip1URL,
      duration: 1_200.0 / 2_997.0,
      size: CGSize(width: 160, height: 90),
      transform: CGAffineTransform(rotationAngle: .pi / 2)
    )
    let clip2 = makeClipItem(
      from: clip2URL,
      duration: 399_996.0 / 1_000_000.0,
      size: CGSize(width: 160, height: 90),
      transform: .identity
    )
    let clip3 = makeClipItem(
      from: clip3URL,
      duration: 1_200.0 / 2_997.0,
      size: CGSize(width: 160, height: 90),
      transform: .identity
    )

    let outputURL = dir.appendingPathComponent("high_lcm_merged.mov")
    let engine = VideoMergeEngine()
    let outputDuration = try await engine.mergeToFile(
      clips: [clip1, clip2, clip3],
      configuration: MergeConfiguration(transitionStyle: .none),
      outputURL: outputURL
    )

    let expectedTotal = clip1.duration + clip2.duration + clip3.duration
    #expect(FileManager.default.fileExists(atPath: outputURL.path))
    #expect(abs(outputDuration - expectedTotal) < 0.15)
  }

  @Test("Transition merge preserves sub-tolerance 600 Hz duration near Auto-Trim interval multiple")
  func mergeTransitionNearIntervalMultipleAvoidsCliffTrim() async throws {
    let dir = try makeTempDirectory()
    defer { try? FileManager.default.removeItem(at: dir) }

    // Two NTSC 30000-timescale clips (165029/30000s = 5.50097s and 149999/30000s = 4.99997s)
    // with a 0.5s cross-dissolve quantize in buildTransitionTracks to 5999/600s (9.9983s).
    // Auto-Trim (5s) must treat 9.9983s as matching the 10s boundary rather than dropping to 5s.
    let clip1URL = try await Self.makeCustomTimescaleFixture(
      in: dir,
      filename: "near_10_a.mov",
      frameCount: 55,
      frameStep: 3_000,
      videoTimescale: 30_000,
      transform: .identity,
      audioSampleRate: 44_100,
      audioSampleCount: 242_550
    )
    let clip2URL = try await Self.makeCustomTimescaleFixture(
      in: dir,
      filename: "near_10_b.mov",
      frameCount: 50,
      frameStep: 2_999,
      videoTimescale: 30_000,
      transform: .identity,
      audioSampleRate: 44_100,
      audioSampleCount: 220_450
    )

    let asset1Duration = try await AVURLAsset(url: clip1URL).load(.duration)
    let asset2Duration = try await AVURLAsset(url: clip2URL).load(.duration)
    let clips = [
      ClipItem(
        fileURL: clip1URL,
        duration: asset1Duration.seconds,
        mediaDuration: asset1Duration,
        naturalSize: CGSize(width: 160, height: 90)
      ),
      ClipItem(
        fileURL: clip2URL,
        duration: asset2Duration.seconds,
        mediaDuration: asset2Duration,
        naturalSize: CGSize(width: 160, height: 90)
      ),
    ]
    let config = MergeConfiguration(
      transitionStyle: .crossDissolve,
      autoTrimEnabled: true,
      autoTrimInterval: .fiveSeconds
    )
    let uiEstimate = config.estimatedOutputDuration(
      forMediaDurations: clips.map(\.mediaDuration)
    )
    let outputURL = dir.appendingPathComponent("near_10_merged.mov")
    let actualOutput = try await VideoMergeEngine().mergeToFile(
      clips: clips,
      configuration: config,
      outputURL: outputURL
    )

    #expect(abs(uiEstimate - 10.0) < 0.02)
    #expect(abs(actualOutput - uiEstimate) < 0.02)
    #expect(actualOutput > 9.95)
  }

  @concurrent
  private static func makeCustomTimescaleFixture(
    in directory: URL,
    filename: String,
    frameCount: Int,
    frameStep: CMTimeValue,
    videoTimescale: CMTimeScale,
    transform: CGAffineTransform,
    audioSampleRate: Int,
    audioSampleCount: Int
  ) async throws -> URL {
    return try await TestVideoFixtureFactory.makeCustomTimescaleVideo(
      in: directory,
      filename: filename,
      size: CGSize(width: 160, height: 90),
      frameCount: frameCount,
      frameStep: frameStep,
      videoTimescale: videoTimescale,
      transform: transform,
      audioSampleRate: audioSampleRate,
      audioSampleCount: audioSampleCount
    )
  }

  // MARK: - Protected Source Cleanup, Live Photos, Audio Leveling, Mute, Slo-Mo, HDR, & Preview

  @Test("deletableSourceAssetIdentifiers and performSourceAssetCleanup exclude favorited and in-album assets")
  func protectedSourceCleanupFiltersFavoritesAndAlbums() async throws {
    let candidates = [
      SourceCleanupAssetCandidate(
        localIdentifier: "NORMAL-1",
        isFavorite: false,
        isInUserAlbum: false
      ),
      SourceCleanupAssetCandidate(
        localIdentifier: "FAVORITE-1",
        isFavorite: true,
        isInUserAlbum: false
      ),
      SourceCleanupAssetCandidate(
        localIdentifier: "ALBUM-1",
        isFavorite: false,
        isInUserAlbum: true
      ),
      SourceCleanupAssetCandidate(
        localIdentifier: "BOTH-1",
        isFavorite: true,
        isInUserAlbum: true
      ),
      SourceCleanupAssetCandidate(
        localIdentifier: "NORMAL-2",
        isFavorite: false,
        isInUserAlbum: false
      ),
      SourceCleanupAssetCandidate(
        localIdentifier: "NORMAL-1",
        isFavorite: false,
        isInUserAlbum: false
      ),
    ]

    let deletable = VideoMergeEngine.deletableSourceAssetIdentifiers(from: candidates)
    #expect(deletable == ["NORMAL-1", "NORMAL-2"])

    let photoMock = MockPhotoLibraryController(
      initialStatus: .authorized,
      promptResult: .authorized,
      resolver: { $0 },
      deleteHandler: { ids in
        let filtered = ids.filter { !$0.hasPrefix("PROTECTED-") }
        if filtered.isEmpty {
          return .skippedNoDeletableAssets
        } else {
          return .deleted(count: filtered.count)
        }
      }
    )
    let engine = VideoMergeEngine(photoLibrary: photoMock)

    let skippedResult = try await engine.performSourceAssetCleanup(
      localIdentifiers: ["PROTECTED-FAV", "PROTECTED-ALBUM"]
    )
    #expect(skippedResult == .skippedNoDeletableAssets)
    #expect(skippedResult.didDeleteAssets == false)

    let mixedResult = try await engine.performSourceAssetCleanup(
      localIdentifiers: ["PROTECTED-FAV", "REGULAR-CLIP"]
    )
    #expect(mixedResult == .deleted(count: 1))
    #expect(mixedResult.didDeleteAssets == true)
  }

  @Test("mergeAndSave excludes trailing source clips completely removed by Auto-Trim from cleanup identifiers")
  func mergeAndSaveExcludesClipsCompletelyRemovedByAutoTrimFromSourceCleanup() async throws {
    let dir = try makeTempDirectory()
    defer {
      try? FileManager.default.removeItem(at: dir)
    }

    let url1 = try await TestVideoFixtureFactory.makeVideo(
      in: dir,
      filename: "clip1.mov",
      size: CGSize(width: 160, height: 90),
      duration: 3.0,
      color: .red
    )
    let url2 = try await TestVideoFixtureFactory.makeVideo(
      in: dir,
      filename: "clip2.mov",
      size: CGSize(width: 160, height: 90),
      duration: 3.0,
      color: .green
    )
    let url3 = try await TestVideoFixtureFactory.makeVideo(
      in: dir,
      filename: "clip3.mov",
      size: CGSize(width: 160, height: 90),
      duration: 3.0,
      color: .blue
    )

    let clips = [
      ClipItem(
        fileURL: url1,
        assetLocalIdentifier: "ASSET-KEPT",
        hasResolvedPhotoAsset: true,
        duration: 3.0,
        naturalSize: CGSize(width: 160, height: 90)
      ),
      ClipItem(
        fileURL: url2,
        assetLocalIdentifier: "ASSET-PARTIAL",
        hasResolvedPhotoAsset: true,
        duration: 3.0,
        naturalSize: CGSize(width: 160, height: 90)
      ),
      ClipItem(
        fileURL: url3,
        assetLocalIdentifier: "ASSET-REMOVED",
        hasResolvedPhotoAsset: true,
        duration: 3.0,
        naturalSize: CGSize(width: 160, height: 90)
      ),
    ]

    let mockPhotoLibrary = MockPhotoLibraryController(
      initialStatus: .authorized,
      promptResult: .authorized
    ) { pendingClips in
      return pendingClips
    }
    let engine = VideoMergeEngine(
      assetExporter: MockVideoAssetExporter(results: [.success, .success, .success]),
      photoLibrary: mockPhotoLibrary
    )

    // Instant cuts: 3s + 3s + 3s = 9s trimmed to 5s cuts out Clip 3 (6s..<9s) completely.
    let instantCutResult = try await engine.mergeAndSave(
      clips: clips,
      configuration: MergeConfiguration(
        transitionStyle: .none,
        deleteSourceClipsAfterMerge: true,
        autoTrimEnabled: true,
        autoTrimInterval: .fiveSeconds
      )
    )
    #expect(instantCutResult.sourceAssetIdentifiers == ["ASSET-KEPT", "ASSET-PARTIAL"])

    // Transitions (0.5s overlap): Clip 1 = 0..<3.0, Clip 2 = 2.5..<5.5, Clip 3 = 5.0..<8.0.
    // Trimming to 5.0s leaves zero overlap with Clip 3, so ASSET-REMOVED remains excluded.
    let transitionExcludedResult = try await engine.mergeAndSave(
      clips: clips,
      configuration: MergeConfiguration(
        transitionStyle: .crossDissolve,
        deleteSourceClipsAfterMerge: true,
        autoTrimEnabled: true,
        autoTrimInterval: .fiveSeconds
      )
    )
    #expect(transitionExcludedResult.sourceAssetIdentifiers == ["ASSET-KEPT", "ASSET-PARTIAL"])

    // Duplicate asset check: if Clip 3 reuses ASSET-KEPT (which contributed in Clip 1), ASSET-KEPT stays.
    var duplicateClips = clips
    duplicateClips[2] = ClipItem(
      fileURL: url3,
      assetLocalIdentifier: "ASSET-KEPT",
      hasResolvedPhotoAsset: true,
      duration: 3.0,
      naturalSize: CGSize(width: 160, height: 90)
    )
    let duplicateResult = try await engine.mergeAndSave(
      clips: duplicateClips,
      configuration: MergeConfiguration(
        transitionStyle: .none,
        deleteSourceClipsAfterMerge: true,
        autoTrimEnabled: true,
        autoTrimInterval: .fiveSeconds
      )
    )
    #expect(duplicateResult.sourceAssetIdentifiers == ["ASSET-KEPT", "ASSET-PARTIAL"])
  }

  @Test("Live Photos load alongside videos while static images are skipped, and match PhotoKit Live Photo metadata")
  func livePhotoMixedLoadingAndMetadataResolution() async throws {
    let dir = try makeTempDirectory()
    defer {
      try? FileManager.default.removeItem(at: dir)
    }

    let videoURL = try await TestVideoFixtureFactory.makeVideo(
      in: dir,
      filename: "IMG_5001.MOV",
      size: CGSize(width: 160, height: 120),
      duration: 3.0,
      color: .blue
    )
    let pairedLiveVideoURL = try await TestVideoFixtureFactory.makeVideo(
      in: dir,
      filename: "IMG_5002.MOV",
      size: CGSize(width: 160, height: 120),
      duration: 2.2,
      color: .green
    )

    let movieProvider = makeMovieItemProvider(url: videoURL, suggestedName: "IMG_5001.MOV")

    let livePhotoProvider = NSItemProvider()
    livePhotoProvider.suggestedName = "IMG_5002"
    livePhotoProvider.registerDataRepresentation(
      forTypeIdentifier: UTType.livePhoto.identifier,
      visibility: .all
    ) { completion in
      completion(Data(), nil)
      return nil
    }

    let textAttachmentProvider = NSItemProvider()
    textAttachmentProvider.registerDataRepresentation(
      forTypeIdentifier: UTType.plainText.identifier,
      visibility: .all
    ) { completion in
      completion(Data("not a video".utf8), nil)
      return nil
    }

    let corruptImageProvider = NSItemProvider()
    corruptImageProvider.registerDataRepresentation(
      forTypeIdentifier: UTType.jpeg.identifier,
      visibility: .all
    ) { completion in
      completion(Data([0xFF, 0xD8, 0xFF]), nil)
      return nil
    }

    let liveExtractor = MockLivePhotoVideoExtractor(pairedVideoSourceURL: pairedLiveVideoURL)
    let captureDate = Date(timeIntervalSince1970: 1_750_100_000)
    let parkLocation = CLLocation(latitude: 37.7749, longitude: -122.4194)

    let liveCandidate = VideoMergeEngine.PhotoAssetCandidate(
      localIdentifier: "LIVE-PHOTO-ASSET-ID",
      duration: 0.0,
      pixelWidth: 4032,
      pixelHeight: 3024,
      creationDate: captureDate,
      location: parkLocation,
      isLivePhoto: true
    ) {
      ["IMG_5002.HEIC", "IMG_5002.MOV"]
    }

    let photoMock = MockPhotoLibraryController(
      initialStatus: .authorized,
      promptResult: .authorized,
      resolver: { clips in
        VideoMergeEngine.matchClipsToCandidates(
          clips: clips,
          directCandidatesByID: [:],
          timestampedCandidates: [liveCandidate],
          fallbackCandidatesLoader: { _ in [liveCandidate] }
        )
      }
    )

    let engine = VideoMergeEngine(
      photoLibrary: photoMock,
      livePhotoExtractor: liveExtractor
    )
    let loaded = try await engine.loadClips(
      from: [textAttachmentProvider, corruptImageProvider, livePhotoProvider, movieProvider]
    )
    defer {
      engine.cleanupTemporaryFiles(for: loaded)
    }

    #expect(loaded.count == 2)
    #expect(loaded[0].assetLocalIdentifier == "LIVE-PHOTO-ASSET-ID")
    #expect(loaded[0].creationDate == captureDate)
    #expect(loaded[0].location?.coordinate.latitude == parkLocation.coordinate.latitude)
    #expect(abs(loaded[0].duration - 2.2) < 0.25)
    #expect(abs(loaded[1].duration - 3.0) < 0.25)

    // Enforcing maxCount filters unsupported attachments and corrupt images before capping
    // supported items, preserving valid trailing videos while stopping strictly at maxCount.
    let extraMovieProvider = makeMovieItemProvider(url: videoURL, suggestedName: "IMG_5003.MOV")
    let mixedExtensionItem = NSExtensionItem()
    mixedExtensionItem.attachments = [
      textAttachmentProvider,
      corruptImageProvider,
      livePhotoProvider,
      movieProvider,
      extraMovieProvider,
    ]
    let cappedMixed = try await engine.loadClips(from: [mixedExtensionItem], maxCount: 2)
    defer {
      engine.cleanupTemporaryFiles(for: cappedMixed)
    }

    #expect(cappedMixed.count == 2)
    #expect(abs(cappedMixed[0].duration - 2.2) < 0.25)
    #expect(abs(cappedMixed[1].duration - 3.0) < 0.25)

    let loadedClips = try await engine.loadClips(
      from: [textAttachmentProvider, livePhotoProvider, movieProvider]
    )
    defer {
      engine.cleanupTemporaryFiles(for: loadedClips)
    }

    #expect(loadedClips.count == 2)
  }

  @Test("Static photos extract EXIF metadata, preserve upright framing, render alternating Ken Burns motion across 4s slides, and match static PhotoKit assets separately")
  func staticPhotoKenBurnsEndToEnd() async throws {
    let dir = try makeTempDirectory()
    defer {
      try? FileManager.default.removeItem(at: dir)
    }

    // Build a split-color JPEG (top half red, bottom half blue) with EXIF date, GPS, and orientation.
    let jpegURL = dir.appendingPathComponent("IMG_7001.JPG")
    let sourceSize = CGSize(width: 320, height: 240)
    let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
    let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue
    let cgContext = try #require(
      CGContext(
        data: nil,
        width: Int(sourceSize.width),
        height: Int(sourceSize.height),
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: colorSpace,
        bitmapInfo: bitmapInfo
      )
    )
    // CoreGraphics bottom-left origin: bottom blue, top red.
    cgContext.setFillColor(red: 0.1, green: 0.2, blue: 0.9, alpha: 1.0)
    cgContext.fill(CGRect(x: 0, y: 0, width: sourceSize.width, height: sourceSize.height / 2))
    cgContext.setFillColor(red: 0.9, green: 0.1, blue: 0.1, alpha: 1.0)
    cgContext.fill(
      CGRect(
        x: 0,
        y: sourceSize.height / 2,
        width: sourceSize.width,
        height: sourceSize.height / 2
      )
    )
    // Draw a bright contrasting square on the far-left to make zoom/pan pixel differences obvious.
    cgContext.setFillColor(red: 0.95, green: 0.95, blue: 0.1, alpha: 1.0)
    cgContext.fill(CGRect(x: 16, y: 90, width: 48, height: 60))
    let splitCGImage = try #require(cgContext.makeImage())

    let destination = try #require(
      CGImageDestinationCreateWithURL(
        jpegURL as CFURL,
        UTType.jpeg.identifier as CFString,
        1,
        nil
      )
    )
    let imageProperties: [CFString: Any] = [
      kCGImagePropertyExifDictionary: [
        kCGImagePropertyExifDateTimeOriginal: "2026:07:04 15:30:00",
        kCGImagePropertyExifOffsetTimeOriginal: "+00:00",
      ],
      kCGImagePropertyGPSDictionary: [
        kCGImagePropertyGPSLatitude: 37.7749,
        kCGImagePropertyGPSLatitudeRef: "N",
        kCGImagePropertyGPSLongitude: 122.4194,
        kCGImagePropertyGPSLongitudeRef: "W",
      ],
    ]
    CGImageDestinationAddImage(destination, splitCGImage, imageProperties as CFDictionary)
    #expect(CGImageDestinationFinalize(destination) == true)

    let photoProvider = NSItemProvider()
    photoProvider.suggestedName = "IMG_7001.JPG"
    photoProvider.registerFileRepresentation(
      forTypeIdentifier: UTType.jpeg.identifier,
      fileOptions: [],
      visibility: .all
    ) { completion in
      completion(jpegURL, false, nil)
      return nil
    }

    let videoURL = try await TestVideoFixtureFactory.makeVideo(
      in: dir,
      filename: "IMG_7002.MOV",
      size: CGSize(width: 320, height: 240),
      duration: 2.0,
      color: .green
    )
    let movieProvider = makeMovieItemProvider(url: videoURL, suggestedName: "IMG_7002.MOV")

    let expectedDate = ISO8601DateFormatter().date(from: "2026-07-04T15:30:00Z")
    let copiedExportURL = dir.appendingPathComponent("saved_photo_montage.mov")
    let staticCandidate = VideoMergeEngine.PhotoAssetCandidate(
      localIdentifier: "STATIC-PHOTO-ASSET-1",
      duration: 0.0,
      pixelWidth: 4032,
      pixelHeight: 3024,
      creationDate: expectedDate,
      location: CLLocation(latitude: 37.7749, longitude: -122.4194),
      isStaticPhoto: true
    ) {
      ["IMG_7001.JPG"]
    }
    let wrongVideoCandidate = VideoMergeEngine.PhotoAssetCandidate(
      localIdentifier: "WRONG-VIDEO-ID",
      duration: 4.0,
      pixelWidth: 320,
      pixelHeight: 240,
      creationDate: expectedDate,
      location: nil,
      isStaticPhoto: false
    ) {
      ["IMG_7001.MOV"]
    }

    let photoLibrary = MockPhotoLibraryController(
      initialStatus: .authorized,
      promptResult: .authorized,
      resolver: { clips in
        return VideoMergeEngine.matchClipsToCandidates(
          clips: clips,
          directCandidatesByID: [:],
          timestampedCandidates: [wrongVideoCandidate, staticCandidate],
          fallbackCandidatesLoader: { _ in
            return [wrongVideoCandidate, staticCandidate]
          }
        )
      },
      saveCopyDestination: copiedExportURL
    )
    let engine = VideoMergeEngine(photoLibrary: photoLibrary)
    let loadedClips = try await engine.loadClips(
      from: [photoProvider, movieProvider]
    )
    defer {
      engine.cleanupTemporaryFiles(for: loadedClips)
    }

    #expect(loadedClips.count == 2)
    let photoClip = loadedClips[0]
    let videoClip = loadedClips[1]
    #expect(photoClip.isStaticPhoto == true)
    #expect(photoClip.canManualTrim == false)
    #expect(photoClip.isHighFrameRateSource == false)
    #expect(abs(photoClip.duration - ClipItem.defaultStaticPhotoDuration) < 0.01)
    #expect(photoClip.creationDate == expectedDate)
    #expect(photoClip.assetLocalIdentifier == "STATIC-PHOTO-ASSET-1")
    #expect(photoClip.thumbnail != nil)
    #expect(photoClip.kenBurnsAnchor != nil)

    // Verify KenBurnsMotionSpec alternates zoomIn / zoomOut and stays within bounds.
    let span = CMTimeRange(
      start: .zero,
      duration: CMTime(seconds: 4.0, preferredTimescale: 600)
    )
    let firstSpec = KenBurnsMotionSpec.make(
      clipTimeRange: span,
      anchor: KenBurnsAnchor(x: 0.25, y: 0.4),
      photoSequenceIndex: 0
    )
    let secondSpec = KenBurnsMotionSpec.make(
      clipTimeRange: span,
      anchor: KenBurnsAnchor(x: 0.25, y: 0.4),
      photoSequenceIndex: 1
    )
    #expect(firstSpec.startScale < firstSpec.endScale)
    #expect(secondSpec.startScale > secondSpec.endScale)

    let tinyContext = try #require(
      CGContext(
        data: nil,
        width: 4,
        height: 4,
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: colorSpace,
        bitmapInfo: bitmapInfo
      )
    )
    let tinyImage = try #require(tinyContext.makeImage())
    #expect(VisionPhotoSubjectAnalyzer.shared.detectFocalAnchor(in: tinyImage) == nil)

    // Verify end-to-end export with photo + video produces exact runtime, non-passthrough,
    // upright colors, and distinct frames at t=0.15s vs t=3.85s (proving real Ken Burns motion).
    let mergeConfig = MergeConfiguration(
      transitionStyle: .none,
      blurredBackgroundFillEnabled: true,
      dateAndLocationStampsEnabled: false
    )
    let mergeResult = try await engine.mergeAndSave(
      clips: [photoClip, videoClip],
      configuration: mergeConfig
    )
    #expect(mergeResult.wasPassthroughEligible == false)
    #expect(abs(mergeResult.outputDuration - 6.0) < 0.2)

    let savedURL = copiedExportURL
    #expect(FileManager.default.fileExists(atPath: savedURL.path) == true)
    let savedAsset = AVURLAsset(url: savedURL)
    let generator = AVAssetImageGenerator(asset: savedAsset)
    generator.appliesPreferredTrackTransform = true
    generator.requestedTimeToleranceBefore = .zero
    generator.requestedTimeToleranceAfter = .zero

    let earlyFrame = try await generator.image(
      at: CMTime(seconds: 0.15, preferredTimescale: 600)
    ).image
    let lateFrame = try await generator.image(
      at: CMTime(seconds: 3.85, preferredTimescale: 600)
    ).image

    func sampleRGB(_ image: CGImage, x: Int, y: Int) -> (r: Int, g: Int, b: Int) {
      let w = image.width
      let h = image.height
      var pixels = [UInt8](repeating: 0, count: w * h * 4)
      let ctx = CGContext(
        data: &pixels,
        width: w,
        height: h,
        bitsPerComponent: 8,
        bytesPerRow: w * 4,
        space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
      )!
      ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
      let clampedX = max(0, min(w - 1, x))
      let clampedY = max(0, min(h - 1, y))
      let offset = ((clampedY * w) + clampedX) * 4
      return (Int(pixels[offset]), Int(pixels[offset + 1]), Int(pixels[offset + 2]))
    }

    // Top-right stays red and bottom-right stays blue (upright orientation preserved).
    let topRight = sampleRGB(earlyFrame, x: earlyFrame.width - 20, y: 20)
    let bottomRight = sampleRGB(earlyFrame, x: earlyFrame.width - 20, y: earlyFrame.height - 20)
    #expect(topRight.r > 150 && topRight.b < 90)
    #expect(bottomRight.b > 150 && bottomRight.r < 90)

    // Compare pixels near the yellow marker across the left edge between t=0.15s and t=3.85s.
    var totalChannelDelta = 0
    for sampleX in stride(from: 8, to: earlyFrame.width / 2, by: 8) {
      for sampleY in stride(from: 40, to: earlyFrame.height - 40, by: 8) {
        let p0 = sampleRGB(earlyFrame, x: sampleX, y: sampleY)
        let p1 = sampleRGB(lateFrame, x: sampleX, y: sampleY)
        totalChannelDelta += abs(p0.r - p1.r) + abs(p0.g - p1.g) + abs(p0.b - p1.b)
      }
    }

    #expect(totalChannelDelta > 200)
  }

  @Test("loadClips and mergeAndSave resolve PhotoKit PHAsset metadata and cleanup eligibility when Live Photo resource filename is empty or nil without suggestedName")
  func unnamedLivePhotoResolvesPhotoAssetMetadataAndDeletionEligibility() async throws {
    let dir = try makeTempDirectory()
    defer {
      try? FileManager.default.removeItem(at: dir)
    }

    // Verify normalizedMediaStem rejects empty, slash, dot, NUL, and bare-extension values without
    // resolving "." or ".." against the process working directory.
    for invalidName in ["", "   ", "/", ".", "..", "...", ".mov", "..MOV", "IMG_\01234.MOV"] {
      #expect(VideoMergeEngine.normalizedMediaStem(for: invalidName) == "")
    }

    let rawCaptureDate = Date(timeIntervalSince1970: 1_750_200_000)
    let adjustedLibraryDate = rawCaptureDate.addingTimeInterval(4.0)
    let companionDate = rawCaptureDate.addingTimeInterval(30.0)
    let playgroundLocation = CLLocation(latitude: 37.3346, longitude: -122.0090)

    let pairedLiveVideoURL = try await TestVideoFixtureFactory.makeVideo(
      in: dir,
      filename: "fixture_live_source.mov",
      size: CGSize(width: 160, height: 120),
      duration: 2.0,
      color: .green,
      includeAudio: true,
      creationDate: rawCaptureDate
    )
    let pairedLiveVideoData = try Data(contentsOf: pairedLiveVideoURL)

    let companionVideoURL = try await TestVideoFixtureFactory.makeVideo(
      in: dir,
      filename: "IMG_6102.MOV",
      size: CGSize(width: 160, height: 120),
      duration: 2.4,
      color: .blue,
      includeAudio: true,
      creationDate: companionDate
    )

    let liveCandidate = VideoMergeEngine.PhotoAssetCandidate(
      localIdentifier: "LIVE-PHOTO-ASSET-1234",
      duration: 0.0,
      pixelWidth: 4032,
      pixelHeight: 3024,
      creationDate: adjustedLibraryDate,
      location: playgroundLocation,
      isLivePhoto: true
    ) {
      ["IMG_1234.HEIC", "IMG_1234.MOV"]
    }
    let companionCandidate = VideoMergeEngine.PhotoAssetCandidate(
      localIdentifier: "VIDEO-ASSET-6102",
      duration: 2.4,
      pixelWidth: 160,
      pixelHeight: 120,
      creationDate: companionDate,
      location: nil
    ) {
      ["IMG_6102.MOV"]
    }

    // Exercise both iOS < 27 (`""`) and iOS 27+ (`nil`) missing PHAssetResource filenames with
    // `provider.suggestedName == nil`.
    let missingResourceFilenames: [String?] = ["", nil]
    for rawResourceFilename in missingResourceFilenames {
      let livePhotoProvider = NSItemProvider()
      livePhotoProvider.suggestedName = nil
      livePhotoProvider.registerDataRepresentation(
        forTypeIdentifier: UTType.livePhoto.identifier,
        visibility: .all
      ) { completion in
        completion(Data(), nil)
        return nil
      }

      let companionProvider = makeMovieItemProvider(
        url: companionVideoURL,
        suggestedName: "IMG_6102.MOV"
      )

      let realExtractor = LivePhotoVideoExtractor(
        providerResourceResolver: { _ in
          return LivePhotoVideoExtractor.PairedVideoResourceHandle(
            rawFilename: rawResourceFilename,
            requestData: { dataHandler, completion in
              dataHandler(pairedLiveVideoData)
              completion(nil)
              return 41
            }
          )
        },
        cancelDataRequestHandler: { _ in }
      )

      let photoMock = MockPhotoLibraryController(
        initialStatus: .authorized,
        promptResult: .authorized,
        resolver: { clips in
          return VideoMergeEngine.matchClipsToCandidates(
            clips: clips,
            directCandidatesByID: [:],
            timestampedCandidates: [liveCandidate, companionCandidate],
            fallbackCandidatesLoader: { _ in
              return [liveCandidate, companionCandidate]
            }
          )
        }
      )

      let engine = VideoMergeEngine(
        photoLibrary: photoMock,
        livePhotoExtractor: realExtractor
      )
      let loaded = try await engine.loadClips(from: [livePhotoProvider, companionProvider])
      defer {
        engine.cleanupTemporaryFiles(for: loaded)
      }

      #expect(loaded.count == 2)
      #expect(loaded[0].fileURL.lastPathComponent == "00_LivePhoto.mov")
      #expect(loaded[0].filename == nil)
      #expect(loaded[0].hasResolvedPhotoAsset == true)
      #expect(loaded[0].assetLocalIdentifier == "LIVE-PHOTO-ASSET-1234")
      #expect(loaded[0].creationDate == adjustedLibraryDate)
      #expect(loaded[0].location?.coordinate.latitude == playgroundLocation.coordinate.latitude)
      #expect(loaded[0].location?.coordinate.longitude == playgroundLocation.coordinate.longitude)
      #expect(loaded[1].assetLocalIdentifier == "VIDEO-ASSET-6102")

      let mergeResult = try await engine.mergeAndSave(
        clips: loaded,
        configuration: MergeConfiguration()
      )
      #expect(mergeResult.preservedCreationDate == true)
      #expect(mergeResult.preservedLocation == true)
      #expect(photoMock.lastSavedCreationDate == adjustedLibraryDate)
      #expect(
        photoMock.lastSavedLocation?.coordinate.latitude == playgroundLocation.coordinate.latitude
      )
      #expect(
        mergeResult.sourceAssetIdentifiers == ["LIVE-PHOTO-ASSET-1234", "VIDEO-ASSET-6102"]
      )
    }
  }

  @Test("loadClips stages 255-byte ASCII, multi-byte CJK, and multi-scalar emoji filenames for regular videos and Live Photos without ENAMETOOLONG while preserving ClipItem.filename")
  func loadClipsStagesMaxLengthUnicodeFilenamesWhilePreservingOriginalMetadata() async throws {
    let dir = try makeTempDirectory()
    defer {
      try? FileManager.default.removeItem(at: dir)
    }

    // Construct valid APFS max-length filenames (253–255 UTF-8 bytes) that would overflow APFS
    // NAME_MAX (255 bytes) as soon as "00_" or ".livephoto-tmp-<UUID>-00_" is prepended unless
    // stagedFileComponents bounds on-disk stems safely on Character boundaries.
    let ascii255Name = String(repeating: "v", count: 251) + ".mov"
    let cjk253Name = String(repeating: "夏休み家族動画", count: 11) + "記録映像ABCD.mov"
    let emoji253Name = String(repeating: "👨‍👩‍👧‍👦", count: 9) + String(repeating: "🎬", count: 6) + ".mov"

    #expect(ascii255Name.utf8.count == 255)
    #expect(cjk253Name.utf8.count <= 255)
    #expect(cjk253Name.utf8.count >= 245)
    #expect(emoji253Name.utf8.count == 253)

    let asciiVideoURL = try await TestVideoFixtureFactory.makeVideo(
      in: dir,
      filename: ascii255Name,
      size: CGSize(width: 160, height: 120),
      duration: 1.5,
      color: .red,
      includeAudio: true
    )
    let cjkVideoURL = try await TestVideoFixtureFactory.makeVideo(
      in: dir,
      filename: cjk253Name,
      size: CGSize(width: 160, height: 120),
      duration: 1.5,
      color: .green,
      includeAudio: true
    )
    let emojiVideoURL = try await TestVideoFixtureFactory.makeVideo(
      in: dir,
      filename: emoji253Name,
      size: CGSize(width: 160, height: 120),
      duration: 1.5,
      color: .blue,
      includeAudio: true
    )
    let liveVideoData = try Data(contentsOf: emojiVideoURL)

    let asciiMovieProvider = makeMovieItemProvider(url: asciiVideoURL, suggestedName: nil)
    let cjkMovieProvider = makeMovieItemProvider(url: cjkVideoURL, suggestedName: nil)
    let emojiMovieProvider = makeMovieItemProvider(url: emojiVideoURL, suggestedName: nil)

    let liveEmojiProvider = NSItemProvider()
    liveEmojiProvider.suggestedName = nil
    liveEmojiProvider.registerDataRepresentation(
      forTypeIdentifier: UTType.livePhoto.identifier,
      visibility: .all
    ) { completion in
      completion(Data(), nil)
      return nil
    }

    let liveExtractor = LivePhotoVideoExtractor(
      providerResourceResolver: { _ in
        return LivePhotoVideoExtractor.PairedVideoResourceHandle(
          rawFilename: emoji253Name,
          requestData: { dataHandler, completion in
            dataHandler(liveVideoData)
            completion(nil)
            return 77
          }
        )
      },
      cancelDataRequestHandler: { _ in }
    )

    let engine = VideoMergeEngine(livePhotoExtractor: liveExtractor)
    let loaded = try await engine.loadClips(
      from: [asciiMovieProvider, cjkMovieProvider, emojiMovieProvider, liveEmojiProvider]
    )
    defer {
      engine.cleanupTemporaryFiles(for: loaded)
    }

    #expect(loaded.count == 4)
    #expect(loaded[0].filename == ascii255Name)
    #expect(loaded[1].filename == cjk253Name)
    #expect(loaded[2].filename == emoji253Name)
    #expect(loaded[3].filename == emoji253Name)

    for clip in loaded {
      let stagedComponent = clip.fileURL.lastPathComponent
      #expect(stagedComponent.utf16.count <= 90)
      #expect(stagedComponent.utf8.count <= 150)
      #expect(clip.fileURL.path.utf8.count < Int(PATH_MAX))
      #expect(stagedComponent.contains("\u{FFFD}") == false)
      #expect(FileManager.default.fileExists(atPath: clip.fileURL.path) == true)
    }
  }

  @Test("copyFileRepresentation, loadClips, and matchClipsToCandidates preserve leading-dot container extensions (.mov, ..mov, .avi, .ts) without false stem mismatches or hidden dotfiles")
  func leadingDotExtensionOnlyAndHiddenFilenamesStageAndMatchCleanly() async throws {
    let dir = try makeTempDirectory()
    defer {
      try? FileManager.default.removeItem(at: dir)
    }

    for stemlessExtension in [".mov", "..mov", ".avi", "..AVI", ".ts", "..ts", ".MP4"] {
      #expect(VideoMergeEngine.normalizedMediaStem(for: stemlessExtension) == "")
    }

    #expect(VideoMergeEngine.normalizedMediaStem(for: ".hidden_clip.mp4") == ".hidden_clip")

    let sourceDir = dir.appendingPathComponent("sources", isDirectory: true)
    let stageDir = dir.appendingPathComponent("staged", isDirectory: true)
    try FileManager.default.createDirectory(at: sourceDir, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: stageDir, withIntermediateDirectories: true)

    let captureDate = Date(timeIntervalSince1970: 1_765_000_000)
    let baseVideoURL = try await TestVideoFixtureFactory.makeVideo(
      in: sourceDir,
      filename: "fixture_base.mov",
      size: CGSize(width: 160, height: 120),
      duration: 2.0,
      color: .red,
      includeAudio: true,
      creationDate: captureDate
    )

    // 1. Verify copyFileRepresentation stages leading-dot extension-only files (.mov, ..mov, .avi,
    // .ts) onto "Video.<ext>" and strips leading dots from hidden files with real stems.
    let copyCases: [(sourceName: String, expectedStaged: String)] = [
      (".mov", "00_Video.mov"),
      ("..mov", "01_Video.mov"),
      (".avi", "02_Video.avi"),
      (".ts", "03_Video.ts"),
      (".hidden_clip.mp4", "04_hidden_clip.mp4"),
    ]
    let copyEngine = VideoMergeEngine()

    for (index, copyCase) in copyCases.enumerated() {
      let rawSourceURL = sourceDir.appendingPathComponent(copyCase.sourceName)
      try? FileManager.default.removeItem(at: rawSourceURL)
      try FileManager.default.copyItem(at: baseVideoURL, to: rawSourceURL)

      let provider = makeMovieItemProvider(url: rawSourceURL, suggestedName: nil)
      let copied = try await copyEngine.copyFileRepresentation(
        from: provider,
        typeIdentifier: UTType.movie.identifier,
        index: index,
        destinationDirectory: stageDir
      )
      #expect(copied.copiedURL.lastPathComponent == copyCase.expectedStaged)
      #expect(copied.copiedURL.lastPathComponent.hasPrefix(".") == false)
      #expect(FileManager.default.fileExists(atPath: copied.copiedURL.path) == true)
    }

    // 2. Verify end-to-end loadClips + PhotoKit matching leaves stemless leading-dot files with
    // filename == nil (matching library PHAssets by timestamp/duration/dimensions) while keeping
    // ".hidden_clip.mp4" intact for filename matching without creating a hidden staged dotfile.
    let dotMovURL = sourceDir.appendingPathComponent(".mov")
    let doubleDotMovURL = sourceDir.appendingPathComponent("..mov")
    let hiddenClipURL = sourceDir.appendingPathComponent(".hidden_clip.mp4")

    let dotMovAsset = VideoMergeEngine.PhotoAssetCandidate(
      localIdentifier: "ASSET-DOT-MOV",
      duration: 2.0,
      pixelWidth: 160,
      pixelHeight: 120,
      creationDate: captureDate,
      location: nil
    ) {
      ["IMG_8801.MOV"]
    }
    let hiddenClipAsset = VideoMergeEngine.PhotoAssetCandidate(
      localIdentifier: "ASSET-HIDDEN-MP4",
      duration: 2.0,
      pixelWidth: 160,
      pixelHeight: 120,
      creationDate: captureDate.addingTimeInterval(-120),
      location: nil
    ) {
      [".hidden_clip.mp4"]
    }

    let photoMock = MockPhotoLibraryController(
      initialStatus: .authorized,
      promptResult: .authorized,
      resolver: { clips in
        return VideoMergeEngine.matchClipsToCandidates(
          clips: clips,
          directCandidatesByID: [:],
          timestampedCandidates: [dotMovAsset],
          authorizationStatus: .authorized,
          fallbackCandidatesLoader: { _ in
            return [dotMovAsset, hiddenClipAsset]
          }
        )
      }
    )
    let engine = VideoMergeEngine(photoLibrary: photoMock)
    let loaded = try await engine.loadClips(
      from: [
        makeMovieItemProvider(url: dotMovURL, suggestedName: nil),
        makeMovieItemProvider(url: doubleDotMovURL, suggestedName: nil),
        makeMovieItemProvider(url: hiddenClipURL, suggestedName: nil),
      ]
    )
    defer {
      engine.cleanupTemporaryFiles(for: loaded)
    }

    #expect(loaded.count == 3)
    #expect(loaded[0].fileURL.lastPathComponent == "00_Video.mov")
    #expect(loaded[0].filename == nil)
    #expect(loaded[0].assetLocalIdentifier == "ASSET-DOT-MOV")
    #expect(loaded[1].fileURL.lastPathComponent == "01_Video.mov")
    #expect(loaded[1].filename == nil)
    #expect(loaded[2].fileURL.lastPathComponent == "02_hidden_clip.mp4")
    #expect(loaded[2].filename == ".hidden_clip.mp4")
    #expect(loaded[2].assetLocalIdentifier == "ASSET-HIDDEN-MP4")

    // Also verify matchClipsToCandidates never rejects stemless ".avi" or ".ts" filenames against
    // real camera PHAssetResource names.
    let aviClip = ClipItem(
      fileURL: URL(fileURLWithPath: "/tmp/00_Video.avi"),
      duration: 3.5,
      naturalSize: CGSize(width: 640, height: 480),
      creationDate: captureDate,
      filename: ".avi"
    )
    let tsClip = ClipItem(
      fileURL: URL(fileURLWithPath: "/tmp/01_Video.ts"),
      duration: 4.2,
      naturalSize: CGSize(width: 1920, height: 1080),
      creationDate: captureDate.addingTimeInterval(20),
      filename: ".ts"
    )
    let aviCandidate = VideoMergeEngine.PhotoAssetCandidate(
      localIdentifier: "ASSET-CAMERA-AVI",
      duration: 3.5,
      pixelWidth: 640,
      pixelHeight: 480,
      creationDate: captureDate,
      location: nil
    ) {
      ["MVI_1001.AVI"]
    }
    let tsCandidate = VideoMergeEngine.PhotoAssetCandidate(
      localIdentifier: "ASSET-CAMERA-TS",
      duration: 4.2,
      pixelWidth: 1920,
      pixelHeight: 1080,
      creationDate: captureDate.addingTimeInterval(20),
      location: nil
    ) {
      ["00012.MTS"]
    }
    let resolvedContainers = VideoMergeEngine.matchClipsToCandidates(
      clips: [aviClip, tsClip],
      directCandidatesByID: [:],
      timestampedCandidates: [aviCandidate, tsCandidate],
      authorizationStatus: .authorized,
      fallbackCandidatesLoader: { _ in
        return []
      }
    )
    #expect(resolvedContainers[0].assetLocalIdentifier == "ASSET-CAMERA-AVI")
    #expect(resolvedContainers[1].assetLocalIdentifier == "ASSET-CAMERA-TS")
  }

  @Test("loadClips imports hidden extensionless, dotted non-media, and container-only (.avi, .ts) video and Live Photo fixtures without -11828 and matches PHAsset stems")
  func loadClipsImportsHiddenExtensionlessDottedAndContainerFixturesWithoutFormatErrors()
    async throws
  {
    let dir = try makeTempDirectory()
    defer {
      try? FileManager.default.removeItem(at: dir)
    }

    #expect(VideoMergeEngine.normalizedMediaStem(for: ".hidden") == ".hidden")
    #expect(VideoMergeEngine.normalizedMediaStem(for: ".hidden.mov") == ".hidden")
    #expect(VideoMergeEngine.normalizedMediaStem(for: "..hidden") == "..hidden")
    #expect(VideoMergeEngine.normalizedMediaStem(for: ".clip") == ".clip")
    #expect(VideoMergeEngine.normalizedMediaStem(for: ".IMG1234") == ".img1234")
    #expect(VideoMergeEngine.normalizedMediaStem(for: "2026.12.19") == "2026.12.19")
    #expect(VideoMergeEngine.normalizedMediaStem(for: "2026.12.19.MOV") == "2026.12.19")
    #expect(VideoMergeEngine.normalizedMediaStem(for: "clip.v1") == "clip.v1")
    #expect(VideoMergeEngine.normalizedMediaStem(for: "clip.v1.mp4") == "clip.v1")
    #expect(VideoMergeEngine.normalizedMediaStem(for: "family.1") == "family.1")
    #expect(VideoMergeEngine.normalizedMediaStem(for: "video.bak") == "video.bak")
    #expect(VideoMergeEngine.normalizedMediaStem(for: ".hidden.v1") == ".hidden.v1")
    #expect(VideoMergeEngine.normalizedMediaStem(for: ".hidden.v1.mov") == ".hidden.v1")
    #expect(VideoMergeEngine.normalizedMediaStem(for: ".avi") == "")
    #expect(VideoMergeEngine.normalizedMediaStem(for: ".ts") == "")

    let sourceDir = dir.appendingPathComponent("sources", isDirectory: true)
    try FileManager.default.createDirectory(at: sourceDir, withIntermediateDirectories: true)

    let baseDate = Date(timeIntervalSince1970: 1_770_000_000)
    let movTemplateURL = try await TestVideoFixtureFactory.makeVideo(
      in: sourceDir,
      filename: "template_source.mov",
      size: CGSize(width: 96, height: 64),
      duration: 1.5,
      color: .blue,
      includeAudio: true,
      creationDate: baseDate
    )
    let movTemplateBytes = try Data(contentsOf: movTemplateURL)

    let movieSourceNames = [
      ".hidden",
      ".clip",
      "2026.12.19",
      "clip.v1",
      "video.bak",
      ".hidden.v1",
    ]
    var providers: [NSItemProvider] = []
    for sourceName in movieSourceNames {
      let sourceURL = sourceDir.appendingPathComponent(sourceName)
      try? FileManager.default.removeItem(at: sourceURL)
      try FileManager.default.copyItem(at: movTemplateURL, to: sourceURL)
      providers.append(makeMovieItemProvider(url: sourceURL, suggestedName: nil))
    }

    let aviURL = try await TestVideoFixtureFactory.makeMJPEGAVIVideo(
      in: sourceDir,
      filename: ".avi",
      size: CGSize(width: 96, height: 64),
      duration: 1.2,
      color: .red
    )
    providers.append(makeMovieItemProvider(url: aviURL, suggestedName: nil))

    // Verify `.ts` staging via `copyFileRepresentation` preserves `.ts` despite Darwin UTType's
    // TypeScript registration (iOS AVURLAsset only demuxes MPEG-TS inside HLS, not local file URLs).
    let tsSourceURL = sourceDir.appendingPathComponent(".ts")
    let tsStageDir = dir.appendingPathComponent("ts_stage", isDirectory: true)
    try FileManager.default.createDirectory(at: tsStageDir, withIntermediateDirectories: true)
    let tsPayload = Data([0x47, 0x40, 0x00, 0x10]) + Data(repeating: 0xFF, count: 184)
    try tsPayload.write(to: tsSourceURL, options: .atomic)

    let liveHiddenProvider = NSItemProvider()
    liveHiddenProvider.suggestedName = ".IMG1234"
    liveHiddenProvider.registerDataRepresentation(
      forTypeIdentifier: UTType.livePhoto.identifier,
      visibility: .all
    ) { completion in
      completion(Data(), nil)
      return nil
    }

    let liveDottedProvider = NSItemProvider()
    liveDottedProvider.suggestedName = "family.1"
    liveDottedProvider.registerDataRepresentation(
      forTypeIdentifier: UTType.livePhoto.identifier,
      visibility: .all
    ) { completion in
      completion(Data(), nil)
      return nil
    }
    providers.append(liveHiddenProvider)
    providers.append(liveDottedProvider)

    let liveFilenames = LockedValue([".IMG1234", "family.1"])
    let liveExtractor = LivePhotoVideoExtractor(
      providerResourceResolver: { provider in
        let resolvedRawName =
          provider.suggestedName
          ?? liveFilenames.withLock { remaining in
            if remaining.isEmpty {
              return "LivePhoto"
            } else {
              return remaining.removeFirst()
            }
          }
        return LivePhotoVideoExtractor.PairedVideoResourceHandle(
          rawFilename: resolvedRawName,
          requestData: { dataHandler, completion in
            dataHandler(movTemplateBytes)
            completion(nil)
            return 901
          }
        )
      },
      cancelDataRequestHandler: { _ in }
    )

    // Give all QuickTime candidates identical capture timestamps, durations, and dimensions outside
    // the +-30s timestamp query window so fallback PHAsset matching relies directly on
    // `normalizedMediaStem` disambiguation without false extension stripping or stem clearing.
    let libraryDate = baseDate.addingTimeInterval(-300)
    let candidates: [VideoMergeEngine.PhotoAssetCandidate] = [
      VideoMergeEngine.PhotoAssetCandidate(
        localIdentifier: "ASSET-HIDDEN",
        duration: 1.5,
        pixelWidth: 96,
        pixelHeight: 64,
        creationDate: libraryDate,
        location: nil
      ) {
        [".hidden.mov"]
      },
      VideoMergeEngine.PhotoAssetCandidate(
        localIdentifier: "ASSET-CLIP",
        duration: 1.5,
        pixelWidth: 96,
        pixelHeight: 64,
        creationDate: libraryDate,
        location: nil
      ) {
        [".clip.mov"]
      },
      VideoMergeEngine.PhotoAssetCandidate(
        localIdentifier: "ASSET-DATED",
        duration: 1.5,
        pixelWidth: 96,
        pixelHeight: 64,
        creationDate: libraryDate,
        location: nil
      ) {
        ["2026.12.19.MOV"]
      },
      VideoMergeEngine.PhotoAssetCandidate(
        localIdentifier: "ASSET-CLIP-V1",
        duration: 1.5,
        pixelWidth: 96,
        pixelHeight: 64,
        creationDate: libraryDate,
        location: nil
      ) {
        ["clip.v1.mp4"]
      },
      VideoMergeEngine.PhotoAssetCandidate(
        localIdentifier: "ASSET-VIDEO-BAK",
        duration: 1.5,
        pixelWidth: 96,
        pixelHeight: 64,
        creationDate: libraryDate,
        location: nil
      ) {
        ["video.bak.mov"]
      },
      VideoMergeEngine.PhotoAssetCandidate(
        localIdentifier: "ASSET-HIDDEN-V1",
        duration: 1.5,
        pixelWidth: 96,
        pixelHeight: 64,
        creationDate: libraryDate,
        location: nil
      ) {
        [".hidden.v1.mov"]
      },
      VideoMergeEngine.PhotoAssetCandidate(
        localIdentifier: "ASSET-STEMLESS-AVI",
        duration: 1.2,
        pixelWidth: 96,
        pixelHeight: 64,
        creationDate: baseDate.addingTimeInterval(45),
        location: nil
      ) {
        ["MVI_2040.AVI"]
      },
      VideoMergeEngine.PhotoAssetCandidate(
        localIdentifier: "ASSET-LIVE-IMG1234",
        duration: 0.0,
        pixelWidth: 1440,
        pixelHeight: 960,
        creationDate: libraryDate,
        location: nil,
        isLivePhoto: true
      ) {
        [".IMG1234.HEIC", ".IMG1234.MOV"]
      },
      VideoMergeEngine.PhotoAssetCandidate(
        localIdentifier: "ASSET-LIVE-FAMILY1",
        duration: 0.0,
        pixelWidth: 1440,
        pixelHeight: 960,
        creationDate: libraryDate,
        location: nil,
        isLivePhoto: true
      ) {
        ["family.1.HEIC", "family.1.MOV"]
      },
    ]

    let photoMock = MockPhotoLibraryController(
      initialStatus: .authorized,
      promptResult: .authorized,
      resolver: { clips in
        return VideoMergeEngine.matchClipsToCandidates(
          clips: clips,
          directCandidatesByID: [:],
          timestampedCandidates: [],
          authorizationStatus: .authorized,
          fallbackCandidatesLoader: { _ in
            return candidates
          }
        )
      }
    )

    let engine = VideoMergeEngine(
      photoLibrary: photoMock,
      livePhotoExtractor: liveExtractor
    )
    let copiedTS = try await engine.copyFileRepresentation(
      from: makeMovieItemProvider(url: tsSourceURL, suggestedName: nil),
      typeIdentifier: UTType.movie.identifier,
      index: 7,
      destinationDirectory: tsStageDir
    )
    #expect(copiedTS.copiedURL.lastPathComponent == "07_Video.ts")
    #expect(copiedTS.originalFilename == ".ts")

    let loaded = try await engine.loadClips(from: providers)
    defer {
      engine.cleanupTemporaryFiles(for: loaded)
    }

    #expect(loaded.count == 9)
    #expect(loaded[0].fileURL.lastPathComponent == "00_hidden.mov")
    #expect(loaded[0].filename == ".hidden")
    #expect(loaded[0].assetLocalIdentifier == "ASSET-HIDDEN")

    #expect(loaded[1].fileURL.lastPathComponent == "01_clip.mov")
    #expect(loaded[1].filename == ".clip")
    #expect(loaded[1].assetLocalIdentifier == "ASSET-CLIP")

    #expect(loaded[2].fileURL.lastPathComponent == "02_2026.12.19.mov")
    #expect(loaded[2].filename == "2026.12.19")
    #expect(loaded[2].assetLocalIdentifier == "ASSET-DATED")

    #expect(loaded[3].fileURL.lastPathComponent == "03_clip.v1.mov")
    #expect(loaded[3].filename == "clip.v1")
    #expect(loaded[3].assetLocalIdentifier == "ASSET-CLIP-V1")

    #expect(loaded[4].fileURL.lastPathComponent == "04_video.bak.mov")
    #expect(loaded[4].filename == "video.bak")
    #expect(loaded[4].assetLocalIdentifier == "ASSET-VIDEO-BAK")

    #expect(loaded[5].fileURL.lastPathComponent == "05_hidden.v1.mov")
    #expect(loaded[5].filename == ".hidden.v1")
    #expect(loaded[5].assetLocalIdentifier == "ASSET-HIDDEN-V1")

    #expect(loaded[6].fileURL.lastPathComponent == "06_Video.avi")
    #expect(loaded[6].filename == nil)
    #expect(loaded[6].duration > 1.0)
    #expect(loaded[6].naturalSize == CGSize(width: 96, height: 64))

    let timestampedAVIClip = ClipItem(
      fileURL: loaded[6].fileURL,
      duration: loaded[6].duration,
      naturalSize: loaded[6].naturalSize,
      creationDate: baseDate.addingTimeInterval(45),
      filename: loaded[6].filename
    )
    let matchedAVI = VideoMergeEngine.matchClipsToCandidates(
      clips: [timestampedAVIClip],
      directCandidatesByID: [:],
      timestampedCandidates: candidates,
      authorizationStatus: .authorized,
      fallbackCandidatesLoader: { _ in
        return []
      }
    )
    #expect(matchedAVI[0].assetLocalIdentifier == "ASSET-STEMLESS-AVI")

    #expect(loaded[7].fileURL.lastPathComponent == "07_IMG1234.mov")
    #expect(loaded[7].filename == ".IMG1234")
    #expect(loaded[7].assetLocalIdentifier == "ASSET-LIVE-IMG1234")

    #expect(loaded[8].fileURL.lastPathComponent == "08_family.1.mov")
    #expect(loaded[8].filename == "family.1")
    #expect(loaded[8].assetLocalIdentifier == "ASSET-LIVE-FAMILY1")
  }

  @Test("computeOutlierAttenuationGains preserves passthrough within 6 dB and caps loud outlier reduction at 6 dB")
  func computeOutlierAttenuationGainsMath() {
    // Spread <= 6 dB -> untouched unity gains so lossless Passthrough stays eligible.
    let closeGains = VideoMergeEngine.computeOutlierAttenuationGains(
      loudnessDBFS: [-20.0, -16.5, -14.2]
    )
    #expect(closeGains == [1.0, 1.0, 1.0])

    // 2 clips with 16 dB spread -> loud clip capped at -6 dB (~0.5012), quiet clip untouched.
    let twoClipOutlier = VideoMergeEngine.computeOutlierAttenuationGains(
      loudnessDBFS: [-26.0, -10.0]
    )
    #expect(twoClipOutlier[0] == 1.0)
    #expect(abs(twoClipOutlier[1] - Float(pow(10.0, -6.0 / 20.0))) < 0.002)

    // 4 clips where 1 clip is a quiet whisper (-38 dBFS) and 3 are normal (-18 dBFS) -> normal clips stay at 1.0.
    let singleWhisperOutlier = VideoMergeEngine.computeOutlierAttenuationGains(
      loudnessDBFS: [-38.0, -18.0, -18.0, -17.5]
    )
    #expect(singleWhisperOutlier == [1.0, 1.0, 1.0, 1.0])

    // 4 clips where 1 clip is a loud scream (-6 dBFS) and 3 are normal (-20 dBFS) -> only loud outlier reduced.
    let singleScreamOutlier = VideoMergeEngine.computeOutlierAttenuationGains(
      loudnessDBFS: [-20.0, -6.0, nil, -19.5]
    )
    #expect(singleScreamOutlier[0] == 1.0)
    #expect(abs(singleScreamOutlier[1] - Float(pow(10.0, -6.0 / 20.0))) < 0.002)
    #expect(singleScreamOutlier[2] == 1.0)
    #expect(singleScreamOutlier[3] == 1.0)
  }

  @Test("End-to-end audio outlier leveling tames loud clips while per-clip muting silences muted clip spans")
  func endToEndAudioOutlierLevelingAndPerClipMuting() async throws {
    let dir = try makeTempDirectory()
    defer {
      try? FileManager.default.removeItem(at: dir)
    }

    let quietURL = try await TestVideoFixtureFactory.makeVideo(
      in: dir,
      filename: "quiet_sine.mov",
      duration: 1.2,
      includeAudio: true,
      audioSineAmplitude: 0.04
    )
    let similarQuietURL = try await TestVideoFixtureFactory.makeVideo(
      in: dir,
      filename: "similar_quiet_sine.mov",
      duration: 1.2,
      includeAudio: true,
      audioSineAmplitude: 0.05
    )
    let loudURL = try await TestVideoFixtureFactory.makeVideo(
      in: dir,
      filename: "loud_sine.mov",
      duration: 1.2,
      includeAudio: true,
      audioSineAmplitude: 0.85
    )

    let quietClip = makeClipItem(from: quietURL, duration: 1.2)
    let similarQuietClip = makeClipItem(from: similarQuietURL, duration: 1.2)
    let loudClip = makeClipItem(from: loudURL, duration: 1.2)

    let engine = VideoMergeEngine()

    // 1. Two clips within ~2 dB stay eligible for lossless Passthrough.
    let closeEligible = try await engine.canUsePassthroughExport(
      clips: [quietClip, similarQuietClip],
      configuration: MergeConfiguration()
    )
    #expect(closeEligible == true)

    // 2. Quiet (~-31 dBFS) + Loud (~-4.5 dBFS) diverge by > 20 dB -> disables passthrough and attenuates loud clip.
    let outlierEligible = try await engine.canUsePassthroughExport(
      clips: [quietClip, loudClip],
      configuration: MergeConfiguration()
    )
    #expect(outlierEligible == false)

    let rawLoudAsset = AVURLAsset(url: loudURL)
    let rawLoudAudioTrack = try #require(
      try await rawLoudAsset.loadTracks(withMediaType: .audio).first
    )
    let rawLoudDB = try #require(
      try VideoMergeEngine.measureClipLoudnessDBFS(
        asset: rawLoudAsset,
        audioTrack: rawLoudAudioTrack,
        timeRange: CMTimeRange(
          start: .zero,
          duration: CMTime(seconds: 1.0, preferredTimescale: 600)
        )
      )
    )

    let leveledOutURL = dir.appendingPathComponent("leveled_out.mov")
    _ = try await engine.mergeToFile(
      clips: [quietClip, loudClip],
      configuration: MergeConfiguration(),
      outputURL: leveledOutURL
    )
    let leveledAsset = AVURLAsset(url: leveledOutURL)
    let leveledAudioTrack = try #require(
      try await leveledAsset.loadTracks(withMediaType: .audio).first
    )
    let leveledSecondHalfDB = try #require(
      try VideoMergeEngine.measureClipLoudnessDBFS(
        asset: leveledAsset,
        audioTrack: leveledAudioTrack,
        timeRange: CMTimeRange(
          start: CMTime(seconds: 1.3, preferredTimescale: 600),
          duration: CMTime(seconds: 0.9, preferredTimescale: 600)
        )
      )
    )
    #expect(leveledSecondHalfDB < rawLoudDB - 4.0)

    // 3. Muting the loud clip silences its entire span while keeping the first clip audible.
    let mutedOutURL = dir.appendingPathComponent("muted_second.mov")
    _ = try await engine.mergeToFile(
      clips: [quietClip, loudClip.withMuted(true)],
      configuration: MergeConfiguration(),
      outputURL: mutedOutURL
    )
    let mutedAsset = AVURLAsset(url: mutedOutURL)
    let mutedAudioTrack = try #require(
      try await mutedAsset.loadTracks(withMediaType: .audio).first
    )
    let firstHalfDB = try VideoMergeEngine.measureClipLoudnessDBFS(
      asset: mutedAsset,
      audioTrack: mutedAudioTrack,
      timeRange: CMTimeRange(
        start: .zero,
        duration: CMTime(seconds: 1.0, preferredTimescale: 600)
      )
    )
    let mutedSecondHalfDB = try VideoMergeEngine.measureClipLoudnessDBFS(
      asset: mutedAsset,
      audioTrack: mutedAudioTrack,
      timeRange: CMTimeRange(
        start: CMTime(seconds: 1.35, preferredTimescale: 600),
        duration: CMTime(seconds: 0.8, preferredTimescale: 600)
      )
    )
    #expect(firstHalfDB != nil)
    #expect(mutedSecondHalfDB == nil)

    // 4. Trailing quiet clips 100% cut out by Auto-Trim must not trigger false -6 dB attenuation
    // on the surviving loud clip.
    let longLoudURL = try await TestVideoFixtureFactory.makeVideo(
      in: dir,
      filename: "long_loud_sine.mov",
      duration: 5.5,
      includeAudio: true,
      audioSineAmplitude: 0.85
    )
    let longLoudClip = makeClipItem(from: longLoudURL, duration: 5.5)
    let autoTrimOutURL = dir.appendingPathComponent("autotrim_excluded_quiet.mov")
    _ = try await engine.mergeToFile(
      clips: [longLoudClip, quietClip],
      configuration: MergeConfiguration(autoTrimEnabled: true, autoTrimInterval: .fiveSeconds),
      outputURL: autoTrimOutURL
    )
    let autoTrimAsset = AVURLAsset(url: autoTrimOutURL)
    let autoTrimAudioTrack = try #require(
      try await autoTrimAsset.loadTracks(withMediaType: .audio).first
    )
    let keptLoudDB = try #require(
      try VideoMergeEngine.measureClipLoudnessDBFS(
        asset: autoTrimAsset,
        audioTrack: autoTrimAudioTrack,
        timeRange: CMTimeRange(
          start: .zero,
          duration: CMTime(seconds: 3.5, preferredTimescale: 600)
        )
      )
    )
    #expect(abs(keptLoudDB - rawLoudDB) < 1.5)
  }

  @Test("Slo-Mo TimeScaledSegment ramps stretch playback duration cleanly, and mixed HDR HLG + SDR merges export without passthrough")
  func sloMoTimeScalinghdrSdrMixAndPreviewSpec() async throws {
    let dir = try makeTempDirectory()
    defer {
      try? FileManager.default.removeItem(at: dir)
    }

    // 1. Slo-Mo 1x (0.5s) -> 0.25x (1.0s stretched to 4.0s) -> 1x (0.5s) = 5.0s slowed output from 2.0s raw clip.
    let rawHighFPSURL = try await TestVideoFixtureFactory.makeVideo(
      in: dir,
      filename: "slomo_raw.mov",
      duration: 2.0,
      fps: 60,
      color: .red,
      includeAudio: true
    )
    let companionURL = try await TestVideoFixtureFactory.makeVideo(
      in: dir,
      filename: "normal_companion.mov",
      duration: 1.5,
      fps: 30,
      color: .blue,
      includeAudio: true
    )

    let sloMoSegments = [
      TimeScaledSegment(
        sourceRange: CMTimeRange(
          start: .zero,
          duration: CMTime(seconds: 0.5, preferredTimescale: 600)
        ),
        targetDuration: CMTime(seconds: 0.5, preferredTimescale: 600)
      ),
      TimeScaledSegment(
        sourceRange: CMTimeRange(
          start: CMTime(seconds: 0.5, preferredTimescale: 600),
          duration: CMTime(seconds: 1.0, preferredTimescale: 600)
        ),
        targetDuration: CMTime(seconds: 4.0, preferredTimescale: 600)
      ),
      TimeScaledSegment(
        sourceRange: CMTimeRange(
          start: CMTime(seconds: 1.5, preferredTimescale: 600),
          duration: CMTime(seconds: 0.5, preferredTimescale: 600)
        ),
        targetDuration: CMTime(seconds: 0.5, preferredTimescale: 600)
      ),
    ]

    let sloMoClip = makeClipItem(from: rawHighFPSURL, duration: 2.0)
      .updatingScaledSegments(sloMoSegments)
    #expect(abs(sloMoClip.duration - 5.0) < 0.01)

    let companionClip = makeClipItem(from: companionURL, duration: 1.5)
    let engine = VideoMergeEngine()

    let sloMoPassthrough = try await engine.canUsePassthroughExport(
      clips: [sloMoClip, companionClip],
      configuration: MergeConfiguration()
    )
    #expect(sloMoPassthrough == false)

    let sloMoOutputURL = dir.appendingPathComponent("slomo_merged.mov")
    let mergedSloMoDuration = try await engine.mergeToFile(
      clips: [sloMoClip, companionClip],
      configuration: MergeConfiguration(),
      outputURL: sloMoOutputURL
    )
    #expect(abs(mergedSloMoDuration - 6.5) < 0.25)

    // Verify whole-montage preview composition spec trims the underlying AVComposition to the
    // Auto-Trim 5s cut point so AVPlayerViewController's scrubber matches the trimmed runtime.
    let previewSpec = try await engine.makePreviewComposition(
      clips: [sloMoClip, companionClip],
      configuration: MergeConfiguration(autoTrimEnabled: true, autoTrimInterval: .fiveSeconds)
    )
    #expect(abs(previewSpec.outputDuration - 5.0) < 0.05)
    #expect(abs(previewSpec.composition.duration.seconds - 5.0) < 0.05)
    #expect(abs((previewSpec.playbackEndTime?.seconds ?? 0) - 5.0) < 0.05)
    let lastInstructionEnd = previewSpec.videoComposition?.instructions.last?.timeRange.end.seconds ?? 0
    #expect(abs(lastInstructionEnd - previewSpec.composition.duration.seconds) < 0.01)

    // Sub-millisecond (<= 1 ms) differences between sourceRange.duration and targetDuration in
    // Slo-Mo lead-in/lead-out segments must not split prior segments out of order or leave gaps.
    let subMsLeadInSegments = [
      TimeScaledSegment(
        sourceRange: CMTimeRange(
          start: .zero,
          duration: CMTime(value: 5_005, timescale: 10_000)
        ),
        targetDuration: CMTime(value: 300, timescale: 600)
      ),
      TimeScaledSegment(
        sourceRange: CMTimeRange(
          start: CMTime(value: 5_005, timescale: 10_000),
          duration: CMTime(value: 10_000, timescale: 10_000)
        ),
        targetDuration: CMTime(value: 2_400, timescale: 600)
      ),
      TimeScaledSegment(
        sourceRange: CMTimeRange(
          start: CMTime(value: 15_005, timescale: 10_000),
          duration: CMTime(value: 4_995, timescale: 10_000)
        ),
        targetDuration: CMTime(value: 300, timescale: 600)
      ),
    ]
    let subMsSloMoClip = makeClipItem(from: rawHighFPSURL, duration: 2.0)
      .updatingScaledSegments(subMsLeadInSegments)
    let subMsSpec = try await engine.makePreviewComposition(
      clips: [subMsSloMoClip],
      configuration: MergeConfiguration()
    )
    let subMsVideoTrack = try #require(
      try await subMsSpec.composition.loadTracks(withMediaType: .video).first
    )
    let insertedVideoSegments = try await subMsVideoTrack.load(.segments)
    #expect(insertedVideoSegments.count == 3)
    #expect(insertedVideoSegments.allSatisfy { !$0.isEmpty })
    #expect(
      CMTimeCompare(
        insertedVideoSegments[0].timeMapping.source.start,
        insertedVideoSegments[1].timeMapping.source.start
      ) < 0
    )
    #expect(
      CMTimeCompare(
        insertedVideoSegments[1].timeMapping.source.start,
        insertedVideoSegments[2].timeMapping.source.start
      ) < 0
    )

    // Delayed audio (e.g. AAC priming offset) paired with non-600-Hz PhotoKit Slo-Mo target
    // durations and a trailing sourceRange slightly overshooting the video track must clamp to
    // track and segment boundaries without splitting audio segments out of chronological order.
    let delayedAudioHighFPSURL = try await TestVideoFixtureFactory.makeVideo(
      in: dir,
      filename: "slomo_delayed_audio_120fps.mov",
      duration: 2.0,
      fps: 120,
      color: .red,
      includeAudio: true,
      audioStartOffsetSamples: 1
    )
    let boundarySloMoSegments = [
      TimeScaledSegment(
        sourceRange: CMTimeRange(
          start: .zero,
          duration: CMTime(seconds: 0.5, preferredTimescale: 600)
        ),
        targetDuration: CMTime(value: 501, timescale: 1000)
      ),
      TimeScaledSegment(
        sourceRange: CMTimeRange(
          start: CMTime(seconds: 0.5, preferredTimescale: 600),
          duration: CMTime(seconds: 1.0, preferredTimescale: 600)
        ),
        targetDuration: CMTime(seconds: 4.0, preferredTimescale: 600)
      ),
      TimeScaledSegment(
        sourceRange: CMTimeRange(
          start: CMTime(seconds: 1.5, preferredTimescale: 600),
          duration: CMTime(seconds: 0.7, preferredTimescale: 600)
        ),
        targetDuration: CMTime(seconds: 0.7, preferredTimescale: 600)
      ),
    ]
    let boundarySloMoClip = makeClipItem(from: delayedAudioHighFPSURL, duration: 2.0)
      .updatingScaledSegments(boundarySloMoSegments)
    #expect(abs(boundarySloMoClip.duration - 5.001) < 0.02)

    let boundaryPreviewSpec = try await engine.makePreviewComposition(
      clips: [boundarySloMoClip],
      configuration: MergeConfiguration()
    )
    #expect(abs(boundaryPreviewSpec.composition.duration.seconds - 5.001) < 0.02)

    let boundaryAudioTrack = try #require(
      try await boundaryPreviewSpec.composition.loadTracks(withMediaType: .audio).first
    )
    let insertedAudioSegments = (try await boundaryAudioTrack.load(.segments)).filter { segment in
      if segment.isEmpty {
        return false
      } else {
        return true
      }
    }
    #expect(insertedAudioSegments.count == 3)
    #expect(
      CMTimeCompare(
        insertedAudioSegments[0].timeMapping.source.start,
        insertedAudioSegments[1].timeMapping.source.start
      ) < 0
    )
    #expect(
      CMTimeCompare(
        insertedAudioSegments[1].timeMapping.source.start,
        insertedAudioSegments[2].timeMapping.source.start
      ) < 0
    )

    let inlinePreviewAsset = await ClipPreviewViewController.makePreviewAsset(
      for: boundarySloMoClip
    )
    let inlinePreviewAudioTrack = try #require(
      try await inlinePreviewAsset.loadTracks(withMediaType: .audio).first
    )
    let inlineAudioSegments = (try await inlinePreviewAudioTrack.load(.segments)).filter {
      segment in
      if segment.isEmpty {
        return false
      } else {
        return true
      }
    }
    #expect(inlineAudioSegments.count == 3)
    #expect(
      CMTimeCompare(
        inlineAudioSegments[0].timeMapping.source.start,
        inlineAudioSegments[1].timeMapping.source.start
      ) < 0
    )
    #expect(
      CMTimeCompare(
        inlineAudioSegments[1].timeMapping.source.start,
        inlineAudioSegments[2].timeMapping.source.start
      ) < 0
    )

    // Verify Auto-Trim preview cutting mid-transition (cross-dissolve spanning 4.75s..<5.25s cut at 5.0s)
    // clamps instructions cleanly and renders composited frames without error.
    let straddlingURL = try await TestVideoFixtureFactory.makeVideo(
      in: dir,
      filename: "straddling_first.mov",
      duration: 5.25,
      fps: 30,
      color: .green,
      includeAudio: true
    )
    let straddlingFirstClip = makeClipItem(from: straddlingURL, duration: 5.25)
    let transitionPreviewSpec = try await engine.makePreviewComposition(
      clips: [straddlingFirstClip, companionClip],
      configuration: MergeConfiguration(
        transitionStyle: .crossDissolve,
        autoTrimEnabled: true,
        autoTrimInterval: .fiveSeconds
      )
    )
    #expect(abs(transitionPreviewSpec.composition.duration.seconds - 5.0) < 0.05)
    let previewFrameGenerator = AVAssetImageGenerator(asset: transitionPreviewSpec.composition)
    previewFrameGenerator.videoComposition = transitionPreviewSpec.videoComposition
    previewFrameGenerator.requestedTimeToleranceBefore = CMTime.zero
    previewFrameGenerator.requestedTimeToleranceAfter = CMTime.zero
    let midCutTransitionFrame = try await previewFrameGenerator.image(
      at: CMTime(seconds: 4.9, preferredTimescale: 600)
    )
    #expect(midCutTransitionFrame.image.width > 0)

    // 2. Mixed HDR HLG HEVC + SDR H.264 disables passthrough and exports cleanly.
    let hdrURL = try await TestVideoFixtureFactory.makeVideo(
      in: dir,
      filename: "hdr_clip.mov",
      size: CGSize(width: 160, height: 90),
      duration: 1.0,
      color: .green,
      isHDRHLG: true
    )
    let sdrURL = try await TestVideoFixtureFactory.makeVideo(
      in: dir,
      filename: "sdr_clip.mov",
      size: CGSize(width: 160, height: 90),
      duration: 1.0,
      color: .blue,
      isHDRHLG: false
    )
    let hdrClip = makeClipItem(from: hdrURL, duration: 1.0)
    let sdrClip = makeClipItem(from: sdrURL, duration: 1.0)

    let mixedColorPassthrough = try await engine.canUsePassthroughExport(
      clips: [hdrClip, sdrClip],
      configuration: MergeConfiguration()
    )
    #expect(mixedColorPassthrough == false)

    let mixedHDRSDRURL = dir.appendingPathComponent("mixed_hdr_sdr.mov")
    let mixedDuration = try await engine.mergeToFile(
      clips: [hdrClip, sdrClip],
      configuration: MergeConfiguration(transitionStyle: .crossDissolve),
      outputURL: mixedHDRSDRURL
    )
    #expect(abs(mixedDuration - 1.5) < 0.2)
    #expect(FileManager.default.fileExists(atPath: mixedHDRSDRURL.path) == true)

    // 2b. Auto-Trim scoping: when Auto-Trim 100%-excludes a trailing 60fps HDR HLG clip after an
    // SDR 30fps clip, both preview and merged export must stay SDR at 30fps; when Auto-Trim
    // partially includes the trailing 60fps HDR HLG clip, HDR HLG and 60fps must be preserved.
    let sdr30LongURL = try await TestVideoFixtureFactory.makeVideo(
      in: dir,
      filename: "autotrim_sdr30_5p2s.mov",
      size: CGSize(width: 160, height: 90),
      duration: 5.2,
      fps: 30,
      color: .blue,
      includeAudio: true,
      isHDRHLG: false
    )
    let sdr30ShortURL = try await TestVideoFixtureFactory.makeVideo(
      in: dir,
      filename: "autotrim_sdr30_4p0s.mov",
      size: CGSize(width: 160, height: 90),
      duration: 4.0,
      fps: 30,
      color: .blue,
      includeAudio: true,
      isHDRHLG: false
    )
    let hdr60TrailingURL = try await TestVideoFixtureFactory.makeVideo(
      in: dir,
      filename: "autotrim_hdr60_2p5s.mov",
      size: CGSize(width: 160, height: 90),
      duration: 2.5,
      fps: 60,
      color: .green,
      includeAudio: true,
      isHDRHLG: true
    )

    let sdr30LongClip = ClipItem(
      fileURL: sdr30LongURL,
      duration: 5.2,
      naturalSize: CGSize(width: 160, height: 90),
      nominalFrameRate: 30
    )
    let sdr30ShortClip = ClipItem(
      fileURL: sdr30ShortURL,
      duration: 4.0,
      naturalSize: CGSize(width: 160, height: 90),
      nominalFrameRate: 30
    )
    let hdr60TrailingClip = ClipItem(
      fileURL: hdr60TrailingURL,
      duration: 2.5,
      naturalSize: CGSize(width: 160, height: 90),
      nominalFrameRate: 60
    )
    let fiveSecAutoTrim = MergeConfiguration(
      autoTrimEnabled: true,
      autoTrimInterval: .fiveSeconds
    )

    // Case A: Trailing 60fps HDR HLG clip is 100% excluded (5.2s..<7.7s cut to 0.0s..<5.0s).
    let excludedPreview = try await engine.makePreviewComposition(
      clips: [sdr30LongClip, hdr60TrailingClip],
      configuration: fiveSecAutoTrim
    )
    let excludedPreviewVC = try #require(excludedPreview.videoComposition)
    #expect(excludedPreviewVC.frameDuration == CMTime(value: 1, timescale: 30))
    #expect(excludedPreviewVC.colorPrimaries == nil)
    #expect(excludedPreviewVC.colorTransferFunction == nil)
    #expect(excludedPreviewVC.colorYCbCrMatrix == nil)

    let excludedExportURL = dir.appendingPathComponent("autotrim_excluded_hdr60.mov")
    let excludedExportDuration = try await engine.mergeToFile(
      clips: [sdr30LongClip, hdr60TrailingClip],
      configuration: fiveSecAutoTrim,
      outputURL: excludedExportURL
    )
    #expect(abs(excludedExportDuration - 5.0) < 0.15)
    let excludedExportAsset = AVURLAsset(url: excludedExportURL)
    let excludedExportTrack = try #require(
      try await excludedExportAsset.loadTracks(withMediaType: .video).first
    )
    let excludedExportFormats = try await excludedExportTrack.load(.formatDescriptions)
    let excludedExportFPS = try await excludedExportTrack.load(.nominalFrameRate)
    #expect(VideoColorProfile.detect(from: excludedExportFormats).isHDR == false)
    #expect(abs(Double(excludedExportFPS) - 30.0) < 2.5)

    // Case B: Trailing 60fps HDR HLG clip is partially included (4.0s + 1.0s kept in 0.0s..<5.0s).
    let partialPreview = try await engine.makePreviewComposition(
      clips: [sdr30ShortClip, hdr60TrailingClip],
      configuration: fiveSecAutoTrim
    )
    let partialPreviewVC = try #require(partialPreview.videoComposition)
    #expect(partialPreviewVC.frameDuration == CMTime(value: 1, timescale: 60))
    #expect(partialPreviewVC.colorPrimaries == AVVideoColorPrimaries_ITU_R_2020)
    #expect(partialPreviewVC.colorTransferFunction == AVVideoTransferFunction_ITU_R_2100_HLG)
    #expect(partialPreviewVC.colorYCbCrMatrix == AVVideoYCbCrMatrix_ITU_R_2020)

    let partialExportURL = dir.appendingPathComponent("autotrim_partial_hdr60.mov")
    let partialExportDuration = try await engine.mergeToFile(
      clips: [sdr30ShortClip, hdr60TrailingClip],
      configuration: fiveSecAutoTrim,
      outputURL: partialExportURL
    )
    #expect(abs(partialExportDuration - 5.0) < 0.15)
    let partialExportAsset = AVURLAsset(url: partialExportURL)
    let partialExportTrack = try #require(
      try await partialExportAsset.loadTracks(withMediaType: .video).first
    )
    let partialExportFormats = try await partialExportTrack.load(.formatDescriptions)
    let partialExportFPS = try await partialExportTrack.load(.nominalFrameRate)
    #expect(VideoColorProfile.detect(from: partialExportFormats) == .hdrHLG)
    #expect(VideoColorProfile.detect(from: partialExportFormats).isHDR == true)
    #expect(abs(Double(partialExportFPS) - 60.0) < 5.0)

    // 3. Save-time PhotoKit resolution for a single unbaked HFR clip while .notDetermined
    // re-validates Auto-Trim eligibility after Slo-Mo enrichment (rejecting exact interval
    // multiples and trimming stretched clips that exceed the interval).
    let rawFiveSecHFRURL = try await TestVideoFixtureFactory.makeVideo(
      in: dir,
      filename: "save_time_hfr.mov",
      duration: 2.0,
      fps: 120,
      color: .green
    )
    let rawHFRSingleClip = ClipItem(
      fileURL: rawFiveSecHFRURL,
      duration: 2.0,
      naturalSize: CGSize(width: 160, height: 90),
      nominalFrameRate: 120
    )
    let fiveSecondTrimConfig = MergeConfiguration(
      autoTrimEnabled: true,
      autoTrimInterval: .fiveSeconds
    )

    let exactMultiplePhotoLib = MockPhotoLibraryController(
      initialStatus: .notDetermined,
      promptResult: .authorized,
      resolver: { clips in
        clips.map {
          $0.updatingPhotoAsset(localIdentifier: "HFR-EXACT-5S", creationDate: nil, location: nil)
        }
      },
      sloMoSegmentsByIdentifier: [
        "HFR-EXACT-5S": [
          TimeScaledSegment(
            sourceRange: CMTimeRange(
              start: .zero,
              duration: CMTime(seconds: 2.0, preferredTimescale: 600)
            ),
            targetDuration: CMTime(seconds: 5.0, preferredTimescale: 600)
          ),
        ],
      ]
    )
    let exactMultipleEngine = VideoMergeEngine(
      assetExporter: MockVideoAssetExporter(results: [.success]),
      photoLibrary: exactMultiplePhotoLib
    )
    await #expect(throws: VideoMergeError.self) {
      try await exactMultipleEngine.mergeAndSave(
        clips: [rawHFRSingleClip],
        configuration: fiveSecondTrimConfig
      )
    }

    let stretchedPhotoLib = MockPhotoLibraryController(
      initialStatus: .notDetermined,
      promptResult: .authorized,
      resolver: { clips in
        clips.map {
          $0.updatingPhotoAsset(localIdentifier: "HFR-7S", creationDate: nil, location: nil)
        }
      },
      sloMoSegmentsByIdentifier: [
        "HFR-7S": [
          TimeScaledSegment(
            sourceRange: CMTimeRange(
              start: .zero,
              duration: CMTime(seconds: 2.0, preferredTimescale: 600)
            ),
            targetDuration: CMTime(seconds: 7.0, preferredTimescale: 600)
          ),
        ],
      ]
    )
    let stretchedEngine = VideoMergeEngine(
      assetExporter: MockVideoAssetExporter(results: [.success]),
      photoLibrary: stretchedPhotoLib
    )
    let trimmedSloMoResult = try await stretchedEngine.mergeAndSave(
      clips: [rawHFRSingleClip],
      configuration: fiveSecondTrimConfig
    )
    #expect(abs(trimmedSloMoResult.outputDuration - 5.0) < 0.05)
    #expect(abs(trimmedSloMoResult.trimmedDuration - 2.0) < 0.05)
  }

  @Test("Overshooting Slo-Mo segments clamp uniformly across transitions and single-clip Auto-Trim gating without black frame dropouts or untrimmed exports")
  func overshootingSloMoSegmentsClampAcrossTransitionsAndSingleClipAutoTrim() async throws {
    let dir = try makeTempDirectory()
    defer {
      try? FileManager.default.removeItem(at: dir)
    }

    // (a) Transition over an overshooting 2.0s HFR Slo-Mo clip whose raw segments run to 2.4s
    // (unclamped target = 5.4s, clamped target = 5.0s): outgoing track must cover the entire
    // 4.5s..<5.0s Cross Dissolve window with active red frames blended over incoming blue frames.
    let redSloMoURL = try await TestVideoFixtureFactory.makeVideo(
      in: dir,
      filename: "overshoot_red_120fps.mov",
      size: CGSize(width: 320, height: 240),
      duration: 2.0,
      fps: 120,
      color: .red,
      includeAudio: false
    )
    let blueCompanionURL = try await TestVideoFixtureFactory.makeVideo(
      in: dir,
      filename: "companion_blue_30fps.mov",
      size: CGSize(width: 320, height: 240),
      duration: 2.0,
      fps: 30,
      color: .blue,
      includeAudio: false
    )

    let overshootingTransitionSegments = [
      TimeScaledSegment(
        sourceRange: CMTimeRange(
          start: .zero,
          duration: CMTime(seconds: 0.5, preferredTimescale: 600)
        ),
        targetDuration: CMTime(seconds: 0.5, preferredTimescale: 600)
      ),
      TimeScaledSegment(
        sourceRange: CMTimeRange(
          start: CMTime(seconds: 0.5, preferredTimescale: 600),
          duration: CMTime(seconds: 1.0, preferredTimescale: 600)
        ),
        targetDuration: CMTime(seconds: 4.0, preferredTimescale: 600)
      ),
      TimeScaledSegment(
        sourceRange: CMTimeRange(
          start: CMTime(seconds: 1.5, preferredTimescale: 600),
          duration: CMTime(seconds: 0.9, preferredTimescale: 600)
        ),
        targetDuration: CMTime(seconds: 0.9, preferredTimescale: 600)
      ),
    ]

    let clampedRedClip = makeClipItem(
      from: redSloMoURL,
      duration: 2.0,
      size: CGSize(width: 320, height: 240)
    ).updatingScaledSegments(overshootingTransitionSegments)
    #expect(abs(clampedRedClip.duration - 5.0) < 0.02)

    // Also pass an explicitly unclamped ClipItem (sourceVideoTimeRange: .invalid) to verify
    // VideoMergeEngine.loadTrackInfos clamps segments against the track's active videoTimeRange.
    let unclampedRedClip = ClipItem(
      fileURL: redSloMoURL,
      duration: 5.4,
      sourceVideoTimeRange: .invalid,
      naturalSize: CGSize(width: 320, height: 240),
      nominalFrameRate: 120,
      scaledSegments: overshootingTransitionSegments
    )
    let blueClip = makeClipItem(
      from: blueCompanionURL,
      duration: 2.0,
      size: CGSize(width: 320, height: 240)
    )

    let engine = VideoMergeEngine()
    let dissolveConfig = MergeConfiguration(transitionStyle: .crossDissolve)
    let transitionSpec = try await engine.makePreviewComposition(
      clips: [unclampedRedClip, blueClip],
      configuration: dissolveConfig
    )
    #expect(abs(transitionSpec.outputDuration - 6.5) < 0.03)

    let videoTracks = try await transitionSpec.composition.loadTracks(withMediaType: .video)
    #expect(videoTracks.count == 2)
    let outgoingRange = try await videoTracks[0].load(.timeRange)
    #expect(abs(outgoingRange.end.seconds - 5.0) < 0.03)

    // Decode a frame late in the Cross Dissolve window (4.80s): both red outgoing and blue
    // incoming layers must contribute non-black pixels rather than snapping to black early.
    let generator = AVAssetImageGenerator(asset: transitionSpec.composition)
    generator.videoComposition = transitionSpec.videoComposition
    generator.requestedTimeToleranceBefore = CMTime.zero
    generator.requestedTimeToleranceAfter = CMTime.zero
    let midTransitionFrame = try await generator.image(
      at: CMTime(seconds: 4.80, preferredTimescale: 600)
    ).image
    let centerPixel = try #require(Self.centerRGB(of: midTransitionFrame))
    #expect(centerPixel.r > 25)
    #expect(centerPixel.b > 80)

    // (b) Single-clip Auto-Trim gating: a 1.95s HFR video whose overshooting segments sum to
    // 5.15s unclamped (> 5.0s interval) but clamp to 4.95s (< 5.0s interval) must disable single-
    // clip Trim and Save and refuse untrimmed single-clip export.
    let shortSloMoURL = try await TestVideoFixtureFactory.makeVideo(
      in: dir,
      filename: "overshoot_short_195_120fps.mov",
      size: CGSize(width: 320, height: 240),
      duration: 1.95,
      fps: 120,
      color: .green,
      includeAudio: false
    )
    let overshootingBoundarySegments = [
      TimeScaledSegment(
        sourceRange: CMTimeRange(
          start: .zero,
          duration: CMTime(seconds: 0.5, preferredTimescale: 600)
        ),
        targetDuration: CMTime(seconds: 0.5, preferredTimescale: 600)
      ),
      TimeScaledSegment(
        sourceRange: CMTimeRange(
          start: CMTime(seconds: 0.5, preferredTimescale: 600),
          duration: CMTime(seconds: 1.0, preferredTimescale: 600)
        ),
        targetDuration: CMTime(seconds: 4.0, preferredTimescale: 600)
      ),
      TimeScaledSegment(
        sourceRange: CMTimeRange(
          start: CMTime(seconds: 1.5, preferredTimescale: 600),
          duration: CMTime(seconds: 0.65, preferredTimescale: 600)
        ),
        targetDuration: CMTime(seconds: 0.65, preferredTimescale: 600)
      ),
    ]
    let fiveSecondTrimConfig = MergeConfiguration(
      autoTrimEnabled: true,
      autoTrimInterval: .fiveSeconds
    )

    let resolvedShortClip = makeClipItem(
      from: shortSloMoURL,
      duration: 1.95,
      size: CGSize(width: 320, height: 240)
    ).updatingScaledSegments(overshootingBoundarySegments)
    #expect(abs(resolvedShortClip.duration - 4.95) < 0.02)

    let singleClipState = ShareClipListState(clips: [resolvedShortClip])
    #expect(singleClipState.canSave(with: fiveSecondTrimConfig) == false)

    let rawShortHFRClip = ClipItem(
      fileURL: shortSloMoURL,
      duration: 1.95,
      naturalSize: CGSize(width: 320, height: 240),
      nominalFrameRate: 120
    )
    let overshootPhotoLib = MockPhotoLibraryController(
      initialStatus: .notDetermined,
      promptResult: .authorized,
      resolver: { clips in
        clips.map {
          $0.updatingPhotoAsset(localIdentifier: "HFR-OVERSHOOT-495", creationDate: nil, location: nil)
        }
      },
      sloMoSegmentsByIdentifier: [
        "HFR-OVERSHOOT-495": overshootingBoundarySegments,
      ]
    )
    let guardedEngine = VideoMergeEngine(
      assetExporter: MockVideoAssetExporter(results: [.success]),
      photoLibrary: overshootPhotoLib
    )
    await #expect(throws: VideoMergeError.self) {
      try await guardedEngine.mergeAndSave(
        clips: [rawShortHFRClip],
        configuration: fiveSecondTrimConfig
      )
    }

    // Even if a caller forces an unclamped ClipItem duration past the pre-check, exportMergedClips
    // rejects any single-clip export whose actual clamped composition is not trimmed.
    let forcedUnclampedShortClip = ClipItem(
      fileURL: shortSloMoURL,
      hasResolvedPhotoAsset: true,
      duration: 5.15,
      sourceVideoTimeRange: .invalid,
      naturalSize: CGSize(width: 320, height: 240),
      nominalFrameRate: 120,
      scaledSegments: overshootingBoundarySegments
    )
    await #expect(throws: VideoMergeError.self) {
      try await guardedEngine.mergeAndSave(
        clips: [forcedUnclampedShortClip],
        configuration: fiveSecondTrimConfig
      )
    }
  }

  @Test("Task cancellation propagates through audio loudness sample decoding, NSItemProvider file/Live Photo loads, and PhotoKit Slo-Mo video requests")
  func taskCancellationPropagatesAcrossLoudnessAndMediaLoadingRequests() async throws {
    let dir = try makeTempDirectory()
    defer {
      try? FileManager.default.removeItem(at: dir)
    }

    // 1. Loudness sample-loop cancellation aborts mid-stream with CancellationError, while
    // non-cancellation reader failures (such as zero/invalid time ranges) still return nil.
    let audioClipURL = try await TestVideoFixtureFactory.makeVideo(
      in: dir,
      filename: "cancellable_audio.mov",
      duration: 2.5,
      includeAudio: true,
      audioSineAmplitude: 0.6
    )
    let audioAsset = AVURLAsset(url: audioClipURL)
    let audioTrack = try #require(try await audioAsset.loadTracks(withMediaType: .audio).first)

    let nonCancelledZeroRange = try VideoMergeEngine.measureClipLoudnessDBFS(
      asset: audioAsset,
      audioTrack: audioTrack,
      timeRange: CMTimeRange(start: .zero, duration: .zero)
    )
    #expect(nonCancelledZeroRange == nil)

    let checkCounter = LockedValue(0)
    #expect(throws: CancellationError.self) {
      _ = try VideoMergeEngine.measureClipLoudnessDBFS(
        asset: audioAsset,
        audioTrack: audioTrack,
        timeRange: CMTimeRange(
          start: .zero,
          duration: CMTime(seconds: 2.5, preferredTimescale: 600)
        ),
        isCancelled: {
          let next = checkCounter.withLock { count -> Int in
            count += 1
            return count
          }
          return next >= 3
        }
      )
    }
    #expect(checkCounter.value >= 3)

    // Pre-cancelled Task calling makePreviewComposition propagates CancellationError cleanly.
    let clipA = makeClipItem(from: audioClipURL, duration: 2.5)
    let clipB = makeClipItem(from: audioClipURL, duration: 2.5)
    let engine = VideoMergeEngine()
    let cancelledPreviewTask = Task {
      try await engine.makePreviewComposition(
        clips: [clipA, clipB],
        configuration: MergeConfiguration()
      )
    }
    cancelledPreviewTask.cancel()
    await #expect(throws: CancellationError.self) {
      _ = try await cancelledPreviewTask.value
    }

    // 2. Cancelling loadClips while NSItemProvider.loadFileRepresentation is in flight cancels the
    // returned Progress immediately and skips FileManager.copyItem on late provider callbacks.
    // Note: Foundation's `-[NSProgress cancel]` sets `progress.isCancelled = true` synchronously
    // and dispatches `progress.cancellationHandler` asynchronously on a global GCD queue (after
    // `NSItemProvider`'s internal work queue attaches the registered loader's child `Progress`).
    let inputRoot = VideoMergeEngine.inputStagingRootURL
    let beforeFileCancelEntries = Set(
      (try? FileManager.default.contentsOfDirectory(atPath: inputRoot.path)) ?? []
    )
    let returnedFileProgress = LockedValue<Progress?>(nil)
    let fileProgressCancelled = LockedValue(false)
    let pendingFileCompletion = LockedValue<(@Sendable (URL?, Bool, (any Error)?) -> Void)?>(nil)
    let (fileStartedStream, fileStartedContinuation) = AsyncStream<Void>.makeStream()
    let (fileCancelledStream, fileCancelledContinuation) = AsyncStream<Void>.makeStream()

    let delayedMovieProvider = NSItemProvider()
    delayedMovieProvider.suggestedName = "IMG_CANCEL_MOVIE"
    delayedMovieProvider.registerFileRepresentation(
      forTypeIdentifier: UTType.movie.identifier,
      fileOptions: [],
      visibility: .all
    ) { completion in
      let progress = Progress(totalUnitCount: 100)
      returnedFileProgress.value = progress
      progress.cancellationHandler = {
        fileProgressCancelled.value = true
        fileCancelledContinuation.yield()
      }
      pendingFileCompletion.value = { url, coordinated, error in
        completion(url, coordinated, error)
      }
      fileStartedContinuation.yield()
      return progress
    }

    let loadTask = Task {
      try await engine.loadClips(from: [delayedMovieProvider], assetIdentifiers: [nil])
    }
    await awaitStreamSignalForTesting(
      from: fileStartedStream,
      description: "delayedMovieProvider loadFileRepresentation start"
    )

    loadTask.cancel()
    await #expect(throws: CancellationError.self) {
      _ = try await loadTask.value
    }
    await awaitStreamSignalForTesting(
      from: fileCancelledStream,
      description: "delayedMovieProvider Progress.cancellationHandler"
    )
    #expect(returnedFileProgress.value?.isCancelled == true)
    #expect(fileProgressCancelled.value == true)

    // Firing the provider's completion handler late with a valid sourceURL must not leave any
    // copied file or staged session directory behind.
    pendingFileCompletion.value?(audioClipURL, false, nil)
    try await Task.sleep(for: .milliseconds(50))
    let afterFileCancelEntries = Set(
      (try? FileManager.default.contentsOfDirectory(atPath: inputRoot.path)) ?? []
    )
    #expect(afterFileCancelEntries.subtracting(beforeFileCancelEntries).isEmpty)

    // 3. Cancelling LivePhotoVideoExtractor.loadLivePhotoObject cancels Progress synchronously in
    // both post-bind and pre-bind races, delivers Foundation's async `cancellationHandler`,
    // ignores late completion callbacks, and skips PhotoKit fallback in extractPairedVideo.
    let liveFallbackInvoked = LockedValue(false)
    let liveCancelExtractor = LivePhotoVideoExtractor(
      providerResourceResolver: nil,
      fallbackAssetResourceResolver: { _ in
        liveFallbackInvoked.value = true
        return nil
      },
      cancelDataRequestHandler: { _ in }
    )

    let returnedLiveProgress = LockedValue<Progress?>(nil)
    let liveProgressCancelled = LockedValue(false)
    let lateLiveCompletion = LockedValue<
      (@Sendable ((any NSItemProviderReading)?, (any Error)?) -> Void)?
    >(nil)
    let (liveStartedStream, liveStartedContinuation) = AsyncStream<Void>.makeStream()
    let (liveCancelledStream, liveCancelledContinuation) = AsyncStream<Void>.makeStream()
    let delayedLiveProvider = CancellableMockLivePhotoItemProvider { completion in
      let progress = Progress(totalUnitCount: 100)
      returnedLiveProgress.value = progress
      lateLiveCompletion.value = completion
      progress.cancellationHandler = {
        liveProgressCancelled.value = true
        liveCancelledContinuation.yield()
      }
      liveStartedContinuation.yield()
      return progress
    }

    let liveTask = Task {
      try await liveCancelExtractor.extractPairedVideo(
        from: delayedLiveProvider,
        assetLocalIdentifier: "ASSET-SHOULD-NOT-FALLBACK",
        allowPhotoLibraryFallback: true,
        index: 0,
        destinationDirectory: dir
      )
    }
    await awaitStreamSignalForTesting(
      from: liveStartedStream,
      description: "delayedLiveProvider loadObject start"
    )

    liveTask.cancel()
    await #expect(throws: CancellationError.self) {
      _ = try await liveTask.value
    }
    #expect(returnedLiveProgress.value?.isCancelled == true)
    #expect(liveFallbackInvoked.value == false)
    await awaitStreamSignalForTesting(
      from: liveCancelledStream,
      description: "delayedLiveProvider Progress.cancellationHandler"
    )
    #expect(liveProgressCancelled.value == true)

    // Late NSItemProvider completion callbacks after cancellation are safely ignored.
    lateLiveCompletion.value?(nil, VideoMergeError.unreadableVideo)

    // Pre-bind race: Task cancels inside loadObject BEFORE loadObject returns Progress to bind(_:).
    let preBindLiveProgress = LockedValue<Progress?>(nil)
    let preBindLiveCancelled = LockedValue(false)
    let preBindLiveTaskRef = LockedValue<
      Task<(copiedURL: URL, originalFilename: String), any Error>?
    >(nil)
    let (preBindLiveProceedStream, preBindLiveProceedContinuation) = AsyncStream<Void>.makeStream()
    let (preBindLiveReadyStream, preBindLiveReadyContinuation) = AsyncStream<Void>.makeStream()
    let (preBindLiveCancelledStream, preBindLiveCancelledContinuation) =
      AsyncStream<Void>.makeStream()

    let preBindLiveProvider = CancellableMockLivePhotoItemProvider { _ in
      let progress = Progress(totalUnitCount: 100)
      preBindLiveProgress.value = progress
      progress.cancellationHandler = {
        preBindLiveCancelled.value = true
        preBindLiveCancelledContinuation.yield()
      }
      preBindLiveTaskRef.value?.cancel()
      preBindLiveReadyContinuation.yield()
      return progress
    }

    let preBindLiveTask = Task {
      var proceedIterator = preBindLiveProceedStream.makeAsyncIterator()
      _ = await proceedIterator.next()
      return try await liveCancelExtractor.extractPairedVideo(
        from: preBindLiveProvider,
        assetLocalIdentifier: "ASSET-SHOULD-NOT-FALLBACK",
        allowPhotoLibraryFallback: true,
        index: 1,
        destinationDirectory: dir
      )
    }
    preBindLiveTaskRef.value = preBindLiveTask
    preBindLiveProceedContinuation.yield()

    await awaitStreamSignalForTesting(
      from: preBindLiveReadyStream,
      description: "preBindLiveProvider loadObject ready"
    )
    await #expect(throws: CancellationError.self) {
      _ = try await preBindLiveTask.value
    }
    #expect(preBindLiveProgress.value?.isCancelled == true)
    #expect(liveFallbackInvoked.value == false)
    await awaitStreamSignalForTesting(
      from: preBindLiveCancelledStream,
      description: "preBindLiveProvider Progress.cancellationHandler"
    )
    #expect(preBindLiveCancelled.value == true)

    // 4. SystemPhotoLibraryController.requestVideoAssetWithCancellation cancels PHImageRequestID
    // in both post-bind and pre-bind races and ignores duplicate callbacks without double-resuming.
    let cancelledRequestIDs = LockedValue<[PHImageRequestID]>([])
    let lateAssetCallback = LockedValue<
      (@Sendable (UncheckedSendableBox<AVAsset>?, Bool) -> Void)?
    >(nil)
    let (sloMoStartedStream, sloMoStartedContinuation) = AsyncStream<Void>.makeStream()

    let postBindTask = Task {
      await SystemPhotoLibraryController.requestVideoAssetWithCancellation(
        requestStarter: { callback in
          lateAssetCallback.value = callback
          sloMoStartedContinuation.yield()
          return 42
        },
        cancelHandler: { requestID in
          cancelledRequestIDs.withLock { ids in
            ids.append(requestID)
          }
        }
      )
    }
    await awaitStreamSignalForTesting(
      from: sloMoStartedStream,
      description: "requestVideoAssetWithCancellation post-bind start"
    )

    postBindTask.cancel()
    let postBindResult = await postBindTask.value
    #expect(postBindResult == nil)
    #expect(cancelledRequestIDs.value == [42])

    // Invoking PhotoKit's resultHandler multiple times after cancellation is a safe no-op.
    lateAssetCallback.value?(UncheckedSendableBox(audioAsset), true)
    lateAssetCallback.value?(nil, true)

    // Pre-bind race: Task cancels inside requestStarter BEFORE requestAVAsset returns requestID 99.
    let preBindCancelledIDs = LockedValue<[PHImageRequestID]>([])
    let preBindTaskRef = LockedValue<Task<UncheckedSendableBox<AVAsset>?, Never>?>(nil)
    let (preBindReadyStream, preBindReadyContinuation) = AsyncStream<Void>.makeStream()
    let (preBindProceedStream, preBindProceedContinuation) = AsyncStream<Void>.makeStream()

    let preBindTask = Task {
      var proceedIterator = preBindProceedStream.makeAsyncIterator()
      _ = await proceedIterator.next()
      return await SystemPhotoLibraryController.requestVideoAssetWithCancellation(
        requestStarter: { _ in
          preBindTaskRef.value?.cancel()
          preBindReadyContinuation.yield()
          return 99
        },
        cancelHandler: { requestID in
          preBindCancelledIDs.withLock { ids in
            ids.append(requestID)
          }
        }
      )
    }
    preBindTaskRef.value = preBindTask
    preBindProceedContinuation.yield()

    await awaitStreamSignalForTesting(
      from: preBindReadyStream,
      description: "requestVideoAssetWithCancellation pre-bind ready"
    )
    let preBindResult = await preBindTask.value
    #expect(preBindResult == nil)
    #expect(preBindCancelledIDs.value == [99])
  }

  @Test("Cancelling prepareClipsForMerge or single-clip Slo-Mo mergeAndSave during loadSloMoSegments throws CancellationError without poisoning hasAttemptedSloMoEnrichment")
  func cancellingSloMoSegmentEnrichmentPropagatesCancellationWithoutPoisoningClips() async throws {
    let dir = try makeTempDirectory()
    defer {
      try? FileManager.default.removeItem(at: dir)
    }

    let rawHFRURL = try await TestVideoFixtureFactory.makeVideo(
      in: dir,
      filename: "cancel_slomo_raw.mov",
      size: CGSize(width: 160, height: 90),
      duration: 6.0,
      fps: 120,
      color: .red,
      includeAudio: true
    )

    let rawHFRClip = ClipItem(
      fileURL: rawHFRURL,
      duration: 6.0,
      naturalSize: CGSize(width: 160, height: 90),
      nominalFrameRate: 120
    )
    #expect(rawHFRClip.hasAttemptedSloMoEnrichment == false)

    let stretchedSegments = [
      TimeScaledSegment(
        sourceRange: CMTimeRange(
          start: .zero,
          duration: CMTime(seconds: 6.0, preferredTimescale: 600)
        ),
        targetDuration: CMTime(seconds: 18.0, preferredTimescale: 600)
      ),
    ]

    let shouldSuspendSloMoLoad = LockedValue(true)
    let (prepareEnteredStream, prepareEnteredContinuation) = AsyncStream<Void>.makeStream()
    let (prepareReleaseStream, prepareReleaseContinuation) = AsyncStream<Void>.makeStream()
    let (mergeEnteredStream, mergeEnteredContinuation) = AsyncStream<Void>.makeStream()
    let (mergeReleaseStream, mergeReleaseContinuation) = AsyncStream<Void>.makeStream()
    let activePhase = LockedValue(0)

    let photoLibrary = MockPhotoLibraryController(
      initialStatus: .authorized,
      promptResult: .authorized,
      resolver: { clips in
        return clips.map { clip in
          return clip.updatingPhotoAsset(
            localIdentifier: "ASSET-CANCEL-SLOMO-1",
            creationDate: nil,
            location: nil
          )
        }
      },
      sloMoLoader: { _ in
        if shouldSuspendSloMoLoad.value {
          let phase = activePhase.value
          if phase == 1 {
            prepareEnteredContinuation.yield()
            var iterator = prepareReleaseStream.makeAsyncIterator()
            _ = await iterator.next()
          } else if phase == 2 {
            mergeEnteredContinuation.yield()
            var iterator = mergeReleaseStream.makeAsyncIterator()
            _ = await iterator.next()
          }

          if Task.isCancelled {
            return nil
          }
        }

        return stretchedSegments
      }
    )

    let engine = VideoMergeEngine(photoLibrary: photoLibrary)

    // 1. Cancelling `prepareClipsForMerge` while `loadSloMoSegments` is suspended must throw
    // `CancellationError` instead of returning a poisoned 1x clip with `hasAttemptedSloMoEnrichment`.
    activePhase.value = 1
    let prepareTask = Task {
      try await engine.prepareClipsForMerge(clips: [rawHFRClip])
    }
    await awaitStreamSignalForTesting(
      from: prepareEnteredStream,
      description: "prepareClipsForMerge loadSloMoSegments entry"
    )

    prepareTask.cancel()
    prepareReleaseContinuation.yield()
    await #expect(throws: CancellationError.self) {
      _ = try await prepareTask.value
    }
    #expect(rawHFRClip.hasAttemptedSloMoEnrichment == false)

    // 2. Cancelling single-clip Slo-Mo `mergeAndSave` while `loadSloMoSegments` is suspended must
    // throw `CancellationError`—NOT `VideoMergeError.insufficientClips`!
    let autoTrim15Config = MergeConfiguration(
      autoTrimEnabled: true,
      autoTrimInterval: .fifteenSeconds
    )
    activePhase.value = 2
    let mergeTask = Task {
      try await engine.mergeAndSave(
        clips: [rawHFRClip],
        configuration: autoTrim15Config
      )
    }
    await awaitStreamSignalForTesting(
      from: mergeEnteredStream,
      description: "mergeAndSave loadSloMoSegments entry"
    )

    mergeTask.cancel()
    mergeReleaseContinuation.yield()
    await #expect(throws: CancellationError.self) {
      _ = try await mergeTask.value
    }
    #expect(photoLibrary.lastSavedFileURL == nil)

    // 3. Once no longer cancelled, retrying `prepareClipsForMerge` and `mergeAndSave` resolves
    // the 18s Slo-Mo segments and trims to 15s cleanly because `hasAttemptedSloMoEnrichment` was
    // never poisoned.
    shouldSuspendSloMoLoad.value = false
    let retriedClips = try await engine.prepareClipsForMerge(clips: [rawHFRClip])
    #expect(retriedClips.count == 1)
    #expect(retriedClips[0].hasTimeScaling == true)
    #expect(retriedClips[0].hasAttemptedSloMoEnrichment == true)
    #expect(abs(retriedClips[0].duration - 18.0) < 0.05)

    let mergeResult = try await engine.mergeAndSave(
      clips: [rawHFRClip],
      configuration: autoTrim15Config
    )
    #expect(abs(mergeResult.outputDuration - 15.0) < 0.15)
    #expect(photoLibrary.lastSavedFileURL != nil)
  }

  // MARK: - Blurred Background Fill

  @Test("aspectFillTransform, needsBackgroundFill, and topLeftToCoreImageTransform handle all orientations")
  func blurredFillGeometryHelpers() {
    let landscapeSize = CGSize(width: 1920, height: 1080)
    let portraitSize = CGSize(width: 1080, height: 1920)
    let squareSize = CGSize(width: 1080, height: 1080)

    // Matching landscape inside landscape -> no fill needed.
    let matchingFG = VideoMergeEngine.normalizedTransform(
      naturalSize: landscapeSize,
      preferredTransform: .identity,
      renderSize: landscapeSize
    )
    #expect(
      VideoMergeEngine.needsBackgroundFill(
        naturalSize: landscapeSize,
        foregroundTransform: matchingFG,
        renderSize: landscapeSize
      ) == false
    )

    // Landscape inside portrait -> needs blurred background fill.
    let letterboxedFG = VideoMergeEngine.normalizedTransform(
      naturalSize: landscapeSize,
      preferredTransform: .identity,
      renderSize: portraitSize
    )
    #expect(
      VideoMergeEngine.needsBackgroundFill(
        naturalSize: landscapeSize,
        foregroundTransform: letterboxedFG,
        renderSize: portraitSize
      ) == true
    )

    // Portrait rotated 90 degrees inside landscape -> needs fill.
    let portraitTransformCW = CGAffineTransform(rotationAngle: .pi / 2)
    let pillarboxedFG = VideoMergeEngine.normalizedTransform(
      naturalSize: landscapeSize,
      preferredTransform: portraitTransformCW,
      renderSize: landscapeSize
    )
    #expect(
      VideoMergeEngine.needsBackgroundFill(
        naturalSize: landscapeSize,
        foregroundTransform: pillarboxedFG,
        renderSize: landscapeSize
      ) == true
    )

    // Aspect-fill covers the entire canvas in all orientations.
    let bgFillLandscapeInPortrait = VideoMergeEngine.aspectFillTransform(
      naturalSize: landscapeSize,
      preferredTransform: .identity,
      renderSize: portraitSize
    )
    let filledRect1 = CGRect(origin: .zero, size: landscapeSize)
      .applying(bgFillLandscapeInPortrait)
      .standardized
    #expect(filledRect1.minX <= 0.5)
    #expect(filledRect1.maxX >= portraitSize.width - 0.5)
    #expect(filledRect1.minY <= 0.5)
    #expect(filledRect1.maxY >= portraitSize.height - 0.5)

    let bgFillPortraitInSquare = VideoMergeEngine.aspectFillTransform(
      naturalSize: landscapeSize,
      preferredTransform: CGAffineTransform(rotationAngle: -.pi / 2),
      renderSize: squareSize
    )
    let filledRect2 = CGRect(origin: .zero, size: landscapeSize)
      .applying(bgFillPortraitInSquare)
      .standardized
    #expect(filledRect2.minX <= 0.5)
    #expect(filledRect2.maxX >= squareSize.width - 0.5)
    #expect(filledRect2.minY <= 0.5)
    #expect(filledRect2.maxY >= squareSize.height - 0.5)

    // Verify topLeftToCoreImageTransform maps top-left (0, 0) to Core Image top-left (0, H)
    // across 0°, 90°, -90°, and 180° rotations.
    let testTransforms: [CGAffineTransform] = [
      .identity,
      CGAffineTransform(rotationAngle: .pi / 2),
      CGAffineTransform(rotationAngle: -.pi / 2),
      CGAffineTransform(rotationAngle: .pi),
    ]
    for rotation in testTransforms {
      let fgTopLeft = VideoMergeEngine.normalizedTransform(
        naturalSize: landscapeSize,
        preferredTransform: rotation,
        renderSize: portraitSize
      )
      let ciTransform = BlurredFillVideoCompositor.topLeftToCoreImageTransform(
        fgTopLeft,
        sourceSize: landscapeSize,
        destinationSize: portraitSize
      )
      let ciRect = CGRect(origin: .zero, size: landscapeSize).applying(ciTransform).standardized
      #expect(abs(ciRect.midX - portraitSize.width / 2.0) < 1.0)
      #expect(abs(ciRect.midY - portraitSize.height / 2.0) < 1.0)
    }

    let zeroFill = VideoMergeEngine.aspectFillTransform(
      naturalSize: .zero,
      preferredTransform: .identity,
      renderSize: portraitSize
    )
    #expect(zeroFill == .identity)
    #expect(
      VideoMergeEngine.needsBackgroundFill(
        naturalSize: landscapeSize,
        foregroundTransform: matchingFG,
        renderSize: .zero
      ) == false
    )
  }

  @Test("Mixed orientations render dimmed blurred fill when ON and black bars when OFF")
  func mixedOrientationBlurredFillVsBlackBars() async throws {
    let dir = try makeTempDirectory()
    defer {
      try? FileManager.default.removeItem(at: dir)
    }

    let portraitURL = try await TestVideoFixtureFactory.makeVideo(
      in: dir,
      filename: "p_base.mov",
      size: CGSize(width: 90, height: 160),
      duration: 1.5,
      fps: 15,
      color: .blue,
      includeAudio: true
    )
    let landscapeRedURL = try await TestVideoFixtureFactory.makeVideo(
      in: dir,
      filename: "l_red.mov",
      size: CGSize(width: 160, height: 90),
      duration: 1.5,
      fps: 15,
      color: .red,
      includeAudio: true
    )

    let portraitClip = makeClipItem(
      from: portraitURL,
      duration: 1.5,
      size: CGSize(width: 90, height: 160)
    )
    let landscapeClip = makeClipItem(
      from: landscapeRedURL,
      duration: 1.5,
      size: CGSize(width: 160, height: 90)
    )

    let engine = VideoMergeEngine()

    // 1. Portrait + Landscape with blurred fill ON -> top/bottom bars are dimmed red, center is crisp red.
    let blurredLetterboxURL = dir.appendingPathComponent("blurred_letterbox.mov")
    _ = try await engine.mergeToFile(
      clips: [portraitClip, landscapeClip],
      configuration: MergeConfiguration(blurredBackgroundFillEnabled: true),
      outputURL: blurredLetterboxURL
    )
    let blurredFrame = try await Self.extractFrame(at: 2.25, from: blurredLetterboxURL)
    let topBarBlurred = try #require(
      Self.sampleRGB(of: blurredFrame, x: blurredFrame.width / 2, y: 10)
    )
    let bottomBarBlurred = try #require(
      Self.sampleRGB(of: blurredFrame, x: blurredFrame.width / 2, y: blurredFrame.height - 10)
    )
    let centerBlurred = try #require(Self.centerRGB(of: blurredFrame))
    #expect(topBarBlurred.r > 80)
    #expect(bottomBarBlurred.r > 80)
    #expect(centerBlurred.r > 180)
    #expect(Int(topBarBlurred.r) < Int(centerBlurred.r))

    // 2. Portrait + Landscape with blurred fill OFF -> top/bottom bars are pure black.
    let blackLetterboxURL = dir.appendingPathComponent("black_letterbox.mov")
    _ = try await engine.mergeToFile(
      clips: [portraitClip, landscapeClip],
      configuration: MergeConfiguration(blurredBackgroundFillEnabled: false),
      outputURL: blackLetterboxURL
    )
    let blackFrame = try await Self.extractFrame(at: 2.25, from: blackLetterboxURL)
    let topBarBlack = try #require(
      Self.sampleRGB(of: blackFrame, x: blackFrame.width / 2, y: 10)
    )
    let bottomBarBlack = try #require(
      Self.sampleRGB(of: blackFrame, x: blackFrame.width / 2, y: blackFrame.height - 10)
    )
    let centerBlack = try #require(Self.centerRGB(of: blackFrame))
    #expect(topBarBlack.r < 15 && topBarBlack.g < 15 && topBarBlack.b < 15)
    #expect(bottomBarBlack.r < 15 && bottomBarBlack.g < 15 && bottomBarBlack.b < 15)
    #expect(centerBlack.r > 180)

    // 3. Landscape + Portrait with blurred fill ON -> left/right pillarbox bars are dimmed blue.
    let blurredPillarboxURL = dir.appendingPathComponent("blurred_pillarbox.mov")
    _ = try await engine.mergeToFile(
      clips: [landscapeClip, portraitClip],
      configuration: MergeConfiguration(blurredBackgroundFillEnabled: true),
      outputURL: blurredPillarboxURL
    )
    let pillarFrame = try await Self.extractFrame(at: 2.25, from: blurredPillarboxURL)
    let leftBar = try #require(
      Self.sampleRGB(of: pillarFrame, x: 10, y: pillarFrame.height / 2)
    )
    let rightBar = try #require(
      Self.sampleRGB(of: pillarFrame, x: pillarFrame.width - 10, y: pillarFrame.height / 2)
    )
    let centerPillar = try #require(Self.centerRGB(of: pillarFrame))
    #expect(leftBar.b > 80)
    #expect(rightBar.b > 80)
    #expect(centerPillar.b > 180)
    #expect(Int(leftBar.b) < Int(centerPillar.b))
  }

  @Test("Blurred fill applies spatial Gaussian blur across high-contrast boundaries")
  func blurredFillBlendsHighContrastBoundary() async throws {
    let dir = try makeTempDirectory()
    defer {
      try? FileManager.default.removeItem(at: dir)
    }

    let landscapeURL = try await TestVideoFixtureFactory.makeVideo(
      in: dir,
      filename: "landscape_base.mov",
      size: CGSize(width: 160, height: 90),
      duration: 1.0,
      fps: 15,
      color: .green
    )
    let splitPortraitURL = try await Self.makeSplitColorVideo(
      in: dir,
      filename: "split_portrait.mov",
      size: CGSize(width: 90, height: 160),
      duration: 1.0,
      fps: 15,
      topColor: TestVideoFixtureFactory.RGBAColor(r: 235, g: 20, b: 20, a: 255),
      bottomColor: TestVideoFixtureFactory.RGBAColor(r: 20, g: 40, b: 235, a: 255)
    )

    let outputURL = dir.appendingPathComponent("blurred_split.mov")
    _ = try await VideoMergeEngine().mergeToFile(
      clips: [
        makeClipItem(from: landscapeURL, duration: 1.0, size: CGSize(width: 160, height: 90)),
        makeClipItem(from: splitPortraitURL, duration: 1.0, size: CGSize(width: 90, height: 160)),
      ],
      configuration: MergeConfiguration(blurredBackgroundFillEnabled: true),
      outputURL: outputURL
    )

    let frame = try await Self.extractFrame(at: 1.5, from: outputURL)
    let seamPixel = try #require(
      Self.sampleRGB(of: frame, x: 10, y: frame.height / 2)
    )
    // Along the sharp red/blue seam in the pillarbox area, Gaussian blur mixes both channels.
    #expect(seamPixel.r > 40)
    #expect(seamPixel.b > 40)
  }

  @Test("Homogeneous merges and Auto-Trim-excluded mismatches bypass the custom blurred compositor")
  func blurredFillBypassesCompositorWhenNotNeeded() async throws {
    let dir = try makeTempDirectory()
    defer {
      try? FileManager.default.removeItem(at: dir)
    }

    let p1URL = try await TestVideoFixtureFactory.makeVideo(
      in: dir,
      filename: "homog_p1.mov",
      size: CGSize(width: 90, height: 160),
      duration: 5.2,
      fps: 15,
      color: .blue,
      includeAudio: true
    )
    let p2URL = try await TestVideoFixtureFactory.makeVideo(
      in: dir,
      filename: "homog_p2.mov",
      size: CGSize(width: 90, height: 160),
      duration: 2.0,
      fps: 15,
      color: .green,
      includeAudio: true
    )
    let trailingLandscapeURL = try await TestVideoFixtureFactory.makeVideo(
      in: dir,
      filename: "trailing_landscape.mov",
      size: CGSize(width: 160, height: 90),
      duration: 2.0,
      fps: 15,
      color: .red,
      includeAudio: true
    )

    let p1Clip = makeClipItem(from: p1URL, duration: 5.2, size: CGSize(width: 90, height: 160))
    let p2Clip = makeClipItem(from: p2URL, duration: 2.0, size: CGSize(width: 90, height: 160))
    let landscapeClip = makeClipItem(
      from: trailingLandscapeURL,
      duration: 2.0,
      size: CGSize(width: 160, height: 90)
    )

    let engine = VideoMergeEngine()

    // Homogeneous clips stay passthrough-eligible and use nil customVideoCompositorClass.
    #expect(
      try await engine.canUsePassthroughExport(
        clips: [p1Clip, p2Clip],
        configuration: MergeConfiguration(blurredBackgroundFillEnabled: true)
      ) == true
    )
    let homogeneousPreview = try await engine.makePreviewComposition(
      clips: [p1Clip, p2Clip],
      configuration: MergeConfiguration(blurredBackgroundFillEnabled: true)
    )
    #expect(homogeneousPreview.videoComposition?.customVideoCompositorClass == nil)

    // Auto-Trim 100%-excluding the trailing landscape clip bypasses the custom compositor too.
    let excludedPreview = try await engine.makePreviewComposition(
      clips: [p1Clip, landscapeClip],
      configuration: MergeConfiguration(
        autoTrimEnabled: true,
        autoTrimInterval: .fiveSeconds,
        blurredBackgroundFillEnabled: true
      )
    )
    #expect(excludedPreview.videoComposition?.customVideoCompositorClass == nil)
  }

  @Test(
    "Mixed-orientation blurred fill exports and previews cleanly across animated transitions",
    arguments: [TransitionStyle.crossDissolve, .dipToBlack, .slide]
  )
  func blurredFillTransitionsExportAndPreview(style: TransitionStyle) async throws {
    let dir = try makeTempDirectory()
    defer {
      try? FileManager.default.removeItem(at: dir)
    }

    let portraitURL = try await TestVideoFixtureFactory.makeVideo(
      in: dir,
      filename: "trans_p_\(style.rawValue).mov",
      size: CGSize(width: 90, height: 160),
      duration: 1.5,
      fps: 15,
      color: .blue,
      includeAudio: true
    )
    let landscapeURL = try await TestVideoFixtureFactory.makeVideo(
      in: dir,
      filename: "trans_l_\(style.rawValue).mov",
      size: CGSize(width: 160, height: 90),
      duration: 1.5,
      fps: 15,
      color: .red,
      includeAudio: true
    )

    let clips = [
      makeClipItem(from: portraitURL, duration: 1.5, size: CGSize(width: 90, height: 160)),
      makeClipItem(from: landscapeURL, duration: 1.5, size: CGSize(width: 160, height: 90)),
    ]
    let config = MergeConfiguration(
      transitionStyle: style,
      blurredBackgroundFillEnabled: true
    )

    let engine = VideoMergeEngine()
    let previewSpec = try await engine.makePreviewComposition(
      clips: clips,
      configuration: config
    )
    let previewVC = try #require(previewSpec.videoComposition)
    #expect(previewVC.customVideoCompositorClass === BlurredFillVideoCompositor.self)

    let generator = AVAssetImageGenerator(asset: previewSpec.composition)
    generator.videoComposition = previewVC
    generator.requestedTimeToleranceBefore = .zero
    generator.requestedTimeToleranceAfter = .zero
    let midFrame = try await generator.image(
      at: CMTime(seconds: 1.25, preferredTimescale: 600)
    ).image
    #expect(midFrame.width > 0)
    #expect(midFrame.height > 0)

    let outputURL = dir.appendingPathComponent("blurred_trans_\(style.rawValue).mov")
    let reportedDuration = try await engine.mergeToFile(
      clips: clips,
      configuration: config,
      outputURL: outputURL
    )
    #expect(abs(reportedDuration - 2.5) < 0.25)
    #expect(FileManager.default.fileExists(atPath: outputURL.path) == true)
  }

  @Test("Mixed HDR HLG and SDR clips with blurred fill export cleanly")
  func blurredFillMixedHDRAndSDR() async throws {
    let dir = try makeTempDirectory()
    defer {
      try? FileManager.default.removeItem(at: dir)
    }

    let hdrPortraitURL = try await TestVideoFixtureFactory.makeVideo(
      in: dir,
      filename: "blurred_hdr_p.mov",
      size: CGSize(width: 90, height: 160),
      duration: 1.2,
      fps: 15,
      color: .green,
      isHDRHLG: true
    )
    let sdrLandscapeURL = try await TestVideoFixtureFactory.makeVideo(
      in: dir,
      filename: "blurred_sdr_l.mov",
      size: CGSize(width: 160, height: 90),
      duration: 1.2,
      fps: 15,
      color: .red,
      isHDRHLG: false
    )

    let outputURL = dir.appendingPathComponent("blurred_hdr_sdr.mov")
    let reportedDuration = try await VideoMergeEngine().mergeToFile(
      clips: [
        makeClipItem(from: hdrPortraitURL, duration: 1.2, size: CGSize(width: 90, height: 160)),
        makeClipItem(from: sdrLandscapeURL, duration: 1.2, size: CGSize(width: 160, height: 90)),
      ],
      configuration: MergeConfiguration(
        transitionStyle: .crossDissolve,
        blurredBackgroundFillEnabled: true
      ),
      outputURL: outputURL
    )
    #expect(abs(reportedDuration - 1.9) < 0.25)
    let frame = try await Self.extractFrame(at: 1.5, from: outputURL)
    let topBar = try #require(Self.sampleRGB(of: frame, x: frame.width / 2, y: 10))
    #expect(topBar.r > 60)
  }

  private static func extractFrame(at seconds: TimeInterval, from url: URL) async throws -> CGImage {
    let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
    generator.appliesPreferredTrackTransform = true
    generator.requestedTimeToleranceBefore = .zero
    generator.requestedTimeToleranceAfter = .zero
    return try await generator.image(
      at: CMTime(seconds: seconds, preferredTimescale: 600)
    ).image
  }

  private static func sampleRGB(
    of image: CGImage,
    x: Int,
    y: Int
  ) -> (r: UInt8, g: UInt8, b: UInt8)? {
    let clampedX = max(0, min(image.width - 1, x))
    let clampedY = max(0, min(image.height - 1, y))
    var pixel = [UInt8](repeating: 0, count: 4)
    let colorSpace = CGColorSpaceCreateDeviceRGB()
    guard
      let context = CGContext(
        data: &pixel,
        width: 1,
        height: 1,
        bitsPerComponent: 8,
        bytesPerRow: 4,
        space: colorSpace,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
      )
    else {
      return nil
    }

    context.draw(
      image,
      in: CGRect(
        x: -CGFloat(clampedX),
        y: -CGFloat(image.height - 1 - clampedY),
        width: CGFloat(image.width),
        height: CGFloat(image.height)
      )
    )
    return (pixel[0], pixel[1], pixel[2])
  }

  private static func makeSplitColorVideo(
    in directory: URL,
    filename: String,
    size: CGSize,
    duration: TimeInterval,
    fps: Int32,
    topColor: TestVideoFixtureFactory.RGBAColor,
    bottomColor: TestVideoFixtureFactory.RGBAColor
  ) async throws -> URL {
    let outputURL = directory.appendingPathComponent(filename)
    try? FileManager.default.removeItem(at: outputURL)

    let width = Int(size.width)
    let height = Int(size.height)
    let writer = try AVAssetWriter(outputURL: outputURL, fileType: .mov)
    let videoSettings: [String: Any] = [
      AVVideoCodecKey: AVVideoCodecType.h264,
      AVVideoWidthKey: width,
      AVVideoHeightKey: height,
      AVVideoCompressionPropertiesKey: [
        AVVideoAllowFrameReorderingKey: false,
      ],
    ]
    let videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
    let pixelBufferAttributes: [String: Any] = [
      kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_32BGRA),
      kCVPixelBufferWidthKey as String: width,
      kCVPixelBufferHeightKey as String: height,
      kCVPixelBufferIOSurfacePropertiesKey as String: [:] as [String: Any],
    ]
    let adaptor = AVAssetWriterInputPixelBufferAdaptor(
      assetWriterInput: videoInput,
      sourcePixelBufferAttributes: pixelBufferAttributes
    )
    writer.add(videoInput)
    guard writer.startWriting() else {
      throw TestVideoFixtureFactory.FixtureError.writerFailed(
        writer.error?.localizedDescription ?? "startWriting failed"
      )
    }

    writer.startSession(atSourceTime: .zero)

    var buffer: CVPixelBuffer?
    let attrs: [String: Any] = [
      kCVPixelBufferCGImageCompatibilityKey as String: true,
      kCVPixelBufferCGBitmapContextCompatibilityKey as String: true,
      kCVPixelBufferIOSurfacePropertiesKey as String: [:] as [String: Any],
    ]
    CVPixelBufferCreate(
      kCFAllocatorDefault,
      width,
      height,
      kCVPixelFormatType_32BGRA,
      attrs as CFDictionary,
      &buffer
    )
    let pixelBuffer = try #require(buffer)
    CVPixelBufferLockBaseAddress(pixelBuffer, [])
    if let baseAddress = CVPixelBufferGetBaseAddress(pixelBuffer) {
      let bytesPerRow = CVPixelBufferGetBytesPerRow(pixelBuffer)
      let ptr = baseAddress.assumingMemoryBound(to: UInt8.self)
      let splitY = height / 2
      for row in 0..<height {
        let color: TestVideoFixtureFactory.RGBAColor
        if row < splitY {
          color = topColor
        } else {
          color = bottomColor
        }

        for col in 0..<width {
          let offset = row * bytesPerRow + col * 4
          ptr[offset] = color.b
          ptr[offset + 1] = color.g
          ptr[offset + 2] = color.r
          ptr[offset + 3] = color.a
        }
      }
    }

    CVPixelBufferUnlockBaseAddress(pixelBuffer, [])

    let totalFrames = max(1, Int((duration * Double(fps)).rounded()))
    for frameIndex in 0..<totalFrames {
      while !videoInput.isReadyForMoreMediaData {
        try await Task.sleep(for: .milliseconds(5))
      }

      let pts = CMTime(value: CMTimeValue(frameIndex), timescale: fps)
      adaptor.append(pixelBuffer, withPresentationTime: pts)
    }

    videoInput.markAsFinished()
    await writer.finishWriting()
    guard writer.status == .completed else {
      throw TestVideoFixtureFactory.FixtureError.writerFailed(
        writer.error?.localizedDescription ?? "finishWriting failed"
      )
    }

    return outputURL
  }

  // MARK: - Quick Per-Clip Manual Trim

  @Test("Single-clip manual trim exports exact middle window with Auto-Trim OFF")
  func manualTrimSingleClipExportsExactSegment() async throws {
    let dir = try makeTempDirectory()
    defer {
      try? FileManager.default.removeItem(at: dir)
    }

    // 0.0–1.5s red, 1.5–3.5s green, 3.5–5.0s blue
    let triColorURL = try await Self.makeTriColorTemporalVideo(
      in: dir,
      filename: "tricolor_5s.mov",
      size: CGSize(width: 160, height: 90),
      fps: 15
    )
    let trimmedClip = makeClipItem(from: triColorURL, duration: 5.0)
      .withManualTrim(ClipTrimRange(start: 1.5, end: 3.5))

    let outputURL = dir.appendingPathComponent("single_manual_trimmed.mov")
    let engine = VideoMergeEngine()
    let reportedDuration = try await engine.mergeToFile(
      clips: [trimmedClip],
      configuration: MergeConfiguration(autoTrimEnabled: false),
      outputURL: outputURL
    )
    #expect(abs(reportedDuration - 2.0) < 0.15)

    let exportedDuration = try await AVURLAsset(url: outputURL).load(.duration).seconds
    #expect(abs(exportedDuration - 2.0) < 0.25)

    for timestamp in [0.25, 1.0, 1.75] {
      let frame = try await Self.extractFrame(at: timestamp, from: outputURL)
      let center = try #require(Self.centerRGB(of: frame))
      #expect(center.g > 150)
      #expect(center.r < 90)
      #expect(center.b < 90)
    }
  }

  @Test("Manual trim disables passthrough and exports combined trimmed duration for multi-clip merges")
  func manualTrimMultiClipDisablesPassthrough() async throws {
    let dir = try makeTempDirectory()
    defer {
      try? FileManager.default.removeItem(at: dir)
    }

    let url1 = try await TestVideoFixtureFactory.makeVideo(
      in: dir,
      filename: "mt1.mov",
      size: CGSize(width: 160, height: 90),
      duration: 4.0,
      fps: 15,
      color: .red,
      includeAudio: true
    )
    let url2 = try await TestVideoFixtureFactory.makeVideo(
      in: dir,
      filename: "mt2.mov",
      size: CGSize(width: 160, height: 90),
      duration: 4.0,
      fps: 15,
      color: .blue,
      includeAudio: true
    )

    let clip1 = makeClipItem(from: url1, duration: 4.0)
      .withManualTrim(ClipTrimRange(start: 1.0, end: 3.0))
    let clip2 = makeClipItem(from: url2, duration: 4.0)
      .withManualTrim(ClipTrimRange(start: 0.5, end: 2.5))

    let engine = VideoMergeEngine()
    let config = MergeConfiguration(transitionStyle: .none, autoTrimEnabled: false)
    #expect(
      try await engine.canUsePassthroughExport(clips: [clip1, clip2], configuration: config) == false
    )

    let outputURL = dir.appendingPathComponent("multi_manual_trimmed.mov")
    let reportedDuration = try await engine.mergeToFile(
      clips: [clip1, clip2],
      configuration: config,
      outputURL: outputURL
    )
    #expect(abs(reportedDuration - 4.0) < 0.25)

    let exportedAsset = AVURLAsset(url: outputURL)
    let exportedDuration = try await exportedAsset.load(.duration).seconds
    #expect(abs(exportedDuration - 4.0) < 0.25)
    #expect(try await exportedAsset.loadTracks(withMediaType: .audio).count == 1)
  }

  @Test("TimeScaledSegment.slicedSegments handles Slo-Mo ramp and 1x tail manual trims")
  func manualTrimSlicesSloMoSegments() async throws {
    let dir = try makeTempDirectory()
    defer {
      try? FileManager.default.removeItem(at: dir)
    }

    let rawURL = try await TestVideoFixtureFactory.makeVideo(
      in: dir,
      filename: "slomo_manual_trim.mov",
      size: CGSize(width: 160, height: 90),
      duration: 3.0,
      fps: 60,
      color: .green,
      includeAudio: true
    )
    // 1x [0..1s] -> 1s, 0.25x [1..2s] -> 4s, 1x [2..3s] -> 1s (total 6.0s target)
    let segments = [
      TimeScaledSegment(
        sourceRange: CMTimeRange(start: .zero, duration: CMTime(seconds: 1.0, preferredTimescale: 600)),
        targetDuration: CMTime(seconds: 1.0, preferredTimescale: 600)
      ),
      TimeScaledSegment(
        sourceRange: CMTimeRange(
          start: CMTime(seconds: 1.0, preferredTimescale: 600),
          duration: CMTime(seconds: 1.0, preferredTimescale: 600)
        ),
        targetDuration: CMTime(seconds: 4.0, preferredTimescale: 600)
      ),
      TimeScaledSegment(
        sourceRange: CMTimeRange(
          start: CMTime(seconds: 2.0, preferredTimescale: 600),
          duration: CMTime(seconds: 1.0, preferredTimescale: 600)
        ),
        targetDuration: CMTime(seconds: 1.0, preferredTimescale: 600)
      ),
    ]

    // Trim strictly inside the 1x tail [5.0..6.0] -> 1.0s unscaled composition.
    let tailSliced = TimeScaledSegment.slicedSegments(
      segments,
      toTargetStart: 5.0,
      targetEnd: 6.0
    )
    #expect(tailSliced.count == 1)
    #expect(tailSliced[0].isTimeScaled == false)
    #expect(abs(tailSliced[0].sourceRange.start.seconds - 2.0) < 0.01)

    let tailClip = makeClipItem(from: rawURL, duration: 3.0)
      .updatingScaledSegments(segments)
      .withManualTrim(ClipTrimRange(start: 5.0, end: 6.0))
    let engine = VideoMergeEngine()
    let tailPreview = try await engine.makePreviewComposition(
      clips: [tailClip],
      configuration: MergeConfiguration()
    )
    #expect(abs(tailPreview.composition.duration.seconds - 1.0) < 0.05)

    // Trim across the 0.25x slow-mo window [2.0..4.0] -> 2.0s scaled export.
    let midClip = makeClipItem(from: rawURL, duration: 3.0)
      .updatingScaledSegments(segments)
      .withManualTrim(ClipTrimRange(start: 2.0, end: 4.0))
    let midOutputURL = dir.appendingPathComponent("slomo_mid_trim.mov")
    let midDuration = try await engine.mergeToFile(
      clips: [midClip],
      configuration: MergeConfiguration(),
      outputURL: midOutputURL
    )
    #expect(abs(midDuration - 2.0) < 0.15)
  }

  private static func makeTriColorTemporalVideo(
    in directory: URL,
    filename: String,
    size: CGSize,
    fps: Int32
  ) async throws -> URL {
    let outputURL = directory.appendingPathComponent(filename)
    try? FileManager.default.removeItem(at: outputURL)

    let width = Int(size.width)
    let height = Int(size.height)
    let writer = try AVAssetWriter(outputURL: outputURL, fileType: .mov)
    let videoSettings: [String: Any] = [
      AVVideoCodecKey: AVVideoCodecType.h264,
      AVVideoWidthKey: width,
      AVVideoHeightKey: height,
      AVVideoCompressionPropertiesKey: [
        AVVideoAllowFrameReorderingKey: false,
      ],
    ]
    let videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
    let pixelBufferAttributes: [String: Any] = [
      kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_32BGRA),
      kCVPixelBufferWidthKey as String: width,
      kCVPixelBufferHeightKey as String: height,
      kCVPixelBufferIOSurfacePropertiesKey as String: [:] as [String: Any],
    ]
    let adaptor = AVAssetWriterInputPixelBufferAdaptor(
      assetWriterInput: videoInput,
      sourcePixelBufferAttributes: pixelBufferAttributes
    )
    writer.add(videoInput)
    guard writer.startWriting() else {
      throw TestVideoFixtureFactory.FixtureError.writerFailed(
        writer.error?.localizedDescription ?? "startWriting failed"
      )
    }

    writer.startSession(atSourceTime: .zero)

    let redBuffer = try makeSolidTestBuffer(
      width: width,
      height: height,
      color: TestVideoFixtureFactory.RGBAColor(r: 230, g: 25, b: 25, a: 255)
    )
    let greenBuffer = try makeSolidTestBuffer(
      width: width,
      height: height,
      color: TestVideoFixtureFactory.RGBAColor(r: 25, g: 220, b: 40, a: 255)
    )
    let blueBuffer = try makeSolidTestBuffer(
      width: width,
      height: height,
      color: TestVideoFixtureFactory.RGBAColor(r: 25, g: 45, b: 230, a: 255)
    )

    let totalFrames = Int(5.0 * Double(fps))
    for frameIndex in 0..<totalFrames {
      while !videoInput.isReadyForMoreMediaData {
        try await Task.sleep(for: .milliseconds(5))
      }

      let seconds = Double(frameIndex) / Double(fps)
      let buffer: CVPixelBuffer
      if seconds < 1.5 {
        buffer = redBuffer
      } else if seconds < 3.5 {
        buffer = greenBuffer
      } else {
        buffer = blueBuffer
      }

      let pts = CMTime(value: CMTimeValue(frameIndex), timescale: fps)
      adaptor.append(buffer, withPresentationTime: pts)
    }

    videoInput.markAsFinished()
    await writer.finishWriting()
    guard writer.status == .completed else {
      throw TestVideoFixtureFactory.FixtureError.writerFailed(
        writer.error?.localizedDescription ?? "finishWriting failed"
      )
    }

    return outputURL
  }

  private static func makeSolidTestBuffer(
    width: Int,
    height: Int,
    color: TestVideoFixtureFactory.RGBAColor
  ) throws -> CVPixelBuffer {
    var buffer: CVPixelBuffer?
    let attrs: [String: Any] = [
      kCVPixelBufferCGImageCompatibilityKey as String: true,
      kCVPixelBufferCGBitmapContextCompatibilityKey as String: true,
      kCVPixelBufferIOSurfacePropertiesKey as String: [:] as [String: Any],
    ]
    CVPixelBufferCreate(
      kCFAllocatorDefault,
      width,
      height,
      kCVPixelFormatType_32BGRA,
      attrs as CFDictionary,
      &buffer
    )
    let pixelBuffer = try #require(buffer)
    CVPixelBufferLockBaseAddress(pixelBuffer, [])
    if let baseAddress = CVPixelBufferGetBaseAddress(pixelBuffer) {
      let bytesPerRow = CVPixelBufferGetBytesPerRow(pixelBuffer)
      let ptr = baseAddress.assumingMemoryBound(to: UInt8.self)
      for row in 0..<height {
        for col in 0..<width {
          let offset = row * bytesPerRow + col * 4
          ptr[offset] = color.b
          ptr[offset + 1] = color.g
          ptr[offset + 2] = color.r
          ptr[offset + 3] = color.a
        }
      }
    }

    CVPixelBufferUnlockBaseAddress(pixelBuffer, [])
    return pixelBuffer
  }

  // MARK: - Date and Location Stamps

  @Test("Date and Location Stamps render in bottom-left when ON and preserve passthrough when OFF or metadata-free")
  func dateAndLocationStampsEndToEnd() async throws {
    let dir = try makeTempDirectory()
    defer {
      try? FileManager.default.removeItem(at: dir)
    }

    let darkBlue = TestVideoFixtureFactory.RGBAColor(r: 12, g: 24, b: 90, a: 255)
    let clip1URL = try await TestVideoFixtureFactory.makeVideo(
      in: dir,
      filename: "stamp_c1.mov",
      size: CGSize(width: 320, height: 180),
      duration: 1.5,
      fps: 15,
      color: darkBlue,
      includeAudio: true
    )
    let clip2URL = try await TestVideoFixtureFactory.makeVideo(
      in: dir,
      filename: "stamp_c2.mov",
      size: CGSize(width: 320, height: 180),
      duration: 1.5,
      fps: 15,
      color: darkBlue,
      includeAudio: true
    )

    let date = Date(timeIntervalSince1970: 1_766_620_800)
    let location = CLLocation(latitude: 32.7157, longitude: -117.1611)
    let stampedClip1 = ClipItem(
      fileURL: clip1URL,
      duration: 1.5,
      naturalSize: CGSize(width: 320, height: 180),
      creationDate: date,
      location: location
    )
    let stampedClip2 = ClipItem(
      fileURL: clip2URL,
      duration: 1.5,
      naturalSize: CGSize(width: 320, height: 180),
      creationDate: date,
      location: location
    )

    let resolver = MockLocationPlaceResolver(placeName: "San Diego, CA")
    let engine = VideoMergeEngine(locationPlaceResolver: resolver)

    // 1. Stamps OFF -> passthrough stays eligible, geocoder is never called.
    let stampsOffConfig = MergeConfiguration(dateAndLocationStampsEnabled: false)
    #expect(
      try await engine.canUsePassthroughExport(
        clips: [stampedClip1, stampedClip2],
        configuration: stampsOffConfig
      ) == true
    )
    #expect(resolver.callCount == 0)

    // 2. Stamps ON with metadata-free clips -> bypasses custom compositor & stays passthrough.
    let plainClip1 = makeClipItem(from: clip1URL, duration: 1.5, size: CGSize(width: 320, height: 180))
    let plainClip2 = makeClipItem(from: clip2URL, duration: 1.5, size: CGSize(width: 320, height: 180))
    let stampsOnConfig = MergeConfiguration(dateAndLocationStampsEnabled: true)
    #expect(
      try await engine.canUsePassthroughExport(
        clips: [plainClip1, plainClip2],
        configuration: stampsOnConfig
      ) == true
    )
    let plainPreview = try await engine.makePreviewComposition(
      clips: [plainClip1, plainClip2],
      configuration: stampsOnConfig
    )
    #expect(plainPreview.videoComposition?.customVideoCompositorClass == nil)

    // 3. Stamps ON with date + location -> disables passthrough, calls resolver, draws white text
    // in bottom-left while leaving top-right dark blue.
    #expect(
      try await engine.canUsePassthroughExport(
        clips: [stampedClip1, stampedClip2],
        configuration: stampsOnConfig
      ) == false
    )
    #expect(resolver.callCount > 0)

    let stampedURL = dir.appendingPathComponent("stamped_output.mov")
    _ = try await engine.mergeToFile(
      clips: [stampedClip1, stampedClip2],
      configuration: stampsOnConfig,
      outputURL: stampedURL
    )
    let stampedFrame = try await Self.extractFrame(at: 0.75, from: stampedURL)
    let bottomLeftMaxLuma = Self.maxLuminance(
      in: stampedFrame,
      rect: CGRect(x: 0, y: stampedFrame.height / 2, width: stampedFrame.width / 2, height: stampedFrame.height / 2)
    )
    let topRightMaxLuma = Self.maxLuminance(
      in: stampedFrame,
      rect: CGRect(x: stampedFrame.width / 2, y: 0, width: stampedFrame.width / 2, height: stampedFrame.height / 2)
    )
    #expect(bottomLeftMaxLuma > 180)
    #expect(topRightMaxLuma < 80)

    // 4. Black bars (blurred fill OFF) + Stamps ON keeps top letterbox bar pure black while
    // rendering the stamp in the bottom-left corner.
    let portraitURL = try await TestVideoFixtureFactory.makeVideo(
      in: dir,
      filename: "stamp_portrait_base.mov",
      size: CGSize(width: 180, height: 320),
      duration: 1.5,
      fps: 15,
      color: darkBlue
    )
    let portraitClip = ClipItem(
      fileURL: portraitURL,
      duration: 1.5,
      naturalSize: CGSize(width: 180, height: 320),
      creationDate: date,
      location: location
    )
    let blackBarsStampedURL = dir.appendingPathComponent("black_bars_stamped.mov")
    _ = try await engine.mergeToFile(
      clips: [portraitClip, stampedClip1],
      configuration: MergeConfiguration(
        transitionStyle: .crossDissolve,
        blurredBackgroundFillEnabled: false,
        dateAndLocationStampsEnabled: true
      ),
      outputURL: blackBarsStampedURL
    )
    let mixedFrame = try await Self.extractFrame(at: 2.0, from: blackBarsStampedURL)
    let topBar = try #require(Self.sampleRGB(of: mixedFrame, x: mixedFrame.width / 2, y: 12))
    let mixedBottomLeftLuma = Self.maxLuminance(
      in: mixedFrame,
      rect: CGRect(x: 0, y: mixedFrame.height * 3 / 4, width: mixedFrame.width, height: mixedFrame.height / 4)
    )
    #expect(topBar.r < 15 && topBar.g < 15 && topBar.b < 15)
    #expect(mixedBottomLeftLuma > 180)
  }

  @Test("Per-clip 1.5x and 2x playback speed exports shortened duration with audio, builds preview asset, and matches PHAsset by untrimmed duration")
  func playbackSpeedExportPreviewAndMatching() async throws {
    let dir = try makeTempDirectory()
    defer {
      try? FileManager.default.removeItem(at: dir)
    }

    let sourceURL = try await TestVideoFixtureFactory.makeVideo(
      in: dir,
      filename: "speed_source.mov",
      size: CGSize(width: 160, height: 90),
      duration: 3.0,
      fps: 15,
      color: .blue,
      includeAudio: true
    )

    let clip2x = makeClipItem(from: sourceURL, duration: 3.0).withPlaybackSpeed(.double)
    let previewAsset = await ClipPreviewViewController.makePreviewAsset(for: clip2x)
    let previewDuration = try await previewAsset.load(.duration)
    #expect(abs(previewDuration.seconds - 1.5) < 0.08)

    let exportedURL2x = dir.appendingPathComponent("exported_2x.mov")
    let photoLibrary2x = MockPhotoLibraryController(
      initialStatus: .authorized,
      promptResult: .authorized,
      resolver: { clips in
        return clips
      },
      saveCopyDestination: exportedURL2x
    )
    let engine2x = VideoMergeEngine(photoLibrary: photoLibrary2x)
    let result2x = try await engine2x.mergeAndSave(
      clips: [clip2x],
      configuration: MergeConfiguration(autoTrimEnabled: false)
    )
    #expect(result2x.wasPassthroughEligible == false)
    #expect(abs(result2x.outputDuration - 1.5) < 0.15)
    let exportedAsset2x = AVURLAsset(url: exportedURL2x)
    let exportedDuration2x = try await exportedAsset2x.load(.duration)
    let exportedAudio2x = try await exportedAsset2x.loadTracks(withMediaType: .audio)
    #expect(abs(exportedDuration2x.seconds - 1.5) < 0.2)
    #expect(!exportedAudio2x.isEmpty)

    // Verify 1.5x export inside a multi-clip merge with another clip.
    let clip15x = makeClipItem(from: sourceURL, duration: 3.0).withPlaybackSpeed(.onePointFive)
    let normalClip = makeClipItem(from: sourceURL, duration: 3.0)
    let exportedURLMixed = dir.appendingPathComponent("exported_15x_mixed.mov")
    let photoLibraryMixed = MockPhotoLibraryController(
      initialStatus: .authorized,
      promptResult: .authorized,
      resolver: { clips in
        return clips
      },
      saveCopyDestination: exportedURLMixed
    )
    let engineMixed = VideoMergeEngine(photoLibrary: photoLibraryMixed)
    let resultMixed = try await engineMixed.mergeAndSave(
      clips: [clip15x, normalClip],
      configuration: MergeConfiguration(transitionStyle: .crossDissolve, autoTrimEnabled: false)
    )
    #expect(resultMixed.wasPassthroughEligible == false)
    #expect(abs(resultMixed.outputDuration - 4.5) < 0.2)

    // Verify PhotoKit matching compares candidate.duration against untrimmedDuration so a
    // sped-up clip still resolves its PHAsset.
    let captureDate = Date(timeIntervalSince1970: 1_760_000_000)
    let timestampedClip2x = ClipItem(
      fileURL: sourceURL,
      duration: 6.0,
      naturalSize: CGSize(width: 160, height: 90),
      creationDate: captureDate,
      filename: "IMG_SPEED.MOV",
      playbackSpeed: .double
    )
    let matchingCandidate = VideoMergeEngine.PhotoAssetCandidate(
      localIdentifier: "PH-SPEED-MATCH",
      duration: 6.0,
      pixelWidth: 160,
      pixelHeight: 90,
      creationDate: captureDate,
      location: nil,
      resourceFilenamesProvider: {
        return ["IMG_SPEED.MOV"]
      }
    )
    let matched = VideoMergeEngine.matchClipsToCandidates(
      clips: [timestampedClip2x],
      directCandidatesByID: [:],
      timestampedCandidates: [matchingCandidate],
      fallbackCandidatesLoader: { _ in
        return []
      }
    )
    #expect(matched[0].assetLocalIdentifier == "PH-SPEED-MATCH")
  }

  @Test("Full-span Highlight Mode override rejects single-clip 1x no-op export and preserves multi-clip lossless passthrough")
  func fullSpanHighlightOverrideRejectsSingleClipNoOpAndPreservesMultiClipPassthrough()
    async throws
  {
    let dir = try makeTempDirectory()
    defer {
      try? FileManager.default.removeItem(at: dir)
    }

    let url1 = try await TestVideoFixtureFactory.makeVideo(
      in: dir,
      filename: "fullspan_pt1.mov",
      size: CGSize(width: 320, height: 180),
      duration: 6.0,
      fps: 15,
      color: .red,
      includeAudio: true
    )
    let url2 = try await TestVideoFixtureFactory.makeVideo(
      in: dir,
      filename: "fullspan_pt2.mov",
      size: CGSize(width: 320, height: 180),
      duration: 6.0,
      fps: 15,
      color: .blue,
      includeAudio: true
    )

    let highlightConfig = MergeConfiguration(
      transitionStyle: .none,
      autoTrimEnabled: false,
      blurredBackgroundFillEnabled: true,
      dateAndLocationStampsEnabled: false,
      highlightMode: .threeSeconds,
      backgroundMusic: .none
    )

    let highlightClip1 = makeClipItem(from: url1, duration: 6.0)
      .withHighlightTrim(ClipTrimRange(start: 1.5, end: 4.5))
    let highlightClip2 = makeClipItem(from: url2, duration: 6.0)
      .withHighlightTrim(ClipTrimRange(start: 1.0, end: 4.0))

    let fullSpanClip1 = highlightClip1.withManualTrim(ClipTrimRange(start: 0, end: 6.0))
    let fullSpanClip2 = highlightClip2.withManualTrim(ClipTrimRange(start: 0, end: 6.0))

    let exportedURL = dir.appendingPathComponent("exported_fullspan_passthrough.mov")
    let photoLibrary = MockPhotoLibraryController(
      initialStatus: .authorized,
      promptResult: .authorized,
      resolver: { clips in
        return clips
      },
      saveCopyDestination: exportedURL
    )
    let engine = VideoMergeEngine(photoLibrary: photoLibrary)

    // 1. Single 1x clip with full-span Highlight override is rejected instead of re-encoding a no-op.
    #expect(highlightConfig.canProcess(clips: [fullSpanClip1]) == false)
    do {
      _ = try await engine.mergeAndSave(
        clips: [fullSpanClip1],
        configuration: highlightConfig
      )
      Issue.record("Expected insufficientClips for single 1x clip with full-span Highlight override")
    } catch VideoMergeError.insufficientClips {
      // Expected
    }

    do {
      _ = try await engine.mergeToFile(
        clips: [fullSpanClip1],
        configuration: highlightConfig,
        outputURL: dir.appendingPathComponent("single_noop.mov")
      )
      Issue.record("Expected insufficientClips for single 1x clip mergeToFile with full-span Highlight override")
    } catch VideoMergeError.insufficientClips {
      // Expected
    }

    // 2. Active Highlight trims disqualify passthrough, whereas expanding both clips back to
    // 0...untrimmedDuration restores lossless AVAssetExportPresetPassthrough eligibility.
    #expect(
      try await engine.canUsePassthroughExport(
        clips: [highlightClip1, highlightClip2],
        configuration: highlightConfig
      ) == false
    )
    #expect(
      try await engine.canUsePassthroughExport(
        clips: [fullSpanClip1, fullSpanClip2],
        configuration: highlightConfig
      ) == true
    )

    let mergeResult = try await engine.mergeAndSave(
      clips: [fullSpanClip1, fullSpanClip2],
      configuration: highlightConfig
    )
    #expect(mergeResult.wasPassthroughEligible == true)
    #expect(mergeResult.exportPreset == .passthrough)
    #expect(mergeResult.trimmedDuration == 0)
    #expect(abs(mergeResult.outputDuration - 12.0) < 0.25)
  }

  @Test("VideoMergeEngine.mergeAndSave preserves explicit full-span Highlight override across save-time PhotoKit Slo-Mo unlock")
  func mergeAndSavePreservesFullSpanHighlightOverrideAcrossSaveTimeSloMoUnlock() async throws {
    let dir = try makeTempDirectory()
    defer {
      try? FileManager.default.removeItem(at: dir)
    }

    let rawURL1 = try await TestVideoFixtureFactory.makeVideo(
      in: dir,
      filename: "hfr_fullspan_1.mov",
      size: CGSize(width: 160, height: 90),
      duration: 4.0,
      fps: 120,
      color: .red,
      includeAudio: true
    )
    let rawURL2 = try await TestVideoFixtureFactory.makeVideo(
      in: dir,
      filename: "hfr_auto_2.mov",
      size: CGSize(width: 160, height: 90),
      duration: 4.0,
      fps: 120,
      color: .blue,
      includeAudio: true
    )

    // Both unbaked HFR clips start at 4.0s raw 1x under .notDetermined PhotoKit access with 3s
    // Highlight Mode (so both initially receive a 3.0s 1x highlightTrimRange).
    // Clip 1 is expanded by the user to full 0...4.0s; Clip 2 stays on automatic Highlight Mode.
    let overriddenHFR = ClipItem(
      fileURL: rawURL1,
      duration: 4.0,
      naturalSize: CGSize(width: 160, height: 90),
      nominalFrameRate: 120,
      highlightTrimRange: ClipTrimRange(start: 0.5, end: 3.5)
    ).withManualTrim(ClipTrimRange(start: 0, end: 4.0))

    let automaticHFR = ClipItem(
      fileURL: rawURL2,
      duration: 4.0,
      naturalSize: CGSize(width: 160, height: 90),
      nominalFrameRate: 120,
      highlightTrimRange: ClipTrimRange(start: 0.5, end: 3.5)
    )

    #expect(overriddenHFR.suppressesHighlightTrim == true)
    #expect(overriddenHFR.hasActiveTrimRange == false)
    #expect(automaticHFR.isHighlightTrimmed == true)

    // Save-time PhotoKit unlock resolves both 4.0s raw HFR clips to 10.0s slowed ramps:
    // 1x [0..0.5] -> 0.5s, slowed [0.5..3.5] -> 9.0s, 1x [3.5..4.0] -> 0.5s (total 10.0s).
    let slowedSegments = [
      TimeScaledSegment(
        sourceRange: CMTimeRange(
          start: .zero,
          duration: CMTime(seconds: 0.5, preferredTimescale: 600)
        ),
        targetDuration: CMTime(seconds: 0.5, preferredTimescale: 600)
      ),
      TimeScaledSegment(
        sourceRange: CMTimeRange(
          start: CMTime(seconds: 0.5, preferredTimescale: 600),
          duration: CMTime(seconds: 3.0, preferredTimescale: 600)
        ),
        targetDuration: CMTime(seconds: 9.0, preferredTimescale: 600)
      ),
      TimeScaledSegment(
        sourceRange: CMTimeRange(
          start: CMTime(seconds: 3.5, preferredTimescale: 600),
          duration: CMTime(seconds: 0.5, preferredTimescale: 600)
        ),
        targetDuration: CMTime(seconds: 0.5, preferredTimescale: 600)
      ),
    ]

    let exportedURL = dir.appendingPathComponent("exported_slomo_fullspan.mov")
    let photoLibrary = MockPhotoLibraryController(
      initialStatus: .notDetermined,
      promptResult: .authorized,
      resolver: { clips in
        return clips.map { clip in
          if clip.id == overriddenHFR.id {
            return clip.updatingPhotoAsset(
              localIdentifier: "PH-HFR-OVERRIDDEN",
              creationDate: nil,
              location: nil
            )
          } else {
            return clip.updatingPhotoAsset(
              localIdentifier: "PH-HFR-AUTO",
              creationDate: nil,
              location: nil
            )
          }
        }
      },
      sloMoSegmentsByIdentifier: [
        "PH-HFR-OVERRIDDEN": slowedSegments,
        "PH-HFR-AUTO": slowedSegments,
      ],
      saveCopyDestination: exportedURL
    )
    let engine = VideoMergeEngine(photoLibrary: photoLibrary)
    let config = MergeConfiguration(
      transitionStyle: .none,
      autoTrimEnabled: false,
      highlightMode: .threeSeconds
    )

    // Overridden Clip 1 must export its full 10.0s slowed duration while Clip 2 recomputes a 3.0s
    // slowed Highlight window -> ~13.0s combined output (NOT 6.0s!).
    let result = try await engine.mergeAndSave(
      clips: [overriddenHFR, automaticHFR],
      configuration: config
    )
    #expect(abs(result.outputDuration - 13.0) < 0.35)
    #expect(abs(result.trimmedDuration - 7.0) < 0.35)

    let exportedAsset = AVURLAsset(url: exportedURL)
    let exportedSeconds = try await exportedAsset.load(.duration).seconds
    #expect(abs(exportedSeconds - 13.0) < 0.35)
  }

  @Test("BlurredFillVideoCompositor caches per-photo blurred backgrounds without same-track collisions and skips black-canvas compositing on opaque full-frame YpCbCr frames")
  func blurredFillCompositorStaticPhotoBackgroundCacheAndOpaqueFullFrameFastPath() async throws {
    let compositor = BlurredFillVideoCompositor()
    let outputSize = CGSize(width: 240, height: 320)
    let renderRect = CGRect(origin: .zero, size: outputSize)
    let sharedTrackID: CMPersistentTrackID = 1
    let photoSize = CGSize(width: 320, height: 240)

    let redPhotoBuffer = try Self.makeSolidBGRABuffer(
      width: 320,
      height: 240,
      red: 235,
      green: 25,
      blue: 30
    )
    let bluePhotoBuffer = try Self.makeSolidBGRABuffer(
      width: 320,
      height: 240,
      red: 25,
      green: 45,
      blue: 240
    )

    let clipRangeA = CMTimeRange(
      start: .zero,
      duration: CMTime(seconds: 4.0, preferredTimescale: 600)
    )
    let clipRangeB = CMTimeRange(
      start: CMTime(seconds: 4.0, preferredTimescale: 600),
      duration: CMTime(seconds: 4.0, preferredTimescale: 600)
    )
    let kenBurnsA = KenBurnsMotionSpec.make(
      clipTimeRange: clipRangeA,
      anchor: KenBurnsAnchor(x: 0.3, y: 0.4),
      photoSequenceIndex: 0
    )
    let kenBurnsB = KenBurnsMotionSpec.make(
      clipTimeRange: clipRangeB,
      anchor: KenBurnsAnchor(x: 0.7, y: 0.6),
      photoSequenceIndex: 1
    )

    let photoACacheID = UUID()
    let photoBCacheID = UUID()
    let cachedLayerA = BlurredFillLayerSpec(
      trackID: sharedTrackID,
      naturalSize: photoSize,
      preferredTransform: .identity,
      needsBackgroundFill: true,
      kenBurns: kenBurnsA,
      backgroundCacheID: photoACacheID
    )
    let uncachedLayerA = BlurredFillLayerSpec(
      trackID: sharedTrackID,
      naturalSize: photoSize,
      preferredTransform: .identity,
      needsBackgroundFill: true,
      kenBurns: kenBurnsA,
      backgroundCacheID: nil
    )
    let cachedLayerB = BlurredFillLayerSpec(
      trackID: sharedTrackID,
      naturalSize: photoSize,
      preferredTransform: .identity,
      needsBackgroundFill: true,
      kenBurns: kenBurnsB,
      backgroundCacheID: photoBCacheID
    )
    let uncachedLayerB = BlurredFillLayerSpec(
      trackID: sharedTrackID,
      naturalSize: photoSize,
      preferredTransform: .identity,
      needsBackgroundFill: true,
      kenBurns: kenBurnsB,
      backgroundCacheID: nil
    )

    // 1. Render 6 Ken Burns frames of Photo A followed by 6 frames of same-size Photo B on the
    //    exact same CMPersistentTrackID: each photo rasterizes its blurred background once and
    //    matches uncached rendering within 8-bit quantization tolerance without cross-photo bleed.
    for frameStep in 0..<6 {
      let timeA = CMTime(seconds: Double(frameStep) * 0.7, preferredTimescale: 600)
      let cachedImageA = compositor.renderClipCard(
        for: cachedLayerA,
        sourceBuffer: redPhotoBuffer,
        compositionTime: timeA,
        colorSpace: .sdrBT709,
        outputSize: outputSize,
        renderRect: renderRect
      )
      let uncachedImageA = compositor.renderClipCard(
        for: uncachedLayerA,
        sourceBuffer: redPhotoBuffer,
        compositionTime: timeA,
        colorSpace: .sdrBT709,
        outputSize: outputSize,
        renderRect: renderRect
      )
      let cachedBarA = try Self.rasterizeAndSampleRGB(
        cachedImageA,
        bounds: renderRect,
        x: 120,
        y: 20
      )
      let uncachedBarA = try Self.rasterizeAndSampleRGB(
        uncachedImageA,
        bounds: renderRect,
        x: 120,
        y: 20
      )
      #expect(cachedBarA.r > 130 && cachedBarA.b < 50)
      #expect(abs(Int(cachedBarA.r) - Int(uncachedBarA.r)) <= 3)
      #expect(abs(Int(cachedBarA.g) - Int(uncachedBarA.g)) <= 3)
      #expect(abs(Int(cachedBarA.b) - Int(uncachedBarA.b)) <= 3)
    }

    #expect(compositor.blurredBackgroundRasterizeCount == 1)

    for frameStep in 0..<6 {
      let timeB = CMTime(seconds: 4.0 + (Double(frameStep) * 0.7), preferredTimescale: 600)
      let cachedImageB = compositor.renderClipCard(
        for: cachedLayerB,
        sourceBuffer: bluePhotoBuffer,
        compositionTime: timeB,
        colorSpace: .sdrBT709,
        outputSize: outputSize,
        renderRect: renderRect
      )
      let uncachedImageB = compositor.renderClipCard(
        for: uncachedLayerB,
        sourceBuffer: bluePhotoBuffer,
        compositionTime: timeB,
        colorSpace: .sdrBT709,
        outputSize: outputSize,
        renderRect: renderRect
      )
      let cachedBarB = try Self.rasterizeAndSampleRGB(
        cachedImageB,
        bounds: renderRect,
        x: 120,
        y: 20
      )
      let uncachedBarB = try Self.rasterizeAndSampleRGB(
        uncachedImageB,
        bounds: renderRect,
        x: 120,
        y: 20
      )
      #expect(cachedBarB.b > 130 && cachedBarB.r < 50)
      #expect(abs(Int(cachedBarB.r) - Int(uncachedBarB.r)) <= 3)
      #expect(abs(Int(cachedBarB.g) - Int(uncachedBarB.g)) <= 3)
      #expect(abs(Int(cachedBarB.b) - Int(uncachedBarB.b)) <= 3)
    }

    #expect(compositor.blurredBackgroundRasterizeCount == 2)
    #expect(compositor.cachedBlurredBackgroundCount == 2)

    // Bounded 4-entry LRU cache evicts oldest entries cleanly and clears on demand.
    for _ in 0..<4 {
      let extraLayer = BlurredFillLayerSpec(
        trackID: sharedTrackID,
        naturalSize: photoSize,
        preferredTransform: .identity,
        needsBackgroundFill: true,
        backgroundCacheID: UUID()
      )
      _ = compositor.renderClipCard(
        for: extraLayer,
        sourceBuffer: redPhotoBuffer,
        compositionTime: .zero,
        colorSpace: .sdrBT709,
        outputSize: outputSize,
        renderRect: renderRect
      )
    }

    #expect(compositor.cachedBlurredBackgroundCount == 4)
    compositor.clearBlurredBackgroundCache()
    #expect(compositor.cachedBlurredBackgroundCount == 0)

    // 2. Opaque full-frame YpCbCr 4:2:0 pixel format skips black-canvas compositing while keeping
    //    exact renderRect bounds and clean edge pixels.
    #expect(
      BlurredFillVideoCompositor.isOpaquePixelFormat(
        kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
      ) == true
    )
    #expect(
      BlurredFillVideoCompositor.isOpaquePixelFormat(
        kCVPixelFormatType_420YpCbCr8BiPlanarFullRange
      ) == true
    )
    #expect(
      BlurredFillVideoCompositor.isOpaquePixelFormat(
        kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange
      ) == true
    )
    #expect(
      BlurredFillVideoCompositor.isOpaquePixelFormat(
        kCVPixelFormatType_420YpCbCr10BiPlanarFullRange
      ) == true
    )
    #expect(BlurredFillVideoCompositor.isOpaquePixelFormat(kCVPixelFormatType_32BGRA) == false)
    #expect(BlurredFillVideoCompositor.isOpaquePixelFormat(kCVPixelFormatType_64RGBAHalf) == false)

    let hdRenderRect = CGRect(x: 0, y: 0, width: 1080, height: 1920)
    let subpixelRoundedHDRect = CGRect(
      x: 0.0001,
      y: 0.0001,
      width: 1079.9998,
      height: 1919.9998
    )
    let oddCenteredHDRect = CGRect(x: 0, y: 0.5, width: 1080, height: 1919)
    let letterboxedRect = CGRect(x: 0, y: 70, width: 240, height: 180)

    #expect(
      BlurredFillVideoCompositor.resolvedForegroundBounds(
        rawForegroundBounds: subpixelRoundedHDRect,
        renderRect: hdRenderRect
      ) == hdRenderRect
    )
    #expect(
      BlurredFillVideoCompositor.resolvedForegroundBounds(
        rawForegroundBounds: oddCenteredHDRect,
        renderRect: hdRenderRect
      ) == oddCenteredHDRect
    )
    #expect(
      BlurredFillVideoCompositor.shouldSkipBlackCanvasComposite(
        sourcePixelFormat: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
        foregroundExtent: hdRenderRect,
        renderRect: hdRenderRect
      ) == true
    )
    #expect(
      BlurredFillVideoCompositor.shouldSkipBlackCanvasComposite(
        sourcePixelFormat: kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange,
        foregroundExtent: subpixelRoundedHDRect,
        renderRect: hdRenderRect
      ) == true
    )
    #expect(
      BlurredFillVideoCompositor.shouldSkipBlackCanvasComposite(
        sourcePixelFormat: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
        foregroundExtent: oddCenteredHDRect,
        renderRect: hdRenderRect
      ) == false
    )
    #expect(
      BlurredFillVideoCompositor.shouldSkipBlackCanvasComposite(
        sourcePixelFormat: kCVPixelFormatType_420YpCbCr8BiPlanarFullRange,
        foregroundExtent: letterboxedRect,
        renderRect: renderRect
      ) == false
    )
    #expect(
      BlurredFillVideoCompositor.shouldSkipBlackCanvasComposite(
        sourcePixelFormat: kCVPixelFormatType_32BGRA,
        foregroundExtent: hdRenderRect,
        renderRect: hdRenderRect
      ) == false
    )
    #expect(
      BlurredFillVideoCompositor.shouldSkipBlackCanvasComposite(
        sourcePixelFormat: kCVPixelFormatType_64RGBAHalf,
        foregroundExtent: hdRenderRect,
        renderRect: hdRenderRect
      ) == false
    )

    let opaqueYUVBuffer = try Self.makeSolidNV12FullRangeBuffer(
      width: 240,
      height: 320,
      lumaY: 160,
      cb: 60,
      cr: 50
    )
    let opaque420vBuffer = try Self.makeSolidNV12FullRangeBuffer(
      width: 240,
      height: 320,
      lumaY: 160,
      cb: 60,
      cr: 50,
      pixelFormat: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
    )
    let opaque10BitX420Buffer = try Self.makeSolidP010VideoRangeBuffer(
      width: 240,
      height: 320,
      luma10Bit: 640,
      cb10Bit: 240,
      cr10Bit: 200
    )
    let fullFrameLayer = BlurredFillLayerSpec(
      trackID: sharedTrackID,
      naturalSize: outputSize,
      preferredTransform: .identity,
      needsBackgroundFill: false
    )
    let opaqueRendered = compositor.renderClipCard(
      for: fullFrameLayer,
      sourceBuffer: opaqueYUVBuffer,
      compositionTime: .zero,
      colorSpace: .sdrBT709,
      outputSize: outputSize,
      renderRect: renderRect
    )
    let opaque420vRendered = compositor.renderClipCard(
      for: fullFrameLayer,
      sourceBuffer: opaque420vBuffer,
      compositionTime: .zero,
      colorSpace: .sdrBT709,
      outputSize: outputSize,
      renderRect: renderRect
    )
    let opaque10BitRendered = compositor.renderClipCard(
      for: fullFrameLayer,
      sourceBuffer: opaque10BitX420Buffer,
      compositionTime: .zero,
      colorSpace: .sdrBT709,
      outputSize: outputSize,
      renderRect: renderRect
    )
    #expect(opaqueRendered.extent == renderRect)
    #expect(opaque420vRendered.extent == renderRect)
    #expect(opaque10BitRendered.extent == renderRect)
    #expect(Self.containsSourceOverCompositeNode(opaqueRendered) == false)
    #expect(Self.containsSourceOverCompositeNode(opaque420vRendered) == false)
    #expect(Self.containsSourceOverCompositeNode(opaque10BitRendered) == false)

    let cornerSample = try Self.rasterizeAndSampleRGB(
      opaqueRendered,
      bounds: renderRect,
      x: 0,
      y: 0
    )
    let centerSample = try Self.rasterizeAndSampleRGB(
      opaqueRendered,
      bounds: renderRect,
      x: 120,
      y: 160
    )
    #expect(centerSample.g > 150)
    #expect(abs(Int(cornerSample.g) - Int(centerSample.g)) <= 3)

    let center10BitSample = try Self.rasterizeAndSampleRGB(
      opaque10BitRendered,
      bounds: renderRect,
      x: 120,
      y: 160
    )
    #expect(center10BitSample.g > 150)

    // Rotated 320x240 -> 240x320 opaque 420v buffer with ~1e-4 pt floating-point rotation jitter
    // snaps foregroundBounds cleanly to renderRect and skips black-canvas compositing with zero
    // subpixel edge fringe.
    let rotated420vBuffer = try Self.makeSolidNV12FullRangeBuffer(
      width: 320,
      height: 240,
      lumaY: 160,
      cb: 60,
      cr: 50,
      pixelFormat: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
    )
    let jitteredQuarterTurn = CGAffineTransform(rotationAngle: (.pi / 2.0) + 1.2e-6)
    let jitteredRotatedLayer = BlurredFillLayerSpec(
      trackID: sharedTrackID,
      naturalSize: photoSize,
      preferredTransform: jitteredQuarterTurn,
      needsBackgroundFill: false
    )
    let jitteredRendered = compositor.renderClipCard(
      for: jitteredRotatedLayer,
      sourceBuffer: rotated420vBuffer,
      compositionTime: .zero,
      colorSpace: .sdrBT709,
      outputSize: outputSize,
      renderRect: renderRect
    )
    #expect(jitteredRendered.extent == renderRect)
    #expect(Self.containsSourceOverCompositeNode(jitteredRendered) == false)
    let jitteredTopLeft = try Self.rasterizeAndSampleRGBA(
      jitteredRendered,
      bounds: renderRect,
      x: 0,
      y: 0
    )
    let jitteredCenter = try Self.rasterizeAndSampleRGBA(
      jitteredRendered,
      bounds: renderRect,
      x: 120,
      y: 160
    )
    #expect(jitteredTopLeft.a == 255)
    #expect(jitteredCenter.g > 150)
    #expect(abs(Int(jitteredTopLeft.g) - Int(jitteredCenter.g)) <= 4)

    // Genuine uncovered-border frames (letterboxed 320x240 in 240x320 and odd-sized 1080x1919
    // centered in 1080x1920) and non-YpCbCr 32BGRA / 64RGBAHalf buffers composite over blackCanvas
    // with opaque black borders.
    let letterboxedNoFillLayer = BlurredFillLayerSpec(
      trackID: sharedTrackID,
      naturalSize: photoSize,
      preferredTransform: .identity,
      needsBackgroundFill: false
    )
    let letterboxedRendered = compositor.renderClipCard(
      for: letterboxedNoFillLayer,
      sourceBuffer: rotated420vBuffer,
      compositionTime: .zero,
      colorSpace: .sdrBT709,
      outputSize: outputSize,
      renderRect: renderRect
    )
    #expect(Self.containsSourceOverCompositeNode(letterboxedRendered) == true)
    let letterboxTopBarRGBA = try Self.rasterizeAndSampleRGBA(
      letterboxedRendered,
      bounds: renderRect,
      x: 120,
      y: 16
    )
    #expect(letterboxTopBarRGBA.r == 0)
    #expect(letterboxTopBarRGBA.g == 0)
    #expect(letterboxTopBarRGBA.b == 0)
    #expect(letterboxTopBarRGBA.a == 255)

    let odd1080x1919Buffer = try Self.makeSolidNV12FullRangeBuffer(
      width: 1080,
      height: 1919,
      lumaY: 160,
      cb: 60,
      cr: 50,
      pixelFormat: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
    )
    let odd1080x1919Layer = BlurredFillLayerSpec(
      trackID: sharedTrackID,
      naturalSize: CGSize(width: 1080, height: 1919),
      preferredTransform: .identity,
      needsBackgroundFill: false
    )
    let odd1080x1919Rendered = compositor.renderClipCard(
      for: odd1080x1919Layer,
      sourceBuffer: odd1080x1919Buffer,
      compositionTime: .zero,
      colorSpace: .sdrBT709,
      outputSize: hdRenderRect.size,
      renderRect: hdRenderRect
    )
    #expect(odd1080x1919Rendered.extent == hdRenderRect)
    #expect(Self.containsSourceOverCompositeNode(odd1080x1919Rendered) == true)
    let oddInteriorRowRGBA = try Self.rasterizeAndSampleRGBA(
      odd1080x1919Rendered,
      bounds: CGRect(x: 536, y: 0, width: 8, height: 4),
      x: 4,
      y: 0
    )
    let oddEdgeRowRGBA = try Self.rasterizeAndSampleRGBA(
      odd1080x1919Rendered,
      bounds: CGRect(x: 536, y: 0, width: 8, height: 4),
      x: 4,
      y: 3
    )
    #expect(oddInteriorRowRGBA.a == 255)
    #expect(oddEdgeRowRGBA.a == 255)
    #expect(Int(oddEdgeRowRGBA.g) < Int(oddInteriorRowRGBA.g) - 40)

    let fullFrameBGRABuffer = try Self.makeSolidBGRABuffer(
      width: 240,
      height: 320,
      red: 20,
      green: 100,
      blue: 10,
      alpha: 128
    )
    let bgraRendered = compositor.renderClipCard(
      for: fullFrameLayer,
      sourceBuffer: fullFrameBGRABuffer,
      compositionTime: .zero,
      colorSpace: .sdrBT709,
      outputSize: outputSize,
      renderRect: renderRect
    )
    #expect(Self.containsSourceOverCompositeNode(bgraRendered) == true)
    let bgraSample = try Self.rasterizeAndSampleRGBA(
      bgraRendered,
      bounds: renderRect,
      x: 120,
      y: 160
    )
    #expect(bgraSample.a == 255)

    let fullFrameRGBAHalfBuffer = try Self.makeSolidRGBAHalfBuffer(
      width: 240,
      height: 320,
      red: 0.0,
      green: 0.5,
      blue: 0.0,
      alpha: 0.5
    )
    let rgbaHalfRendered = compositor.renderClipCard(
      for: fullFrameLayer,
      sourceBuffer: fullFrameRGBAHalfBuffer,
      compositionTime: .zero,
      colorSpace: .sdrBT709,
      outputSize: outputSize,
      renderRect: renderRect
    )
    #expect(Self.containsSourceOverCompositeNode(rgbaHalfRendered) == true)
    let rgbaHalfSample = try Self.rasterizeAndSampleRGBA(
      rgbaHalfRendered,
      bounds: renderRect,
      x: 120,
      y: 160
    )
    #expect(rgbaHalfSample.a == 255)

    // 3. End-to-end sequential merge (`TransitionStyle.none`) with 1 portrait video + 2 distinct
    //    same-size landscape static photos sharing Track 1 preserves distinct blurred bars.
    let dir = try makeTempDirectory()
    defer {
      try? FileManager.default.removeItem(at: dir)
    }

    let portraitVideoURL = try await TestVideoFixtureFactory.makeVideo(
      in: dir,
      filename: "portrait_lead.mov",
      size: CGSize(width: 240, height: 320),
      duration: 1.0,
      color: .green
    )
    let redPhotoCarrierURL = try await TestVideoFixtureFactory.makeVideo(
      in: dir,
      filename: "red_photo_carrier.mov",
      size: CGSize(width: 320, height: 240),
      duration: 4.0,
      fps: 2,
      color: .red,
      includeAudio: false
    )
    let bluePhotoCarrierURL = try await TestVideoFixtureFactory.makeVideo(
      in: dir,
      filename: "blue_photo_carrier.mov",
      size: CGSize(width: 320, height: 240),
      duration: 4.0,
      fps: 2,
      color: .blue,
      includeAudio: false
    )

    let leadClip = ClipItem(
      fileURL: portraitVideoURL,
      duration: 1.0,
      naturalSize: CGSize(width: 240, height: 320)
    )
    let redPhotoClip = ClipItem(
      fileURL: redPhotoCarrierURL,
      duration: 4.0,
      naturalSize: CGSize(width: 320, height: 240),
      isStaticPhoto: true
    )
    let bluePhotoClip = ClipItem(
      fileURL: bluePhotoCarrierURL,
      duration: 4.0,
      naturalSize: CGSize(width: 320, height: 240),
      isStaticPhoto: true
    )

    let engine = VideoMergeEngine()
    let mergedURL = dir.appendingPathComponent("two_same_size_photos_on_track1.mov")
    let mergedDuration = try await engine.mergeToFile(
      clips: [leadClip, redPhotoClip, bluePhotoClip],
      configuration: MergeConfiguration(
        transitionStyle: .none,
        blurredBackgroundFillEnabled: true
      ),
      outputURL: mergedURL
    )
    #expect(abs(mergedDuration - 9.0) < 0.25)

    let mergedAsset = AVURLAsset(url: mergedURL)
    let redPhotoFrame = try #require(
      await VideoThumbnailGenerator.shared.generateCGImage(
        for: mergedAsset,
        at: CMTime(seconds: 3.0, preferredTimescale: 600),
        maximumSize: CGSize(width: 240, height: 320),
        tolerance: 0.05
      )
    )
    let bluePhotoFrame = try #require(
      await VideoThumbnailGenerator.shared.generateCGImage(
        for: mergedAsset,
        at: CMTime(seconds: 7.0, preferredTimescale: 600),
        maximumSize: CGSize(width: 240, height: 320),
        tolerance: 0.05
      )
    )
    let redLetterboxBar = try #require(Self.sampleRGB(of: redPhotoFrame, x: 120, y: 16))
    let blueLetterboxBar = try #require(Self.sampleRGB(of: bluePhotoFrame, x: 120, y: 16))
    #expect(Int(redLetterboxBar.r) > Int(redLetterboxBar.b) + 70)
    #expect(Int(blueLetterboxBar.b) > Int(blueLetterboxBar.r) + 70)
  }

  @Test("VideoMergeEngine caches staged track metadata, loudness dBFS, and vocal ducking across preview rebuilds and export, and invalidates on file edits or cleanup")
  func stagedMediaCachesReuseAcrossPreviewsAndExportAndEvictOnMutationOrCleanup() async throws {
    let dir = try makeTempDirectory()
    defer {
      VideoMergeEngine.evictCachedMediaAnalysis(for: dir)
      try? FileManager.default.removeItem(at: dir)
    }

    // Create 3 clips: a loud clip, a quiet clip (> 6 dB spread to trigger outlier leveling),
    // and a silent audio-track clip (exercising cached `nil` loudness dBFS!).
    let loudURL = try await TestVideoFixtureFactory.makeVideo(
      in: dir,
      filename: "cache_loud.mov",
      size: CGSize(width: 160, height: 90),
      duration: 2.0,
      color: .red,
      includeAudio: true,
      audioSineAmplitude: 0.85
    )
    let quietURL = try await TestVideoFixtureFactory.makeVideo(
      in: dir,
      filename: "cache_quiet.mov",
      size: CGSize(width: 160, height: 90),
      duration: 2.0,
      color: .blue,
      includeAudio: true,
      audioSineAmplitude: 0.08
    )
    let silentURL = try await TestVideoFixtureFactory.makeVideo(
      in: dir,
      filename: "cache_silent.mov",
      size: CGSize(width: 160, height: 90),
      duration: 2.0,
      color: .green,
      includeAudio: true,
      audioSineAmplitude: 0.0
    )

    let clips = [
      makeClipItem(from: loudURL, duration: 2.0),
      makeClipItem(from: quietURL, duration: 2.0),
      makeClipItem(from: silentURL, duration: 2.0),
    ]
    let engine = VideoMergeEngine()

    // 1. First preview build with Warm Acoustic music populates all 3 caches for `dir`.
    let warmPreviewConfig = MergeConfiguration(
      transitionStyle: .none,
      blurredBackgroundFillEnabled: true,
      backgroundMusic: .builtIn(.warmAcoustic)
    )
    let preview1 = try await engine.makePreviewComposition(
      clips: clips,
      configuration: warmPreviewConfig
    )
    #expect(abs(preview1.outputDuration - 6.0) < 0.2)
    #expect(VideoMergeEngine.baseTrackCacheStats(for: dir).entryCount == 3)
    #expect(VideoMergeEngine.baseTrackCacheStats(for: dir).hitCount == 0)
    #expect(VideoMergeEngine.loudnessCacheStats(for: dir).entryCount == 3)
    #expect(VideoMergeEngine.loudnessCacheStats(for: dir).hitCount == 0)
    #expect(BackgroundMusicVocalDetector.cacheStats(for: dir).entryCount == 3)
    #expect(BackgroundMusicVocalDetector.cacheStats(for: dir).hitCount == 0)

    // 2. Subsequent preview rebuilds (changing Transition Style, Blurred Fill, and switching
    //    Background Music mood to Sunny Upbeat) plus final mergeToFile export hit all 3 caches
    //    with zero new entries.
    let sunnyCrossDissolveConfig = MergeConfiguration(
      transitionStyle: .crossDissolve,
      blurredBackgroundFillEnabled: false,
      backgroundMusic: .builtIn(.sunnyUpbeat)
    )
    let preview2 = try await engine.makePreviewComposition(
      clips: clips,
      configuration: sunnyCrossDissolveConfig
    )
    #expect(abs(preview2.outputDuration - 5.0) < 0.2)
    #expect(VideoMergeEngine.baseTrackCacheStats(for: dir).entryCount == 3)
    #expect(VideoMergeEngine.baseTrackCacheStats(for: dir).hitCount == 3)
    #expect(VideoMergeEngine.loudnessCacheStats(for: dir).entryCount == 3)
    #expect(VideoMergeEngine.loudnessCacheStats(for: dir).hitCount == 3)
    #expect(BackgroundMusicVocalDetector.cacheStats(for: dir).entryCount == 3)
    #expect(BackgroundMusicVocalDetector.cacheStats(for: dir).hitCount == 3)

    let cachedExportURL = dir.appendingPathComponent("cached_export.mov")
    let cachedDuration = try await engine.mergeToFile(
      clips: clips,
      configuration: sunnyCrossDissolveConfig,
      outputURL: cachedExportURL
    )
    #expect(VideoMergeEngine.baseTrackCacheStats(for: dir).entryCount == 3)
    #expect(VideoMergeEngine.baseTrackCacheStats(for: dir).hitCount == 6)
    #expect(VideoMergeEngine.loudnessCacheStats(for: dir).entryCount == 3)
    #expect(VideoMergeEngine.loudnessCacheStats(for: dir).hitCount == 6)
    #expect(BackgroundMusicVocalDetector.cacheStats(for: dir).entryCount == 3)
    #expect(BackgroundMusicVocalDetector.cacheStats(for: dir).hitCount == 6)

    // Compare against a fresh uncached export (evicting only `dir`) to confirm identical output.
    VideoMergeEngine.evictCachedMediaAnalysis(for: dir)
    #expect(VideoMergeEngine.baseTrackCacheStats(for: dir).entryCount == 0)
    let uncachedExportURL = dir.appendingPathComponent("uncached_export.mov")
    let uncachedDuration = try await engine.mergeToFile(
      clips: clips,
      configuration: sunnyCrossDissolveConfig,
      outputURL: uncachedExportURL
    )
    #expect(abs(cachedDuration - uncachedDuration) < 0.02)

    let cachedExportAsset = AVURLAsset(url: cachedExportURL)
    let uncachedExportAsset = AVURLAsset(url: uncachedExportURL)
    let cachedAudioTrack = try #require(
      try await cachedExportAsset.loadTracks(withMediaType: .audio).first
    )
    let uncachedAudioTrack = try #require(
      try await uncachedExportAsset.loadTracks(withMediaType: .audio).first
    )
    let fullExportRange = CMTimeRange(
      start: .zero,
      duration: CMTime(seconds: 5.0, preferredTimescale: 600)
    )
    let cachedMergedLoudness = try #require(
      try VideoMergeEngine.measureClipLoudnessDBFS(
        asset: cachedExportAsset,
        audioTrack: cachedAudioTrack,
        timeRange: fullExportRange,
        useCache: false
      )
    )
    let uncachedMergedLoudness = try #require(
      try VideoMergeEngine.measureClipLoudnessDBFS(
        asset: uncachedExportAsset,
        audioTrack: uncachedAudioTrack,
        timeRange: fullExportRange,
        useCache: false
      )
    )
    #expect(abs(cachedMergedLoudness - uncachedMergedLoudness) < 0.05)

    // 3. Replacing a clip at the exact same path invalidates its file stamp and inserts a new entry.
    let quietEntriesBeforeReplace = VideoMergeEngine.loudnessCacheStats(for: quietURL).entryCount
    let quietHitsBeforeReplace = VideoMergeEngine.loudnessCacheStats(for: quietURL).hitCount
    try FileManager.default.removeItem(at: quietURL)
    _ = try await TestVideoFixtureFactory.makeVideo(
      in: dir,
      filename: "cache_quiet.mov",
      size: CGSize(width: 160, height: 90),
      duration: 2.0,
      color: .blue,
      includeAudio: true,
      audioSineAmplitude: 0.75
    )
    _ = try await engine.makePreviewComposition(
      clips: clips,
      configuration: warmPreviewConfig
    )
    #expect(
      VideoMergeEngine.loudnessCacheStats(for: quietURL).entryCount == quietEntriesBeforeReplace + 1
    )
    #expect(VideoMergeEngine.loudnessCacheStats(for: quietURL).hitCount == quietHitsBeforeReplace)

    // 4. cleanupTemporaryFile and cleanupTemporaryFiles deterministically evict cached entries.
    #expect(VideoMergeEngine.baseTrackCacheStats(for: loudURL).entryCount == 1)
    engine.cleanupTemporaryFile(for: clips[0])
    #expect(VideoMergeEngine.baseTrackCacheStats(for: loudURL).entryCount == 0)
    #expect(VideoMergeEngine.loudnessCacheStats(for: loudURL).entryCount == 0)
    #expect(BackgroundMusicVocalDetector.cacheStats(for: loudURL).entryCount == 0)
    #expect(VideoMergeEngine.baseTrackCacheStats(for: quietURL).entryCount >= 1)

    engine.cleanupTemporaryFiles(for: clips)
    #expect(VideoMergeEngine.baseTrackCacheStats(for: dir).entryCount == 0)
    #expect(VideoMergeEngine.loudnessCacheStats(for: dir).entryCount == 0)
    #expect(BackgroundMusicVocalDetector.cacheStats(for: dir).entryCount == 0)
  }

  @Test("BlurredFillVideoCompositor receives bi-planar YpCbCr 4:2:0 source buffers directly on real SDR and 10-bit HDR HLG tracks and renders accurate output frames")
  func blurredFillCompositorAcceptsBiPlanarYpCbCrSourceBuffersAcrossSDRAndHDRPipelines()
    async throws
  {
    let compositorInstance = BlurredFillVideoCompositor()
    let sourceFormats = try #require(
      compositorInstance.sourcePixelBufferAttributes?[
        kCVPixelBufferPixelFormatTypeKey as String
      ] as? [OSType]
    )
    let renderFormats = try #require(
      compositorInstance.requiredPixelBufferAttributesForRenderContext[
        kCVPixelBufferPixelFormatTypeKey as String
      ] as? [OSType]
    )
    #expect(
      sourceFormats == [
        kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange,
        kCVPixelFormatType_420YpCbCr10BiPlanarFullRange,
        kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
        kCVPixelFormatType_420YpCbCr8BiPlanarFullRange,
        kCVPixelFormatType_64RGBAHalf,
        kCVPixelFormatType_32BGRA,
      ]
    )
    #expect(
      renderFormats == [
        kCVPixelFormatType_64RGBAHalf,
        kCVPixelFormatType_32BGRA,
      ]
    )

    let dir = try makeTempDirectory()
    defer {
      VideoMergeEngine.evictCachedMediaAnalysis(for: dir)
      try? FileManager.default.removeItem(at: dir)
    }

    let engine = VideoMergeEngine()

    // 1. SDR H.264 pipeline: full-frame portrait green clip (opaque fast path) + letterboxed
    //    landscape red clip (blurred background fill) rendered through AVAssetImageGenerator and
    //    mergeToFile.
    let sdrPortraitURL = try await TestVideoFixtureFactory.makeVideo(
      in: dir,
      filename: "yuv_sdr_portrait_green.mov",
      size: CGSize(width: 90, height: 160),
      duration: 1.2,
      fps: 15,
      color: .green
    )
    let sdrLandscapeURL = try await TestVideoFixtureFactory.makeVideo(
      in: dir,
      filename: "yuv_sdr_landscape_red.mov",
      size: CGSize(width: 160, height: 90),
      duration: 1.2,
      fps: 15,
      color: .red
    )
    let sdrClips = [
      makeClipItem(from: sdrPortraitURL, duration: 1.2, size: CGSize(width: 90, height: 160)),
      makeClipItem(from: sdrLandscapeURL, duration: 1.2, size: CGSize(width: 160, height: 90)),
    ]
    let blurredConfig = MergeConfiguration(
      transitionStyle: .none,
      blurredBackgroundFillEnabled: true
    )

    let sdrPreview = try await engine.makePreviewComposition(
      clips: sdrClips,
      configuration: blurredConfig
    )
    let sdrGenerator = AVAssetImageGenerator(asset: sdrPreview.composition)
    sdrGenerator.videoComposition = sdrPreview.videoComposition
    sdrGenerator.requestedTimeToleranceBefore = .zero
    sdrGenerator.requestedTimeToleranceAfter = .zero

    let sdrFullFrameImage = try await sdrGenerator.image(
      at: CMTime(seconds: 0.4, preferredTimescale: 600)
    ).image
    let sdrLetterboxImage = try await sdrGenerator.image(
      at: CMTime(seconds: 1.8, preferredTimescale: 600)
    ).image

    let sdrLiveCompositor = try #require(
      sdrGenerator.customVideoCompositor as? BlurredFillVideoCompositor
    )
    let sdrObservedFormats = sdrLiveCompositor.observedSourcePixelFormats
    #expect(sdrObservedFormats.isEmpty == false)
    #expect(
      sdrObservedFormats.allSatisfy { format in
        return BlurredFillVideoCompositor.isOpaquePixelFormat(format)
      } == true
    )

    let sdrReferenceFrame = try await Self.extractFrame(at: 0.4, from: sdrPortraitURL)
    let sdrReferenceCenter = try #require(Self.centerRGB(of: sdrReferenceFrame))
    let sdrFullCenter = try #require(Self.centerRGB(of: sdrFullFrameImage))
    let sdrFullCorner = try #require(Self.sampleRGB(of: sdrFullFrameImage, x: 2, y: 2))
    #expect(Int(sdrFullCenter.g) > Int(sdrFullCenter.r) + 60)
    #expect(Int(sdrFullCenter.g) > Int(sdrFullCenter.b) + 40)
    #expect(abs(Int(sdrFullCenter.r) - Int(sdrReferenceCenter.r)) <= 12)
    #expect(abs(Int(sdrFullCenter.g) - Int(sdrReferenceCenter.g)) <= 12)
    #expect(abs(Int(sdrFullCenter.b) - Int(sdrReferenceCenter.b)) <= 12)
    #expect(abs(Int(sdrFullCorner.g) - Int(sdrFullCenter.g)) <= 10)

    let sdrLetterboxCenter = try #require(Self.centerRGB(of: sdrLetterboxImage))
    let sdrLetterboxTopBar = try #require(
      Self.sampleRGB(of: sdrLetterboxImage, x: sdrLetterboxImage.width / 2, y: 10)
    )
    #expect(sdrLetterboxCenter.r > 180 && sdrLetterboxCenter.g < 90)
    #expect(sdrLetterboxTopBar.r > 80 && Int(sdrLetterboxTopBar.r) < Int(sdrLetterboxCenter.r))

    let sdrExportURL = dir.appendingPathComponent("yuv_sdr_export.mov")
    _ = try await engine.mergeToFile(
      clips: sdrClips,
      configuration: blurredConfig,
      outputURL: sdrExportURL
    )
    let sdrExportFrame = try await Self.extractFrame(at: 1.8, from: sdrExportURL)
    let sdrExportCenter = try #require(Self.centerRGB(of: sdrExportFrame))
    let sdrExportTopBar = try #require(
      Self.sampleRGB(of: sdrExportFrame, x: sdrExportFrame.width / 2, y: 10)
    )
    #expect(sdrExportCenter.r > 180)
    #expect(sdrExportTopBar.r > 80 && Int(sdrExportTopBar.r) < Int(sdrExportCenter.r))

    // 2. 10-bit HDR HLG HEVC pipeline: write real 10-bit bi-planar (`x420`) Rec. 2020 HLG clips,
    //    verify AVFoundation delivers bi-planar YpCbCr source buffers directly to the compositor,
    //    and confirm both live composition frames and exported `.mov` preserve HDR HLG color.
    let hdrPortraitURL = try await Self.makeTenBitHDRHLGVideo(
      in: dir,
      filename: "yuv_hdr10_portrait_green.mov",
      size: CGSize(width: 96, height: 160),
      duration: 1.2,
      luma10Bit: 560,
      cb10Bit: 300,
      cr10Bit: 260
    )
    let hdrLandscapeURL = try await Self.makeTenBitHDRHLGVideo(
      in: dir,
      filename: "yuv_hdr10_landscape_blue.mov",
      size: CGSize(width: 160, height: 96),
      duration: 1.2,
      luma10Bit: 360,
      cb10Bit: 780,
      cr10Bit: 420
    )
    let hdrClips = [
      makeClipItem(from: hdrPortraitURL, duration: 1.2, size: CGSize(width: 96, height: 160)),
      makeClipItem(from: hdrLandscapeURL, duration: 1.2, size: CGSize(width: 160, height: 96)),
    ]
    let hdrConfig = MergeConfiguration(
      transitionStyle: .crossDissolve,
      blurredBackgroundFillEnabled: true
    )

    let hdrPreview = try await engine.makePreviewComposition(
      clips: hdrClips,
      configuration: hdrConfig
    )
    let hdrGenerator = AVAssetImageGenerator(asset: hdrPreview.composition)
    hdrGenerator.videoComposition = hdrPreview.videoComposition
    hdrGenerator.requestedTimeToleranceBefore = .zero
    hdrGenerator.requestedTimeToleranceAfter = .zero

    let hdrFullFrameImage = try await hdrGenerator.image(
      at: CMTime(seconds: 0.25, preferredTimescale: 600)
    ).image
    let hdrLetterboxImage = try await hdrGenerator.image(
      at: CMTime(seconds: 1.6, preferredTimescale: 600)
    ).image

    let hdrLiveCompositor = try #require(
      hdrGenerator.customVideoCompositor as? BlurredFillVideoCompositor
    )
    let hdrObservedFormats = hdrLiveCompositor.observedSourcePixelFormats
    #expect(hdrObservedFormats.isEmpty == false)
    #expect(
      hdrObservedFormats.allSatisfy { format in
        return BlurredFillVideoCompositor.isOpaquePixelFormat(format)
      } == true
    )
    let hasTenBitBiPlanar =
      hdrObservedFormats.contains(kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange)
      || hdrObservedFormats.contains(kCVPixelFormatType_420YpCbCr10BiPlanarFullRange)
    #expect(hasTenBitBiPlanar == true)

    let hdrFullCenter = try #require(Self.centerRGB(of: hdrFullFrameImage))
    #expect(Int(hdrFullCenter.g) > Int(hdrFullCenter.r) + 40)
    #expect(Int(hdrFullCenter.g) > Int(hdrFullCenter.b) + 40)

    let hdrBlueCenter = try #require(Self.centerRGB(of: hdrLetterboxImage))
    let hdrBlueTopBar = try #require(
      Self.sampleRGB(of: hdrLetterboxImage, x: hdrLetterboxImage.width / 2, y: 10)
    )
    #expect(Int(hdrBlueCenter.b) > Int(hdrBlueCenter.r) + 40)
    #expect(hdrBlueTopBar.b > 40 && Int(hdrBlueTopBar.b) < Int(hdrBlueCenter.b))

    let hdrExportURL = dir.appendingPathComponent("yuv_hdr10_export.mov")
    let hdrExportDuration = try await engine.mergeToFile(
      clips: hdrClips,
      configuration: hdrConfig,
      outputURL: hdrExportURL
    )
    #expect(abs(hdrExportDuration - 1.9) < 0.25)

    let hdrExportAsset = AVURLAsset(url: hdrExportURL)
    let hdrExportTrack = try #require(
      try await hdrExportAsset.loadTracks(withMediaType: .video).first
    )
    let hdrExportFormats = try await hdrExportTrack.load(.formatDescriptions)
    #expect(VideoColorProfile.detect(from: hdrExportFormats) == .hdrHLG)
  }

  @Test("loadClips warms baseTrackMetadataCache during initial staging for first-pass previews and direct mergeAndSave while skipping trackless files cleanly and evicting on cleanup")
  func loadClipsWarmsBaseTrackMetadataCacheForFirstPreviewAndDirectMergeAndSave() async throws {
    let dir = try makeTempDirectory()
    defer {
      VideoMergeEngine.evictCachedMediaAnalysis(for: dir)
      try? FileManager.default.removeItem(at: dir)
    }

    let videoAURL = try await TestVideoFixtureFactory.makeVideo(
      in: dir,
      filename: "warm_a.mov",
      size: CGSize(width: 160, height: 90),
      duration: 2.0,
      color: .red,
      includeAudio: true
    )
    let videoBURL = try await TestVideoFixtureFactory.makeVideo(
      in: dir,
      filename: "warm_b.mov",
      size: CGSize(width: 160, height: 90),
      duration: 2.0,
      color: .blue,
      includeAudio: true
    )
    let photoURL = dir.appendingPathComponent("warm_photo.png")
    let colorSpace = CGColorSpaceCreateDeviceRGB()
    let cgContext = try #require(
      CGContext(
        data: nil,
        width: 160,
        height: 160,
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: colorSpace,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
      )
    )
    cgContext.setFillColor(red: 0.2, green: 0.8, blue: 0.3, alpha: 1.0)
    cgContext.fill(CGRect(x: 0, y: 0, width: 160, height: 160))
    let photoCGImage = try #require(cgContext.makeImage())
    let photoDestination = try #require(
      CGImageDestinationCreateWithURL(
        photoURL as CFURL,
        UTType.png.identifier as CFString,
        1,
        nil
      )
    )
    CGImageDestinationAddImage(photoDestination, photoCGImage, nil)
    #expect(CGImageDestinationFinalize(photoDestination) == true)

    // Valid QuickTime `.mov` container with an audio track and zero video tracks: loadSingleClip
    // must skip it uncounted without inserting a bad entry into baseTrackMetadataCache.
    let tracklessMovieURL = try await Self.makeAudioOnlyQuickTimeMovie(
      in: dir,
      filename: "trackless_audio.mov"
    )

    let photoProvider = NSItemProvider()
    photoProvider.suggestedName = "warm_photo"
    photoProvider.registerFileRepresentation(
      forTypeIdentifier: UTType.png.identifier,
      fileOptions: [],
      visibility: .all
    ) { completion in
      completion(photoURL, false, nil)
      return nil
    }

    let photoLibrary = MockPhotoLibraryController(
      initialStatus: .authorized,
      promptResult: .authorized,
      resolver: { clips in
        return clips
      }
    )
    let engine = VideoMergeEngine(photoLibrary: photoLibrary)

    // 1. Initial staging warms baseTrackMetadataCache for both videos and the static photo carrier
    //    (hitCount == 0), skips the trackless file cleanly, and hits on the very first preview!
    let previewClips = try await engine.loadClips(
      from: [
        makeMovieItemProvider(url: videoAURL, suggestedName: "warm_a"),
        makeMovieItemProvider(url: tracklessMovieURL, suggestedName: "trackless_audio"),
        photoProvider,
      ]
    )
    #expect(previewClips.count == 2)
    let previewSessionDir = previewClips[0].fileURL.deletingLastPathComponent()
    defer {
      engine.cleanupTemporaryFiles(for: previewClips)
    }

    let afterStagingPreviewStats = VideoMergeEngine.baseTrackCacheStats(for: previewSessionDir)
    #expect(afterStagingPreviewStats.entryCount == 2)
    #expect(afterStagingPreviewStats.hitCount == 0)

    let firstPreview = try await engine.makePreviewComposition(
      clips: previewClips,
      configuration: MergeConfiguration()
    )
    #expect(abs(firstPreview.outputDuration - 6.0) < 0.25)
    let afterFirstPreviewStats = VideoMergeEngine.baseTrackCacheStats(for: previewSessionDir)
    #expect(afterFirstPreviewStats.entryCount == 2)
    #expect(afterFirstPreviewStats.hitCount == 2)

    engine.cleanupTemporaryFiles(for: previewClips)
    #expect(VideoMergeEngine.baseTrackCacheStats(for: previewSessionDir).entryCount == 0)

    // 2. Direct mergeAndSave (without opening Preview first) hits the staged cache entries on its
    //    very first pass and evicts deterministically on cleanupTemporaryFiles.
    let directClips = try await engine.loadClips(
      from: [
        makeMovieItemProvider(url: videoAURL, suggestedName: "warm_a"),
        makeMovieItemProvider(url: videoBURL, suggestedName: "warm_b"),
      ]
    )
    #expect(directClips.count == 2)
    let directSessionDir = directClips[0].fileURL.deletingLastPathComponent()
    defer {
      engine.cleanupTemporaryFiles(for: directClips)
    }

    let afterStagingDirectStats = VideoMergeEngine.baseTrackCacheStats(for: directSessionDir)
    #expect(afterStagingDirectStats.entryCount == 2)
    #expect(afterStagingDirectStats.hitCount == 0)

    let mergeResult = try await engine.mergeAndSave(
      clips: directClips,
      configuration: MergeConfiguration(blurredBackgroundFillEnabled: true)
    )
    #expect(abs(mergeResult.outputDuration - 4.0) < 0.25)
    let afterDirectMergeStats = VideoMergeEngine.baseTrackCacheStats(for: directSessionDir)
    #expect(afterDirectMergeStats.entryCount == 2)
    #expect(afterDirectMergeStats.hitCount == 2)

    engine.cleanupTemporaryFiles(for: directClips)
    #expect(VideoMergeEngine.baseTrackCacheStats(for: directSessionDir).entryCount == 0)
  }

  private static func makeSolidBGRABuffer(
    width: Int,
    height: Int,
    red: UInt8,
    green: UInt8,
    blue: UInt8,
    alpha: UInt8 = 255
  ) throws -> CVPixelBuffer {
    var pixelBuffer: CVPixelBuffer?
    let attrs: [String: Any] = [
      kCVPixelBufferIOSurfacePropertiesKey as String: [:] as [String: Any],
    ]
    let status = CVPixelBufferCreate(
      kCFAllocatorDefault,
      width,
      height,
      kCVPixelFormatType_32BGRA,
      attrs as CFDictionary,
      &pixelBuffer
    )
    let resolvedBuffer: CVPixelBuffer?
    if status == kCVReturnSuccess {
      resolvedBuffer = pixelBuffer
    } else {
      resolvedBuffer = nil
    }

    let buffer = try #require(resolvedBuffer)
    CVPixelBufferLockBaseAddress(buffer, [])
    defer {
      CVPixelBufferUnlockBaseAddress(buffer, [])
    }

    let base = try #require(CVPixelBufferGetBaseAddress(buffer))
    let bytesPerRow = CVPixelBufferGetBytesPerRow(buffer)
    for y in 0..<height {
      let row = base.advanced(by: y * bytesPerRow).assumingMemoryBound(to: UInt8.self)
      for x in 0..<width {
        row[x * 4] = blue
        row[(x * 4) + 1] = green
        row[(x * 4) + 2] = red
        row[(x * 4) + 3] = alpha
      }
    }

    return buffer
  }

  private static func makeSolidRGBAHalfBuffer(
    width: Int,
    height: Int,
    red: Float16,
    green: Float16,
    blue: Float16,
    alpha: Float16
  ) throws -> CVPixelBuffer {
    var pixelBuffer: CVPixelBuffer?
    let attrs: [String: Any] = [
      kCVPixelBufferIOSurfacePropertiesKey as String: [:] as [String: Any],
    ]
    let status = CVPixelBufferCreate(
      kCFAllocatorDefault,
      width,
      height,
      kCVPixelFormatType_64RGBAHalf,
      attrs as CFDictionary,
      &pixelBuffer
    )
    let resolvedBuffer: CVPixelBuffer?
    if status == kCVReturnSuccess {
      resolvedBuffer = pixelBuffer
    } else {
      resolvedBuffer = nil
    }

    let buffer = try #require(resolvedBuffer)
    CVPixelBufferLockBaseAddress(buffer, [])
    defer {
      CVPixelBufferUnlockBaseAddress(buffer, [])
    }

    let base = try #require(CVPixelBufferGetBaseAddress(buffer))
    let bytesPerRow = CVPixelBufferGetBytesPerRow(buffer)
    for y in 0..<height {
      let row = base.advanced(by: y * bytesPerRow).assumingMemoryBound(to: Float16.self)
      for x in 0..<width {
        row[x * 4] = red
        row[(x * 4) + 1] = green
        row[(x * 4) + 2] = blue
        row[(x * 4) + 3] = alpha
      }
    }

    return buffer
  }

  private static func makeSolidNV12FullRangeBuffer(
    width: Int,
    height: Int,
    lumaY: UInt8,
    cb: UInt8,
    cr: UInt8,
    pixelFormat: OSType = kCVPixelFormatType_420YpCbCr8BiPlanarFullRange
  ) throws -> CVPixelBuffer {
    var pixelBuffer: CVPixelBuffer?
    let attrs: [String: Any] = [
      kCVPixelBufferIOSurfacePropertiesKey as String: [:] as [String: Any],
    ]
    let status = CVPixelBufferCreate(
      kCFAllocatorDefault,
      width,
      height,
      pixelFormat,
      attrs as CFDictionary,
      &pixelBuffer
    )
    let resolvedBuffer: CVPixelBuffer?
    if status == kCVReturnSuccess {
      resolvedBuffer = pixelBuffer
    } else {
      resolvedBuffer = nil
    }

    let buffer = try #require(resolvedBuffer)
    CVPixelBufferLockBaseAddress(buffer, [])
    defer {
      CVPixelBufferUnlockBaseAddress(buffer, [])
    }

    let yBase = try #require(CVPixelBufferGetBaseAddressOfPlane(buffer, 0))
    let yStride = CVPixelBufferGetBytesPerRowOfPlane(buffer, 0)
    memset(yBase, Int32(lumaY), yStride * height)

    let uvBase = try #require(CVPixelBufferGetBaseAddressOfPlane(buffer, 1))
    let uvStride = CVPixelBufferGetBytesPerRowOfPlane(buffer, 1)
    let uvHeight = CVPixelBufferGetHeightOfPlane(buffer, 1)
    for y in 0..<uvHeight {
      let row = uvBase.advanced(by: y * uvStride).assumingMemoryBound(to: UInt8.self)
      for x in 0..<(width / 2) {
        row[x * 2] = cb
        row[(x * 2) + 1] = cr
      }
    }

    return buffer
  }

  private static func makeSolidP010VideoRangeBuffer(
    width: Int,
    height: Int,
    luma10Bit: UInt16,
    cb10Bit: UInt16,
    cr10Bit: UInt16
  ) throws -> CVPixelBuffer {
    var pixelBuffer: CVPixelBuffer?
    let attrs: [String: Any] = [
      kCVPixelBufferIOSurfacePropertiesKey as String: [:] as [String: Any],
    ]
    let status = CVPixelBufferCreate(
      kCFAllocatorDefault,
      width,
      height,
      kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange,
      attrs as CFDictionary,
      &pixelBuffer
    )
    let resolvedBuffer: CVPixelBuffer?
    if status == kCVReturnSuccess {
      resolvedBuffer = pixelBuffer
    } else {
      resolvedBuffer = nil
    }

    let buffer = try #require(resolvedBuffer)
    CVPixelBufferLockBaseAddress(buffer, [])
    defer {
      CVPixelBufferUnlockBaseAddress(buffer, [])
    }

    let yWord = luma10Bit << 6
    let cbWord = cb10Bit << 6
    let crWord = cr10Bit << 6

    let yBase = try #require(CVPixelBufferGetBaseAddressOfPlane(buffer, 0))
    let yStride = CVPixelBufferGetBytesPerRowOfPlane(buffer, 0)
    for y in 0..<height {
      let row = yBase.advanced(by: y * yStride).assumingMemoryBound(to: UInt16.self)
      for x in 0..<width {
        row[x] = yWord
      }
    }

    let uvBase = try #require(CVPixelBufferGetBaseAddressOfPlane(buffer, 1))
    let uvStride = CVPixelBufferGetBytesPerRowOfPlane(buffer, 1)
    let uvHeight = CVPixelBufferGetHeightOfPlane(buffer, 1)
    for y in 0..<uvHeight {
      let row = uvBase.advanced(by: y * uvStride).assumingMemoryBound(to: UInt16.self)
      for x in 0..<(width / 2) {
        row[x * 2] = cbWord
        row[(x * 2) + 1] = crWord
      }
    }

    return buffer
  }

  private static func makeTenBitHDRHLGVideo(
    in directory: URL,
    filename: String,
    size: CGSize,
    duration: TimeInterval,
    luma10Bit: UInt16,
    cb10Bit: UInt16,
    cr10Bit: UInt16
  ) async throws -> URL {
    let outputURL = directory.appendingPathComponent(filename)
    try? FileManager.default.removeItem(at: outputURL)

    let width = Int(size.width)
    let height = Int(size.height)
    let fps: Int32 = 15
    let totalFrames = max(2, Int((duration * Double(fps)).rounded()))

    let writer = try AVAssetWriter(outputURL: outputURL, fileType: .mov)
    let videoSettings: [String: Any] = [
      AVVideoCodecKey: AVVideoCodecType.hevc,
      AVVideoWidthKey: width,
      AVVideoHeightKey: height,
      AVVideoColorPropertiesKey: [
        AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_2020,
        AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_2100_HLG,
        AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_2020,
      ],
      AVVideoCompressionPropertiesKey: [
        AVVideoProfileLevelKey: "HEVC_Main10_AutoLevel",
        AVVideoAllowFrameReorderingKey: false,
      ],
    ]
    let videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
    videoInput.expectsMediaDataInRealTime = false
    let adaptor = AVAssetWriterInputPixelBufferAdaptor(
      assetWriterInput: videoInput,
      sourcePixelBufferAttributes: [
        kCVPixelBufferPixelFormatTypeKey as String: Int(
          kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange
        ),
        kCVPixelBufferWidthKey as String: width,
        kCVPixelBufferHeightKey as String: height,
        kCVPixelBufferIOSurfacePropertiesKey as String: [:] as [String: Any],
      ]
    )
    writer.add(videoInput)

    #expect(writer.startWriting() == true)
    writer.startSession(atSourceTime: .zero)

    var rawBuffer: CVPixelBuffer?
    let createStatus = CVPixelBufferCreate(
      kCFAllocatorDefault,
      width,
      height,
      kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange,
      [
        kCVPixelBufferIOSurfacePropertiesKey as String: [:] as [String: Any],
      ] as CFDictionary,
      &rawBuffer
    )
    let resolvedBuffer: CVPixelBuffer?
    if createStatus == kCVReturnSuccess {
      resolvedBuffer = rawBuffer
    } else {
      resolvedBuffer = nil
    }

    let pixelBuffer = try #require(resolvedBuffer)
    CVBufferSetAttachment(
      pixelBuffer,
      kCVImageBufferColorPrimariesKey,
      kCVImageBufferColorPrimaries_ITU_R_2020,
      .shouldPropagate
    )
    CVBufferSetAttachment(
      pixelBuffer,
      kCVImageBufferTransferFunctionKey,
      kCVImageBufferTransferFunction_ITU_R_2100_HLG,
      .shouldPropagate
    )
    CVBufferSetAttachment(
      pixelBuffer,
      kCVImageBufferYCbCrMatrixKey,
      kCVImageBufferYCbCrMatrix_ITU_R_2020,
      .shouldPropagate
    )

    CVPixelBufferLockBaseAddress(pixelBuffer, [])
    let yBase = try #require(CVPixelBufferGetBaseAddressOfPlane(pixelBuffer, 0))
    let yBytesPerRow = CVPixelBufferGetBytesPerRowOfPlane(pixelBuffer, 0)
    // `x420` stores 10-bit values in the most-significant 10 bits of each little-endian UInt16.
    let shiftedY = (luma10Bit & 0x03FF) << 6
    let shiftedCb = (cb10Bit & 0x03FF) << 6
    let shiftedCr = (cr10Bit & 0x03FF) << 6
    for y in 0..<height {
      let row = yBase.advanced(by: y * yBytesPerRow).assumingMemoryBound(to: UInt16.self)
      for x in 0..<width {
        row[x] = shiftedY
      }
    }

    let uvBase = try #require(CVPixelBufferGetBaseAddressOfPlane(pixelBuffer, 1))
    let uvBytesPerRow = CVPixelBufferGetBytesPerRowOfPlane(pixelBuffer, 1)
    let uvHeight = CVPixelBufferGetHeightOfPlane(pixelBuffer, 1)
    for y in 0..<uvHeight {
      let row = uvBase.advanced(by: y * uvBytesPerRow).assumingMemoryBound(to: UInt16.self)
      for x in 0..<(width / 2) {
        row[x * 2] = shiftedCb
        row[(x * 2) + 1] = shiftedCr
      }
    }

    CVPixelBufferUnlockBaseAddress(pixelBuffer, [])

    for frameIndex in 0..<totalFrames {
      while !videoInput.isReadyForMoreMediaData {
        try await Task.sleep(for: .milliseconds(5))
      }

      let pts = CMTime(value: Int64(frameIndex), timescale: fps)
      _ = adaptor.append(pixelBuffer, withPresentationTime: pts)
    }

    videoInput.markAsFinished()
    await withCheckedContinuation { continuation in
      writer.finishWriting {
        continuation.resume()
      }
    }

    if writer.status != .completed {
      throw writer.error ?? VideoMergeError.exportFailed("10-bit HDR HLG fixture failed")
    }

    return outputURL
  }

  private static func makeAudioOnlyQuickTimeMovie(
    in directory: URL,
    filename: String
  ) async throws -> URL {
    let outputURL = directory.appendingPathComponent(filename)
    try? FileManager.default.removeItem(at: outputURL)

    let sampleRate = 16_000
    let sampleCount = 8_000
    let writer = try AVAssetWriter(outputURL: outputURL, fileType: .mov)
    let audioInput = AVAssetWriterInput(
      mediaType: .audio,
      outputSettings: [
        AVFormatIDKey: kAudioFormatLinearPCM,
        AVSampleRateKey: sampleRate,
        AVNumberOfChannelsKey: 1,
        AVLinearPCMBitDepthKey: 16,
        AVLinearPCMIsFloatKey: false,
        AVLinearPCMIsNonInterleaved: false,
        AVLinearPCMIsBigEndianKey: false,
      ]
    )
    audioInput.expectsMediaDataInRealTime = false
    writer.add(audioInput)

    #expect(writer.startWriting() == true)
    writer.startSession(atSourceTime: .zero)

    let formatDescription = try TestVideoFixtureFactory.makePCMFormatDescription(
      sampleRate: Double(sampleRate)
    )
    var samples = [Int16](repeating: 0, count: sampleCount)
    let dataSize = samples.count * MemoryLayout<Int16>.size
    var blockBuffer: CMBlockBuffer?
    let blockStatus = CMBlockBufferCreateWithMemoryBlock(
      allocator: kCFAllocatorDefault,
      memoryBlock: nil,
      blockLength: dataSize,
      blockAllocator: kCFAllocatorDefault,
      customBlockSource: nil,
      offsetToData: 0,
      dataLength: dataSize,
      flags: 0,
      blockBufferOut: &blockBuffer
    )
    #expect(blockStatus == kCMBlockBufferNoErr)
    let resolvedBlock = try #require(blockBuffer)
    _ = samples.withUnsafeMutableBytes { rawBytes -> OSStatus in
      guard let base = rawBytes.baseAddress else {
        return kCMBlockBufferBadOffsetParameterErr
      }

      return CMBlockBufferReplaceDataBytes(
        with: base,
        blockBuffer: resolvedBlock,
        offsetIntoDestination: 0,
        dataLength: dataSize
      )
    }

    var sampleBuffer: CMSampleBuffer?
    let sampleStatus = CMAudioSampleBufferCreateReadyWithPacketDescriptions(
      allocator: kCFAllocatorDefault,
      dataBuffer: resolvedBlock,
      formatDescription: formatDescription,
      sampleCount: sampleCount,
      presentationTimeStamp: .zero,
      packetDescriptions: nil,
      sampleBufferOut: &sampleBuffer
    )
    #expect(sampleStatus == noErr)
    let resolvedSampleBuffer = try #require(sampleBuffer)

    while !audioInput.isReadyForMoreMediaData {
      try await Task.sleep(for: .milliseconds(5))
    }

    _ = audioInput.append(resolvedSampleBuffer)
    audioInput.markAsFinished()
    await withCheckedContinuation { continuation in
      writer.finishWriting {
        continuation.resume()
      }
    }

    if writer.status != .completed {
      throw writer.error ?? VideoMergeError.exportFailed("Audio-only QuickTime fixture failed")
    }

    return outputURL
  }

  private static func containsSourceOverCompositeNode(_ image: CIImage) -> Bool {
    let graphDescription = image.debugDescription
    if graphDescription.localizedCaseInsensitiveContains("_srcOver")
      || graphDescription.localizedCaseInsensitiveContains("sourceOver")
      || graphDescription.localizedCaseInsensitiveContains("CISourceOverCompositing")
    {
      return true
    } else {
      return false
    }
  }

  private static func rasterizeAndSampleRGBA(
    _ image: CIImage,
    bounds: CGRect,
    x: Int,
    y: Int
  ) throws -> (r: UInt8, g: UInt8, b: UInt8, a: UInt8) {
    let width = max(1, Int(bounds.width.rounded()))
    let height = max(1, Int(bounds.height.rounded()))
    let bytesPerRow = width * 4
    var pixels = [UInt8](repeating: 0, count: bytesPerRow * height)
    BlurredFillVideoCompositor.sharedCIContext.render(
      image,
      toBitmap: &pixels,
      rowBytes: bytesPerRow,
      bounds: bounds,
      format: .RGBA8,
      colorSpace: BlurredFillVideoCompositor.outputColorSpace(for: .sdrBT709)
    )
    let clampedX = max(0, min(width - 1, x))
    let clampedY = max(0, min(height - 1, y))
    let offset = (clampedY * bytesPerRow) + (clampedX * 4)
    return (
      r: pixels[offset],
      g: pixels[offset + 1],
      b: pixels[offset + 2],
      a: pixels[offset + 3]
    )
  }

  private static func rasterizeAndSampleRGB(
    _ image: CIImage,
    bounds: CGRect,
    x: Int,
    y: Int
  ) throws -> (r: UInt8, g: UInt8, b: UInt8) {
    let cgImage = try #require(
      BlurredFillVideoCompositor.sharedCIContext.createCGImage(
        image,
        from: bounds,
        format: .RGBA8,
        colorSpace: BlurredFillVideoCompositor.outputColorSpace(for: .sdrBT709)
      )
    )
    return try #require(sampleRGB(of: cgImage, x: x, y: y))
  }

  private static func maxLuminance(in image: CGImage, rect: CGRect) -> UInt8 {
    let minX = max(0, Int(rect.minX.rounded(.down)))
    let maxX = min(image.width, Int(rect.maxX.rounded(.up)))
    let minY = max(0, Int(rect.minY.rounded(.down)))
    let maxY = min(image.height, Int(rect.maxY.rounded(.up)))
    var highest: UInt8 = 0
    for y in stride(from: minY, to: maxY, by: 2) {
      for x in stride(from: minX, to: maxX, by: 2) {
        if let rgb = sampleRGB(of: image, x: x, y: y) {
          let luma = UInt8(
            min(255, Int((0.299 * Double(rgb.r)) + (0.587 * Double(rgb.g)) + (0.114 * Double(rgb.b))))
          )
          if luma > highest {
            highest = luma
          }
        }
      }
    }

    return highest
  }
}

private nonisolated final class MockLocationPlaceResolver: LocationPlaceResolving,
  @unchecked Sendable
{
  private let placeName: String?
  private let countBox = LockedValue<Int>(0)

  init(placeName: String?) {
    self.placeName = placeName
  }

  var callCount: Int {
    return countBox.value
  }

  func resolvePlaceName(for location: CLLocation) async -> String? {
    countBox.withLock { count in
      count += 1
    }
    return placeName
  }
}

// MARK: - Deterministic Mock Photo Library Controller

private nonisolated final class MockPhotoLibraryController: PhotoLibraryControlling,
  @unchecked Sendable
{
  private let lock = NSLock()
  private var currentStatus: PHAuthorizationStatus
  private let promptResult: PHAuthorizationStatus
  private let resolver: @Sendable ([ClipItem]) -> [ClipItem]
  private let deleteHandler: (@Sendable ([String]) -> SourceCleanupExecutionResult)?
  private let sloMoSegmentsByIdentifier: [String: [TimeScaledSegment]]
  private let sloMoLoader: (@Sendable (String) async -> [TimeScaledSegment]?)?
  private let saveCopyDestination: URL?
  private var recordedResolveCalls = 0
  private var savedFileURL: URL?
  private var savedDate: Date?
  private var savedLoc: CLLocation?

  init(
    initialStatus: PHAuthorizationStatus,
    promptResult: PHAuthorizationStatus,
    resolver: @escaping @Sendable ([ClipItem]) -> [ClipItem],
    deleteHandler: (@Sendable ([String]) -> SourceCleanupExecutionResult)? = nil,
    sloMoSegmentsByIdentifier: [String: [TimeScaledSegment]] = [:],
    sloMoLoader: (@Sendable (String) async -> [TimeScaledSegment]?)? = nil,
    saveCopyDestination: URL? = nil
  ) {
    self.currentStatus = initialStatus
    self.promptResult = promptResult
    self.resolver = resolver
    self.deleteHandler = deleteHandler
    self.sloMoSegmentsByIdentifier = sloMoSegmentsByIdentifier
    self.sloMoLoader = sloMoLoader
    self.saveCopyDestination = saveCopyDestination
  }

  var resolveCallCount: Int {
    lock.withLock { recordedResolveCalls }
  }

  var lastSavedFileURL: URL? {
    lock.withLock { savedFileURL }
  }

  var lastSavedCreationDate: Date? {
    lock.withLock { savedDate }
  }

  var lastSavedLocation: CLLocation? {
    lock.withLock { savedLoc }
  }

  func authorizationStatus() -> PHAuthorizationStatus {
    lock.withLock { currentStatus }
  }

  func requestWriteAuthorization() async -> PHAuthorizationStatus {
    lock.withLock {
      currentStatus = promptResult
      return currentStatus
    }
  }

  func resolvePhotoAssets(
    for clips: [ClipItem],
    defaultResolver: ([ClipItem]) -> [ClipItem]
  ) -> [ClipItem] {
    lock.withLock {
      recordedResolveCalls += 1
    }
    return resolver(clips)
  }

  func saveVideo(
    fileURL: URL,
    creationDate: Date?,
    location: CLLocation?
  ) async throws -> String? {
    if let saveCopyDestination {
      try? FileManager.default.removeItem(at: saveCopyDestination)
      try FileManager.default.copyItem(at: fileURL, to: saveCopyDestination)
    }

    lock.withLock {
      savedFileURL = fileURL
      savedDate = creationDate
      savedLoc = location
    }
    return "SAVED-ASSET-ID"
  }

  func deleteSourceAssets(
    localIdentifiers: [String]
  ) async throws -> SourceCleanupExecutionResult {
    if let deleteHandler {
      return deleteHandler(localIdentifiers)
    }

    return .skippedNoDeletableAssets
  }

  func loadSloMoSegments(
    forAssetLocalIdentifier localIdentifier: String
  ) async -> [TimeScaledSegment]? {
    if let sloMoLoader {
      return await sloMoLoader(localIdentifier)
    }

    return sloMoSegmentsByIdentifier[localIdentifier]
  }
}

private nonisolated final class MockLivePhotoVideoExtractor: LivePhotoVideoExtracting {
  let pairedVideoSourceURL: URL

  init(pairedVideoSourceURL: URL) {
    self.pairedVideoSourceURL = pairedVideoSourceURL
  }

  func isLivePhotoProvider(_ provider: NSItemProvider) -> Bool {
    return provider.hasItemConformingToTypeIdentifier(UTType.livePhoto.identifier)
  }

  func extractPairedVideo(
    from provider: NSItemProvider,
    assetLocalIdentifier: String?,
    allowPhotoLibraryFallback: Bool,
    index: Int,
    destinationDirectory: URL
  ) async throws -> (copiedURL: URL, originalFilename: String) {
    let filename = pairedVideoSourceURL.lastPathComponent
    let destURL = destinationDirectory.appendingPathComponent(
      String(format: "%02d_%@", index, filename)
    )
    try FileManager.default.copyItem(at: pairedVideoSourceURL, to: destURL)
    return (copiedURL: destURL, originalFilename: filename)
  }
}

// MARK: - Deterministic Mock Exporter

private nonisolated final class MockVideoAssetExporter: VideoAssetExporting, @unchecked Sendable {
  struct RecordedAttempt: Sendable {
    let presetName: String
    let hasVideoComposition: Bool
    let hasAudioMix: Bool
    let hasTimeRange: Bool
  }

  enum Outcome: Sendable {
    case success
    case failure(any Error)
  }

  private let lock = NSLock()
  private var remainingResults: [Outcome]
  private var attempts: [RecordedAttempt] = []

  init(results: [Outcome]) {
    self.remainingResults = results
  }

  var recordedAttempts: [RecordedAttempt] {
    lock.lock()
    defer { lock.unlock() }
    return attempts
  }

  func export(
    composition: AVComposition,
    presetName: String,
    videoComposition: AVVideoComposition?,
    audioMix: AVAudioMix?,
    timeRange: CMTimeRange?,
    outputURL: URL,
    fileType: AVFileType,
    onProgress: @escaping @Sendable (Double) -> Void
  ) async throws {
    let outcome: Outcome = lock.withLock {
      attempts.append(
        RecordedAttempt(
          presetName: presetName,
          hasVideoComposition: videoComposition != nil,
          hasAudioMix: audioMix != nil,
          hasTimeRange: timeRange != nil
        )
      )
      if remainingResults.isEmpty {
        return .success
      } else {
        return remainingResults.removeFirst()
      }
    }

    onProgress(0.5)

    switch outcome {
    case .success:
      onProgress(1.0)
    case .failure(let error):
      throw error
    }
  }
}

@objcMembers
private nonisolated final class SimulatedFallbackAssetRecord: NSObject {
  let mediaType: Int
  let mediaSubtype: UInt
  let duration: Double
  let creationDate: Date
  let candidate: VideoMergeEngine.PhotoAssetCandidate

  init(
    mediaType: Int,
    mediaSubtype: UInt,
    duration: Double,
    creationDate: Date,
    candidate: VideoMergeEngine.PhotoAssetCandidate
  ) {
    self.mediaType = mediaType
    self.mediaSubtype = mediaSubtype
    self.duration = duration
    self.creationDate = creationDate
    self.candidate = candidate
    super.init()
  }
}

private nonisolated final class CancellableMockLivePhotoItemProvider: NSItemProvider,
  @unchecked Sendable
{
  typealias CompletionHandler = @Sendable ((any NSItemProviderReading)?, (any Error)?) -> Void

  private let loadHandler: @Sendable (@escaping CompletionHandler) -> Progress

  init(loadHandler: @escaping @Sendable (@escaping CompletionHandler) -> Progress) {
    self.loadHandler = loadHandler
    super.init()
  }

  override func canLoadObject(ofClass aClass: any NSItemProviderReading.Type) -> Bool {
    return aClass == PHLivePhoto.self
  }

  override func loadObject(
    ofClass aClass: any NSItemProviderReading.Type,
    completionHandler: @escaping CompletionHandler
  ) -> Progress {
    return loadHandler(completionHandler)
  }
}
