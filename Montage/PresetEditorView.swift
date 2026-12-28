import Combine
import Foundation
import SwiftUI
import UICompatibility

/// Static user-facing copy displayed in the Host App's preset editor sheet.
enum PresetEditorContent {
  static let newPresetTitle = "New Preset"
  static let editPresetTitle = "Edit Preset"
  static let nameSectionTitle = "Name"
  static let namePlaceholder = "Vacation Highlights"
  static let preferencesSectionTitle = "Preferences"
  static let backgroundMusicTitle = "Background Music"
  static let builtInMoodsSectionTitle = "Built-In Moods"
  static let chooseAudioFileTitle = "Choose Audio File…"
  static let loadingAudioSubtitle = "Loading audio file…"
  static let deletePresetTitle = "Delete Preset"
  static let cancelTitle = "Cancel"
  static let saveTitle = "Save"

  static var allUserFacingStrings: [String] {
    return [
      newPresetTitle,
      editPresetTitle,
      nameSectionTitle,
      namePlaceholder,
      preferencesSectionTitle,
      backgroundMusicTitle,
      builtInMoodsSectionTitle,
      chooseAudioFileTitle,
      loadingAudioSubtitle,
      deletePresetTitle,
      cancelTitle,
      saveTitle,
    ]
  }
}

/// Manages draft state, custom audio staging, and deterministic draft-audio cleanup across
/// Save, Cancel, Delete, and interactive swipe-down dismissal for `PresetEditorView`.
@MainActor
final class PresetEditorViewModel: ObservableObject {
  private nonisolated struct DraftCleanupBoxState: Sendable {
    var task: Task<Void, Never>?
    var stagedFilenames: [String] = []
    var protectedFilename: String?
    var hasFinalized = false
    var isTrackingActiveSession = true
  }

  private nonisolated static let activeDraftSessionCount = LockedValue(0)

  nonisolated static var hasActiveDraftSession: Bool {
    return activeDraftSessionCount.value > 0
  }

  let existingPreset: MergePreset?
  private let presetAudioStore: any PresetAudioStoring

  @Published var name: String
  @Published var transitionStyle: TransitionStyle
  @Published var blurredBackgroundFillEnabled: Bool
  @Published var dateAndLocationStampsEnabled: Bool
  @Published var highlightMode: HighlightMode
  @Published var backgroundMusic: PresetMusicSelection
  @Published var autoTrimEnabled: Bool
  @Published var autoTrimInterval: TrimInterval
  @Published var deleteSourceClipsAfterMerge: Bool

  @Published var isShowingAudioPicker = false
  @Published private(set) var isImportingAudio = false
  @Published private(set) var audioErrorMessage: String?

  private var stagedDraftAudioFilenames: [String] = [] {
    didSet {
      let current = stagedDraftAudioFilenames
      cleanupStateBox.withLock { state in
        state.stagedFilenames = current
      }
    }
  }
  private var audioImportTask: Task<Void, Never>? {
    didSet {
      let current = audioImportTask
      cleanupStateBox.withLock { state in
        state.task = current
      }
    }
  }
  private var activeImportToken = 0
  private var hasFinalized = false
  private nonisolated let cleanupStateBox: LockedValue<DraftCleanupBoxState>

  init(
    existingPreset: MergePreset? = nil,
    defaultSettings: AppSettings,
    presetAudioStore: (any PresetAudioStoring)? = nil
  ) {
    self.existingPreset = existingPreset
    let resolvedStore = presetAudioStore ?? defaultSettings.presetAudioStore
    self.presetAudioStore = resolvedStore

    if let existingPreset {
      self.name = existingPreset.name
      self.transitionStyle = existingPreset.transitionStyle
      self.blurredBackgroundFillEnabled = existingPreset.blurredBackgroundFillEnabled
      self.dateAndLocationStampsEnabled = existingPreset.dateAndLocationStampsEnabled
      self.highlightMode = existingPreset.highlightMode
      self.backgroundMusic = existingPreset.backgroundMusic
      self.autoTrimEnabled = existingPreset.autoTrimEnabled
      self.autoTrimInterval = existingPreset.autoTrimInterval
      self.deleteSourceClipsAfterMerge = existingPreset.deleteSourceClipsAfterMerge
    } else {
      self.name = ""
      self.transitionStyle = defaultSettings.transitionStyle
      self.blurredBackgroundFillEnabled = defaultSettings.blurredBackgroundFillEnabled
      self.dateAndLocationStampsEnabled = defaultSettings.dateAndLocationStampsEnabled
      self.highlightMode = defaultSettings.highlightMode
      self.backgroundMusic = .none
      self.autoTrimEnabled = defaultSettings.autoTrimEnabled
      self.autoTrimInterval = defaultSettings.autoTrimInterval
      self.deleteSourceClipsAfterMerge = defaultSettings.deleteSourceClipsAfterMerge
    }

    self.cleanupStateBox = LockedValue(
      DraftCleanupBoxState(
        task: nil,
        stagedFilenames: [],
        protectedFilename: existingPreset?.backgroundMusic.customRelativeFilename,
        hasFinalized: false,
        isTrackingActiveSession: true
      )
    )
    Self.activeDraftSessionCount.withLock { count in
      count += 1
    }
  }

  deinit {
    let store = presetAudioStore
    let snapshot = cleanupStateBox.withLock { state -> DraftCleanupBoxState in
      let captured = state
      state.task = nil
      state.stagedFilenames = []
      state.hasFinalized = true
      state.isTrackingActiveSession = false
      return captured
    }

    if snapshot.isTrackingActiveSession {
      Self.activeDraftSessionCount.withLock { count in
        count = max(0, count - 1)
      }
    }

    snapshot.task?.cancel()
    if !snapshot.hasFinalized {
      for filename in snapshot.stagedFilenames where filename != snapshot.protectedFilename {
        store.deletePresetAudio(relativeFilename: filename)
      }
    }
  }

  var navigationTitle: String {
    if existingPreset != nil {
      return PresetEditorContent.editPresetTitle
    } else {
      return PresetEditorContent.newPresetTitle
    }
  }

  var canSave: Bool {
    if isImportingAudio {
      return false
    }

    if MergePreset.sanitizedName(name).isEmpty {
      return false
    } else {
      return true
    }
  }

  func selectMusic(_ selection: PresetMusicSelection) {
    audioErrorMessage = nil
    backgroundMusic = selection
  }

  @discardableResult
  func handlePickedAudioFile(_ pickedURL: URL?) -> Task<Void, Never>? {
    isShowingAudioPicker = false
    guard let pickedURL, !hasFinalized else {
      return nil
    }

    audioImportTask?.cancel()
    activeImportToken += 1
    let token = activeImportToken
    audioErrorMessage = nil
    isImportingAudio = true

    let store = presetAudioStore
    let task = Task { @MainActor [weak self] in
      do {
        let imported = try await store.importPresetAudio(from: pickedURL)
        guard
          let self,
          !Task.isCancelled,
          !self.hasFinalized,
          self.activeImportToken == token
        else {
          store.deletePresetAudio(relativeFilename: imported.relativeFilename)
          return
        }

        self.stagedDraftAudioFilenames.append(imported.relativeFilename)
        self.backgroundMusic = .customFile(
          relativeFilename: imported.relativeFilename,
          displayName: imported.displayName
        )
        self.audioImportTask = nil
        self.isImportingAudio = false
      } catch is CancellationError {
        if let self, self.activeImportToken == token {
          self.audioImportTask = nil
          self.isImportingAudio = false
        }
      } catch {
        if let self, !self.hasFinalized, self.activeImportToken == token {
          self.audioErrorMessage = error.localizedDescription
          self.audioImportTask = nil
          self.isImportingAudio = false
        }
      }
    }
    audioImportTask = task
    return task
  }

  func commitSave() -> MergePreset? {
    guard !hasFinalized else {
      return nil
    }

    let cleanedName = MergePreset.sanitizedName(name)
    guard !cleanedName.isEmpty else {
      return nil
    }

    let preset = MergePreset(
      id: existingPreset?.id ?? UUID(),
      name: cleanedName,
      transitionStyle: transitionStyle,
      blurredBackgroundFillEnabled: blurredBackgroundFillEnabled,
      dateAndLocationStampsEnabled: dateAndLocationStampsEnabled,
      highlightMode: highlightMode,
      backgroundMusic: backgroundMusic,
      autoTrimEnabled: autoTrimEnabled,
      autoTrimInterval: autoTrimInterval,
      deleteSourceClipsAfterMerge: deleteSourceClipsAfterMerge
    )

    finalizeSession(keepingFilename: backgroundMusic.customRelativeFilename)
    return preset
  }

  func commitDelete() -> UUID? {
    guard let existingPreset, !hasFinalized else {
      return nil
    }

    finalizeSession(keepingFilename: nil)
    return existingPreset.id
  }

  /// Idempotently cancels any in-flight import and removes uncommitted draft audio files when
  /// the preset editor is cancelled or interactively swipe-dismissed.
  func handleDismissalWithoutCommit() {
    guard !hasFinalized else {
      return
    }

    finalizeSession(keepingFilename: existingPreset?.backgroundMusic.customRelativeFilename)
  }

  private func finalizeSession(keepingFilename keptFilename: String?) {
    hasFinalized = true
    activeImportToken += 1
    let activeTask = audioImportTask
    audioImportTask = nil
    activeTask?.cancel()
    isImportingAudio = false

    let draftsToDelete = stagedDraftAudioFilenames
    stagedDraftAudioFilenames.removeAll()

    let wasTracking = cleanupStateBox.withLock { state -> Bool in
      let tracked = state.isTrackingActiveSession
      state.hasFinalized = true
      state.task = nil
      state.stagedFilenames = []
      state.isTrackingActiveSession = false
      return tracked
    }

    if wasTracking {
      Self.activeDraftSessionCount.withLock { count in
        count = max(0, count - 1)
      }
    }

    for filename in draftsToDelete where filename != keptFilename {
      presetAudioStore.deletePresetAudio(relativeFilename: filename)
    }
  }
}

/// Identifies whether `PresetEditorView` is creating a new preset or editing an existing one.
@MainActor
struct PresetEditorSession: Identifiable {
  let id: UUID
  let existingPreset: MergePreset?
  let viewModel: PresetEditorViewModel

  static func createNew(defaultSettings: AppSettings) -> PresetEditorSession {
    return PresetEditorSession(
      id: UUID(),
      existingPreset: nil,
      viewModel: PresetEditorViewModel(
        existingPreset: nil,
        defaultSettings: defaultSettings
      )
    )
  }

  static func edit(_ preset: MergePreset, defaultSettings: AppSettings) -> PresetEditorSession {
    return PresetEditorSession(
      id: preset.id,
      existingPreset: preset,
      viewModel: PresetEditorViewModel(
        existingPreset: preset,
        defaultSettings: defaultSettings
      )
    )
  }
}

/// Modal form inside the Host App for creating or editing a `MergePreset` capturing per-preset
/// merge and cleanup preferences (including built-in or persistent custom background music).
struct PresetEditorView: View {
  @ObservedObject private var viewModel: PresetEditorViewModel
  private let onSave: (MergePreset) -> Void
  private let onDelete: ((UUID) -> Void)?
  private let onCancel: () -> Void

  init(
    viewModel: PresetEditorViewModel,
    onSave: @escaping (MergePreset) -> Void,
    onDelete: ((UUID) -> Void)? = nil,
    onCancel: @escaping () -> Void
  ) {
    self.viewModel = viewModel
    self.onSave = onSave
    self.onDelete = onDelete
    self.onCancel = onCancel
  }

  init(
    existingPreset: MergePreset? = nil,
    defaultSettings: AppSettings,
    presetAudioStore: (any PresetAudioStoring)? = nil,
    onSave: @escaping (MergePreset) -> Void,
    onDelete: ((UUID) -> Void)? = nil,
    onCancel: @escaping () -> Void
  ) {
    self.init(
      viewModel: PresetEditorViewModel(
        existingPreset: existingPreset,
        defaultSettings: defaultSettings,
        presetAudioStore: presetAudioStore
      ),
      onSave: onSave,
      onDelete: onDelete,
      onCancel: onCancel
    )
  }

  var body: some View {
    CompatibleNavigationContainer {
      Form {
        Section(PresetEditorContent.nameSectionTitle) {
          TextField(PresetEditorContent.namePlaceholder, text: $viewModel.name)
            .textInputAutocapitalization(.words)
            .compatibleOnChange(of: viewModel.name) { updated in
              if updated.count > MergePreset.maxNameLength {
                viewModel.name = String(updated.prefix(MergePreset.maxNameLength))
              }
            }
            .accessibilityIdentifier("presetEditor.nameField")
        }

        Section(PresetEditorContent.preferencesSectionTitle) {
          Picker(selection: $viewModel.highlightMode) {
            ForEach(HighlightMode.allCases) { option in
              Text(option.displayName)
                .monospacedDigit()
                .tag(option)
            }
          } label: {
            Label(HostAppContent.highlightModeTitle, systemImage: "bolt.fill")
          }

          backgroundMusicRow

          Toggle(isOn: $viewModel.dateAndLocationStampsEnabled) {
            Label(HostAppContent.dateAndLocationStampsTitle, systemImage: "mappin.and.ellipse")
          }

          Toggle(isOn: $viewModel.blurredBackgroundFillEnabled) {
            Label(HostAppContent.blurredBackgroundFillTitle, systemImage: "rectangle.inset.filled")
          }

          Picker(selection: $viewModel.transitionStyle) {
            ForEach(TransitionStyle.allCases) { option in
              Text(option.displayName)
                .tag(option)
            }
          } label: {
            Label(HostAppContent.transitionStyleTitle, systemImage: "sparkles.rectangle.stack")
          }

          Toggle(isOn: $viewModel.autoTrimEnabled) {
            Label(HostAppContent.autoTrimTitle, systemImage: "scissors")
          }

          if viewModel.autoTrimEnabled {
            Picker(selection: $viewModel.autoTrimInterval) {
              ForEach(TrimInterval.allCases) { option in
                Text(option.displayName)
                  .monospacedDigit()
                  .tag(option)
              }
            } label: {
              Label(HostAppContent.trimIntervalTitle, systemImage: "clock.arrow.2.circlepath")
            }
          }

          Toggle(isOn: $viewModel.deleteSourceClipsAfterMerge) {
            Label(HostAppContent.sourceCleanupTitle, systemImage: "trash")
          }
        }

        if viewModel.existingPreset != nil, let onDelete {
          Section {
            Button(role: .destructive) {
              if let deletedID = viewModel.commitDelete() {
                onDelete(deletedID)
              }
            } label: {
              Text(PresetEditorContent.deletePresetTitle)
                .frame(maxWidth: .infinity, alignment: .center)
            }
          }
        }
      }
      .navigationTitle(viewModel.navigationTitle)
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button(PresetEditorContent.cancelTitle) {
            viewModel.handleDismissalWithoutCommit()
            onCancel()
          }
        }

        ToolbarItem(placement: .confirmationAction) {
          Button(PresetEditorContent.saveTitle) {
            if let preset = viewModel.commitSave() {
              onSave(preset)
            }
          }
          .disabled(!viewModel.canSave)
          .accessibilityIdentifier("presetEditor.saveButton")
        }
      }
      .sheet(isPresented: $viewModel.isShowingAudioPicker) {
        AudioFilePickerView { pickedURL in
          viewModel.handlePickedAudioFile(pickedURL)
        }
      }
    }
  }

  private var backgroundMusicRow: some View {
    VStack(alignment: .leading, spacing: 4) {
      HStack {
        Label {
          HStack(spacing: 6) {
            Text(PresetEditorContent.backgroundMusicTitle)

            if viewModel.isImportingAudio {
              ProgressView()
                .controlSize(.mini)
            }
          }
        } icon: {
          Image(systemName: "music.note")
        }

        Spacer(minLength: 8)

        Menu {
          Button {
            viewModel.selectMusic(.none)
          } label: {
            if !viewModel.backgroundMusic.isEnabled {
              Label("None", systemImage: "checkmark")
            } else {
              Text("None")
            }
          }

          Section(PresetEditorContent.builtInMoodsSectionTitle) {
            ForEach(BuiltInMusicMood.allCases) { mood in
              Button {
                viewModel.selectMusic(.builtIn(mood))
              } label: {
                if viewModel.backgroundMusic == .builtIn(mood) {
                  Label(mood.displayName, systemImage: "checkmark")
                } else {
                  Text(mood.displayName)
                }
              }
            }
          }

          Section {
            if case .customFile(_, let displayName) = viewModel.backgroundMusic {
              Label(displayName, systemImage: "checkmark")
            }

            Button {
              viewModel.isShowingAudioPicker = true
            } label: {
              Label(PresetEditorContent.chooseAudioFileTitle, systemImage: "folder")
            }
          }
        } label: {
          HStack(spacing: 4) {
            Text(viewModel.backgroundMusic.displayName)
              .lineLimit(1)
              .truncationMode(.middle)

            Image(systemName: "chevron.up.chevron.down")
              .font(.caption2.weight(.semibold))
          }
          .foregroundStyle(Color.accentColor)
        }
        .disabled(viewModel.isImportingAudio)
      }

      if viewModel.isImportingAudio {
        Text(PresetEditorContent.loadingAudioSubtitle)
          .font(.footnote)
          .foregroundStyle(.secondary)
      } else if let audioErrorMessage = viewModel.audioErrorMessage {
        Text(audioErrorMessage)
          .font(.footnote)
          .foregroundStyle(.red)
      }
    }
  }
}
