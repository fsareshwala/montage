import AVFoundation
import CoreGraphics
import CoreMedia
import Foundation
import Testing

@testable import Montage

@Suite("BackgroundMusicBed")
struct BackgroundMusicTests {

  @Test("Built-in moods synthesize valid loopable 16s PCM16 WAV files and reuse cache")
  func builtInMoodsSynthesizeValidLoopableWaveFilesAndReuseCache() async throws {
    let cacheDir = FileManager.default.temporaryDirectory
      .appendingPathComponent("montage-music-cache-test-\(UUID().uuidString)", isDirectory: true)
    defer {
      try? FileManager.default.removeItem(at: cacheDir)
    }

    let library = BackgroundMusicLibrary(cacheDirectoryURL: cacheDir)

    for mood in BuiltInMusicMood.allCases {
      expectValidUserFacingCopy(mood.displayName)

      let url = try library.audioFileURL(for: mood)
      #expect(FileManager.default.fileExists(atPath: url.path))

      let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
      let firstModDate = attributes[.modificationDate] as? Date
      let firstSize = (attributes[.size] as? NSNumber)?.int64Value ?? 0
      #expect(firstSize > 500_000)

      // Repeat call hits cache without rewriting the file.
      let cachedURL = try library.audioFileURL(for: mood)
      #expect(cachedURL == url)
      let cachedAttributes = try FileManager.default.attributesOfItem(atPath: cachedURL.path)
      #expect((cachedAttributes[.modificationDate] as? Date) == firstModDate)

      let asset = AVURLAsset(url: url)
      let audioTracks = try await asset.loadTracks(withMediaType: .audio)
      let duration = try await asset.load(.duration)
      #expect(!audioTracks.isEmpty)
      #expect(abs(duration.seconds - BackgroundMusicLibrary.loopDurationSeconds) <= 0.05)

      let samples = try Self.readMonoFloatSamples(from: asset, audioTrack: audioTracks[0])
      #expect(samples.count > 100_000)
      let rms = Self.rmsLevel(of: samples)
      #expect(rms > 0.02)

      // Crossfaded loop edge stays smooth between the final sample and opening sample.
      if let first = samples.first, let last = samples.last {
        #expect(abs(first - last) < 0.25)
      }
    }
  }

  @Test("PCM16 WAV encoder and in-place loop synthesis produce bit-for-bit identical RIFF headers and sample bytes")
  func wavePCM16EncodingMatchesReferenceHeaderAndSamplesBitForBit() throws {
    let edgeSamples: [Float] = [-1.5, -1.0, -0.5, -0.1234567, 0.0, 0.1234567, 0.5, 1.0, 1.5]
    let encodedEdge = BackgroundMusicLibrary.encodeWavePCM16(
      samples: edgeSamples,
      sampleRate: 32_000
    )
    let referenceEdge = Self.referenceEncodeWavePCM16(samples: edgeSamples, sampleRate: 32_000)
    #expect(encodedEdge.count == 44 + (edgeSamples.count * 2))
    #expect(encodedEdge == referenceEdge)

    for mood in BuiltInMusicMood.allCases {
      let samples = BackgroundMusicLibrary.synthesizeLoop(for: mood)
      #expect(samples.count == 512_000)

      let directWaveData = BackgroundMusicLibrary.synthesizeWavePCM16Data(for: mood)
      let twoStepWaveData = BackgroundMusicLibrary.encodeWavePCM16(
        samples: samples,
        sampleRate: BackgroundMusicLibrary.sampleRate
      )
      let referenceWaveData = Self.referenceEncodeWavePCM16(
        samples: samples,
        sampleRate: BackgroundMusicLibrary.sampleRate
      )
      #expect(directWaveData.count == 44 + (512_000 * 2))
      #expect(directWaveData == twoStepWaveData)
      #expect(directWaveData == referenceWaveData)
    }
  }

  private static func referenceEncodeWavePCM16(samples: [Float], sampleRate: Int) -> Data {
    let numChannels: UInt16 = 1
    let bitsPerSample: UInt16 = 16
    let blockAlign = numChannels * (bitsPerSample / 8)
    let byteRate = UInt32(sampleRate) * UInt32(blockAlign)
    let dataSize = UInt32(samples.count * Int(blockAlign))
    let chunkSize = UInt32(36) + dataSize

    var data = Data(capacity: 44 + Int(dataSize))
    data.append(contentsOf: "RIFF".utf8)
    referenceAppendLittleEndian(chunkSize, to: &data)
    data.append(contentsOf: "WAVE".utf8)
    data.append(contentsOf: "fmt ".utf8)
    referenceAppendLittleEndian(UInt32(16), to: &data)
    referenceAppendLittleEndian(UInt16(1), to: &data)
    referenceAppendLittleEndian(numChannels, to: &data)
    referenceAppendLittleEndian(UInt32(sampleRate), to: &data)
    referenceAppendLittleEndian(byteRate, to: &data)
    referenceAppendLittleEndian(blockAlign, to: &data)
    referenceAppendLittleEndian(bitsPerSample, to: &data)
    data.append(contentsOf: "data".utf8)
    referenceAppendLittleEndian(dataSize, to: &data)

    for sample in samples {
      let clamped = max(-1.0, min(1.0, sample))
      let pcm = Int16((clamped * 32767.0).rounded())
      referenceAppendLittleEndian(UInt16(bitPattern: pcm), to: &data)
    }

    return data
  }

  private static func referenceAppendLittleEndian<T: FixedWidthInteger>(
    _ value: T,
    to data: inout Data
  ) {
    var little = value.littleEndian
    withUnsafeBytes(of: &little) { pointer in
      data.append(contentsOf: pointer)
    }
  }

  @Test("Ducking planner pre-rolls, bridges short gaps, fades out, and produces non-overlapping ramps")
  func duckingPlannerPreRollsBridgesShortGapsAndBuildsNonOverlappingRamps() {
    // 1. Silent/photo-only montage uses higher bed volume + fade-in + 1.5s fade-out.
    let silentPlan = BackgroundMusicDuckingPlanner.buildVolumeRamps(
      totalDuration: 8.0,
      rawVocalActiveBins: [],
      hasForegroundAudioTracks: false
    )
    #expect(silentPlan.initialVolume == 0.0)
    #expect(!silentPlan.ramps.isEmpty)
    if let first = silentPlan.ramps.first, let last = silentPlan.ramps.last {
      #expect(first.startVolume == 0.0)
      #expect(abs(first.endVolume - BackgroundMusicDuckingPlanner.unduckedVolumeSilentMontage) < 0.001)
      #expect(last.endVolume == 0.0)
      #expect(abs(last.timeRange.duration.seconds - BackgroundMusicDuckingPlanner.endFadeOutDuration) < 0.05)
    }

    Self.expectStrictlyNonOverlapping(silentPlan.ramps)

    // 2. Vocal-active montage: 40 bins = 10.0s.
    // Speech at bins 12...15 (3.0...4.0s) and 19...22 (4.75...5.75s) -> gap of 3 bins (< 1.0s) bridges!
    var vocalBins = Array(repeating: false, count: 40)
    for index in 12...15 {
      vocalBins[index] = true
    }

    for index in 19...22 {
      vocalBins[index] = true
    }

    let smoothed = BackgroundMusicDuckingPlanner.smoothedVocalBins(from: vocalBins)
    #expect(smoothed[11] == true) // pre-roll
    #expect(smoothed[16] == true) // bridged gap / hold
    #expect(smoothed[18] == true) // bridged gap
    #expect(smoothed[25] == true) // hold after speech
    #expect(smoothed[0] == false)
    #expect(smoothed[35] == false)

    let duckedPlan = BackgroundMusicDuckingPlanner.buildVolumeRamps(
      totalDuration: 10.0,
      rawVocalActiveBins: vocalBins,
      hasForegroundAudioTracks: true
    )
    #expect(!duckedPlan.ramps.isEmpty)
    Self.expectStrictlyNonOverlapping(duckedPlan.ramps)

    let minEndVolume = duckedPlan.ramps.map(\.endVolume).min() ?? 1.0
    let maxEndVolume = duckedPlan.ramps.map(\.endVolume).max() ?? 0.0
    #expect(minEndVolume == 0.0)
    #expect(abs(maxEndVolume - BackgroundMusicDuckingPlanner.unduckedVolumeWithForegroundAudio) < 0.001)
    #expect(
      duckedPlan.ramps.contains { ramp in
        return abs(ramp.endVolume - BackgroundMusicDuckingPlanner.duckedVolume) < 0.001
      }
    )

    if let last = duckedPlan.ramps.last {
      #expect(last.endVolume == 0.0)
      #expect(abs(last.timeRange.end.seconds - 10.0) < 0.02)
    }
  }

  @Test("End-to-end merge and preview mix looped custom and built-in music beds, duck loud vocals, and fade out")
  func endToEndMergeAndPreviewMixBackgroundMusicLoopDuckAndFadeOut() async throws {
    let tempDir = FileManager.default.temporaryDirectory
      .appendingPathComponent("montage-music-e2e-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    defer {
      try? FileManager.default.removeItem(at: tempDir)
    }

    // 4s silent video clip + 5s video clip with loud middle burst (1.5s...3.5s) = 9s total.
    let silentClipURL = tempDir.appendingPathComponent("silent.mov")
    let loudClipURL = tempDir.appendingPathComponent("vocal_burst.mov")
    let customBedURL = tempDir.appendingPathComponent("short_bed.wav")
    let exportedURL = tempDir.appendingPathComponent("merged_with_music.mov")

    try await Self.writeSyntheticVideo(to: silentClipURL, durationSeconds: 4.0, loudRange: nil)
    try await Self.writeSyntheticVideo(
      to: loudClipURL,
      durationSeconds: 5.0,
      loudRange: 1.5...3.5
    )

    // Write a short 2.0s constant 220 Hz sine bed so multi-loop coverage across 9s is exercised.
    let sampleRate = 32_000
    let bedSamples = (0..<(sampleRate * 2)).map { index -> Float in
      let t = Double(index) / Double(sampleRate)
      return Float(0.75 * sin(2.0 * .pi * 220.0 * t))
    }
    let bedData = BackgroundMusicLibrary.encodeWavePCM16(samples: bedSamples, sampleRate: sampleRate)
    try bedData.write(to: customBedURL, options: [.atomic])

    let clip1 = ClipItem(
      fileURL: silentClipURL,
      duration: 4.0,
      naturalSize: CGSize(width: 160, height: 160)
    )
    let clip2 = ClipItem(
      fileURL: loudClipURL,
      duration: 5.0,
      naturalSize: CGSize(width: 160, height: 160)
    )

    let customConfig = MergeConfiguration(
      backgroundMusic: .customFile(url: customBedURL, displayName: "Short Bed")
    )
    let engine = VideoMergeEngine()

    let passthrough = try await engine.canUsePassthroughExport(
      clips: [clip1, clip2],
      configuration: customConfig
    )
    #expect(passthrough == false)

    // Live preview composition exposes the music track and audioMix.
    let preview = try await engine.makePreviewComposition(
      clips: [clip1, clip2],
      configuration: customConfig
    )
    let previewAudioTracks = try await preview.composition.loadTracks(withMediaType: .audio)
    #expect(previewAudioTracks.count >= 2)
    #expect(preview.audioMix != nil)
    #expect((preview.audioMix?.inputParameters.count ?? 0) >= 2)

    // Export with custom looped bed and verify audible bed + loud middle + faded tail.
    let duration = try await engine.mergeToFile(
      clips: [clip1, clip2],
      configuration: customConfig,
      outputURL: exportedURL
    )
    #expect(abs(duration - 9.0) <= 0.15)

    let exportedAsset = AVURLAsset(url: exportedURL)
    let exportedAudioTracks = try await exportedAsset.loadTracks(withMediaType: .audio)
    #expect(!exportedAudioTracks.isEmpty)

    let outputSamples = try Self.readMonoFloatSamples(
      from: exportedAsset,
      audioTrack: exportedAudioTracks[0],
      sampleRate: 16_000
    )
    let bedWindowRMS = Self.rmsLevel(of: outputSamples, startSeconds: 1.0, endSeconds: 3.0, sampleRate: 16_000)
    let middleWindowRMS = Self.rmsLevel(of: outputSamples, startSeconds: 6.0, endSeconds: 7.0, sampleRate: 16_000)
    let tailWindowRMS = Self.rmsLevel(of: outputSamples, startSeconds: 8.75, endSeconds: 8.98, sampleRate: 16_000)

    #expect(bedWindowRMS > 0.03)
    #expect(middleWindowRMS > bedWindowRMS * 1.5)
    #expect(tailWindowRMS < bedWindowRMS * 0.25)

    // Also verify built-in procedural mood exports cleanly on a silent montage.
    let builtInURL = tempDir.appendingPathComponent("merged_builtin.mov")
    let builtInConfig = MergeConfiguration(
      backgroundMusic: .builtIn(.warmAcoustic)
    )
    let builtInDuration = try await engine.mergeToFile(
      clips: [clip1, clip1],
      configuration: builtInConfig,
      outputURL: builtInURL
    )
    #expect(abs(builtInDuration - 8.0) <= 0.15)
  }

  @Test("Vocal detector and Auto-Trim ignore discarded post-cut audio and speech on non-0.25s cut boundaries")
  func vocalDetectorAndAutoTrimIgnorePostCutAudioAndSpeechOnNonAlignedCutBoundary() async throws {
    let tempDir = FileManager.default.temporaryDirectory
      .appendingPathComponent("montage-music-postcut-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    defer {
      try? FileManager.default.removeItem(at: tempDir)
    }

    // 1. Direct non-0.25s cut boundary (5.10s -> 21 bins, bin 20 covers 5.00...5.10s):
    // Audio is completely silent before 5.10s and blasts full-scale from 5.10s...9.00s.
    let postCutLoudURL = tempDir.appendingPathComponent("post_cut_loud.mov")
    try await Self.writeSyntheticVideo(
      to: postCutLoudURL,
      durationSeconds: 9.0,
      loudRange: 5.10...9.00
    )

    let asset = AVURLAsset(url: postCutLoudURL)
    let audioTracks = try await asset.loadTracks(withMediaType: .audio)
    #expect(!audioTracks.isEmpty)

    let unclampedInput = BackgroundMusicVocalDetector.ClipAudioInput(
      asset: asset,
      audioTrack: audioTracks[0],
      sourceTimeRange: CMTimeRange(
        start: .zero,
        duration: CMTime(seconds: 9.0, preferredTimescale: 600)
      ),
      scaledSegments: nil,
      timelineRange: CMTimeRange(
        start: .zero,
        duration: CMTime(seconds: 9.0, preferredTimescale: 600)
      ),
      linearGain: 1.0
    )
    let binsAtNonAlignedCut = try await BackgroundMusicVocalDetector.detectVocalActiveBins(
      for: [unclampedInput],
      totalDuration: 5.10
    )
    #expect(binsAtNonAlignedCut.count == 21)
    #expect(
      binsAtNonAlignedCut.allSatisfy { flag in
        if flag {
          return false
        } else {
          return true
        }
      }
    )

    // 2. VocalDuckingSoundObserver boundary check on non-0.25s timelineEnd (5.10s, 21 bins):
    // Speech occurring at or strictly after 5.10s must not set bin 20 (5.00...5.10s).
    let observer = VocalDuckingSoundObserver(
      binCount: 21,
      timelineStart: 0.0,
      timelineEnd: 5.10,
      scaledSegments: nil
    )
    observer.recordVocalSourceRange(startSource: 5.10, endSource: 5.85)
    observer.recordVocalSourceRange(startSource: 5.25, endSource: 6.00)
    #expect(
      observer.snapshotFlags().allSatisfy { flag in
        if flag {
          return false
        } else {
          return true
        }
      }
    )

    // Speech overlapping 4.95...5.40s before the 5.10s cut legitimately marks bins 19 and 20.
    observer.recordVocalSourceRange(startSource: 4.95, endSource: 5.40)
    let postOverlapFlags = observer.snapshotFlags()
    #expect(postOverlapFlags[19] == true)
    #expect(postOverlapFlags[20] == true)

    // 3. End-to-end 5s Auto-Trim composition (2.10s silent clip 1 + 7.0s clip 2 = 9.10s total, cut
    // to 5.0s at 2.90s into clip 2, where clip 2 blasts loud audio strictly after 2.90s): exported
    // music bed must remain unducked (never dropping to duckedVolume 0.065).
    let clip1URL = tempDir.appendingPathComponent("prefix_2_1s.mov")
    let clip2URL = tempDir.appendingPathComponent("tail_cut_at_2_9s.mov")
    let customBedURL = tempDir.appendingPathComponent("steady_bed.wav")
    try await Self.writeSyntheticVideo(to: clip1URL, durationSeconds: 2.1, loudRange: nil)
    try await Self.writeSyntheticVideo(
      to: clip2URL,
      durationSeconds: 7.0,
      loudRange: 2.90...7.00
    )

    let bedSampleRate = 32_000
    let bedSamples = (0..<(bedSampleRate * 2)).map { index -> Float in
      let t = Double(index) / Double(bedSampleRate)
      return Float(0.75 * sin(2.0 * .pi * 220.0 * t))
    }
    let bedData = BackgroundMusicLibrary.encodeWavePCM16(
      samples: bedSamples,
      sampleRate: bedSampleRate
    )
    try bedData.write(to: customBedURL, options: [.atomic])

    let clip1 = ClipItem(
      fileURL: clip1URL,
      duration: 2.1,
      naturalSize: CGSize(width: 160, height: 160)
    )
    let clip2 = ClipItem(
      fileURL: clip2URL,
      duration: 7.0,
      naturalSize: CGSize(width: 160, height: 160)
    )
    let autoTrimMusicConfig = MergeConfiguration(
      autoTrimEnabled: true,
      autoTrimInterval: .fiveSeconds,
      backgroundMusic: .customFile(url: customBedURL, displayName: "Steady Bed")
    )
    let engine = VideoMergeEngine()
    let exportedAutoTrimURL = tempDir.appendingPathComponent("autotrim_postcut_music.mov")
    let outDuration = try await engine.mergeToFile(
      clips: [clip1, clip2],
      configuration: autoTrimMusicConfig,
      outputURL: exportedAutoTrimURL
    )
    #expect(abs(outDuration - 5.0) <= 0.15)

    // Between 2.5s and 3.4s (right before the 1.5s end fade-out starting at 3.5s), the constant bed
    // must stay at unducked foreground level (~0.22 * 0.5 = 0.11) rather than ducking (~0.065 * 0.5 = 0.0325).
    let exportedAsset = AVURLAsset(url: exportedAutoTrimURL)
    let exportedTracks = try await exportedAsset.loadTracks(withMediaType: .audio)
    #expect(!exportedTracks.isEmpty)
    let mergedSamples = try Self.readMonoFloatSamples(
      from: exportedAsset,
      audioTrack: exportedTracks[0],
      sampleRate: 16_000
    )
    let preCutBedRMS = Self.rmsLevel(
      of: mergedSamples,
      startSeconds: 2.6,
      endSeconds: 3.3,
      sampleRate: 16_000
    )
    #expect(preCutBedRMS > 0.07)
  }

  @Test("Vocal source analysis cache produces identical ducking bins across gain changes, speed/Slo-Mo mappings, and file replacements")
  func vocalSourceAnalysisCacheMatchesUncachedAcrossGainSpeedSloMoAndReplacement() async throws {
    let tempDir = FileManager.default.temporaryDirectory
      .appendingPathComponent("montage-vocal-cache-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    defer {
      VideoMergeEngine.evictCachedMediaAnalysis(for: tempDir)
      try? FileManager.default.removeItem(at: tempDir)
    }

    let burstURL = tempDir.appendingPathComponent("cached_burst.mov")
    try await Self.writeSyntheticVideo(
      to: burstURL,
      durationSeconds: 4.0,
      loudRange: 1.0...2.5
    )

    let asset = AVURLAsset(url: burstURL)
    let audioTrack = try #require(try await asset.loadTracks(withMediaType: .audio).first)
    let fullSourceRange = CMTimeRange(
      start: .zero,
      duration: CMTime(seconds: 4.0, preferredTimescale: 600)
    )

    // 1. Initial analysis populates 1 scoped cache entry (0 hits); repeat analysis hits it (1 hit).
    let baseInput = BackgroundMusicVocalDetector.ClipAudioInput(
      asset: asset,
      audioTrack: audioTrack,
      sourceTimeRange: fullSourceRange,
      scaledSegments: nil,
      timelineRange: fullSourceRange,
      linearGain: 1.0
    )
    let firstCachedBins = try await BackgroundMusicVocalDetector.detectVocalActiveBins(
      for: [baseInput],
      totalDuration: 4.0,
      useCache: true
    )
    let statsAfterFirst = BackgroundMusicVocalDetector.cacheStats(for: burstURL)
    #expect(statsAfterFirst.entryCount == 1)
    #expect(statsAfterFirst.hitCount == 0)

    let secondCachedBins = try await BackgroundMusicVocalDetector.detectVocalActiveBins(
      for: [baseInput],
      totalDuration: 4.0,
      useCache: true
    )
    let uncachedBaseBins = try await BackgroundMusicVocalDetector.detectVocalActiveBins(
      for: [baseInput],
      totalDuration: 4.0,
      useCache: false
    )
    let statsAfterSecond = BackgroundMusicVocalDetector.cacheStats(for: burstURL)
    #expect(statsAfterSecond.entryCount == 1)
    #expect(statsAfterSecond.hitCount == 1)
    #expect(firstCachedBins == uncachedBaseBins)
    #expect(secondCachedBins == uncachedBaseBins)

    // 2. Attenuated linearGain (e.g. 0.5x and 0.05x) projects cached source chunks identically
    //    without re-decoding PCM or re-running SoundAnalysis.
    for gain: Float in [0.5, 0.25, 0.05] {
      let gainedInput = BackgroundMusicVocalDetector.ClipAudioInput(
        asset: asset,
        audioTrack: audioTrack,
        sourceTimeRange: fullSourceRange,
        scaledSegments: nil,
        timelineRange: fullSourceRange,
        linearGain: gain
      )
      let beforeStats = BackgroundMusicVocalDetector.cacheStats(for: burstURL)
      let cachedGainedBins = try await BackgroundMusicVocalDetector.detectVocalActiveBins(
        for: [gainedInput],
        totalDuration: 4.0,
        useCache: true
      )
      let uncachedGainedBins = try await BackgroundMusicVocalDetector.detectVocalActiveBins(
        for: [gainedInput],
        totalDuration: 4.0,
        useCache: false
      )
      let afterStats = BackgroundMusicVocalDetector.cacheStats(for: burstURL)
      #expect(afterStats.entryCount == beforeStats.entryCount)
      #expect(afterStats.hitCount == beforeStats.hitCount + 1)
      #expect(cachedGainedBins == uncachedGainedBins)
    }

    // 3. 2x playback speed and Slo-Mo TimeScaledSegment timeline shifts also hit cache and match
    //    uncached vocal bins bit-for-bit.
    let doubleSpeedSegments = [
      TimeScaledSegment(
        sourceRange: fullSourceRange,
        targetDuration: CMTime(seconds: 2.0, preferredTimescale: 600)
      ),
    ]
    let doubleSpeedInput = BackgroundMusicVocalDetector.ClipAudioInput(
      asset: asset,
      audioTrack: audioTrack,
      sourceTimeRange: fullSourceRange,
      scaledSegments: doubleSpeedSegments,
      timelineRange: CMTimeRange(
        start: CMTime(seconds: 1.0, preferredTimescale: 600),
        duration: CMTime(seconds: 2.0, preferredTimescale: 600)
      ),
      linearGain: 0.75
    )
    let beforeSpeedStats = BackgroundMusicVocalDetector.cacheStats(for: burstURL)
    let cachedSpeedBins = try await BackgroundMusicVocalDetector.detectVocalActiveBins(
      for: [doubleSpeedInput],
      totalDuration: 3.0,
      useCache: true
    )
    let uncachedSpeedBins = try await BackgroundMusicVocalDetector.detectVocalActiveBins(
      for: [doubleSpeedInput],
      totalDuration: 3.0,
      useCache: false
    )
    let afterSpeedStats = BackgroundMusicVocalDetector.cacheStats(for: burstURL)
    #expect(afterSpeedStats.entryCount == beforeSpeedStats.entryCount)
    #expect(afterSpeedStats.hitCount == beforeSpeedStats.hitCount + 1)
    #expect(cachedSpeedBins == uncachedSpeedBins)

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
          duration: CMTime(seconds: 2.0, preferredTimescale: 600)
        ),
        targetDuration: CMTime(seconds: 6.0, preferredTimescale: 600)
      ),
      TimeScaledSegment(
        sourceRange: CMTimeRange(
          start: CMTime(seconds: 3.0, preferredTimescale: 600),
          duration: CMTime(seconds: 1.0, preferredTimescale: 600)
        ),
        targetDuration: CMTime(seconds: 1.0, preferredTimescale: 600)
      ),
    ]
    let sloMoInput = BackgroundMusicVocalDetector.ClipAudioInput(
      asset: asset,
      audioTrack: audioTrack,
      sourceTimeRange: fullSourceRange,
      scaledSegments: sloMoSegments,
      timelineRange: CMTimeRange(
        start: .zero,
        duration: CMTime(seconds: 8.0, preferredTimescale: 600)
      ),
      linearGain: 0.8
    )
    let beforeSloMoStats = BackgroundMusicVocalDetector.cacheStats(for: burstURL)
    let cachedSloMoBins = try await BackgroundMusicVocalDetector.detectVocalActiveBins(
      for: [sloMoInput],
      totalDuration: 8.0,
      useCache: true
    )
    let uncachedSloMoBins = try await BackgroundMusicVocalDetector.detectVocalActiveBins(
      for: [sloMoInput],
      totalDuration: 8.0,
      useCache: false
    )
    let afterSloMoStats = BackgroundMusicVocalDetector.cacheStats(for: burstURL)
    #expect(afterSloMoStats.entryCount == beforeSloMoStats.entryCount)
    #expect(afterSloMoStats.hitCount == beforeSloMoStats.hitCount + 1)
    #expect(cachedSloMoBins == uncachedSloMoBins)

    // 4. Replacing the file at the exact same path changes StagedMediaFileStamp and records a new
    //    cache entry instead of reusing the stale loud-burst entry.
    let beforeReplaceStats = BackgroundMusicVocalDetector.cacheStats(for: burstURL)
    try FileManager.default.removeItem(at: burstURL)
    try await Self.writeSyntheticVideo(
      to: burstURL,
      durationSeconds: 4.0,
      loudRange: nil
    )
    let replacedAsset = AVURLAsset(url: burstURL)
    let replacedTrack = try #require(try await replacedAsset.loadTracks(withMediaType: .audio).first)
    let replacedInput = BackgroundMusicVocalDetector.ClipAudioInput(
      asset: replacedAsset,
      audioTrack: replacedTrack,
      sourceTimeRange: fullSourceRange,
      scaledSegments: nil,
      timelineRange: fullSourceRange,
      linearGain: 1.0
    )
    let silentBinsAfterReplace = try await BackgroundMusicVocalDetector.detectVocalActiveBins(
      for: [replacedInput],
      totalDuration: 4.0,
      useCache: true
    )
    let afterReplaceStats = BackgroundMusicVocalDetector.cacheStats(for: burstURL)
    #expect(afterReplaceStats.entryCount == beforeReplaceStats.entryCount + 1)
    #expect(afterReplaceStats.hitCount == beforeReplaceStats.hitCount)
    #expect(
      silentBinsAfterReplace.allSatisfy { active in
        if active {
          return false
        } else {
          return true
        }
      } == true
    )
  }

  @Test("StagedMediaFileStamp.canonicalPath walks up to nearest existing ancestor so unlinked nested paths resolve Darwin /tmp and symlinked directories and evict all caches")
  func stagedMediaFileStampCanonicalPathResolvesAncestorSymlinksAfterIntermediateSubdirsAreDeleted()
    async throws
  {
    let uniqueRootName = "montage-canon-\(UUID().uuidString)"
    let uncanonicalTmpRoot = URL(
      fileURLWithPath: "/tmp/\(uniqueRootName)",
      isDirectory: true
    )
    let uncanonicalNestedDir = uncanonicalTmpRoot.appendingPathComponent(
      "nested",
      isDirectory: true
    )
    let uncanonicalSubdir = uncanonicalNestedDir.appendingPathComponent(
      "subdir",
      isDirectory: true
    )
    try FileManager.default.createDirectory(
      at: uncanonicalSubdir,
      withIntermediateDirectories: true
    )
    defer {
      VideoMergeEngine.evictCachedMediaAnalysis(for: uncanonicalTmpRoot)
      try? FileManager.default.removeItem(at: uncanonicalTmpRoot)
    }

    let resolvedSystemTmpPath = URL(fileURLWithPath: "/tmp").resolvingSymlinksInPath().path
    let expectedCanonicalRootPath = "\(resolvedSystemTmpPath)/\(uniqueRootName)"

    let uncanonicalClipAURL = uncanonicalSubdir.appendingPathComponent("clip_a.mov")
    let uncanonicalClipBURL = uncanonicalSubdir.appendingPathComponent("clip_b.mov")
    try await Self.writeSyntheticVideo(
      to: uncanonicalClipAURL,
      durationSeconds: 2.0,
      loudRange: 0.4...1.6
    )
    try await Self.writeSyntheticVideo(
      to: uncanonicalClipBURL,
      durationSeconds: 2.0,
      loudRange: nil
    )

    let resolvedStampA = try #require(StagedMediaFileStamp.resolve(for: uncanonicalClipAURL))
    #expect(
      resolvedStampA.canonicalPath
        == "\(expectedCanonicalRootPath)/nested/subdir/clip_a.mov"
    )
    if resolvedSystemTmpPath == "/private/tmp" {
      #expect(resolvedStampA.canonicalPath.hasPrefix("/private/tmp/") == true)
    }

    let clips = [
      ClipItem(
        fileURL: uncanonicalClipAURL,
        duration: 2.0,
        naturalSize: CGSize(width: 160, height: 160)
      ),
      ClipItem(
        fileURL: uncanonicalClipBURL,
        duration: 2.0,
        naturalSize: CGSize(width: 160, height: 160)
      ),
    ]
    let engine = VideoMergeEngine()
    _ = try await engine.makePreviewComposition(
      clips: clips,
      configuration: MergeConfiguration(
        backgroundMusic: .builtIn(.warmAcoustic)
      )
    )

    #expect(VideoMergeEngine.baseTrackCacheStats(for: uncanonicalTmpRoot).entryCount == 2)
    #expect(VideoMergeEngine.loudnessCacheStats(for: uncanonicalTmpRoot).entryCount == 2)
    #expect(BackgroundMusicVocalDetector.cacheStats(for: uncanonicalTmpRoot).entryCount == 2)

    // 1. Delete the ENTIRE `/tmp/montage-canon-<UUID>` tree so `clip_a.mov`, `subdir/`, `nested/`,
    //    and `montage-canon-<UUID>/` are all gone before `canonicalPath` and eviction run!
    try FileManager.default.removeItem(at: uncanonicalTmpRoot)
    #expect(FileManager.default.fileExists(atPath: uncanonicalTmpRoot.path) == false)

    let postDeleteCanonicalClipA = StagedMediaFileStamp.canonicalPath(for: uncanonicalClipAURL)
    #expect(postDeleteCanonicalClipA == resolvedStampA.canonicalPath)

    // Evicting `uncanonicalClipAURL` via `/tmp/.../nested/subdir/clip_a.mov` removes Clip A across
    // all 3 media caches while keeping Clip B.
    VideoMergeEngine.evictCachedMediaAnalysis(for: uncanonicalClipAURL)
    #expect(VideoMergeEngine.baseTrackCacheStats(for: uncanonicalTmpRoot).entryCount == 1)
    #expect(VideoMergeEngine.loudnessCacheStats(for: uncanonicalTmpRoot).entryCount == 1)
    #expect(BackgroundMusicVocalDetector.cacheStats(for: uncanonicalTmpRoot).entryCount == 1)

    // Evicting via the already-unlinked intermediate `/tmp/.../nested` directory clears Clip B too.
    VideoMergeEngine.evictCachedMediaAnalysis(for: uncanonicalNestedDir)
    #expect(VideoMergeEngine.baseTrackCacheStats(for: uncanonicalTmpRoot).entryCount == 0)
    #expect(VideoMergeEngine.loudnessCacheStats(for: uncanonicalTmpRoot).entryCount == 0)
    #expect(BackgroundMusicVocalDetector.cacheStats(for: uncanonicalTmpRoot).entryCount == 0)

    // 2. Explicit custom directory symlink (`symlink_mount -> real_storage`) with unlinked nested
    //    session subdirectories resolves through both `/tmp` and `symlink_mount`.
    let symlinkWorkspace = FileManager.default.temporaryDirectory.appendingPathComponent(
      "montage-symlink-ws-\(UUID().uuidString)",
      isDirectory: true
    )
    let realStorageDir = symlinkWorkspace.appendingPathComponent("real_storage", isDirectory: true)
    let symlinkMountURL = symlinkWorkspace.appendingPathComponent("symlink_mount", isDirectory: true)
    try FileManager.default.createDirectory(at: realStorageDir, withIntermediateDirectories: true)
    defer {
      VideoMergeEngine.evictCachedMediaAnalysis(for: realStorageDir)
      try? FileManager.default.removeItem(at: symlinkWorkspace)
    }

    try FileManager.default.createSymbolicLink(
      at: symlinkMountURL,
      withDestinationURL: realStorageDir
    )
    let symlinkNestedDir = symlinkMountURL
      .appendingPathComponent("session-1", isDirectory: true)
      .appendingPathComponent("clips", isDirectory: true)
    try FileManager.default.createDirectory(at: symlinkNestedDir, withIntermediateDirectories: true)

    let symlinkClipURL = symlinkNestedDir.appendingPathComponent("via_link.mov")
    try await Self.writeSyntheticVideo(
      to: symlinkClipURL,
      durationSeconds: 1.5,
      loudRange: 0.2...1.0
    )
    let resolvedSymlinkStamp = try #require(StagedMediaFileStamp.resolve(for: symlinkClipURL))
    #expect(resolvedSymlinkStamp.canonicalPath.contains("/real_storage/session-1/clips/via_link.mov"))

    let symlinkAsset = AVURLAsset(url: symlinkClipURL)
    let symlinkAudioTrack = try #require(
      try await symlinkAsset.loadTracks(withMediaType: .audio).first
    )
    let symlinkRange = CMTimeRange(
      start: .zero,
      duration: CMTime(seconds: 1.5, preferredTimescale: 600)
    )
    _ = try await BackgroundMusicVocalDetector.detectVocalActiveBins(
      for: [
        BackgroundMusicVocalDetector.ClipAudioInput(
          asset: symlinkAsset,
          audioTrack: symlinkAudioTrack,
          sourceTimeRange: symlinkRange,
          scaledSegments: nil,
          timelineRange: symlinkRange,
          linearGain: 1.0
        ),
      ],
      totalDuration: 1.5,
      useCache: true
    )
    #expect(BackgroundMusicVocalDetector.cacheStats(for: realStorageDir).entryCount == 1)

    // Remove `session-1` under `real_storage`, then evict via `symlink_mount/session-1/clips/via_link.mov`.
    try FileManager.default.removeItem(
      at: realStorageDir.appendingPathComponent("session-1", isDirectory: true)
    )
    #expect(
      StagedMediaFileStamp.canonicalPath(for: symlinkClipURL) == resolvedSymlinkStamp.canonicalPath
    )
    VideoMergeEngine.evictCachedMediaAnalysis(for: symlinkClipURL)
    #expect(BackgroundMusicVocalDetector.cacheStats(for: realStorageDir).entryCount == 0)

    // 3. Synthetic nonexistent root component terminates cleanly at `/`.
    let syntheticMissingRootURL = URL(
      fileURLWithPath: "/nonexistent-montage-root-\(UUID().uuidString)/alpha/beta/clip.mov"
    )
    let syntheticCanonical = StagedMediaFileStamp.canonicalPath(for: syntheticMissingRootURL)
    #expect(syntheticCanonical.hasSuffix("/alpha/beta/clip.mov") == true)
  }

  // MARK: - Helpers

  private static func expectStrictlyNonOverlapping(_ ramps: [BackgroundMusicDuckingPlanner.VolumeRampSegment]) {
    for index in 0..<ramps.count {
      let current = ramps[index]
      #expect(CMTimeCompare(current.timeRange.duration, .zero) > 0)
      if index > 0 {
        let previous = ramps[index - 1]
        #expect(CMTimeCompare(previous.timeRange.end, current.timeRange.start) <= 0)
      }
    }
  }

  private static func readMonoFloatSamples(
    from asset: AVAsset,
    audioTrack: AVAssetTrack,
    sampleRate: Double = 16_000
  ) throws -> [Float] {
    let reader = try AVAssetReader(asset: asset)
    let settings: [String: Any] = [
      AVFormatIDKey: kAudioFormatLinearPCM,
      AVSampleRateKey: sampleRate,
      AVNumberOfChannelsKey: 1,
      AVLinearPCMBitDepthKey: 32,
      AVLinearPCMIsFloatKey: true,
      AVLinearPCMIsNonInterleaved: false,
      AVLinearPCMIsBigEndianKey: false,
    ]
    let output = AVAssetReaderTrackOutput(track: audioTrack, outputSettings: settings)
    reader.add(output)
    #expect(reader.startReading())

    var samples: [Float] = []
    while let sampleBuffer = output.copyNextSampleBuffer() {
      guard let blockBuffer = CMSampleBufferGetDataBuffer(sampleBuffer) else {
        continue
      }

      var length = 0
      var pointer: UnsafeMutablePointer<Int8>?
      guard
        CMBlockBufferGetDataPointer(
          blockBuffer,
          atOffset: 0,
          lengthAtOffsetOut: nil,
          totalLengthOut: &length,
          dataPointerOut: &pointer
        ) == kCMBlockBufferNoErr,
        let pointer
      else {
        continue
      }

      let count = length / MemoryLayout<Float>.size
      pointer.withMemoryRebound(to: Float.self, capacity: count) { floatPointer in
        let slice = UnsafeBufferPointer(start: floatPointer, count: count)
        samples.append(contentsOf: slice)
      }
    }

    return samples
  }

  private static func rmsLevel(of samples: [Float]) -> Double {
    guard !samples.isEmpty else {
      return 0.0
    }

    var sumSquares = 0.0
    for sample in samples {
      let value = Double(sample)
      sumSquares += value * value
    }

    return sqrt(sumSquares / Double(samples.count))
  }

  private static func rmsLevel(
    of samples: [Float],
    startSeconds: TimeInterval,
    endSeconds: TimeInterval,
    sampleRate: Double
  ) -> Double {
    let startIndex = max(0, min(samples.count, Int((startSeconds * sampleRate).rounded())))
    let endIndex = max(startIndex, min(samples.count, Int((endSeconds * sampleRate).rounded())))
    guard startIndex < endIndex else {
      return 0.0
    }

    return rmsLevel(of: Array(samples[startIndex..<endIndex]))
  }

  private static func writeSyntheticVideo(
    to outputURL: URL,
    durationSeconds: TimeInterval,
    loudRange: ClosedRange<TimeInterval>?
  ) async throws {
    let width = 160
    let height = 160
    let fps: Int32 = 10
    let totalFrames = Int((durationSeconds * Double(fps)).rounded())
    let sampleRate = 16_000
    let samplesPerFrame = sampleRate / Int(fps)

    let writer = try AVAssetWriter(outputURL: outputURL, fileType: .mov)
    let videoInput = AVAssetWriterInput(
      mediaType: .video,
      outputSettings: [
        AVVideoCodecKey: AVVideoCodecType.h264,
        AVVideoWidthKey: width,
        AVVideoHeightKey: height,
      ]
    )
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

    #expect(writer.startWriting())
    writer.startSession(atSourceTime: .zero)

    var sampleOffset = 0
    for frameIndex in 0..<totalFrames {
      while !videoInput.isReadyForMoreMediaData {
        try await Task.sleep(nanoseconds: 2_000_000)
      }

      if let buffer = makePixelBuffer(width: width, height: height) {
        adaptor.append(buffer, withPresentationTime: CMTime(value: Int64(frameIndex), timescale: fps))
      }

      while !audioInput.isReadyForMoreMediaData {
        try await Task.sleep(nanoseconds: 2_000_000)
      }

      let timeSeconds = Double(frameIndex) / Double(fps)
      let isLoud: Bool
      if let loudRange {
        isLoud = loudRange.contains(timeSeconds)
      } else {
        isLoud = false
      }

      if let sampleBuffer = makeAudioBuffer(
        sampleRate: sampleRate,
        startSample: sampleOffset,
        sampleCount: samplesPerFrame,
        isLoud: isLoud
      ) {
        audioInput.append(sampleBuffer)
      }

      sampleOffset += samplesPerFrame
    }

    videoInput.markAsFinished()
    audioInput.markAsFinished()

    await withCheckedContinuation { continuation in
      writer.finishWriting {
        continuation.resume()
      }
    }

    if writer.status != .completed {
      throw writer.error ?? VideoMergeError.exportFailed("Synthetic music test video failed")
    }
  }

  private static func makePixelBuffer(width: Int, height: Int) -> CVPixelBuffer? {
    var pixelBuffer: CVPixelBuffer?
    guard
      CVPixelBufferCreate(
        kCFAllocatorDefault,
        width,
        height,
        kCVPixelFormatType_32BGRA,
        nil,
        &pixelBuffer
      ) == kCVReturnSuccess,
      let pixelBuffer
    else {
      return nil
    }

    CVPixelBufferLockBaseAddress(pixelBuffer, [])
    defer {
      CVPixelBufferUnlockBaseAddress(pixelBuffer, [])
    }

    if let base = CVPixelBufferGetBaseAddress(pixelBuffer) {
      let bytesPerRow = CVPixelBufferGetBytesPerRow(pixelBuffer)
      memset(base, 40, bytesPerRow * height)
    }

    return pixelBuffer
  }

  private static func makeAudioBuffer(
    sampleRate: Int,
    startSample: Int,
    sampleCount: Int,
    isLoud: Bool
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
    if isLoud {
      for index in 0..<sampleCount {
        let t = Double(startSample + index) / Double(sampleRate)
        samples[index] = Int16(24_000.0 * sin(2.0 * .pi * 660.0 * t))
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
