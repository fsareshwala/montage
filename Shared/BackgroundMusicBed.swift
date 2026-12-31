import AVFoundation
import CoreMedia
import Foundation
import SoundAnalysis

// MARK: - Procedural Built-In Music Library

/// Synthesizes and caches lightweight, royalty-free procedural ambient music loops on-device
/// inside the shared App Group container (excluded from iCloud backups).
public nonisolated final class BackgroundMusicLibrary: Sendable {
  public static let shared = BackgroundMusicLibrary()

  public static let sampleRate: Int = 32_000
  public static let loopDurationSeconds: TimeInterval = 16.0
  public static let crossfadeDurationSeconds: TimeInterval = 0.025
  public static let targetPeakAmplitude: Double = 0.65

  private let cacheDirectoryURL: URL
  private let lock = NSLock()

  public init(cacheDirectoryURL: URL? = nil) {
    if let cacheDirectoryURL {
      self.cacheDirectoryURL = cacheDirectoryURL
    } else {
      self.cacheDirectoryURL = AppSettings.sharedContainerURL.appendingPathComponent(
        "MontageMusicCache",
        isDirectory: true
      )
    }
  }

  /// Returns the cached 16-second loopable mono PCM16 `.wav` file for `mood`, synthesizing it
  /// once on-device when absent.
  public func audioFileURL(for mood: BuiltInMusicMood) throws -> URL {
    return try lock.withLock {
      try ensureCacheDirectoryExists()
      let targetURL = cacheDirectoryURL.appendingPathComponent(
        "montage_bed_\(mood.rawValue)_v1.wav"
      )

      if let attributes = try? FileManager.default.attributesOfItem(atPath: targetURL.path),
        let fileSize = attributes[.size] as? NSNumber,
        fileSize.int64Value > 1024
      {
        return targetURL
      }

      let waveData = Self.synthesizeWavePCM16Data(for: mood)
      try waveData.write(to: targetURL, options: [.atomic])
      return targetURL
    }
  }

  private func ensureCacheDirectoryExists() throws {
    let manager = FileManager.default
    if !manager.fileExists(atPath: cacheDirectoryURL.path) {
      try manager.createDirectory(at: cacheDirectoryURL, withIntermediateDirectories: true)
    }

    var mutableURL = cacheDirectoryURL
    var values = URLResourceValues()
    values.isExcludedFromBackup = true
    try? mutableURL.setResourceValues(values)
  }

  static func synthesizeLoop(for mood: BuiltInMusicMood) -> [Float] {
    let rendered = renderCrossfadedLoopBuffer(for: mood)
    return [Float](unsafeUninitializedCapacity: rendered.sampleCount) {
      destination,
      initializedCount
    in
      rendered.buffer.withUnsafeBufferPointer { source in
        guard let sourceBase = source.baseAddress, let destinationBase = destination.baseAddress
        else {
          initializedCount = 0
          return
        }

        for index in 0..<rendered.sampleCount {
          let scaled = max(-1.0, min(1.0, sourceBase[index] * rendered.gain))
          destinationBase[index] = Float(scaled)
        }

        initializedCount = rendered.sampleCount
      }
    }
  }

  static func synthesizeWavePCM16Data(for mood: BuiltInMusicMood) -> Data {
    let rendered = renderCrossfadedLoopBuffer(for: mood)
    return rendered.buffer.withUnsafeBufferPointer { source in
      return encodeWavePCM16(
        sampleCount: rendered.sampleCount,
        sampleRate: sampleRate
      ) { index in
        let scaled = max(-1.0, min(1.0, source[index] * rendered.gain))
        return Float(scaled)
      }
    }
  }

  private static func renderCrossfadedLoopBuffer(
    for mood: BuiltInMusicMood
  ) -> (buffer: [Double], sampleCount: Int, gain: Double) {
    let sampleCount = Int((loopDurationSeconds * Double(sampleRate)).rounded())
    let fadeSamples = Int((crossfadeDurationSeconds * Double(sampleRate)).rounded())
    let extendedCount = sampleCount + fadeSamples

    var buffer = [Double](repeating: 0.0, count: extendedCount)

    switch mood {
    case .warmAcoustic:
      renderWarmAcoustic(into: &buffer)
    case .sunnyUpbeat:
      renderSunnyUpbeat(into: &buffer)
    case .gentlePiano:
      renderGentlePiano(into: &buffer)
    case .calmAmbient:
      renderCalmAmbient(into: &buffer)
    }

    // Crossfade the trailing tail into the opening segment in-place so looping sample N-1 -> 0 is
    // click-free without copying a second 512,000-sample Double buffer.
    for index in 0..<fadeSamples {
      let progress = Double(index) / Double(max(1, fadeSamples))
      let headWeight = 0.5 - (0.5 * cos(.pi * progress))
      let tailWeight = 1.0 - headWeight
      buffer[index] = (buffer[sampleCount + index] * tailWeight) + (buffer[index] * headWeight)
    }

    var maxAmplitude = 0.0
    for index in 0..<sampleCount {
      let magnitude = abs(buffer[index])
      if magnitude > maxAmplitude {
        maxAmplitude = magnitude
      }
    }

    let gain: Double
    if maxAmplitude > 0.0001 {
      gain = targetPeakAmplitude / maxAmplitude
    } else {
      gain = 0.0
    }

    return (buffer, sampleCount, gain)
  }

  private static func renderWarmAcoustic(into buffer: inout [Double]) {
    // C - G - Am - F fingerpicked arpeggios, 4 seconds per bar.
    let chords: [[Double]] = [
      [130.81, 196.00, 261.63, 329.63, 392.00, 329.63, 261.63, 196.00],
      [196.00, 246.94, 293.66, 392.00, 493.88, 392.00, 293.66, 246.94],
      [110.00, 220.00, 261.63, 329.63, 440.00, 329.63, 261.63, 220.00],
      [174.61, 220.00, 261.63, 349.23, 440.00, 349.23, 261.63, 220.00],
    ]
    let stepDuration = 0.5
    let noteDuration = 1.35
    let overtones: [Double] = [1.0, 0.35, 0.12]

    for bar in 0..<chords.count {
      let barStart = Double(bar) * 4.0
      let notes = chords[bar]
      addPluckNote(
        to: &buffer,
        frequency: notes[0],
        startTime: barStart,
        duration: 3.6,
        attack: 0.012,
        decayRate: 1.4,
        amplitude: 0.34,
        overtones: [1.0, 0.25, 0.06]
      )

      for step in 0..<notes.count {
        let noteStart = barStart + (Double(step) * stepDuration)
        let accent: Double
        if step % 2 == 0 {
          accent = 0.26
        } else {
          accent = 0.19
        }

        addPluckNote(
          to: &buffer,
          frequency: notes[step],
          startTime: noteStart,
          duration: noteDuration,
          attack: 0.008,
          decayRate: 3.8,
          amplitude: accent,
          overtones: overtones
        )
      }
    }
  }

  private static func renderSunnyUpbeat(into buffer: inout [Double]) {
    // G - D - Em - C bright 120 BPM marimba/plucked progression.
    let chords: [[Double]] = [
      [196.00, 293.66, 392.00, 493.88],
      [146.83, 293.66, 369.99, 440.00],
      [164.81, 246.94, 329.63, 392.00],
      [130.81, 261.63, 329.63, 392.00],
    ]
    let pattern: [Int] = [0, 2, 1, 3, 2, 1, 3, 2]
    let melody: [[(offset: Double, freq: Double)]] = [
      [(0.0, 587.33), (1.5, 659.25), (2.5, 587.33)],
      [(0.5, 587.33), (2.0, 739.99)],
      [(0.0, 659.25), (1.5, 493.88), (3.0, 587.33)],
      [(0.5, 523.25), (2.0, 659.25), (3.0, 523.25)],
    ]
    let stepDuration = 0.5
    let overtones: [Double] = [1.0, 0.28, 0.08]

    for bar in 0..<chords.count {
      let barStart = Double(bar) * 4.0
      let chord = chords[bar]

      for step in 0..<pattern.count {
        let noteIndex = pattern[step]
        let accent: Double
        if step % 2 == 0 {
          accent = 0.24
        } else {
          accent = 0.17
        }

        addPluckNote(
          to: &buffer,
          frequency: chord[noteIndex],
          startTime: barStart + (Double(step) * stepDuration),
          duration: 0.72,
          attack: 0.006,
          decayRate: 5.2,
          amplitude: accent,
          overtones: overtones
        )
      }

      for bell in melody[bar] {
        addPluckNote(
          to: &buffer,
          frequency: bell.freq,
          startTime: barStart + bell.offset,
          duration: 0.9,
          attack: 0.006,
          decayRate: 4.4,
          amplitude: 0.13,
          overtones: [1.0, 0.18, 0.04]
        )
      }
    }
  }

  private static func renderGentlePiano(into buffer: inout [Double]) {
    // Fmaj7 - Dm7 - Bbmaj7 - C6 slow felt-piano voicings with sparse melody.
    let chords: [[Double]] = [
      [174.61, 220.00, 261.63, 329.63],
      [146.83, 220.00, 261.63, 349.23],
      [116.54, 233.08, 293.66, 349.23],
      [130.81, 220.00, 261.63, 329.63],
    ]
    let melody: [[(offset: Double, freq: Double)]] = [
      [(0.0, 523.25), (2.0, 440.00)],
      [(0.5, 523.25), (2.25, 392.00)],
      [(0.0, 440.00), (2.0, 523.25)],
      [(0.75, 440.00), (2.5, 392.00)],
    ]
    let overtones: [Double] = [1.0, 0.22, 0.06]

    for bar in 0..<chords.count {
      let barStart = Double(bar) * 4.0
      let chord = chords[bar]
      for voiceIndex in 0..<chord.count {
        let strumDelay = Double(voiceIndex) * 0.055
        addPluckNote(
          to: &buffer,
          frequency: chord[voiceIndex],
          startTime: barStart + strumDelay,
          duration: 4.1,
          attack: 0.016,
          decayRate: 1.6,
          amplitude: 0.16,
          overtones: overtones
        )
      }

      for note in melody[bar] {
        addPluckNote(
          to: &buffer,
          frequency: note.freq,
          startTime: barStart + note.offset,
          duration: 2.3,
          attack: 0.014,
          decayRate: 1.85,
          amplitude: 0.14,
          overtones: [1.0, 0.16, 0.04]
        )
      }
    }
  }

  private static func renderCalmAmbient(into buffer: inout [Double]) {
    // Dadd9 - Asus4 - Bm7 - Gadd9 breathing detuned ambient pad.
    let chords: [[Double]] = [
      [146.83, 220.00, 293.66, 329.63, 369.99],
      [110.00, 220.00, 293.66, 329.63, 440.00],
      [123.47, 246.94, 293.66, 369.99, 440.00],
      [196.00, 246.94, 293.66, 392.00, 440.00],
    ]
    let barDuration = 4.0
    let padDuration = 4.9

    for bar in 0..<chords.count {
      let barStart = Double(bar) * barDuration
      let chord = chords[bar]

      for voiceIndex in 0..<chord.count {
        let baseFreq = chord[voiceIndex]
        let voiceAmp: Double
        if voiceIndex == 0 {
          voiceAmp = 0.14
        } else {
          voiceAmp = 0.09
        }

        addPadTone(
          to: &buffer,
          frequency: baseFreq,
          startTime: barStart,
          duration: padDuration,
          amplitude: voiceAmp
        )
        addPadTone(
          to: &buffer,
          frequency: baseFreq + 0.35,
          startTime: barStart,
          duration: padDuration,
          amplitude: voiceAmp * 0.55
        )
        addPadTone(
          to: &buffer,
          frequency: max(40.0, baseFreq - 0.35),
          startTime: barStart,
          duration: padDuration,
          amplitude: voiceAmp * 0.55
        )
      }
    }
  }

  private static func addPluckNote(
    to buffer: inout [Double],
    frequency: Double,
    startTime: TimeInterval,
    duration: TimeInterval,
    attack: TimeInterval,
    decayRate: Double,
    amplitude: Double,
    overtones: [Double]
  ) {
    let startIndex = max(0, Int((startTime * Double(sampleRate)).rounded()))
    let sampleLength = Int((duration * Double(sampleRate)).rounded())
    let endIndex = min(buffer.count, startIndex + sampleLength)
    guard startIndex < endIndex else {
      return
    }

    let rate = Double(sampleRate)
    let twoPi = 2.0 * Double.pi
    let tailFade = min(0.06, duration * 0.2)

    for index in startIndex..<endIndex {
      let localTime = Double(index - startIndex) / rate
      let attackGain: Double
      if localTime < attack {
        attackGain = 0.5 - (0.5 * cos(.pi * (localTime / max(0.0005, attack))))
      } else {
        attackGain = 1.0
      }

      let remaining = duration - localTime
      let releaseGain: Double
      if remaining < tailFade {
        releaseGain = max(0.0, remaining / max(0.0005, tailFade))
      } else {
        releaseGain = 1.0
      }

      let envelope = attackGain * releaseGain * exp(-localTime * decayRate)
      var harmonicSum = 0.0
      for harmonicIndex in 0..<overtones.count {
        let harmonicNumber = Double(harmonicIndex + 1)
        harmonicSum += overtones[harmonicIndex] * sin(twoPi * frequency * harmonicNumber * localTime)
      }

      buffer[index] += harmonicSum * envelope * amplitude
    }
  }

  private static func addPadTone(
    to buffer: inout [Double],
    frequency: Double,
    startTime: TimeInterval,
    duration: TimeInterval,
    amplitude: Double
  ) {
    let startIndex = max(0, Int((startTime * Double(sampleRate)).rounded()))
    let sampleLength = Int((duration * Double(sampleRate)).rounded())
    let endIndex = min(buffer.count, startIndex + sampleLength)
    guard startIndex < endIndex else {
      return
    }

    let rate = Double(sampleRate)
    let twoPi = 2.0 * Double.pi
    for index in startIndex..<endIndex {
      let localTime = Double(index - startIndex) / rate
      let progress = max(0.0, min(1.0, localTime / max(0.001, duration)))
      let envelope = 0.5 - (0.5 * cos(twoPi * progress))
      let fundamental = sin(twoPi * frequency * localTime)
      let subWarmth = 0.18 * sin(twoPi * (frequency * 0.5) * localTime)
      buffer[index] += (fundamental + subWarmth) * envelope * amplitude
    }
  }

  static func encodeWavePCM16(samples: [Float], sampleRate: Int) -> Data {
    return samples.withUnsafeBufferPointer { source in
      return encodeWavePCM16(
        sampleCount: samples.count,
        sampleRate: sampleRate
      ) { index in
        return source[index]
      }
    }
  }

  private static func encodeWavePCM16(
    sampleCount: Int,
    sampleRate: Int,
    sampleAt: (Int) -> Float
  ) -> Data {
    let numChannels: UInt16 = 1
    let bitsPerSample: UInt16 = 16
    let blockAlign = numChannels * (bitsPerSample / 8)
    let byteRate = UInt32(sampleRate) * UInt32(blockAlign)
    let dataSize = UInt32(sampleCount * Int(blockAlign))
    let chunkSize = UInt32(36) + dataSize
    let totalBytes = 44 + Int(dataSize)

    var data = Data(count: totalBytes)
    data.withUnsafeMutableBytes { rawBuffer in
      guard let base = rawBuffer.baseAddress?.assumingMemoryBound(to: UInt8.self) else {
        return
      }

      writeASCII4(0x52, 0x49, 0x46, 0x46, to: base, at: 0)
      writeUInt32LE(chunkSize, to: base, at: 4)
      writeASCII4(0x57, 0x41, 0x56, 0x45, to: base, at: 8)
      writeASCII4(0x66, 0x6D, 0x74, 0x20, to: base, at: 12)
      writeUInt32LE(16, to: base, at: 16)
      writeUInt16LE(1, to: base, at: 20)
      writeUInt16LE(numChannels, to: base, at: 22)
      writeUInt32LE(UInt32(sampleRate), to: base, at: 24)
      writeUInt32LE(byteRate, to: base, at: 28)
      writeUInt16LE(blockAlign, to: base, at: 32)
      writeUInt16LE(bitsPerSample, to: base, at: 34)
      writeASCII4(0x64, 0x61, 0x74, 0x61, to: base, at: 36)
      writeUInt32LE(dataSize, to: base, at: 40)

      var offset = 44
      for index in 0..<sampleCount {
        let sample = sampleAt(index)
        let clamped = max(-1.0, min(1.0, sample))
        let pcm = Int16((clamped * 32767.0).rounded())
        writeUInt16LE(UInt16(bitPattern: pcm), to: base, at: offset)
        offset += 2
      }
    }

    return data
  }

  private static func writeASCII4(
    _ b0: UInt8,
    _ b1: UInt8,
    _ b2: UInt8,
    _ b3: UInt8,
    to base: UnsafeMutablePointer<UInt8>,
    at offset: Int
  ) {
    base[offset] = b0
    base[offset + 1] = b1
    base[offset + 2] = b2
    base[offset + 3] = b3
  }

  private static func writeUInt16LE(
    _ value: UInt16,
    to base: UnsafeMutablePointer<UInt8>,
    at offset: Int
  ) {
    let little = value.littleEndian
    base[offset] = UInt8(truncatingIfNeeded: little)
    base[offset + 1] = UInt8(truncatingIfNeeded: little >> 8)
  }

  private static func writeUInt32LE(
    _ value: UInt32,
    to base: UnsafeMutablePointer<UInt8>,
    at offset: Int
  ) {
    let little = value.littleEndian
    base[offset] = UInt8(truncatingIfNeeded: little)
    base[offset + 1] = UInt8(truncatingIfNeeded: little >> 8)
    base[offset + 2] = UInt8(truncatingIfNeeded: little >> 16)
    base[offset + 3] = UInt8(truncatingIfNeeded: little >> 24)
  }
}

// MARK: - Custom Audio File Importing

/// Metadata describing a validated custom audio file staged inside the App Group container.
public nonisolated struct ImportedAudioFile: Sendable, Equatable {
  public let stagedURL: URL
  public let displayName: String

  public init(stagedURL: URL, displayName: String) {
    self.stagedURL = stagedURL
    self.displayName = displayName
  }
}

/// Errors produced when validating or copying a user-picked background audio file.
public nonisolated enum AudioImportError: LocalizedError, Sendable, Equatable {
  case unreadableAudioFile

  public var errorDescription: String? {
    switch self {
    case .unreadableAudioFile:
      "The selected audio file could not be loaded. Choose a standard audio file such as MP3, M4A, WAV, or AAC."
    }
  }
}

/// Protocol abstracting custom audio staging for deterministic `ShareExtensionViewModel` testing.
public nonisolated protocol AudioFileImporting: Sendable {
  func importAudioFile(from sourceURL: URL) async throws -> ImportedAudioFile
  func refreshHeartbeat(for stagedURL: URL)
  func cleanupImportedAudioFile(at stagedURL: URL)
}

/// Safely copies a document-picker audio file into `MontageInput/Music-<UUID>/` with active
/// session protection, validates it via `AVURLAsset`, and deletes it cleanly when replaced or done.
public nonisolated final class StagedAudioFileImporter: AudioFileImporting {
  public static let shared = StagedAudioFileImporter()
  public static let directoryPrefix = "Music-"
  public static let minimumAudioDurationSeconds: TimeInterval = 0.25
  private static let allowedExtensions: Set<String> = [
    "m4a",
    "mp3",
    "wav",
    "aac",
    "caf",
    "aiff",
    "aif",
    "flac",
  ]

  public init() {}

  public func importAudioFile(from sourceURL: URL) async throws -> ImportedAudioFile {
    try Task.checkCancellation()

    let didStartAccess = sourceURL.startAccessingSecurityScopedResource()
    defer {
      if didStartAccess {
        sourceURL.stopAccessingSecurityScopedResource()
      }
    }

    let displayName = Self.sanitizedDisplayName(from: sourceURL)
    let ext = Self.sanitizedExtension(from: sourceURL)

    let inputRoot = VideoMergeEngine.inputStagingRootURL
    try VideoMergeEngine.ensureStagingDirectoryExists(at: inputRoot)

    let musicDir = inputRoot.appendingPathComponent(
      "\(Self.directoryPrefix)\(UUID().uuidString)",
      isDirectory: true
    )
    try FileManager.default.createDirectory(at: musicDir, withIntermediateDirectories: true)
    VideoMergeEngine.registerActiveSessionDirectory(musicDir)

    let stagedURL = musicDir.appendingPathComponent("custom_music.\(ext)")
    do {
      try FileManager.default.copyItem(at: sourceURL, to: stagedURL)
    } catch {
      cleanupImportedAudioFile(at: stagedURL)
      throw AudioImportError.unreadableAudioFile
    }

    Self.removeDocumentPickerInboxCopyIfNeeded(at: sourceURL)

    do {
      try Task.checkCancellation()
      let asset = AVURLAsset(url: stagedURL)
      let audioTracks = try await asset.loadTracks(withMediaType: .audio)
      let duration = try await asset.load(.duration)
      try Task.checkCancellation()

      guard
        !audioTracks.isEmpty,
        duration.isValid,
        duration.isNumeric,
        duration.seconds >= Self.minimumAudioDurationSeconds
      else {
        cleanupImportedAudioFile(at: stagedURL)
        throw AudioImportError.unreadableAudioFile
      }
    } catch is CancellationError {
      cleanupImportedAudioFile(at: stagedURL)
      throw CancellationError()
    } catch let importError as AudioImportError {
      cleanupImportedAudioFile(at: stagedURL)
      throw importError
    } catch {
      cleanupImportedAudioFile(at: stagedURL)
      throw AudioImportError.unreadableAudioFile
    }

    VideoMergeEngine.writeSessionHeartbeat(in: musicDir)
    return ImportedAudioFile(stagedURL: stagedURL, displayName: displayName)
  }

  public func refreshHeartbeat(for stagedURL: URL) {
    let parentDir = stagedURL.deletingLastPathComponent()
    guard
      parentDir.pathComponents.contains(VideoMergeEngine.inputDirectoryName),
      parentDir.lastPathComponent.hasPrefix(Self.directoryPrefix)
    else {
      return
    }

    VideoMergeEngine.writeSessionHeartbeat(in: parentDir)
  }

  public func cleanupImportedAudioFile(at stagedURL: URL) {
    let parentDir = stagedURL.deletingLastPathComponent()
    guard
      parentDir.pathComponents.contains(VideoMergeEngine.inputDirectoryName),
      parentDir.lastPathComponent.hasPrefix(Self.directoryPrefix)
    else {
      return
    }

    VideoMergeEngine.unregisterActiveSessionDirectory(parentDir)
    try? FileManager.default.removeItem(at: parentDir)
  }

  static func sanitizedDisplayName(from url: URL) -> String {
    let rawName = url.deletingPathExtension().lastPathComponent
    let cleanedScalars = rawName.unicodeScalars.filter { scalar in
      if CharacterSet.controlCharacters.contains(scalar) {
        return false
      } else {
        return true
      }
    }
    let trimmed = String(String.UnicodeScalarView(cleanedScalars))
      .trimmingCharacters(in: .whitespacesAndNewlines)
    if trimmed.isEmpty {
      return "Custom Audio"
    }

    return String(trimmed.prefix(48))
  }

  private static func sanitizedExtension(from url: URL) -> String {
    let rawExtension = url.pathExtension.lowercased()
    if allowedExtensions.contains(rawExtension) {
      return rawExtension
    } else {
      return "m4a"
    }
  }

  private static func removeDocumentPickerInboxCopyIfNeeded(at sourceURL: URL) {
    let tempPath = FileManager.default.temporaryDirectory.standardizedFileURL.path
    let sourcePath = sourceURL.standardizedFileURL.path
    let parentName = sourceURL.deletingLastPathComponent().lastPathComponent
    if sourcePath.hasPrefix(tempPath), parentName.hasSuffix("-Inbox") {
      try? FileManager.default.removeItem(at: sourceURL)
    }
  }
}

// MARK: - Auto-Ducking Volume Envelope Planner

/// Deterministic, non-overlapping `AVAudioMix` ramp generator for background music beds with
/// automatic pre-roll ducking, gap bridging, and clean end fade-outs.
public nonisolated enum BackgroundMusicDuckingPlanner {
  public static let binDuration: TimeInterval = 0.25
  public static let unduckedVolumeWithForegroundAudio: Float = 0.22
  public static let unduckedVolumeSilentMontage: Float = 0.35
  public static let duckedVolume: Float = 0.065
  public static let fadeInDuration: TimeInterval = 0.25
  public static let duckAttackDuration: TimeInterval = 0.25
  public static let duckReleaseDuration: TimeInterval = 0.60
  public static let endFadeOutDuration: TimeInterval = 1.5
  public static let preRollBins = 1
  public static let holdBins = 3
  public static let bridgedGapBins = 4

  public nonisolated struct VolumeRampSegment: Sendable, Equatable {
    public let timeRange: CMTimeRange
    public let startVolume: Float
    public let endVolume: Float

    public init(timeRange: CMTimeRange, startVolume: Float, endVolume: Float) {
      self.timeRange = timeRange
      self.startVolume = startVolume
      self.endVolume = endVolume
    }
  }

  /// Expands raw vocal activity bins with pre-roll, hold, and short-gap bridging so ducking
  /// never pumps awkwardly between words or pauses.
  public static func smoothedVocalBins(from rawBins: [Bool]) -> [Bool] {
    guard !rawBins.isEmpty else {
      return []
    }

    var expanded = Array(repeating: false, count: rawBins.count)
    for index in 0..<rawBins.count where rawBins[index] {
      let start = max(0, index - preRollBins)
      let end = min(rawBins.count - 1, index + holdBins)
      for mark in start...end {
        expanded[mark] = true
      }
    }

    // Bridge short inactive gaps surrounded by active vocal spans.
    var index = 0
    while index < expanded.count {
      if expanded[index] {
        index += 1
        continue
      }

      let gapStart = index
      while index < expanded.count, !expanded[index] {
        index += 1
      }

      let gapLength = index - gapStart
      let hasActiveBefore = gapStart > 0 && expanded[gapStart - 1]
      let hasActiveAfter = index < expanded.count && expanded[index]
      if hasActiveBefore && hasActiveAfter && gapLength <= bridgedGapBins {
        for fill in gapStart..<index {
          expanded[fill] = true
        }
      }
    }

    return expanded
  }

  /// Builds strictly non-overlapping `CMTimeRange` volume ramps over `0..<totalDuration`.
  public static func buildVolumeRamps(
    totalDuration: TimeInterval,
    rawVocalActiveBins: [Bool],
    hasForegroundAudioTracks: Bool,
    timescale: CMTimeScale = MergeConfiguration.compositionTimescale
  ) -> (initialVolume: Float, ramps: [VolumeRampSegment]) {
    guard totalDuration.isFinite, totalDuration > 0.05 else {
      return (0.0, [])
    }

    let safeTimescale = max(1, timescale)
    let totalTicks = max(2, Int64((totalDuration * Double(safeTimescale)).rounded()))
    let fadeOutSeconds = min(endFadeOutDuration, max(0.15, totalDuration * 0.45))
    let fadeOutTicks = max(1, min(totalTicks - 1, Int64((fadeOutSeconds * Double(safeTimescale)).rounded())))
    let fadeOutStartTick = totalTicks - fadeOutTicks
    let fadeInTicks = max(
      1,
      min(fadeOutStartTick, Int64((fadeInDuration * Double(safeTimescale)).rounded()))
    )

    if !hasForegroundAudioTracks {
      let baseVolume = unduckedVolumeSilentMontage
      var ramps: [VolumeRampSegment] = []
      if fadeInTicks > 0 {
        ramps.append(
          makeRamp(
            startTick: 0,
            endTick: fadeInTicks,
            startVolume: 0.0,
            endVolume: baseVolume,
            timescale: safeTimescale
          )
        )
      }

      if fadeOutStartTick > fadeInTicks {
        ramps.append(
          makeRamp(
            startTick: fadeInTicks,
            endTick: fadeOutStartTick,
            startVolume: baseVolume,
            endVolume: baseVolume,
            timescale: safeTimescale
          )
        )
      }

      ramps.append(
        makeRamp(
          startTick: fadeOutStartTick,
          endTick: totalTicks,
          startVolume: baseVolume,
          endVolume: 0.0,
          timescale: safeTimescale
        )
      )
      return (0.0, ramps)
    }

    let smoothed = smoothedVocalBins(from: rawVocalActiveBins)
    let initialTargetVolume: Float
    if smoothed.first == true {
      initialTargetVolume = duckedVolume
    } else {
      initialTargetVolume = unduckedVolumeWithForegroundAudio
    }

    // Collect strictly increasing integer-tick keyframes up to fadeOutStartTick.
    var keyframes: [(tick: Int64, volume: Float)] = [
      (0, 0.0),
      (fadeInTicks, initialTargetVolume),
    ]

    let attackTicks = max(1, Int64((duckAttackDuration * Double(safeTimescale)).rounded()))
    let releaseTicks = max(1, Int64((duckReleaseDuration * Double(safeTimescale)).rounded()))

    if !smoothed.isEmpty, fadeInTicks < fadeOutStartTick {
      var previousState = smoothed[0]
      for binIndex in 1..<smoothed.count {
        let currentState = smoothed[binIndex]
        if currentState == previousState {
          continue
        }

        previousState = currentState
        let transitionStart = Int64((Double(binIndex) * binDuration * Double(safeTimescale)).rounded())
        guard transitionStart > keyframes[keyframes.count - 1].tick else {
          continue
        }

        guard transitionStart < fadeOutStartTick else {
          break
        }

        let currentLevel = keyframes[keyframes.count - 1].volume
        if currentState {
          let endTick = min(fadeOutStartTick, transitionStart + attackTicks)
          if transitionStart > keyframes[keyframes.count - 1].tick {
            keyframes.append((transitionStart, currentLevel))
          }

          if endTick > keyframes[keyframes.count - 1].tick {
            keyframes.append((endTick, duckedVolume))
          }
        } else {
          let endTick = min(fadeOutStartTick, transitionStart + releaseTicks)
          if transitionStart > keyframes[keyframes.count - 1].tick {
            keyframes.append((transitionStart, currentLevel))
          }

          if endTick > keyframes[keyframes.count - 1].tick {
            keyframes.append((endTick, unduckedVolumeWithForegroundAudio))
          }
        }
      }
    }

    let finalVolumeBeforeFade = keyframes[keyframes.count - 1].volume
    if fadeOutStartTick > keyframes[keyframes.count - 1].tick {
      keyframes.append((fadeOutStartTick, finalVolumeBeforeFade))
    }

    if totalTicks > keyframes[keyframes.count - 1].tick {
      keyframes.append((totalTicks, 0.0))
    }

    var ramps: [VolumeRampSegment] = []
    ramps.reserveCapacity(max(0, keyframes.count - 1))
    for index in 0..<(keyframes.count - 1) {
      let start = keyframes[index]
      let end = keyframes[index + 1]
      guard end.tick > start.tick else {
        continue
      }

      ramps.append(
        makeRamp(
          startTick: start.tick,
          endTick: end.tick,
          startVolume: start.volume,
          endVolume: end.volume,
          timescale: safeTimescale
        )
      )
    }

    return (0.0, ramps)
  }

  private static func makeRamp(
    startTick: Int64,
    endTick: Int64,
    startVolume: Float,
    endVolume: Float,
    timescale: CMTimeScale
  ) -> VolumeRampSegment {
    let startTime = CMTime(value: startTick, timescale: timescale)
    let duration = CMTime(value: max(1, endTick - startTick), timescale: timescale)
    return VolumeRampSegment(
      timeRange: CMTimeRange(start: startTime, duration: duration),
      startVolume: max(0.0, min(1.0, startVolume)),
      endVolume: max(0.0, min(1.0, endVolume))
    )
  }
}

// MARK: - Staged Media File Stamp & Bounded LRU Cache

/// Identifies a specific immutable revision of an on-disk staged media file so cached track
/// metadata, loudness measurements, and vocal source analyses automatically invalidate if a file
/// is modified or replaced at the same path.
nonisolated struct StagedMediaFileStamp: Hashable, Sendable {
  let canonicalPath: String
  let fileSize: UInt64
  let modificationDate: Date
  let inode: UInt64

  static func canonicalPath(for fileURL: URL) -> String {
    var current = fileURL.standardizedFileURL
    var trailingComponents: [String] = []
    while !FileManager.default.fileExists(atPath: current.path) {
      let component = current.lastPathComponent
      if current.path == "/" || current.path.isEmpty || component.isEmpty || component == "/" {
        break
      }

      let parent = current.deletingLastPathComponent().standardizedFileURL
      if parent.path == current.path {
        break
      }

      trailingComponents.append(component)
      current = parent
    }

    var resolved = current.resolvingSymlinksInPath()
    for component in trailingComponents.reversed() {
      resolved.appendPathComponent(component)
    }

    return resolved.standardizedFileURL.path
  }

  static func resolve(for fileURL: URL) -> StagedMediaFileStamp? {
    guard fileURL.isFileURL else {
      return nil
    }

    let resolvedPath = canonicalPath(for: fileURL)
    guard
      let attributes = try? FileManager.default.attributesOfItem(atPath: resolvedPath),
      let sizeNumber = attributes[.size] as? NSNumber,
      let modificationDate = attributes[.modificationDate] as? Date
    else {
      return nil
    }

    let rawSize = sizeNumber.int64Value
    guard rawSize >= 0 else {
      return nil
    }

    let inodeNumber = attributes[.systemFileNumber] as? NSNumber
    let inode = inodeNumber?.uint64Value ?? 0
    return StagedMediaFileStamp(
      canonicalPath: resolvedPath,
      fileSize: UInt64(rawSize),
      modificationDate: modificationDate,
      inode: inode
    )
  }

  func matchesPathOrDirectory(_ targetCanonicalPath: String) -> Bool {
    if canonicalPath == targetCanonicalPath {
      return true
    }

    let directoryPrefix: String
    if targetCanonicalPath.hasSuffix("/") {
      directoryPrefix = targetCanonicalPath
    } else {
      directoryPrefix = targetCanonicalPath + "/"
    }

    return canonicalPath.hasPrefix(directoryPrefix)
  }
}

/// Thread-safe, bounded LRU cache used to memoize compact media metadata and audio analyses across
/// live preview rebuilds and final export within a Share Sheet or host app session.
nonisolated final class BoundedMediaAnalysisCache<Key: Hashable & Sendable, Value>:
  @unchecked Sendable
{
  private nonisolated struct CacheEntry {
    let value: Value
    var hitCount: Int
  }

  nonisolated struct ScopedCacheStats: Sendable, Equatable {
    let entryCount: Int
    let hitCount: Int
  }

  private let maxEntries: Int
  private let lock = NSLock()
  private var entriesByKey: [Key: CacheEntry] = [:]
  private var accessOrder: [Key] = []

  init(maxEntries: Int = 64) {
    self.maxEntries = max(1, maxEntries)
  }

  var count: Int {
    return lock.withLock {
      return entriesByKey.count
    }
  }

  func stats(where predicate: (Key) -> Bool) -> ScopedCacheStats {
    return lock.withLock {
      var matchingEntries = 0
      var matchingHits = 0
      for (key, entry) in entriesByKey where predicate(key) {
        matchingEntries += 1
        matchingHits += entry.hitCount
      }

      return ScopedCacheStats(entryCount: matchingEntries, hitCount: matchingHits)
    }
  }

  func value(for key: Key) -> Value? {
    return lock.withLock {
      guard var entry = entriesByKey[key] else {
        return nil
      }

      entry.hitCount += 1
      entriesByKey[key] = entry
      if let existingIndex = accessOrder.firstIndex(of: key) {
        accessOrder.remove(at: existingIndex)
      }

      accessOrder.append(key)
      return entry.value
    }
  }

  func insert(_ value: Value, for key: Key) {
    lock.withLock {
      let preservedHits = entriesByKey[key]?.hitCount ?? 0
      if let existingIndex = accessOrder.firstIndex(of: key) {
        accessOrder.remove(at: existingIndex)
      } else if accessOrder.count >= maxEntries, !accessOrder.isEmpty {
        let evictedKey = accessOrder.removeFirst()
        entriesByKey.removeValue(forKey: evictedKey)
      }

      entriesByKey[key] = CacheEntry(value: value, hitCount: preservedHits)
      accessOrder.append(key)
    }
  }

  func evictEntries(where shouldEvict: (Key) -> Bool) {
    lock.withLock {
      var retainedOrder: [Key] = []
      retainedOrder.reserveCapacity(accessOrder.count)
      for key in accessOrder {
        if shouldEvict(key) {
          entriesByKey.removeValue(forKey: key)
        } else {
          retainedOrder.append(key)
        }
      }

      accessOrder = retainedOrder
    }
  }

  func removeAll() {
    lock.withLock {
      entriesByKey.removeAll()
      accessOrder.removeAll()
    }
  }
}

// MARK: - Foreground Vocal Activity Detector

/// Sequential, low-memory foreground audio analyzer combining 16 kHz mono Float32 PCM loudness
/// with Apple's `SoundAnalysis` classifier to drive automatic background music ducking.
public nonisolated enum BackgroundMusicVocalDetector {
  public nonisolated struct ClipAudioInput: @unchecked Sendable {
    public let asset: AVAsset
    public let audioTrack: AVAssetTrack
    public let sourceTimeRange: CMTimeRange
    public let scaledSegments: [TimeScaledSegment]?
    public let timelineRange: CMTimeRange
    public let linearGain: Float
    let fileStamp: StagedMediaFileStamp?

    public init(
      asset: AVAsset,
      audioTrack: AVAssetTrack,
      sourceTimeRange: CMTimeRange,
      scaledSegments: [TimeScaledSegment]?,
      timelineRange: CMTimeRange,
      linearGain: Float
    ) {
      self.asset = asset
      self.audioTrack = audioTrack
      self.sourceTimeRange = sourceTimeRange
      self.scaledSegments = scaledSegments
      self.timelineRange = timelineRange
      self.linearGain = linearGain
      self.fileStamp = nil
    }

    init(
      asset: AVAsset,
      audioTrack: AVAssetTrack,
      sourceTimeRange: CMTimeRange,
      scaledSegments: [TimeScaledSegment]?,
      timelineRange: CMTimeRange,
      linearGain: Float,
      fileStamp: StagedMediaFileStamp?
    ) {
      self.asset = asset
      self.audioTrack = audioTrack
      self.sourceTimeRange = sourceTimeRange
      self.scaledSegments = scaledSegments
      self.timelineRange = timelineRange
      self.linearGain = linearGain
      self.fileStamp = fileStamp
    }
  }

  nonisolated struct SourceEnergyChunk: Sendable, Equatable {
    let startFrame16k: Int32
    let sampleCount: Int32
    let unscaledMeanSquare: Double
  }

  nonisolated struct VocalSourceInterval: Sendable, Equatable {
    let startSourceSeconds: TimeInterval
    let endSourceSeconds: TimeInterval
  }

  nonisolated struct CachedVocalSourceAnalysis: Sendable, Equatable {
    let chunks: [SourceEnergyChunk]
    let vocalIntervals: [VocalSourceInterval]
  }

  nonisolated struct VocalSourceCacheKey: Hashable, Sendable {
    let fileStamp: StagedMediaFileStamp
    let sourceStartTick600: Int64
    let sourceDurationTick600: Int64
    let maxSourceFrames16k: Int64
  }

  static let sourceAnalysisCache = BoundedMediaAnalysisCache<
    VocalSourceCacheKey,
    CachedVocalSourceAnalysis
  >(maxEntries: 64)

  static func evictCachedAnalyses(matchingPath targetCanonicalPath: String) {
    sourceAnalysisCache.evictEntries { key in
      return key.fileStamp.matchesPathOrDirectory(targetCanonicalPath)
    }
  }

  static func cacheStats(
    for fileOrDirectoryURL: URL
  ) -> BoundedMediaAnalysisCache<VocalSourceCacheKey, CachedVocalSourceAnalysis>.ScopedCacheStats {
    let canonical = StagedMediaFileStamp.canonicalPath(for: fileOrDirectoryURL)
    return sourceAnalysisCache.stats { key in
      return key.fileStamp.matchesPathOrDirectory(canonical)
    }
  }

  static func clearSourceAnalysisCache() {
    sourceAnalysisCache.removeAll()
  }

  public static let audioSampleRate: Double = 16_000
  public static let chunkSampleCount = 4096
  public static let maxClipAnalysisDuration: TimeInterval = 120.0
  public static let minimumSoundConfidence: Double = 0.18
  public static let vocalNoiseGateDBFS: Double = -40.0
  public static let loudForegroundDBFS: Double = -22.0

  private static let vocalKeywords: [String] = [
    "speech",
    "talking",
    "conversation",
    "narration",
    "babbling",
    "child",
    "kid",
    "baby",
    "laughter",
    "laugh",
    "giggle",
    "chuckle",
    "cheering",
    "cheer",
    "applause",
    "clap",
    "singing",
    "sing",
    "shout",
    "yell",
    "scream",
    "crying",
    "cry",
    "gasp",
  ]

  public static func detectVocalActiveBins(
    for clips: [ClipAudioInput],
    totalDuration: TimeInterval
  ) async throws -> [Bool] {
    return try await detectVocalActiveBins(
      for: clips,
      totalDuration: totalDuration,
      useCache: true
    )
  }

  static func detectVocalActiveBins(
    for clips: [ClipAudioInput],
    totalDuration: TimeInterval,
    useCache: Bool
  ) async throws -> [Bool] {
    guard totalDuration.isFinite, totalDuration > 0, !clips.isEmpty else {
      return []
    }

    let binCount = max(1, Int(ceil(totalDuration / BackgroundMusicDuckingPlanner.binDuration)))
    var activeBins = Array(repeating: false, count: binCount)

    for clip in clips {
      try Task.checkCancellation()
      try analyzeClip(
        clip,
        binCount: binCount,
        totalDuration: totalDuration,
        useCache: useCache,
        into: &activeBins
      )
    }

    return activeBins
  }

  static func isVocalClassification(identifier: String, confidence: Double) -> Bool {
    guard confidence.isFinite, confidence >= minimumSoundConfidence else {
      return false
    }

    let normalized = identifier.lowercased()
    for keyword in vocalKeywords {
      if normalized.contains(keyword) {
        return true
      }
    }

    return false
  }

  private static func analyzeClip(
    _ clip: ClipAudioInput,
    binCount: Int,
    totalDuration: TimeInterval,
    useCache: Bool,
    into activeBins: inout [Bool]
  ) throws {
    let timelineStart = max(0, clip.timelineRange.start.seconds)
    let timelineEnd = min(totalDuration, max(timelineStart, clip.timelineRange.end.seconds))
    guard timelineEnd > timelineStart + 0.01 else {
      return
    }

    let keptPlaybackDuration = timelineEnd - timelineStart
    let keptSourceLimit = Self.sourceOffset(
      forPlaybackOffset: keptPlaybackDuration,
      scaledSegments: clip.scaledSegments
    )
    let sourceDuration = min(
      maxClipAnalysisDuration,
      min(max(0, clip.sourceTimeRange.duration.seconds), keptSourceLimit)
    )
    guard sourceDuration > 0.05 else {
      return
    }

    let quantizedSourceDuration = CMTime(
      seconds: sourceDuration,
      preferredTimescale: MergeConfiguration.compositionTimescale
    )
    let maxSourceFrames = AVAudioFramePosition(
      max(1, Int64(ceil(sourceDuration * audioSampleRate)))
    )

    let resolvedStamp: StagedMediaFileStamp?
    if let explicitStamp = clip.fileStamp {
      resolvedStamp = explicitStamp
    } else if let urlAsset = clip.asset as? AVURLAsset {
      resolvedStamp = StagedMediaFileStamp.resolve(for: urlAsset.url)
    } else {
      resolvedStamp = nil
    }

    var cacheKey: VocalSourceCacheKey?
    if let resolvedStamp {
      let start600 = CMTimeConvertScale(
        clip.sourceTimeRange.start,
        timescale: MergeConfiguration.compositionTimescale,
        method: .roundHalfAwayFromZero
      )
      let duration600 = CMTimeConvertScale(
        quantizedSourceDuration,
        timescale: MergeConfiguration.compositionTimescale,
        method: .roundHalfAwayFromZero
      )
      if start600.isValid, duration600.isValid {
        cacheKey = VocalSourceCacheKey(
          fileStamp: resolvedStamp,
          sourceStartTick600: start600.value,
          sourceDurationTick600: duration600.value,
          maxSourceFrames16k: Int64(maxSourceFrames)
        )
      }
    }

    let sourceAnalysis: CachedVocalSourceAnalysis
    if useCache, let cacheKey, let cached = sourceAnalysisCache.value(for: cacheKey) {
      sourceAnalysis = cached
    } else {
      guard
        let extracted = try extractSourceAnalysis(
          for: clip,
          sourceDuration: sourceDuration,
          quantizedSourceDuration: quantizedSourceDuration,
          maxSourceFrames: maxSourceFrames
        )
      else {
        return
      }

      try Task.checkCancellation()
      if useCache, let cacheKey {
        sourceAnalysisCache.insert(extracted, for: cacheKey)
      }

      sourceAnalysis = extracted
    }

    projectSourceAnalysis(
      sourceAnalysis,
      for: clip,
      sourceDuration: sourceDuration,
      timelineStart: timelineStart,
      timelineEnd: timelineEnd,
      binCount: binCount,
      into: &activeBins
    )
  }

  private static func extractSourceAnalysis(
    for clip: ClipAudioInput,
    sourceDuration: TimeInterval,
    quantizedSourceDuration: CMTime,
    maxSourceFrames: AVAudioFramePosition
  ) throws -> CachedVocalSourceAnalysis? {
    guard let reader = try? AVAssetReader(asset: clip.asset) else {
      return nil
    }

    reader.timeRange = CMTimeRange(
      start: clip.sourceTimeRange.start,
      duration: quantizedSourceDuration
    )

    let outputSettings: [String: Any] = [
      AVFormatIDKey: kAudioFormatLinearPCM,
      AVSampleRateKey: audioSampleRate,
      AVNumberOfChannelsKey: 1,
      AVLinearPCMBitDepthKey: 32,
      AVLinearPCMIsFloatKey: true,
      AVLinearPCMIsNonInterleaved: false,
      AVLinearPCMIsBigEndianKey: false,
    ]
    let trackOutput = AVAssetReaderTrackOutput(track: clip.audioTrack, outputSettings: outputSettings)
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
        sampleRate: audioSampleRate,
        channels: 1,
        interleaved: false
      )
    else {
      reader.cancelReading()
      return nil
    }

    let analyzer = SNAudioStreamAnalyzer(format: analysisFormat)
    let rawObserver = RawVocalSourceObserver()
    var hasSoundRequest = false
    if let request = try? SNClassifySoundRequest(classifierIdentifier: .version1) {
      request.windowDuration = CMTime(seconds: 0.75, preferredTimescale: 600)
      request.overlapFactor = 0.5
      if (try? analyzer.add(request, withObserver: rawObserver)) != nil {
        hasSoundRequest = true
      }
    }

    let estimatedChunks = max(1, Int(maxSourceFrames / 512) + 2)
    var chunks: [SourceEnergyChunk] = []
    chunks.reserveCapacity(estimatedChunks)

    var chunkBuffer: [Float] = []
    chunkBuffer.reserveCapacity(chunkSampleCount)
    var totalFramesProcessed: AVAudioFramePosition = 0

    let processChunk: ([Float], AVAudioFramePosition) -> Void = { samples, startFrame in
      guard !samples.isEmpty else {
        return
      }

      var validSampleCount = 0
      var sampleOffset = 0
      while sampleOffset < samples.count {
        let frameIndex = startFrame + AVAudioFramePosition(sampleOffset)
        let sourceSeconds = Double(frameIndex) / audioSampleRate
        guard sourceSeconds < sourceDuration else {
          break
        }

        let remaining = samples.count - sampleOffset
        let remainingBeforeCap = Int(
          max(
            1,
            Int64(ceil((sourceDuration - sourceSeconds) * audioSampleRate))
          )
        )
        let take = min(remaining, min(512, remainingBeforeCap))
        var unscaledSumSquares = 0.0
        for local in 0..<take {
          let sample = Double(samples[sampleOffset + local])
          unscaledSumSquares += sample * sample
        }

        let clampedStartFrame = Int32(clamping: frameIndex)
        let clampedTake = Int32(clamping: take)
        chunks.append(
          SourceEnergyChunk(
            startFrame16k: clampedStartFrame,
            sampleCount: clampedTake,
            unscaledMeanSquare: unscaledSumSquares / Double(take)
          )
        )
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

    var endedCleanly = true
    withExtendedLifetime(rawObserver) {
      while reader.status == .reading {
        if Task.isCancelled {
          reader.cancelReading()
          endedCleanly = false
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

              let needed = chunkSampleCount - chunkBuffer.count
              let available = min(floatCount - index, remainingAllowed)
              let copyCount = min(needed, available)
              let slice = UnsafeBufferPointer(
                start: floatPointer.advanced(by: index),
                count: copyCount
              )
              chunkBuffer.append(contentsOf: slice)
              index += copyCount

              if chunkBuffer.count == chunkSampleCount {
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

    if reader.status == .failed {
      endedCleanly = false
    }

    if reader.status == .reading {
      reader.cancelReading()
    }

    try Task.checkCancellation()
    guard endedCleanly else {
      return nil
    }

    return CachedVocalSourceAnalysis(
      chunks: chunks,
      vocalIntervals: rawObserver.snapshotIntervals()
    )
  }

  static func projectSourceAnalysis(
    _ analysis: CachedVocalSourceAnalysis,
    for clip: ClipAudioInput,
    sourceDuration: TimeInterval,
    timelineStart: TimeInterval,
    timelineEnd: TimeInterval,
    binCount: Int,
    into activeBins: inout [Bool]
  ) {
    guard binCount > 0, timelineEnd > timelineStart + 0.01 else {
      return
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

    let gainScale = Double(max(0.0, min(1.0, clip.linearGain)))
    let gainSquared = gainScale * gainScale

    for chunk in analysis.chunks {
      guard chunk.sampleCount > 0 else {
        continue
      }

      let sourceSeconds = Double(chunk.startFrame16k) / audioSampleRate
      guard sourceSeconds < sourceDuration else {
        break
      }

      let playbackOffset = Self.playbackOffset(
        forSourceSeconds: sourceSeconds,
        scaledSegments: clip.scaledSegments
      )
      let timelineSeconds = timelineStart + playbackOffset
      guard timelineSeconds < timelineEnd else {
        break
      }

      let binIndex = min(
        binCount - 1,
        max(0, Int(floor(timelineSeconds / BackgroundMusicDuckingPlanner.binDuration)))
      )
      let sampleCount = Int(chunk.sampleCount)
      rmsSums[binIndex] += chunk.unscaledMeanSquare * Double(sampleCount) * gainSquared
      rmsCounts[binIndex] += sampleCount
    }

    let observer = VocalDuckingSoundObserver(
      binCount: binCount,
      timelineStart: timelineStart,
      timelineEnd: timelineEnd,
      scaledSegments: clip.scaledSegments
    )
    for interval in analysis.vocalIntervals {
      observer.recordVocalSourceRange(
        startSource: interval.startSourceSeconds,
        endSource: interval.endSourceSeconds
      )
    }

    let vocalClassificationBins = observer.snapshotFlags()
    for index in 0..<binCount {
      let count = rmsCounts[index]
      guard count > 0 else {
        continue
      }

      let rms = sqrt(rmsSums[index] / Double(count))
      let dbfs = 20.0 * log10(max(1e-6, rms))
      if dbfs >= loudForegroundDBFS {
        activeBins[index] = true
      } else if vocalClassificationBins[index] && dbfs >= vocalNoiseGateDBFS {
        activeBins[index] = true
      }
    }
  }

  fileprivate static func playbackOffset(
    forSourceSeconds sourceSeconds: TimeInterval,
    scaledSegments: [TimeScaledSegment]?
  ) -> TimeInterval {
    guard let scaledSegments, !scaledSegments.isEmpty else {
      return max(0, sourceSeconds)
    }

    return TimeScaledSegment.targetOffset(forSourceOffset: sourceSeconds, in: scaledSegments)
  }

  private static func sourceOffset(
    forPlaybackOffset playbackOffset: TimeInterval,
    scaledSegments: [TimeScaledSegment]?
  ) -> TimeInterval {
    let clampedPlayback = max(0, playbackOffset)
    guard let scaledSegments, !scaledSegments.isEmpty else {
      return clampedPlayback
    }

    var sourceCursor: TimeInterval = 0
    var targetCursor: TimeInterval = 0
    for segment in scaledSegments {
      let segmentSource = max(0, segment.sourceRange.duration.seconds)
      let segmentTarget = max(0, segment.targetDuration.seconds)
      guard segmentSource > 0, segmentTarget > 0 else {
        continue
      }

      if clampedPlayback <= targetCursor + segmentTarget {
        let fraction = max(0, min(1, (clampedPlayback - targetCursor) / segmentTarget))
        return sourceCursor + (segmentSource * fraction)
      }

      sourceCursor += segmentSource
      targetCursor += segmentTarget
    }

    return sourceCursor
  }
}

nonisolated final class VocalDuckingSoundObserver: NSObject, SNResultsObserving,
  @unchecked Sendable
{
  private let lock = NSLock()
  private let binCount: Int
  private let timelineStart: TimeInterval
  private let timelineEnd: TimeInterval
  private let scaledSegments: [TimeScaledSegment]?
  private var flags: [Bool]

  init(
    binCount: Int,
    timelineStart: TimeInterval,
    timelineEnd: TimeInterval,
    scaledSegments: [TimeScaledSegment]?
  ) {
    self.binCount = max(1, binCount)
    self.timelineStart = timelineStart
    self.timelineEnd = timelineEnd
    self.scaledSegments = scaledSegments
    self.flags = Array(repeating: false, count: max(1, binCount))
    super.init()
  }

  func request(_ request: SNRequest, didProduce result: SNResult) {
    guard let classificationResult = result as? SNClassificationResult else {
      return
    }

    let hasVocal = classificationResult.classifications.contains { classification in
      return BackgroundMusicVocalDetector.isVocalClassification(
        identifier: classification.identifier,
        confidence: classification.confidence
      )
    }
    guard hasVocal else {
      return
    }

    let range = classificationResult.timeRange
    recordVocalSourceRange(
      startSource: range.start.seconds,
      endSource: range.end.seconds
    )
  }

  func recordVocalSourceRange(startSource rawStart: TimeInterval, endSource rawEnd: TimeInterval) {
    let startSource = max(0, rawStart)
    let endSource = max(startSource, rawEnd)
    let startPlayback = BackgroundMusicVocalDetector.playbackOffset(
      forSourceSeconds: startSource,
      scaledSegments: scaledSegments
    )
    let endPlayback = max(
      startPlayback,
      BackgroundMusicVocalDetector.playbackOffset(
        forSourceSeconds: endSource,
        scaledSegments: scaledSegments
      )
    )
    let rawOutputStart = timelineStart + startPlayback
    let rawOutputEnd = max(rawOutputStart, timelineStart + endPlayback)
    guard rawOutputStart < timelineEnd, rawOutputEnd > timelineStart else {
      return
    }

    let outputStart = max(timelineStart, rawOutputStart)
    let outputEnd = min(timelineEnd, rawOutputEnd)
    guard outputEnd > outputStart, outputEnd > timelineStart else {
      return
    }

    let firstIndex = max(
      0,
      Int(floor(outputStart / BackgroundMusicDuckingPlanner.binDuration))
    )
    let lastIndex = min(
      binCount - 1,
      Int(floor(max(outputStart, outputEnd - 0.0001) / BackgroundMusicDuckingPlanner.binDuration))
    )
    guard firstIndex <= lastIndex else {
      return
    }

    lock.withLock {
      for index in firstIndex...lastIndex {
        flags[index] = true
      }
    }
  }

  func request(_ request: SNRequest, didFailWithError error: Error) {
    // Gracefully fall back to RMS foreground loudness detection.
  }

  func requestDidComplete(_ request: SNRequest) {
    // No action needed.
  }

  func snapshotFlags() -> [Bool] {
    return lock.withLock {
      return flags
    }
  }
}

private nonisolated final class RawVocalSourceObserver: NSObject, SNResultsObserving,
  @unchecked Sendable
{
  private let lock = NSLock()
  private var intervals: [BackgroundMusicVocalDetector.VocalSourceInterval] = []

  func request(_ request: SNRequest, didProduce result: SNResult) {
    guard let classificationResult = result as? SNClassificationResult else {
      return
    }

    let hasVocal = classificationResult.classifications.contains { classification in
      return BackgroundMusicVocalDetector.isVocalClassification(
        identifier: classification.identifier,
        confidence: classification.confidence
      )
    }
    guard hasVocal else {
      return
    }

    let range = classificationResult.timeRange
    let startSource = max(0, range.start.seconds)
    let endSource = max(startSource, range.end.seconds)
    lock.withLock {
      intervals.append(
        BackgroundMusicVocalDetector.VocalSourceInterval(
          startSourceSeconds: startSource,
          endSourceSeconds: endSource
        )
      )
    }
  }

  func request(_ request: SNRequest, didFailWithError error: Error) {
    // Gracefully fall back to RMS foreground loudness detection.
  }

  func requestDidComplete(_ request: SNRequest) {
    // No action needed.
  }

  func snapshotIntervals() -> [BackgroundMusicVocalDetector.VocalSourceInterval] {
    return lock.withLock {
      return intervals
    }
  }
}
