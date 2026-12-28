import Foundation
import Testing

@testable import Montage

@Suite("MergePreset and PresetAudioStore")
@MainActor
struct MergePresetTests {

  private func makeIsolatedEnvironment() -> (
    defaults: UserDefaults,
    audioDir: URL,
    store: PresetAudioStore,
    cleanup: () -> Void
  ) {
    let suiteName = "com.sareshwala.faraaz.montage.tests.presets.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suiteName)!
    defaults.removePersistentDomain(forName: suiteName)

    let audioDir = FileManager.default.temporaryDirectory
      .appendingPathComponent("montage-preset-audio-test-\(UUID().uuidString)", isDirectory: true)
    let store = PresetAudioStore(directoryURL: audioDir)

    return (
      defaults,
      audioDir,
      store,
      {
        defaults.removePersistentDomain(forName: suiteName)
        try? FileManager.default.removeItem(at: audioDir)
      }
    )
  }

  private func writeSyntheticWave(to url: URL, durationSeconds: TimeInterval = 0.5) throws {
    let sampleRate = 16_000
    let count = Int((durationSeconds * Double(sampleRate)).rounded())
    let samples = (0..<count).map { index -> Float in
      let t = Double(index) / Double(sampleRate)
      return Float(0.4 * sin(2.0 * .pi * 440.0 * t))
    }
    let data = BackgroundMusicLibrary.encodeWavePCM16(samples: samples, sampleRate: sampleRate)
    try data.write(to: url, options: [.atomic])
  }

  @Test("AppSettings saves, updates, reloads, and deletes presets while validating summary copy")
  func presetPersistenceReloadAndSummaryCopy() {
    let (defaults, audioDir, store, cleanup) = makeIsolatedEnvironment()
    defer { cleanup() }

    let hostSettings = AppSettings(defaults: defaults, presetAudioStore: store)
    #expect(hostSettings.savedPresets.isEmpty)

    // Empty / whitespace-only names are rejected.
    #expect(hostSettings.savePreset(MergePreset(name: "   \n  ")) == false)
    #expect(hostSettings.savedPresets.isEmpty)

    let longRawName = "  " + String(repeating: "A", count: 55) + "\u{0007}  "
    let firstPreset = MergePreset(
      name: longRawName,
      transitionStyle: .crossDissolve,
      blurredBackgroundFillEnabled: false,
      dateAndLocationStampsEnabled: true,
      highlightMode: .threeSeconds,
      backgroundMusic: .builtIn(.sunnyUpbeat),
      autoTrimEnabled: true,
      autoTrimInterval: .fifteenSeconds,
      deleteSourceClipsAfterMerge: true
    )
    #expect(firstPreset.name.count == MergePreset.maxNameLength)
    #expect(hostSettings.savePreset(firstPreset) == true)
    expectValidUserFacingCopy(firstPreset.summaryLine)
    #expect(firstPreset.summaryLine.contains("Cross Dissolve"))
    #expect(firstPreset.summaryLine.contains("Highlight 3s"))
    #expect(firstPreset.summaryLine.contains("Sunny Upbeat"))
    #expect(firstPreset.summaryLine.contains("Auto-Trim 15s"))
    #expect(!firstPreset.summaryLine.contains("Chronological"))
    #expect(!firstPreset.summaryLine.contains("Selection Order"))
    #expect(firstPreset.summaryLine.contains("Stamps"))
    #expect(firstPreset.summaryLine.contains("Black Bars"))
    #expect(firstPreset.summaryLine.contains("Cleanup"))

    let defaultPreset = MergePreset(name: "Simple")
    #expect(hostSettings.savePreset(defaultPreset) == true)
    expectValidUserFacingCopy(defaultPreset.summaryLine)
    #expect(defaultPreset.summaryLine == "Instant Cuts")

    // Verify full configuration round-trip inherits caller's defaultClipOrder.
    let config = firstPreset.makeBaseConfiguration(
      presetAudioDirectoryURL: audioDir,
      defaultClipOrder: .chronological
    )
    #expect(config.defaultClipOrder == .chronological)
    #expect(
      firstPreset.makeBaseConfiguration(presetAudioDirectoryURL: audioDir).defaultClipOrder
        == .selectionOrder
    )
    #expect(config.transitionStyle == .crossDissolve)
    #expect(config.blurredBackgroundFillEnabled == false)
    #expect(config.dateAndLocationStampsEnabled == true)
    #expect(config.highlightMode == .threeSeconds)
    #expect(config.backgroundMusic == .builtIn(.sunnyUpbeat))
    #expect(config.autoTrimEnabled == true)
    #expect(config.autoTrimInterval == .fifteenSeconds)
    #expect(config.deleteSourceClipsAfterMerge == true)

    // Legacy JSON payloads with a persisted defaultClipOrder field decode cleanly.
    let legacyJSON = """
      {
        "id": "\(UUID().uuidString)",
        "name": "Legacy Trip",
        "defaultClipOrder": "chronological",
        "transitionStyle": "slide",
        "blurredBackgroundFillEnabled": true,
        "dateAndLocationStampsEnabled": false,
        "highlightMode": 5,
        "backgroundMusic": { "kind": "none" },
        "autoTrimEnabled": false,
        "autoTrimInterval": 30,
        "deleteSourceClipsAfterMerge": false
      }
      """
    let decodedLegacy = try? JSONDecoder().decode(MergePreset.self, from: Data(legacyJSON.utf8))
    #expect(decodedLegacy?.name == "Legacy Trip")
    #expect(decodedLegacy?.transitionStyle == .slide)
    #expect(decodedLegacy?.highlightMode == .fiveSeconds)

    // Reload from a separate AppSettings instance simulates Share Extension reading presets.
    let extensionSettings = AppSettings(defaults: defaults, presetAudioStore: store)
    #expect(extensionSettings.savedPresets.count == 2)
    #expect(extensionSettings.savedPresets[0] == firstPreset)

    // Update existing preset in place.
    var edited = firstPreset
    edited.name = "Trip Highlights"
    edited.transitionStyle = .dipToBlack
    #expect(hostSettings.savePreset(edited) == true)
    #expect(hostSettings.savedPresets.count == 2)

    extensionSettings.reload()
    #expect(extensionSettings.savedPresets[0].name == "Trip Highlights")
    #expect(extensionSettings.savedPresets[0].transitionStyle == .dipToBlack)

    // Delete by ID and by IndexSet.
    hostSettings.deletePreset(withID: firstPreset.id)
    #expect(hostSettings.savedPresets.map(\.id) == [defaultPreset.id])

    hostSettings.deletePresets(at: IndexSet(integer: 0))
    #expect(hostSettings.savedPresets.isEmpty)
  }

  @Test("PresetAudioStore resolves relative filenames safely and AppSettings prunes orphaned audio")
  func presetAudioStoreRelativeFilenameResolutionAndOrphanPruning() async throws {
    let (defaults, audioDir, store, cleanup) = makeIsolatedEnvironment()
    defer { cleanup() }

    let sourceDir = FileManager.default.temporaryDirectory
      .appendingPathComponent("montage-preset-src-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: sourceDir, withIntermediateDirectories: true)
    defer {
      try? FileManager.default.removeItem(at: sourceDir)
    }

    let sourceA = sourceDir.appendingPathComponent("Family Theme.wav")
    let sourceB = sourceDir.appendingPathComponent("Beach Vibe.wav")
    try writeSyntheticWave(to: sourceA)
    try writeSyntheticWave(to: sourceB)

    let settings = AppSettings(defaults: defaults, presetAudioStore: store)
    let importedA = try await store.importPresetAudio(from: sourceA)
    #expect(importedA.displayName == "Family Theme")
    #expect(!importedA.relativeFilename.contains("/"))

    let selectionA = PresetMusicSelection.customFile(
      relativeFilename: importedA.relativeFilename,
      displayName: importedA.displayName
    )

    // Relative filename resolution succeeds for existing files and rejects traversal/missing files.
    let resolvedA = selectionA.resolvedSelection(in: audioDir)
    #expect(resolvedA.isEnabled == true)
    #expect(resolvedA.displayName == "Family Theme")
    #expect(
      PresetMusicSelection.customFile(
        relativeFilename: "../escape.wav",
        displayName: "Bad"
      ).resolvedSelection(in: audioDir) == .none
    )
    #expect(
      PresetMusicSelection.customFile(
        relativeFilename: "missing.wav",
        displayName: "Missing"
      ).resolvedSelection(in: audioDir) == .none
    )

    // Codable round-trip preserves tagged structure cleanly.
    let encoded = try JSONEncoder().encode(selectionA)
    let decoded = try JSONDecoder().decode(PresetMusicSelection.self, from: encoded)
    #expect(decoded == selectionA)

    let presetA = MergePreset(name: "Preset A", backgroundMusic: selectionA)
    #expect(settings.savePreset(presetA) == true)

    let importedB = try await store.importPresetAudio(from: sourceB)
    #expect(importedB.displayName == "Beach Vibe")
    let selectionB = PresetMusicSelection.customFile(
      relativeFilename: importedB.relativeFilename,
      displayName: importedB.displayName
    )
    let presetB = MergePreset(name: "Preset B", backgroundMusic: selectionB)
    #expect(settings.savePreset(presetB) == true)

    let pathA = audioDir.appendingPathComponent(importedA.relativeFilename).path
    let pathB = audioDir.appendingPathComponent(importedB.relativeFilename).path
    #expect(FileManager.default.fileExists(atPath: pathA))
    #expect(FileManager.default.fileExists(atPath: pathB))

    // Deleting Preset A prunes A's file while preserving B's file.
    settings.deletePreset(withID: presetA.id)
    #expect(!FileManager.default.fileExists(atPath: pathA))
    #expect(FileManager.default.fileExists(atPath: pathB))

    // Updating Preset B to built-in music prunes B's custom audio file.
    var updatedB = presetB
    updatedB.backgroundMusic = .builtIn(.gentlePiano)
    #expect(settings.savePreset(updatedB) == true)
    #expect(!FileManager.default.fileExists(atPath: pathB))
  }
}
