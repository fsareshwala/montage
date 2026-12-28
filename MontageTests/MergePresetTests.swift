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

  @Test("PresetEditorViewModel and sheet dismissal clean up staged draft audio on swipe-down and in-flight cancellation while preserving saved preset audio")
  func presetEditorSwipeDownDismissalAndInFlightCancellationPruneDraftsPreservingSavedAudio()
    async throws
  {
    let (defaults, audioDir, store, cleanup) = makeIsolatedEnvironment()
    defer {
      cleanup()
    }

    let sourceDir = FileManager.default.temporaryDirectory
      .appendingPathComponent("montage-preset-draft-src-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: sourceDir, withIntermediateDirectories: true)
    defer {
      try? FileManager.default.removeItem(at: sourceDir)
    }

    let savedSource = sourceDir.appendingPathComponent("Saved Theme.wav")
    let draftSource1 = sourceDir.appendingPathComponent("Draft One.wav")
    let draftSource2 = sourceDir.appendingPathComponent("Draft Two.wav")
    let inFlightSource = sourceDir.appendingPathComponent("InFlight Draft.wav")
    try writeSyntheticWave(to: savedSource)
    try writeSyntheticWave(to: draftSource1)
    try writeSyntheticWave(to: draftSource2)
    try writeSyntheticWave(to: inFlightSource)

    let settings = AppSettings(defaults: defaults, presetAudioStore: store)
    let savedImported = try await store.importPresetAudio(from: savedSource)
    let savedPreset = MergePreset(
      name: "Saved Trip",
      backgroundMusic: .customFile(
        relativeFilename: savedImported.relativeFilename,
        displayName: savedImported.displayName
      )
    )
    #expect(settings.savePreset(savedPreset) == true)
    let savedAudioPath = audioDir.appendingPathComponent(savedImported.relativeFilename).path
    #expect(FileManager.default.fileExists(atPath: savedAudioPath) == true)

    // 1. New Preset session: stage two custom audio files, open AudioFilePickerView over the
    // editor (verifying no premature cleanup), then interactively swipe-dismiss without Cancel/Save.
    let newSession = PresetEditorSession.createNew(defaultSettings: settings)
    await newSession.viewModel.handlePickedAudioFile(draftSource1)?.value
    let firstDraftFilename = try #require(newSession.viewModel.backgroundMusic.customRelativeFilename)
    let firstDraftPath = audioDir.appendingPathComponent(firstDraftFilename).path
    #expect(FileManager.default.fileExists(atPath: firstDraftPath) == true)

    // Presenting AudioFilePickerView over PresetEditorView must NOT prune the active draft.
    newSession.viewModel.isShowingAudioPicker = true
    #expect(PresetEditorViewModel.hasActiveDraftSession == true)
    #expect(FileManager.default.fileExists(atPath: firstDraftPath) == true)

    await newSession.viewModel.handlePickedAudioFile(draftSource2)?.value
    let secondDraftFilename = try #require(
      newSession.viewModel.backgroundMusic.customRelativeFilename
    )
    let secondDraftPath = audioDir.appendingPathComponent(secondDraftFilename).path
    #expect(FileManager.default.fileExists(atPath: secondDraftPath) == true)

    // Interactive swipe-down dismissal triggers ContentView's sheet onDismiss handler without
    // tapping Cancel or Save.
    ContentView.completePresetEditorSheetDismissal(
      for: newSession.viewModel,
      settings: settings
    )
    #expect(FileManager.default.fileExists(atPath: firstDraftPath) == false)
    #expect(FileManager.default.fileExists(atPath: secondDraftPath) == false)
    #expect(FileManager.default.fileExists(atPath: savedAudioPath) == true)

    // 2. Edit Preset session: stage a replacement custom audio file on Saved Trip, then
    // swipe-dismiss without saving. Replacement draft is removed; Saved Trip's audio stays intact.
    let editSession = PresetEditorSession.edit(savedPreset, defaultSettings: settings)
    await editSession.viewModel.handlePickedAudioFile(draftSource1)?.value
    let replacementDraftFilename = try #require(
      editSession.viewModel.backgroundMusic.customRelativeFilename
    )
    let replacementDraftPath = audioDir.appendingPathComponent(replacementDraftFilename).path
    #expect(replacementDraftFilename != savedImported.relativeFilename)
    #expect(FileManager.default.fileExists(atPath: replacementDraftPath) == true)

    ContentView.completePresetEditorSheetDismissal(
      for: editSession.viewModel,
      settings: settings
    )
    #expect(FileManager.default.fileExists(atPath: replacementDraftPath) == false)
    #expect(FileManager.default.fileExists(atPath: savedAudioPath) == true)

    // 3. Swipe-down dismissal while audioImportTask is still running deletes the late-finishing
    // imported file and leaves zero orphans behind.
    let gatedStore = GatedPresetAudioStore(wrapping: store)
    let inFlightVM = PresetEditorViewModel(
      existingPreset: nil,
      defaultSettings: settings,
      presetAudioStore: gatedStore
    )
    let importTask = inFlightVM.handlePickedAudioFile(inFlightSource)
    await gatedStore.waitUntilCopyCompleted()
    #expect(inFlightVM.isImportingAudio == true)

    ContentView.completePresetEditorSheetDismissal(
      for: inFlightVM,
      settings: settings
    )
    gatedStore.releaseImportCompletion()
    await importTask?.value

    let remainingFiles = try FileManager.default.contentsOfDirectory(
      at: audioDir,
      includingPropertiesForKeys: nil,
      options: [.skipsHiddenFiles]
    ).map(\.lastPathComponent)
    #expect(remainingFiles == [savedImported.relativeFilename])
  }
}

private nonisolated final class GatedPresetAudioStore: PresetAudioStoring, @unchecked Sendable {
  private let wrapped: PresetAudioStore
  private let (copiedStream, copiedContinuation) = AsyncStream<Void>.makeStream()
  private let (releaseStream, releaseContinuation) = AsyncStream<Void>.makeStream()

  init(wrapping wrapped: PresetAudioStore) {
    self.wrapped = wrapped
  }

  var directoryURL: URL {
    return wrapped.directoryURL
  }

  func importPresetAudio(
    from sourceURL: URL
  ) async throws -> (relativeFilename: String, displayName: String) {
    let imported = try await wrapped.importPresetAudio(from: sourceURL)
    copiedContinuation.yield()
    var iterator = releaseStream.makeAsyncIterator()
    _ = await iterator.next()
    return imported
  }

  func deletePresetAudio(relativeFilename: String) {
    wrapped.deletePresetAudio(relativeFilename: relativeFilename)
  }

  func pruneUnreferencedFiles(referencedFilenames: Set<String>) {
    wrapped.pruneUnreferencedFiles(referencedFilenames: referencedFilenames)
  }

  func waitUntilCopyCompleted() async {
    var iterator = copiedStream.makeAsyncIterator()
    _ = await iterator.next()
  }

  func releaseImportCompletion() {
    releaseContinuation.yield()
  }
}
