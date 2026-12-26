import AppIntents
import Foundation
import UniformTypeIdentifiers

// MARK: - User-Facing Copy

/// Central registry of all Apple Shortcuts titles, descriptions, option labels, and errors so
/// `HostAppPresentationTests` validates wording constraints automatically.
nonisolated enum ShortcutContent {
  static let intentTitle = "Merge Media"
  static let intentDescription =
    "Combines videos, Live Photos, and photos into one montage video and outputs the merged file without modifying your Photo Library."
  static let mediaTitle = "Media"
  static let mediaDescription = "Videos, Live Photos, or photos to combine."
  static let presetTitle = "Preset"
  static let presetDescription = "Optional saved merge preset from Montage."
  static let clipOrderTitle = "Clip Order"
  static let transitionStyleTitle = "Transition Style"
  static let highlightModeTitle = "Highlight Mode"
  static let backgroundMusicTitle = "Background Music"
  static let blurredFillTitle = "Blurred Background Fill"
  static let dateAndLocationStampsTitle = "Date and Location Stamps"
  static let autoTrimTitle = "Auto-Trim"
  static let defaultOptionLabel = "Preset or App Default"
  static let presetEntityTypeTitle = "Merge Preset"
  static let galleryShortTitle = "Create Montage"

  static let insufficientMediaMessage =
    "Provide at least 2 media files to merge, or 1 video clip with Highlight Mode or Auto-Trim enabled."
  static let presetNotFoundMessage =
    "The selected preset could not be found. Choose another preset or leave Preset empty."

  static var allUserFacingStrings: [String] {
    return [
      intentTitle,
      intentDescription,
      mediaTitle,
      mediaDescription,
      presetTitle,
      presetDescription,
      clipOrderTitle,
      transitionStyleTitle,
      highlightModeTitle,
      backgroundMusicTitle,
      blurredFillTitle,
      dateAndLocationStampsTitle,
      autoTrimTitle,
      defaultOptionLabel,
      presetEntityTypeTitle,
      galleryShortTitle,
      insufficientMediaMessage,
      presetNotFoundMessage,
    ]
  }
}

// MARK: - Errors & Options (Availability-Free for Full Unit Testing)

nonisolated enum ShortcutMergeError: LocalizedError, Sendable, Equatable {
  case insufficientMedia
  case presetNotFound

  var errorDescription: String? {
    switch self {
    case .insufficientMedia:
      return ShortcutContent.insufficientMediaMessage
    case .presetNotFound:
      return ShortcutContent.presetNotFoundMessage
    }
  }
}

nonisolated enum ShortcutClipOrderOption: String, CaseIterable, Sendable, Equatable {
  case useDefault = "default"
  case selectionOrder = "selection_order"
  case chronological = "chronological"

  var overrideValue: ClipOrder? {
    switch self {
    case .useDefault:
      return nil
    case .selectionOrder:
      return .selectionOrder
    case .chronological:
      return .chronological
    }
  }
}

nonisolated enum ShortcutTransitionOption: String, CaseIterable, Sendable, Equatable {
  case useDefault = "default"
  case none = "none"
  case crossDissolve = "cross_dissolve"
  case dipToBlack = "dip_to_black"
  case slide = "slide"

  var overrideValue: TransitionStyle? {
    switch self {
    case .useDefault:
      return nil
    case .none:
      return TransitionStyle.none
    case .crossDissolve:
      return .crossDissolve
    case .dipToBlack:
      return .dipToBlack
    case .slide:
      return .slide
    }
  }
}

nonisolated enum ShortcutHighlightOption: String, CaseIterable, Sendable, Equatable {
  case useDefault = "default"
  case off = "off"
  case threeSeconds = "3s"
  case fiveSeconds = "5s"
  case tenSeconds = "10s"

  var overrideValue: HighlightMode? {
    switch self {
    case .useDefault:
      return nil
    case .off:
      return .off
    case .threeSeconds:
      return .threeSeconds
    case .fiveSeconds:
      return .fiveSeconds
    case .tenSeconds:
      return .tenSeconds
    }
  }
}

nonisolated enum ShortcutMusicOption: String, CaseIterable, Sendable, Equatable {
  case useDefault = "default"
  case none = "none"
  case warmAcoustic = "warm_acoustic"
  case sunnyUpbeat = "sunny_upbeat"
  case gentlePiano = "gentle_piano"
  case calmAmbient = "calm_ambient"

  var overrideValue: BackgroundMusicSelection? {
    switch self {
    case .useDefault:
      return nil
    case .none:
      return BackgroundMusicSelection.none
    case .warmAcoustic:
      return .builtIn(.warmAcoustic)
    case .sunnyUpbeat:
      return .builtIn(.sunnyUpbeat)
    case .gentlePiano:
      return .builtIn(.gentlePiano)
    case .calmAmbient:
      return .builtIn(.calmAmbient)
    }
  }
}

nonisolated enum ShortcutToggleOption: String, CaseIterable, Sendable, Equatable {
  case useDefault = "default"
  case on = "on"
  case off = "off"

  var overrideValue: Bool? {
    switch self {
    case .useDefault:
      return nil
    case .on:
      return true
    case .off:
      return false
    }
  }
}

nonisolated enum ShortcutAutoTrimOption: String, CaseIterable, Sendable, Equatable {
  case useDefault = "default"
  case off = "off"
  case fiveSeconds = "5s"
  case fifteenSeconds = "15s"
  case thirtySeconds = "30s"

  var overrideValue: (enabled: Bool, interval: TrimInterval?)? {
    switch self {
    case .useDefault:
      return nil
    case .off:
      return (false, nil)
    case .fiveSeconds:
      return (true, .fiveSeconds)
    case .fifteenSeconds:
      return (true, .fifteenSeconds)
    case .thirtySeconds:
      return (true, .thirtySeconds)
    }
  }
}

nonisolated struct ShortcutMediaPayload: Sendable {
  enum Storage: Sendable {
    case fileURL(URL)
    case data(Data)
  }

  let storage: Storage
  let filename: String
  let typeIdentifier: String?

  init(storage: Storage, filename: String, typeIdentifier: String? = nil) {
    self.storage = storage
    self.filename = filename
    self.typeIdentifier = typeIdentifier
  }
}

nonisolated struct ShortcutMergeParameters: Sendable, Equatable {
  let presetID: UUID?
  let clipOrder: ShortcutClipOrderOption
  let transitionStyle: ShortcutTransitionOption
  let highlightMode: ShortcutHighlightOption
  let backgroundMusic: ShortcutMusicOption
  let blurredBackgroundFill: ShortcutToggleOption
  let dateAndLocationStamps: ShortcutToggleOption
  let autoTrim: ShortcutAutoTrimOption

  init(
    presetID: UUID? = nil,
    clipOrder: ShortcutClipOrderOption = .useDefault,
    transitionStyle: ShortcutTransitionOption = .useDefault,
    highlightMode: ShortcutHighlightOption = .useDefault,
    backgroundMusic: ShortcutMusicOption = .useDefault,
    blurredBackgroundFill: ShortcutToggleOption = .useDefault,
    dateAndLocationStamps: ShortcutToggleOption = .useDefault,
    autoTrim: ShortcutAutoTrimOption = .useDefault
  ) {
    self.presetID = presetID
    self.clipOrder = clipOrder
    self.transitionStyle = transitionStyle
    self.highlightMode = highlightMode
    self.backgroundMusic = backgroundMusic
    self.blurredBackgroundFill = blurredBackgroundFill
    self.dateAndLocationStamps = dateAndLocationStamps
    self.autoTrim = autoTrim
  }
}

// MARK: - Headless Runner

nonisolated struct ShortcutMergeRunner: Sendable {
  private let settingsProvider: @MainActor @Sendable () -> AppSettings
  private let engine: VideoMergeEngine
  private let highlightAnalyzer: any HighlightWindowAnalyzing
  private let analytics: any AnalyticsLogging

  init(
    settingsProvider: @escaping @MainActor @Sendable () -> AppSettings = { return AppSettings() },
    engine: VideoMergeEngine = VideoMergeEngine(),
    highlightAnalyzer: any HighlightWindowAnalyzing = SmartHighlightAnalyzer.shared,
    analytics: (any AnalyticsLogging)? = nil
  ) {
    self.settingsProvider = settingsProvider
    self.engine = engine
    self.highlightAnalyzer = highlightAnalyzer
    if let analytics {
      self.analytics = analytics
    } else if AppSettings.isRunningInTests || AppSettings.isRunningInPreviews {
      self.analytics = NoOpAnalyticsLogger()
    } else if FirebaseAnalyticsLogger.isConfigured {
      self.analytics = FirebaseAnalyticsLogger.shared
    } else {
      self.analytics = ExtensionAnalyticsLogger.shared
    }
  }

  /// Resolves the pure-pipeline `MergeConfiguration` for a Shortcuts run, applying an optional
  /// Saved Preset and any explicit parameter overrides while guaranteeing zero Photo Library side
  /// effects (`deleteSourceClipsAfterMerge = false`).
  static func resolveConfiguration(
    parameters: ShortcutMergeParameters,
    hostConfiguration: MergeConfiguration,
    savedPresets: [MergePreset],
    presetAudioDirectoryURL: URL
  ) throws -> MergeConfiguration {
    let base: MergeConfiguration
    if let presetID = parameters.presetID {
      guard let preset = savedPresets.first(where: { $0.id == presetID }) else {
        throw ShortcutMergeError.presetNotFound
      }

      base = preset.makeBaseConfiguration(
        presetAudioDirectoryURL: presetAudioDirectoryURL
      )
    } else {
      base = hostConfiguration
    }

    let resolvedOrder = parameters.clipOrder.overrideValue ?? base.defaultClipOrder
    let resolvedTransition = parameters.transitionStyle.overrideValue ?? base.transitionStyle
    let resolvedBlurredFill =
      parameters.blurredBackgroundFill.overrideValue ?? base.blurredBackgroundFillEnabled
    let resolvedStamps =
      parameters.dateAndLocationStamps.overrideValue ?? base.dateAndLocationStampsEnabled
    let resolvedHighlight = parameters.highlightMode.overrideValue ?? base.highlightMode
    let resolvedMusic = parameters.backgroundMusic.overrideValue ?? base.backgroundMusic

    let resolvedAutoTrimEnabled: Bool
    let resolvedAutoTrimInterval: TrimInterval
    if let autoTrimOverride = parameters.autoTrim.overrideValue {
      resolvedAutoTrimEnabled = autoTrimOverride.enabled
      resolvedAutoTrimInterval = autoTrimOverride.interval ?? base.autoTrimInterval
    } else {
      resolvedAutoTrimEnabled = base.autoTrimEnabled
      resolvedAutoTrimInterval = base.autoTrimInterval
    }

    return MergeConfiguration(
      defaultClipOrder: resolvedOrder,
      transitionStyle: resolvedTransition,
      deleteSourceClipsAfterMerge: false,
      autoTrimEnabled: resolvedAutoTrimEnabled,
      autoTrimInterval: resolvedAutoTrimInterval,
      blurredBackgroundFillEnabled: resolvedBlurredFill,
      dateAndLocationStampsEnabled: resolvedStamps,
      highlightMode: resolvedHighlight,
      backgroundMusic: resolvedMusic
    )
  }

  func execute(
    media: [ShortcutMediaPayload],
    parameters: ShortcutMergeParameters
  ) async throws -> HeadlessMergeOutput {
    let snapshot = await MainActor.run { () -> (
      hostConfiguration: MergeConfiguration,
      savedPresets: [MergePreset],
      presetAudioDirectoryURL: URL
    ) in
      let resolvedSettings = settingsProvider()
      resolvedSettings.reload()
      return (
        resolvedSettings.makeConfiguration(),
        resolvedSettings.savedPresets,
        resolvedSettings.presetAudioDirectoryURL
      )
    }

    let configuration: MergeConfiguration
    do {
      configuration = try Self.resolveConfiguration(
        parameters: parameters,
        hostConfiguration: snapshot.hostConfiguration,
        savedPresets: snapshot.savedPresets,
        presetAudioDirectoryURL: snapshot.presetAudioDirectoryURL
      )
    } catch {
      analytics.log(
        .shortcutMergeExecuted(
          outcome: .failed,
          clipCount: media.count,
          usedPreset: parameters.presetID != nil,
          highlightMode: parameters.highlightMode.overrideValue ?? .off,
          backgroundMusic: parameters.backgroundMusic.overrideValue?.analyticsValue ?? "none",
          errorCategory: Self.analyticsErrorCategory(for: error)
        )
      )
      throw error
    }

    let tempDataDir = VideoMergeEngine.inputStagingRootURL.appendingPathComponent(
      "ShortcutData-\(UUID().uuidString)",
      isDirectory: true
    )
    var didCreateTempDataDir = false
    defer {
      if didCreateTempDataDir {
        VideoMergeEngine.unregisterActiveSessionDirectory(tempDataDir)
        try? FileManager.default.removeItem(at: tempDataDir)
      }
    }

    var headlessInputs: [HeadlessShortcutInput] = []
    headlessInputs.reserveCapacity(media.count)

    for (index, item) in media.enumerated() {
      switch item.storage {
      case .fileURL(let url):
        headlessInputs.append(
          HeadlessShortcutInput(
            fileURL: url,
            suggestedFilename: item.filename,
            typeIdentifier: item.typeIdentifier
          )
        )

      case .data(let data):
        if !didCreateTempDataDir {
          try VideoMergeEngine.ensureStagingDirectoryExists(at: VideoMergeEngine.inputStagingRootURL)
          try FileManager.default.createDirectory(
            at: tempDataDir,
            withIntermediateDirectories: true
          )
          VideoMergeEngine.registerActiveSessionDirectory(tempDataDir)
          didCreateTempDataDir = true
        }

        let sanitizedName = PhotoAssetResourceCompatibility.sanitizedFilename(item.filename)
        let components = PhotoAssetResourceCompatibility.stagedFileComponents(
          for: sanitizedName,
          fallbackBaseName: "Item"
        )
        let stagedURL = tempDataDir.appendingPathComponent(
          String(format: "%02d_%@.%@", index, components.baseName, components.fileExtension)
        )
        try data.write(to: stagedURL, options: [.atomic])
        headlessInputs.append(
          HeadlessShortcutInput(
            fileURL: stagedURL,
            suggestedFilename: item.filename,
            typeIdentifier: item.typeIdentifier
          )
        )
      }
    }

    do {
      let output = try await engine.runHeadlessShortcutMerge(
        inputs: headlessInputs,
        configuration: configuration,
        highlightAnalyzer: highlightAnalyzer
      )
      analytics.log(
        .shortcutMergeExecuted(
          outcome: .succeeded,
          clipCount: output.clipCount,
          usedPreset: parameters.presetID != nil,
          highlightMode: configuration.highlightMode,
          backgroundMusic: configuration.backgroundMusic.analyticsValue
        )
      )
      return output
    } catch VideoMergeError.insufficientClips {
      let mappedError = ShortcutMergeError.insufficientMedia
      analytics.log(
        .shortcutMergeExecuted(
          outcome: .failed,
          clipCount: media.count,
          usedPreset: parameters.presetID != nil,
          highlightMode: configuration.highlightMode,
          backgroundMusic: configuration.backgroundMusic.analyticsValue,
          errorCategory: Self.analyticsErrorCategory(for: mappedError)
        )
      )
      throw mappedError
    } catch {
      analytics.log(
        .shortcutMergeExecuted(
          outcome: .failed,
          clipCount: media.count,
          usedPreset: parameters.presetID != nil,
          highlightMode: configuration.highlightMode,
          backgroundMusic: configuration.backgroundMusic.analyticsValue,
          errorCategory: Self.analyticsErrorCategory(for: error)
        )
      )
      throw error
    }
  }

  private static func analyticsErrorCategory(for error: Error) -> String {
    if let shortcutError = error as? ShortcutMergeError {
      switch shortcutError {
      case .insufficientMedia:
        return "insufficient_media"
      case .presetNotFound:
        return "preset_not_found"
      }
    }

    return AnalyticsErrorClassifier.category(for: error)
  }
}

// MARK: - AppIntents Integration (iOS 16+)

@available(iOS 16.0, *)
extension ShortcutClipOrderOption: AppEnum {
  static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Clip Order")
  static let caseDisplayRepresentations: [ShortcutClipOrderOption: DisplayRepresentation] = [
    .useDefault: "Preset or App Default",
    .selectionOrder: "Selection Order",
    .chronological: "Chronological",
  ]
}

@available(iOS 16.0, *)
extension ShortcutTransitionOption: AppEnum {
  static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Transition Style")
  static let caseDisplayRepresentations: [ShortcutTransitionOption: DisplayRepresentation] = [
    .useDefault: "Preset or App Default",
    .none: "None",
    .crossDissolve: "Cross Dissolve",
    .dipToBlack: "Dip to Black",
    .slide: "Slide",
  ]
}

@available(iOS 16.0, *)
extension ShortcutHighlightOption: AppEnum {
  static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Highlight Mode")
  static let caseDisplayRepresentations: [ShortcutHighlightOption: DisplayRepresentation] = [
    .useDefault: "Preset or App Default",
    .off: "Off",
    .threeSeconds: "3 seconds",
    .fiveSeconds: "5 seconds",
    .tenSeconds: "10 seconds",
  ]
}

@available(iOS 16.0, *)
extension ShortcutMusicOption: AppEnum {
  static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Background Music")
  static let caseDisplayRepresentations: [ShortcutMusicOption: DisplayRepresentation] = [
    .useDefault: "Preset or App Default",
    .none: "None",
    .warmAcoustic: "Warm Acoustic",
    .sunnyUpbeat: "Sunny Upbeat",
    .gentlePiano: "Gentle Piano",
    .calmAmbient: "Calm Ambient",
  ]
}

@available(iOS 16.0, *)
extension ShortcutToggleOption: AppEnum {
  static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Toggle Option")
  static let caseDisplayRepresentations: [ShortcutToggleOption: DisplayRepresentation] = [
    .useDefault: "Preset or App Default",
    .on: "On",
    .off: "Off",
  ]
}

@available(iOS 16.0, *)
extension ShortcutAutoTrimOption: AppEnum {
  static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Auto-Trim")
  static let caseDisplayRepresentations: [ShortcutAutoTrimOption: DisplayRepresentation] = [
    .useDefault: "Preset or App Default",
    .off: "Off",
    .fiveSeconds: "5 seconds",
    .fifteenSeconds: "15 seconds",
    .thirtySeconds: "30 seconds",
  ]
}

@available(iOS 16.0, *)
nonisolated struct ShortcutPresetEntity: AppEntity {
  static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Merge Preset")
  static let defaultQuery = ShortcutPresetQuery()

  let id: UUID
  let name: String
  let summary: String

  var displayRepresentation: DisplayRepresentation {
    DisplayRepresentation(
      title: LocalizedStringResource(stringLiteral: name),
      subtitle: LocalizedStringResource(stringLiteral: summary)
    )
  }
}

@available(iOS 16.0, *)
nonisolated struct ShortcutPresetQuery: EntityQuery {
  func entities(for identifiers: [UUID]) async throws -> [ShortcutPresetEntity] {
    let presets = await loadSavedPresets()
    let idSet = Set(identifiers)
    return presets
      .filter { idSet.contains($0.id) }
      .map { preset in
        return ShortcutPresetEntity(
          id: preset.id,
          name: preset.name,
          summary: preset.summaryLine
        )
      }
  }

  func suggestedEntities() async throws -> [ShortcutPresetEntity] {
    let presets = await loadSavedPresets()
    return presets.map { preset in
      return ShortcutPresetEntity(
        id: preset.id,
        name: preset.name,
        summary: preset.summaryLine
      )
    }
  }

  private func loadSavedPresets() async -> [MergePreset] {
    return await MainActor.run {
      let settings = AppSettings()
      settings.reload()
      return settings.savedPresets
    }
  }
}

/// Pure input-to-output Shortcuts action combining videos, Live Photos, and static photos using
/// Montage's engine without saving to or deleting from the Photo Library.
@available(iOS 16.0, *)
struct MergeMediaIntent: AppIntent {
  static let title: LocalizedStringResource = "Merge Media"
  static let description = IntentDescription(
    "Combines videos, Live Photos, and photos into one montage video and outputs the merged file without modifying your Photo Library."
  )

  @Parameter(
    title: "Media",
    description: "Videos, Live Photos, or photos to combine."
  )
  var media: [IntentFile]

  @Parameter(
    title: "Preset",
    description: "Optional saved merge preset from Montage."
  )
  var preset: ShortcutPresetEntity?

  @Parameter(title: "Clip Order", default: .useDefault)
  var clipOrder: ShortcutClipOrderOption

  @Parameter(title: "Transition Style", default: .useDefault)
  var transitionStyle: ShortcutTransitionOption

  @Parameter(title: "Highlight Mode", default: .useDefault)
  var highlightMode: ShortcutHighlightOption

  @Parameter(title: "Background Music", default: .useDefault)
  var backgroundMusic: ShortcutMusicOption

  @Parameter(title: "Blurred Background Fill", default: .useDefault)
  var blurredBackgroundFill: ShortcutToggleOption

  @Parameter(title: "Date and Location Stamps", default: .useDefault)
  var dateAndLocationStamps: ShortcutToggleOption

  @Parameter(title: "Auto-Trim", default: .useDefault)
  var autoTrim: ShortcutAutoTrimOption

  static var parameterSummary: some ParameterSummary {
    Summary("Merge \(\.$media)") {
      \.$preset
      \.$clipOrder
      \.$transitionStyle
      \.$highlightMode
      \.$backgroundMusic
      \.$blurredBackgroundFill
      \.$dateAndLocationStamps
      \.$autoTrim
    }
  }

  func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> {
    let payloads = media.map { file -> ShortcutMediaPayload in
      let storage: ShortcutMediaPayload.Storage
      if let fileURL = file.fileURL {
        storage = .fileURL(fileURL)
      } else {
        storage = .data(file.data)
      }

      return ShortcutMediaPayload(
        storage: storage,
        filename: file.filename,
        typeIdentifier: file.type?.identifier
      )
    }

    let parameters = ShortcutMergeParameters(
      presetID: preset?.id,
      clipOrder: clipOrder,
      transitionStyle: transitionStyle,
      highlightMode: highlightMode,
      backgroundMusic: backgroundMusic,
      blurredBackgroundFill: blurredBackgroundFill,
      dateAndLocationStamps: dateAndLocationStamps,
      autoTrim: autoTrim
    )

    let output = try await ShortcutMergeRunner().execute(
      media: payloads,
      parameters: parameters
    )
    var resultFile = IntentFile(
      fileURL: output.outputURL,
      filename: "Montage.mov",
      type: .quickTimeMovie
    )
    resultFile.removedOnCompletion = true
    return .result(value: resultFile)
  }
}

@available(iOS 17.0, *)
nonisolated struct MontageShortcutsProvider: AppShortcutsProvider {
  static var appShortcuts: [AppShortcut] {
    AppShortcut(
      intent: MergeMediaIntent(),
      phrases: [
        "Create a montage in \(.applicationName)",
        "Create a highlight montage in \(.applicationName)",
        "Merge videos with \(.applicationName)",
      ],
      shortTitle: "Create Montage",
      systemImageName: "film.stack"
    )
  }
}
