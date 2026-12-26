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

/// Identifies whether `PresetEditorView` is creating a new preset or editing an existing one.
struct PresetEditorSession: Identifiable, Equatable {
  let id: UUID
  let existingPreset: MergePreset?

  static func createNew() -> PresetEditorSession {
    return PresetEditorSession(id: UUID(), existingPreset: nil)
  }

  static func edit(_ preset: MergePreset) -> PresetEditorSession {
    return PresetEditorSession(id: preset.id, existingPreset: preset)
  }
}

/// Modal form inside the Host App for creating or editing a `MergePreset` capturing every
/// preference offered by Montage (including built-in or persistent custom background music).
struct PresetEditorView: View {
  private let existingPreset: MergePreset?
  private let presetAudioStore: any PresetAudioStoring
  private let onSave: (MergePreset) -> Void
  private let onDelete: ((UUID) -> Void)?
  private let onCancel: () -> Void

  @State private var name: String
  @State private var defaultClipOrder: ClipOrder
  @State private var transitionStyle: TransitionStyle
  @State private var blurredBackgroundFillEnabled: Bool
  @State private var dateAndLocationStampsEnabled: Bool
  @State private var highlightMode: HighlightMode
  @State private var backgroundMusic: PresetMusicSelection
  @State private var autoTrimEnabled: Bool
  @State private var autoTrimInterval: TrimInterval
  @State private var deleteSourceClipsAfterMerge: Bool

  @State private var isShowingAudioPicker = false
  @State private var isImportingAudio = false
  @State private var audioErrorMessage: String?
  @State private var stagedDraftAudioFilenames: [String] = []
  @State private var audioImportTask: Task<Void, Never>?

  init(
    existingPreset: MergePreset? = nil,
    defaultSettings: AppSettings,
    presetAudioStore: any PresetAudioStoring = PresetAudioStore.shared,
    onSave: @escaping (MergePreset) -> Void,
    onDelete: ((UUID) -> Void)? = nil,
    onCancel: @escaping () -> Void
  ) {
    self.existingPreset = existingPreset
    self.presetAudioStore = presetAudioStore
    self.onSave = onSave
    self.onDelete = onDelete
    self.onCancel = onCancel

    if let existingPreset {
      _name = State(initialValue: existingPreset.name)
      _defaultClipOrder = State(initialValue: existingPreset.defaultClipOrder)
      _transitionStyle = State(initialValue: existingPreset.transitionStyle)
      _blurredBackgroundFillEnabled = State(
        initialValue: existingPreset.blurredBackgroundFillEnabled
      )
      _dateAndLocationStampsEnabled = State(
        initialValue: existingPreset.dateAndLocationStampsEnabled
      )
      _highlightMode = State(initialValue: existingPreset.highlightMode)
      _backgroundMusic = State(initialValue: existingPreset.backgroundMusic)
      _autoTrimEnabled = State(initialValue: existingPreset.autoTrimEnabled)
      _autoTrimInterval = State(initialValue: existingPreset.autoTrimInterval)
      _deleteSourceClipsAfterMerge = State(
        initialValue: existingPreset.deleteSourceClipsAfterMerge
      )
    } else {
      _name = State(initialValue: "")
      _defaultClipOrder = State(initialValue: defaultSettings.defaultClipOrder)
      _transitionStyle = State(initialValue: defaultSettings.transitionStyle)
      _blurredBackgroundFillEnabled = State(
        initialValue: defaultSettings.blurredBackgroundFillEnabled
      )
      _dateAndLocationStampsEnabled = State(
        initialValue: defaultSettings.dateAndLocationStampsEnabled
      )
      _highlightMode = State(initialValue: defaultSettings.highlightMode)
      _backgroundMusic = State(initialValue: .none)
      _autoTrimEnabled = State(initialValue: defaultSettings.autoTrimEnabled)
      _autoTrimInterval = State(initialValue: defaultSettings.autoTrimInterval)
      _deleteSourceClipsAfterMerge = State(
        initialValue: defaultSettings.deleteSourceClipsAfterMerge
      )
    }
  }

  private var navigationTitle: String {
    if existingPreset != nil {
      return PresetEditorContent.editPresetTitle
    } else {
      return PresetEditorContent.newPresetTitle
    }
  }

  private var canSave: Bool {
    if isImportingAudio {
      return false
    }

    if MergePreset.sanitizedName(name).isEmpty {
      return false
    } else {
      return true
    }
  }

  var body: some View {
    CompatibleNavigationContainer {
      Form {
        Section(PresetEditorContent.nameSectionTitle) {
          TextField(PresetEditorContent.namePlaceholder, text: $name)
            .textInputAutocapitalization(.words)
            .compatibleOnChange(of: name) { updated in
              if updated.count > MergePreset.maxNameLength {
                name = String(updated.prefix(MergePreset.maxNameLength))
              }
            }
            .accessibilityIdentifier("presetEditor.nameField")
        }

        Section(PresetEditorContent.preferencesSectionTitle) {
          Picker(selection: $defaultClipOrder) {
            ForEach(ClipOrder.allCases) { option in
              Text(option.displayName)
                .tag(option)
            }
          } label: {
            Label(HostAppContent.defaultClipOrderTitle, systemImage: "arrow.up.arrow.down")
          }

          Picker(selection: $transitionStyle) {
            ForEach(TransitionStyle.allCases) { option in
              Text(option.displayName)
                .tag(option)
            }
          } label: {
            Label(HostAppContent.transitionStyleTitle, systemImage: "sparkles.rectangle.stack")
          }

          Toggle(isOn: $blurredBackgroundFillEnabled) {
            Label(HostAppContent.blurredBackgroundFillTitle, systemImage: "rectangle.inset.filled")
          }

          Toggle(isOn: $dateAndLocationStampsEnabled) {
            Label(HostAppContent.dateAndLocationStampsTitle, systemImage: "mappin.and.ellipse")
          }

          Picker(selection: $highlightMode) {
            ForEach(HighlightMode.allCases) { option in
              Text(option.displayName)
                .monospacedDigit()
                .tag(option)
            }
          } label: {
            Label(HostAppContent.highlightModeTitle, systemImage: "bolt.fill")
          }

          backgroundMusicRow

          Toggle(isOn: $autoTrimEnabled) {
            Label(HostAppContent.autoTrimTitle, systemImage: "scissors")
          }

          if autoTrimEnabled {
            Picker(selection: $autoTrimInterval) {
              ForEach(TrimInterval.allCases) { option in
                Text(option.displayName)
                  .monospacedDigit()
                  .tag(option)
              }
            } label: {
              Label(HostAppContent.trimIntervalTitle, systemImage: "clock.arrow.2.circlepath")
            }
          }

          Toggle(isOn: $deleteSourceClipsAfterMerge) {
            Label(HostAppContent.sourceCleanupTitle, systemImage: "trash")
          }
        }

        if let existingPreset, let onDelete {
          Section {
            Button(role: .destructive) {
              audioImportTask?.cancel()
              cleanupDraftAudio(keepingFilename: nil)
              onDelete(existingPreset.id)
            } label: {
              Text(PresetEditorContent.deletePresetTitle)
                .frame(maxWidth: .infinity, alignment: .center)
            }
          }
        }
      }
      .navigationTitle(navigationTitle)
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button(PresetEditorContent.cancelTitle) {
            audioImportTask?.cancel()
            cleanupDraftAudio(keepingFilename: existingPreset?.backgroundMusic.customRelativeFilename)
            onCancel()
          }
        }

        ToolbarItem(placement: .confirmationAction) {
          Button(PresetEditorContent.saveTitle) {
            savePreset()
          }
          .disabled(!canSave)
          .accessibilityIdentifier("presetEditor.saveButton")
        }
      }
      .sheet(isPresented: $isShowingAudioPicker) {
        AudioFilePickerView { pickedURL in
          handlePickedAudioFile(pickedURL)
        }
      }
      .onDisappear {
        audioImportTask?.cancel()
      }
    }
  }

  private var backgroundMusicRow: some View {
    VStack(alignment: .leading, spacing: 4) {
      HStack {
        Label {
          HStack(spacing: 6) {
            Text(PresetEditorContent.backgroundMusicTitle)

            if isImportingAudio {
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
            audioErrorMessage = nil
            backgroundMusic = .none
          } label: {
            if !backgroundMusic.isEnabled {
              Label("None", systemImage: "checkmark")
            } else {
              Text("None")
            }
          }

          Section(PresetEditorContent.builtInMoodsSectionTitle) {
            ForEach(BuiltInMusicMood.allCases) { mood in
              Button {
                audioErrorMessage = nil
                backgroundMusic = .builtIn(mood)
              } label: {
                if backgroundMusic == .builtIn(mood) {
                  Label(mood.displayName, systemImage: "checkmark")
                } else {
                  Text(mood.displayName)
                }
              }
            }
          }

          Section {
            if case .customFile(_, let displayName) = backgroundMusic {
              Label(displayName, systemImage: "checkmark")
            }

            Button {
              isShowingAudioPicker = true
            } label: {
              Label(PresetEditorContent.chooseAudioFileTitle, systemImage: "folder")
            }
          }
        } label: {
          HStack(spacing: 4) {
            Text(backgroundMusic.displayName)
              .lineLimit(1)
              .truncationMode(.middle)

            Image(systemName: "chevron.up.chevron.down")
              .font(.caption2.weight(.semibold))
          }
          .foregroundStyle(Color.accentColor)
        }
        .disabled(isImportingAudio)
      }

      if isImportingAudio {
        Text(PresetEditorContent.loadingAudioSubtitle)
          .font(.footnote)
          .foregroundStyle(.secondary)
      } else if let audioErrorMessage {
        Text(audioErrorMessage)
          .font(.footnote)
          .foregroundStyle(.red)
      }
    }
  }

  private func handlePickedAudioFile(_ pickedURL: URL?) {
    isShowingAudioPicker = false
    guard let pickedURL else {
      return
    }

    audioImportTask?.cancel()
    audioErrorMessage = nil
    isImportingAudio = true

    let store = presetAudioStore
    audioImportTask = Task { @MainActor in
      do {
        let imported = try await store.importPresetAudio(from: pickedURL)
        guard !Task.isCancelled else {
          store.deletePresetAudio(relativeFilename: imported.relativeFilename)
          return
        }

        stagedDraftAudioFilenames.append(imported.relativeFilename)
        backgroundMusic = .customFile(
          relativeFilename: imported.relativeFilename,
          displayName: imported.displayName
        )
        isImportingAudio = false
      } catch is CancellationError {
        isImportingAudio = false
      } catch {
        audioErrorMessage = error.localizedDescription
        isImportingAudio = false
      }
    }
  }

  private func savePreset() {
    let cleanedName = MergePreset.sanitizedName(name)
    guard !cleanedName.isEmpty else {
      return
    }

    let preset = MergePreset(
      id: existingPreset?.id ?? UUID(),
      name: cleanedName,
      defaultClipOrder: defaultClipOrder,
      transitionStyle: transitionStyle,
      blurredBackgroundFillEnabled: blurredBackgroundFillEnabled,
      dateAndLocationStampsEnabled: dateAndLocationStampsEnabled,
      highlightMode: highlightMode,
      backgroundMusic: backgroundMusic,
      autoTrimEnabled: autoTrimEnabled,
      autoTrimInterval: autoTrimInterval,
      deleteSourceClipsAfterMerge: deleteSourceClipsAfterMerge
    )

    cleanupDraftAudio(keepingFilename: backgroundMusic.customRelativeFilename)
    onSave(preset)
  }

  private func cleanupDraftAudio(keepingFilename keptFilename: String?) {
    for filename in stagedDraftAudioFilenames {
      if filename != keptFilename {
        presetAudioStore.deletePresetAudio(relativeFilename: filename)
      }
    }

    stagedDraftAudioFilenames.removeAll()
  }
}
