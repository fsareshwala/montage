import AVFoundation
import Foundation

/// Background music choice persisted inside a `MergePreset`.
/// Custom audio files are stored by relative filename inside `MontagePresetAudio/` so absolute
/// App Group container path changes across OS updates never break saved presets.
public nonisolated enum PresetMusicSelection: Sendable, Equatable, Codable {
  case none
  case builtIn(BuiltInMusicMood)
  case customFile(relativeFilename: String, displayName: String)

  private enum CodingKeys: String, CodingKey {
    case kind
    case mood
    case relativeFilename
    case displayName
  }

  private enum Kind: String, Codable {
    case none
    case builtIn = "built_in"
    case customFile = "custom_file"
  }

  public init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    let kind = try container.decode(Kind.self, forKey: .kind)

    switch kind {
    case .none:
      self = .none

    case .builtIn:
      let mood = try container.decode(BuiltInMusicMood.self, forKey: .mood)
      self = .builtIn(mood)

    case .customFile:
      let filename = try container.decode(String.self, forKey: .relativeFilename)
      let displayName = try container.decode(String.self, forKey: .displayName)
      self = .customFile(relativeFilename: filename, displayName: displayName)
    }
  }

  public func encode(to encoder: Encoder) throws {
    var container = encoder.container(keyedBy: CodingKeys.self)

    switch self {
    case .none:
      try container.encode(Kind.none, forKey: .kind)

    case .builtIn(let mood):
      try container.encode(Kind.builtIn, forKey: .kind)
      try container.encode(mood, forKey: .mood)

    case .customFile(let filename, let displayName):
      try container.encode(Kind.customFile, forKey: .kind)
      try container.encode(filename, forKey: .relativeFilename)
      try container.encode(displayName, forKey: .displayName)
    }
  }

  public var isEnabled: Bool {
    if case .none = self {
      return false
    } else {
      return true
    }
  }

  public var displayName: String {
    switch self {
    case .none:
      return "None"
    case .builtIn(let mood):
      return mood.displayName
    case .customFile(_, let name):
      return name
    }
  }

  /// Low-cardinality identifier safe for analytics (never logs user filenames).
  public var analyticsValue: String {
    switch self {
    case .none:
      return "none"
    case .builtIn(let mood):
      return mood.rawValue
    case .customFile:
      return "custom_file"
    }
  }

  /// Relative filename stored in `MontagePresetAudio/` when this selection references custom audio.
  public var customRelativeFilename: String? {
    if case .customFile(let filename, _) = self {
      return filename
    } else {
      return nil
    }
  }

  /// Resolves this persisted music choice into a runtime `BackgroundMusicSelection`.
  /// Falls back cleanly to `.none` if a referenced custom audio file is missing or unsafe.
  public func resolvedSelection(in audioDirectoryURL: URL) -> BackgroundMusicSelection {
    switch self {
    case .none:
      return .none

    case .builtIn(let mood):
      return .builtIn(mood)

    case .customFile(let relativeFilename, let displayName):
      guard Self.isSafeRelativeFilename(relativeFilename) else {
        return .none
      }

      let fileURL = audioDirectoryURL.appendingPathComponent(relativeFilename, isDirectory: false)
      if FileManager.default.fileExists(atPath: fileURL.path) {
        return .customFile(url: fileURL, displayName: displayName)
      } else {
        return .none
      }
    }
  }

  static func isSafeRelativeFilename(_ filename: String) -> Bool {
    if filename.isEmpty || filename.contains("/") || filename.contains("\\") {
      return false
    }

    if filename.contains("..") {
      return false
    } else {
      return true
    }
  }
}

/// Reusable saved merge configuration capturing every preference offered by Montage.
public nonisolated struct MergePreset: Identifiable, Sendable, Equatable, Codable {
  public static let maxNameLength = 40

  public let id: UUID
  public var name: String
  public var defaultClipOrder: ClipOrder
  public var transitionStyle: TransitionStyle
  public var blurredBackgroundFillEnabled: Bool
  public var dateAndLocationStampsEnabled: Bool
  public var highlightMode: HighlightMode
  public var backgroundMusic: PresetMusicSelection
  public var autoTrimEnabled: Bool
  public var autoTrimInterval: TrimInterval
  public var deleteSourceClipsAfterMerge: Bool

  public init(
    id: UUID = UUID(),
    name: String,
    defaultClipOrder: ClipOrder = .selectionOrder,
    transitionStyle: TransitionStyle = .none,
    blurredBackgroundFillEnabled: Bool = true,
    dateAndLocationStampsEnabled: Bool = false,
    highlightMode: HighlightMode = .off,
    backgroundMusic: PresetMusicSelection = .none,
    autoTrimEnabled: Bool = false,
    autoTrimInterval: TrimInterval = .thirtySeconds,
    deleteSourceClipsAfterMerge: Bool = false
  ) {
    self.id = id
    self.name = Self.sanitizedName(name)
    self.defaultClipOrder = defaultClipOrder
    self.transitionStyle = transitionStyle
    self.blurredBackgroundFillEnabled = blurredBackgroundFillEnabled
    self.dateAndLocationStampsEnabled = dateAndLocationStampsEnabled
    self.highlightMode = highlightMode
    self.backgroundMusic = backgroundMusic
    self.autoTrimEnabled = autoTrimEnabled
    self.autoTrimInterval = autoTrimInterval
    self.deleteSourceClipsAfterMerge = deleteSourceClipsAfterMerge
  }

  /// Strips control characters, trims surrounding whitespace, and caps length at `maxNameLength`.
  public static func sanitizedName(_ raw: String) -> String {
    let cleanedScalars = raw.unicodeScalars.filter { scalar in
      if CharacterSet.controlCharacters.contains(scalar) {
        return false
      } else {
        return true
      }
    }
    let trimmed = String(String.UnicodeScalarView(cleanedScalars))
      .trimmingCharacters(in: .whitespacesAndNewlines)
    return String(trimmed.prefix(maxNameLength))
  }

  /// Concise single-line descriptor shown in Host App rows and the Share Sheet Preset row.
  public var summaryLine: String {
    var tokens: [String] = []

    if transitionStyle == .none {
      tokens.append("Instant Cuts")
    } else {
      tokens.append(transitionStyle.displayName)
    }

    if highlightMode.isEnabled {
      tokens.append("Highlight \(highlightMode.shortLabel)")
    }

    if backgroundMusic.isEnabled {
      tokens.append(backgroundMusic.displayName)
    }

    if autoTrimEnabled {
      tokens.append("Auto-Trim \(autoTrimInterval.rawValue)s")
    }

    if defaultClipOrder == .chronological {
      tokens.append("Chronological")
    }

    if dateAndLocationStampsEnabled {
      tokens.append("Stamps")
    }

    if !blurredBackgroundFillEnabled {
      tokens.append("Black Bars")
    }

    if deleteSourceClipsAfterMerge {
      tokens.append("Cleanup")
    }

    if tokens.count == 1 {
      tokens.append("Selection Order")
    }

    return tokens.joined(separator: " · ")
  }

  /// Builds a complete immutable `MergeConfiguration` snapshot from this preset.
  public func makeBaseConfiguration(
    presetAudioDirectoryURL: URL
  ) -> MergeConfiguration {
    let resolvedMusic = backgroundMusic.resolvedSelection(in: presetAudioDirectoryURL)
    return MergeConfiguration(
      defaultClipOrder: defaultClipOrder,
      transitionStyle: transitionStyle,
      deleteSourceClipsAfterMerge: deleteSourceClipsAfterMerge,
      autoTrimEnabled: autoTrimEnabled,
      autoTrimInterval: autoTrimInterval,
      blurredBackgroundFillEnabled: blurredBackgroundFillEnabled,
      dateAndLocationStampsEnabled: dateAndLocationStampsEnabled,
      highlightMode: highlightMode,
      backgroundMusic: resolvedMusic
    )
  }
}

// MARK: - Persistent Preset Audio Storage

/// Protocol abstracting persistent custom audio storage for saved merge presets.
public nonisolated protocol PresetAudioStoring: Sendable {
  var directoryURL: URL { get }
  func importPresetAudio(from sourceURL: URL) async throws -> (
    relativeFilename: String, displayName: String
  )
  func deletePresetAudio(relativeFilename: String)
  func pruneUnreferencedFiles(referencedFilenames: Set<String>)
}

/// Persists custom audio files attached to saved merge presets inside the shared App Group
/// container (`MontagePresetAudio/`, backup-excluded and isolated from temporary sweeps).
public nonisolated final class PresetAudioStore: PresetAudioStoring {
  public static let shared = PresetAudioStore()
  public static let directoryName = "MontagePresetAudio"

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

  public let directoryURL: URL

  public init(directoryURL: URL? = nil) {
    if let directoryURL {
      self.directoryURL = directoryURL
    } else {
      self.directoryURL = AppSettings.sharedContainerURL.appendingPathComponent(
        Self.directoryName,
        isDirectory: true
      )
    }
  }

  public func importPresetAudio(
    from sourceURL: URL
  ) async throws -> (relativeFilename: String, displayName: String) {
    try Task.checkCancellation()

    let didStartAccess = sourceURL.startAccessingSecurityScopedResource()
    defer {
      if didStartAccess {
        sourceURL.stopAccessingSecurityScopedResource()
      }
    }

    let displayName = StagedAudioFileImporter.sanitizedDisplayName(from: sourceURL)
    let ext = Self.sanitizedExtension(from: sourceURL)
    let relativeFilename = "preset_\(UUID().uuidString.lowercased()).\(ext)"

    try ensureDirectoryExists()
    let destinationURL = directoryURL.appendingPathComponent(relativeFilename, isDirectory: false)

    do {
      try FileManager.default.copyItem(at: sourceURL, to: destinationURL)
    } catch {
      deletePresetAudio(relativeFilename: relativeFilename)
      throw AudioImportError.unreadableAudioFile
    }

    Self.removeDocumentPickerInboxCopyIfNeeded(at: sourceURL)

    do {
      try Task.checkCancellation()
      let asset = AVURLAsset(url: destinationURL)
      let audioTracks = try await asset.loadTracks(withMediaType: .audio)
      let duration = try await asset.load(.duration)
      try Task.checkCancellation()

      guard
        !audioTracks.isEmpty,
        duration.isValid,
        duration.isNumeric,
        duration.seconds >= StagedAudioFileImporter.minimumAudioDurationSeconds
      else {
        deletePresetAudio(relativeFilename: relativeFilename)
        throw AudioImportError.unreadableAudioFile
      }
    } catch is CancellationError {
      deletePresetAudio(relativeFilename: relativeFilename)
      throw CancellationError()
    } catch let importError as AudioImportError {
      deletePresetAudio(relativeFilename: relativeFilename)
      throw importError
    } catch {
      deletePresetAudio(relativeFilename: relativeFilename)
      throw AudioImportError.unreadableAudioFile
    }

    return (relativeFilename: relativeFilename, displayName: displayName)
  }

  public func deletePresetAudio(relativeFilename: String) {
    guard PresetMusicSelection.isSafeRelativeFilename(relativeFilename) else {
      return
    }

    let targetURL = directoryURL.appendingPathComponent(relativeFilename, isDirectory: false)
    try? FileManager.default.removeItem(at: targetURL)
  }

  public func pruneUnreferencedFiles(referencedFilenames: Set<String>) {
    guard
      let entries = try? FileManager.default.contentsOfDirectory(
        at: directoryURL,
        includingPropertiesForKeys: nil,
        options: [.skipsHiddenFiles]
      )
    else {
      return
    }

    for entry in entries {
      if !referencedFilenames.contains(entry.lastPathComponent) {
        try? FileManager.default.removeItem(at: entry)
      }
    }
  }

  private func ensureDirectoryExists() throws {
    let manager = FileManager.default
    if !manager.fileExists(atPath: directoryURL.path) {
      try manager.createDirectory(at: directoryURL, withIntermediateDirectories: true)
    }

    var mutableURL = directoryURL
    var values = URLResourceValues()
    values.isExcludedFromBackup = true
    try? mutableURL.setResourceValues(values)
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
