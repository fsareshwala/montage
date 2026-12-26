import AppRating
import OtherApps
import Photos
import PhotosUI
import SwiftUI
import UICompatibility
import UIKit

/// A single step displayed in the host app's "How It Works" quick guide.
struct QuickGuideStep: Identifiable, Equatable {
  let id: String
  let symbolName: String
  let text: String
}

/// Presentation model mapping `PHAuthorizationStatus` to the Photo Access status section UI.
struct PhotoAccessPresentation {
  let status: PHAuthorizationStatus

  var showsStatusBanner: Bool {
    switch status {
    case .limited, .denied, .restricted:
      return true
    case .authorized, .notDetermined:
      return false
    @unknown default:
      return false
    }
  }

  var showsOpenSettingsButton: Bool {
    switch status {
    case .limited, .denied:
      return true
    case .authorized, .notDetermined, .restricted:
      return false
    @unknown default:
      return false
    }
  }

  var badgeSymbol: String {
    switch status {
    case .authorized:
      "checkmark.circle"
    case .limited:
      "info.circle"
    case .notDetermined:
      "photo.on.rectangle.angled"
    case .denied, .restricted:
      "lock"
    @unknown default:
      "photo.on.rectangle.angled"
    }
  }

  var badgeColor: Color {
    switch status {
    case .authorized:
      .green
    case .limited:
      .accentColor
    case .notDetermined:
      .accentColor
    case .denied, .restricted:
      .red
    @unknown default:
      .accentColor
    }
  }

  var title: String {
    switch status {
    case .authorized:
      "Full Photo Access Enabled"
    case .limited:
      "Limited Photo Access"
    case .notDetermined:
      "Photo Library Access"
    case .denied:
      "Photo Access Denied"
    case .restricted:
      "Photo Access Restricted"
    @unknown default:
      "Photo Library Access"
    }
  }

  var subtitle: String {
    switch status {
    case .authorized:
      "Ready to save montages with original dates, locations, and optional cleanup."
    case .limited:
      "Montage can save merged videos. You can change access in Settings if you also want to preserve original dates, locations, and clean up source clips."
    case .notDetermined:
      "Montage requests Photo Library access to save merged videos back to your library."
    case .denied:
      "Photo Library access is turned off. Open Settings to allow Montage to save merged videos."
    case .restricted:
      "Photo Library access is restricted on this device."
    @unknown default:
      "Montage uses Photo Library access to save merged videos."
    }
  }
}

/// Static copy, quick guide steps, and external links displayed in the Montage host app.
enum HostAppContent {
  static let navigationTitle = "Montage"

  static let introText =
    "Montage is a video joiner. It is built for one job: joining video clips. There are no filters, multi-track timelines, or other editing clutter."

  static let statusSectionTitle = "Status"
  static let openSettingsButtonTitle = "Open Settings"

  static let ratingPromptTitle = "Enjoying Montage?"
  static let ratingPromptMessage =
    "If Montage saved you time joining clips, a quick App Store rating helps others find it."
  static let ratingPromptRateButtonTitle = "Rate on App Store"
  static let ratingPromptDismissButtonTitle = "Not Now"

  static let howItWorksSectionTitle = "How It Works"
  static let selectVideosButtonTitle = "Select Videos to Merge"

  static let mergePresetsSectionTitle = "Merge Presets"
  static let mergePresetsSectionFooter =
    "Select a saved preset in the Share Sheet, or leave None selected to use your default settings below."
  static let newPresetButtonTitle = "New Preset"

  static var quickGuideSteps: [QuickGuideStep] {
    [
      QuickGuideStep(
        id: "select",
        symbolName: SystemSymbolCompatibility.shared.photoStack,
        text: "Select 2 or more clips in Photos"
      ),
      QuickGuideStep(
        id: "share",
        symbolName: "square.and.arrow.up",
        text: "Tap Share and pick Montage"
      ),
      QuickGuideStep(
        id: "merge",
        symbolName: "arrow.up.arrow.down.circle",
        text: "Reorder and Merge into one video"
      ),
    ]
  }

  static let settingsSectionTitle = "Settings"
  static let settingsSectionFooter =
    "Montage automatically copies the capture date, time, and GPS location from the first clip onto the saved video."
  static let defaultClipOrderTitle = "Default Clip Order"
  static let transitionStyleTitle = "Transition Style"
  static let blurredBackgroundFillTitle = "Blurred Background Fill"
  static let blurredBackgroundFillDescription =
    "Fill empty space around mismatched portrait and landscape clips with a soft blurred background instead of black bars."
  static let dateAndLocationStampsTitle = "Date and Location Stamps"
  static let dateAndLocationStampsDescription =
    "Overlay each clip's capture date and location name subtly in the corner of the video."
  static let highlightModeTitle = "Highlight Mode"
  static let highlightModeDescription =
    "Automatically pick the best 3-, 5-, or 10-second moment from each clip."
  static let sourceCleanupTitle = "Post-Merge Source Cleanup"
  static let sourceCleanupDescription =
    "Prompt to delete the individual source clips from Photos after the merged montage is saved. Favorited items and items saved in albums are never deleted."
  static let autoTrimTitle = "Auto-Trim to Fixed Intervals"
  static let autoTrimDescription =
    "Trim exported videos down to the nearest fixed interval. Also lets you share a single clip to trim off extra footage. Videos shorter than one interval are untouched."
  static let trimIntervalTitle = "Trim Interval"

  /// Ordered setting titles displayed in the Host App's Settings section.
  static func settingsRowTitles(autoTrimEnabled: Bool) -> [String] {
    var titles = [
      defaultClipOrderTitle,
      transitionStyleTitle,
      highlightModeTitle,
      dateAndLocationStampsTitle,
      blurredBackgroundFillTitle,
      autoTrimTitle,
    ]

    if autoTrimEnabled {
      titles.append(trimIntervalTitle)
    }

    titles.append(sourceCleanupTitle)
    return titles
  }

  static let aboutSectionTitle = "About"
  static let privacyPolicyTitle = "Privacy Policy"
  static let rateAppTitle = "Rate on the App Store"
  static let shareMontageTitle = "Share Montage"
  static let shareMontageMessage =
    "Check out Montage, the easiest way to merge clips from Photos!"
  static let bugsOrFeatureRequestsTitle = "Bugs or Feature Requests"
  static let sourceCodeTitle = "Source Code"
  static let sourceCodeSubtitle =
    "This app is fully open source. You can read the code on GitHub."

  static let otherAppsSectionTitle = "Other Apps from the Developer"

  static var appInfo: DeveloperAppInfo {
    DeveloperAppsCatalog.app() ?? .montage
  }

  static var appStoreURL: URL {
    appInfo.appStoreURL!
  }

  static var writeReviewURL: URL {
    appInfo.writeReviewURL!
  }

  static let githubURL = URL(string: "https://github.com/fsareshwala/montage")!
  static let issuesURL = URL(string: "https://github.com/fsareshwala/montage/issues")!

  /// Every user-facing string displayed by the host app's primary settings view.
  static var allUserFacingStrings: [String] {
    var strings = [
      navigationTitle,
      introText,
      statusSectionTitle,
      openSettingsButtonTitle,
      ratingPromptTitle,
      ratingPromptMessage,
      ratingPromptRateButtonTitle,
      ratingPromptDismissButtonTitle,
      howItWorksSectionTitle,
      selectVideosButtonTitle,
      mergePresetsSectionTitle,
      mergePresetsSectionFooter,
      newPresetButtonTitle,
      settingsSectionTitle,
      settingsSectionFooter,
      defaultClipOrderTitle,
      transitionStyleTitle,
      blurredBackgroundFillTitle,
      blurredBackgroundFillDescription,
      dateAndLocationStampsTitle,
      dateAndLocationStampsDescription,
      highlightModeTitle,
      highlightModeDescription,
      sourceCleanupTitle,
      sourceCleanupDescription,
      autoTrimTitle,
      autoTrimDescription,
      trimIntervalTitle,
      aboutSectionTitle,
      privacyPolicyTitle,
      rateAppTitle,
      shareMontageTitle,
      shareMontageMessage,
      bugsOrFeatureRequestsTitle,
      sourceCodeTitle,
      sourceCodeSubtitle,
      otherAppsSectionTitle,
    ]

    for step in quickGuideSteps {
      strings.append(step.text)
    }

    strings.append(contentsOf: PresetEditorContent.allUserFacingStrings)
    strings.append(contentsOf: ShortcutContent.allUserFacingStrings)

    return strings
  }
}

/// Apple-Settings-style configuration view for the Montage host app.
/// All preferences persist immediately to the shared App Group `UserDefaults`
/// so the Share Extension reads them automatically.
struct ContentView: View {
  @StateObject private var settings: AppSettings
  @State private var photoAuthStatus: PHAuthorizationStatus = Self.initialPhotoAuthStatus()
  @State private var lastLoggedBannerStatus: PHAuthorizationStatus?
  @State private var activePresetEditorSession: PresetEditorSession?
  @State private var isShowingHostVideoPicker = false
  @State private var pendingPickedResults: [PHPickerResult] = []
  @State private var activeHostMergeSession: HostMergeSession?
  @State private var presentedHostMergeViewModel: ShareExtensionViewModel?

  @Environment(\.scenePhase) private var scenePhase
  @Environment(\.openURL) private var openURL

  private let analytics: any AnalyticsLogging

  init(
    settings: AppSettings? = nil,
    analytics: (any AnalyticsLogging)? = nil
  ) {
    let resolvedSettings = settings ?? AppSettings()
    let resolvedAnalytics: any AnalyticsLogging
    if let analytics {
      resolvedAnalytics = analytics
    } else if AppSettings.isRunningInTests || AppSettings.isRunningInPreviews {
      resolvedAnalytics = NoOpAnalyticsLogger()
    } else {
      resolvedAnalytics = FirebaseAnalyticsLogger.shared
    }

    _settings = StateObject(wrappedValue: resolvedSettings)
    self.analytics = resolvedAnalytics
  }

  private static func initialPhotoAuthStatus() -> PHAuthorizationStatus {
    if AppSettings.isRunningInPreviews {
      return .authorized
    } else {
      return PHPhotoLibrary.authorizationStatus(for: .readWrite)
    }
  }

  private var photoAccessPresentation: PhotoAccessPresentation {
    PhotoAccessPresentation(status: photoAuthStatus)
  }

  var body: some View {
    CompatibleNavigationContainer {
      Form {
        introSection
        if photoAccessPresentation.showsStatusBanner {
          photoAccessSection
        }

        if settings.shouldShowRatingPrompt {
          ratingPromptSection
        }

        howItWorksSection
        mergePresetsSection
        settingsSection
        aboutSection
        otherAppsSection
      }
      .navigationTitle(HostAppContent.navigationTitle)
      .navigationBarTitleDisplayMode(.large)
      .animation(
        AnimationCompatibility.shared.snappy(duration: 0.25),
        value: settings.autoTrimEnabled
      )
      .animation(
        AnimationCompatibility.shared.snappy(duration: 0.25),
        value: settings.shouldShowRatingPrompt
      )
      .compatibleSensoryFeedback(.selection, trigger: settings.defaultClipOrder)
      .compatibleSensoryFeedback(.selection, trigger: settings.transitionStyle)
      .compatibleSensoryFeedback(.selection, trigger: settings.highlightMode)
      .compatibleSensoryFeedback(.selection, trigger: settings.autoTrimInterval)
      .onAppear {
        refreshState(logScreenView: true)
      }
      .compatibleOnChange(of: scenePhase) { newPhase in
        if newPhase == .active {
          refreshState(logScreenView: false)
        }
      }
      .sheet(item: $activePresetEditorSession) { session in
        PresetEditorView(
          existingPreset: session.existingPreset,
          defaultSettings: settings,
          onSave: { preset in
            let isUpdate = session.existingPreset != nil
            if settings.savePreset(preset) {
              let action: PresetAnalyticsAction
              if isUpdate {
                action = .updated
              } else {
                action = .created
              }

              analytics.log(
                .presetAction(
                  action: action,
                  presetCount: settings.savedPresets.count,
                  hasCustomMusic: preset.backgroundMusic.customRelativeFilename != nil
                )
              )
            }

            activePresetEditorSession = nil
          },
          onDelete: { presetID in
            let hadCustomMusic =
              settings.savedPresets.first(where: { $0.id == presetID })?.backgroundMusic
                .customRelativeFilename != nil
            settings.deletePreset(withID: presetID)
            analytics.log(
              .presetAction(
                action: .deleted,
                presetCount: settings.savedPresets.count,
                hasCustomMusic: hadCustomMusic
              )
            )
            activePresetEditorSession = nil
          },
          onCancel: {
            activePresetEditorSession = nil
          }
        )
      }
      .sheet(
        isPresented: $isShowingHostVideoPicker,
        onDismiss: presentPendingHostMergeSessionIfNeeded
      ) {
        VideoLibraryPickerView(
          selectionLimit: ShareExtensionLimits.defaultMaxClipCount
        ) { results in
          pendingPickedResults = results
          isShowingHostVideoPicker = false
        }
      }
      .sheet(
        item: $activeHostMergeSession,
        onDismiss: {
          let dismissedViewModel = presentedHostMergeViewModel
          presentedHostMergeViewModel = nil
          Self.completeHostMergeSheetDismissal(for: dismissedViewModel) {
            refreshState(logScreenView: true)
          }
        }
      ) { session in
        ShareExtensionView(viewModel: session.viewModel)
      }
    }
  }

  // MARK: - Intro

  private var introSection: some View {
    Section {
    } header: {
      Text(HostAppContent.introText)
        .font(.subheadline)
        .fontWeight(.regular)
        .foregroundStyle(.secondary)
        .textCase(nil)
        .fixedSize(horizontal: false, vertical: true)
    }
    .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 0))
  }

  // MARK: - Section 1: Photo Access Status

  private var photoAccessSection: some View {
    Section(HostAppContent.statusSectionTitle) {
      photoAccessStatusRow
      if photoAccessPresentation.showsOpenSettingsButton {
        openSettingsButton
      }
    }
  }

  private var photoAccessStatusRow: some View {
    HStack(spacing: 12) {
      SettingIcon(
        systemImage: photoAccessPresentation.badgeSymbol,
        color: photoAccessPresentation.badgeColor
      )

      VStack(alignment: .leading, spacing: 2) {
        Text(photoAccessPresentation.title)
          .font(.headline)
          .foregroundStyle(.primary)

        Text(photoAccessPresentation.subtitle)
          .font(.footnote)
          .foregroundStyle(.secondary)
          .fixedSize(horizontal: false, vertical: true)
      }
    }
    .padding(.vertical, 4)
  }

  private var openSettingsButton: some View {
    Button {
      openAppSettings()
    } label: {
      HStack(spacing: 8) {
        Image(systemName: "gearshape")

        Text(HostAppContent.openSettingsButtonTitle)
          .font(.headline)
      }
      .frame(maxWidth: .infinity, minHeight: 44)
    }
    .compatibleButtonStyle(.prominent)
    .padding(.vertical, 4)
  }

  // MARK: - Rating Prompt

  private var ratingPromptSection: some View {
    Section {
      RatingPromptCardView(
        title: HostAppContent.ratingPromptTitle,
        message: HostAppContent.ratingPromptMessage,
        rateButtonTitle: HostAppContent.ratingPromptRateButtonTitle,
        dismissButtonTitle: HostAppContent.ratingPromptDismissButtonTitle,
        onRate: {
          let reviewURL = Self.handleRatingPromptRateTap(
            settings: settings,
            analytics: analytics
          )
          openURL(reviewURL)
        },
        onDismiss: {
          Self.handleRatingPromptDismiss(
            settings: settings,
            analytics: analytics
          )
        }
      )
      .listRowInsets(EdgeInsets())
      .listRowBackground(Color.clear)
      .listRowSeparator(.hidden)
    }
  }

  // MARK: - Section 2: How It Works

  private var howItWorksSection: some View {
    Section(HostAppContent.howItWorksSectionTitle) {
      VStack(alignment: .leading, spacing: 10) {
        ForEach(HostAppContent.quickGuideSteps) { step in
          QuickGuideStepRow(
            symbolName: step.symbolName,
            text: step.text
          )
        }
      }
      .padding(.vertical, 4)

      selectVideosButton
    }
  }

  private var selectVideosButton: some View {
    Button {
      startHostMergePicker()
    } label: {
      HStack(spacing: 8) {
        Image(systemName: SystemSymbolCompatibility.shared.videoStackFill)

        Text(HostAppContent.selectVideosButtonTitle)
          .font(.headline)
      }
      .frame(maxWidth: .infinity, minHeight: 44)
    }
    .compatibleButtonStyle(.prominent)
    .padding(.vertical, 4)
    .accessibilityIdentifier("host.selectVideosButton")
  }

  // MARK: - Section 3: Merge Presets

  private var mergePresetsSection: some View {
    Section {
      ForEach(settings.savedPresets) { preset in
        Button {
          activePresetEditorSession = .edit(preset)
        } label: {
          HStack(alignment: .center, spacing: 12) {
            SettingIcon(
              systemImage: "slider.horizontal.3",
              color: .accentColor
            )

            VStack(alignment: .leading, spacing: 2) {
              Text(preset.name)
                .font(.body)
                .foregroundStyle(Color.primary)

              Text(preset.summaryLine)
                .font(.footnote)
                .foregroundStyle(Color.secondary)
                .lineLimit(2)
            }

            Spacer(minLength: 8)

            Image(systemName: "chevron.right")
              .font(.footnote.weight(.semibold))
              .foregroundStyle(Color(.tertiaryLabel))
              .accessibilityHidden(true)
          }
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
          Button {
            activePresetEditorSession = .edit(preset)
          } label: {
            Label("Edit Preset", systemImage: "pencil")
          }

          Button(role: .destructive) {
            let hadCustomMusic = preset.backgroundMusic.customRelativeFilename != nil
            settings.deletePreset(withID: preset.id)
            analytics.log(
              .presetAction(
                action: .deleted,
                presetCount: settings.savedPresets.count,
                hasCustomMusic: hadCustomMusic
              )
            )
          } label: {
            Label("Delete Preset", systemImage: "trash")
          }
        }
      }
      .onDelete { offsets in
        let hadCustomMusic = offsets.contains { index in
          if settings.savedPresets.indices.contains(index) {
            return settings.savedPresets[index].backgroundMusic.customRelativeFilename != nil
          } else {
            return false
          }
        }
        settings.deletePresets(at: offsets)
        analytics.log(
          .presetAction(
            action: .deleted,
            presetCount: settings.savedPresets.count,
            hasCustomMusic: hadCustomMusic
          )
        )
      }

      Button {
        activePresetEditorSession = .createNew()
      } label: {
        SettingActionLabel(
          title: HostAppContent.newPresetButtonTitle,
          systemImage: "plus.circle.fill"
        )
      }
      .accessibilityIdentifier("host.newPresetButton")
    } header: {
      Text(HostAppContent.mergePresetsSectionTitle)
    } footer: {
      Text(HostAppContent.mergePresetsSectionFooter)
    }
  }

  // MARK: - Section 5: Settings

  private var settingsSection: some View {
    Section {
      SettingPickerRow(
        title: HostAppContent.defaultClipOrderTitle,
        systemImage: "arrow.up.arrow.down",
        selection: defaultClipOrderBinding
      )

      SettingPickerRow(
        title: HostAppContent.transitionStyleTitle,
        systemImage: "sparkles.rectangle.stack",
        selection: transitionStyleBinding
      )

      SettingPickerRow(
        title: HostAppContent.highlightModeTitle,
        description: HostAppContent.highlightModeDescription,
        systemImage: "bolt.fill",
        monospacedDigit: true,
        selection: highlightModeBinding
      )

      SettingToggleRow(
        title: HostAppContent.dateAndLocationStampsTitle,
        description: HostAppContent.dateAndLocationStampsDescription,
        systemImage: "mappin.and.ellipse",
        color: .accentColor,
        isOn: dateAndLocationStampsBinding
      )

      SettingToggleRow(
        title: HostAppContent.blurredBackgroundFillTitle,
        description: HostAppContent.blurredBackgroundFillDescription,
        systemImage: "rectangle.inset.filled",
        color: .accentColor,
        isOn: blurredBackgroundFillBinding
      )

      SettingToggleRow(
        title: HostAppContent.autoTrimTitle,
        description: HostAppContent.autoTrimDescription,
        systemImage: "scissors",
        color: .accentColor,
        isOn: autoTrimEnabledBinding
      )

      if settings.autoTrimEnabled {
        SettingPickerRow(
          title: HostAppContent.trimIntervalTitle,
          systemImage: "clock.arrow.2.circlepath",
          monospacedDigit: true,
          selection: autoTrimIntervalBinding
        )
      }

      SettingToggleRow(
        title: HostAppContent.sourceCleanupTitle,
        description: HostAppContent.sourceCleanupDescription,
        systemImage: "trash",
        color: .red,
        isOn: sourceCleanupBinding
      )
    } header: {
      Text(HostAppContent.settingsSectionTitle)
    } footer: {
      Text(HostAppContent.settingsSectionFooter)
    }
  }

  // MARK: - Section 4: About

  private var aboutSection: some View {
    Section(HostAppContent.aboutSectionTitle) {
      NavigationLink {
        PrivacyPolicyView(analytics: analytics)
      } label: {
        SettingActionLabel(
          title: HostAppContent.privacyPolicyTitle,
          systemImage: SystemSymbolCompatibility.shared.privacyPolicy
        )
      }

      Button {
        let reviewURL = Self.handleAboutRateAppTap(
          settings: settings,
          analytics: analytics
        )
        openURL(reviewURL)
      } label: {
        SettingActionLabel(
          title: HostAppContent.rateAppTitle,
          systemImage: "star"
        )
      }

      CompatibleShareLink(
        item: HostAppContent.appStoreURL,
        message: HostAppContent.shareMontageMessage
      ) {
        SettingActionLabel(
          title: HostAppContent.shareMontageTitle,
          systemImage: "square.and.arrow.up"
        )
      }
      .simultaneousGesture(
        TapGesture().onEnded {
          analytics.log(.aboutActionTapped(.shareMontage))
        }
      )

      Button {
        analytics.log(.aboutActionTapped(.bugsOrFeatureRequests))
        openURL(HostAppContent.issuesURL)
      } label: {
        SettingActionLabel(
          title: HostAppContent.bugsOrFeatureRequestsTitle,
          systemImage: "text.bubble"
        )
      }

      Button {
        analytics.log(.aboutActionTapped(.sourceCode))
        openURL(HostAppContent.githubURL)
      } label: {
        Label {
          VStack(alignment: .leading, spacing: 2) {
            Text(HostAppContent.sourceCodeTitle)
              .font(.body)
              .foregroundStyle(Color.primary)
            Text(HostAppContent.sourceCodeSubtitle)
              .font(.subheadline)
              .foregroundStyle(Color.secondary)
              .fixedSize(horizontal: false, vertical: true)
          }
        } icon: {
          SettingIcon(
            systemImage: "curlybraces.square",
            color: .accentColor
          )
        }
      }
    }
  }

  // MARK: - Section 5: Other Apps from the Developer

  private var otherAppsSection: some View {
    Section(HostAppContent.otherAppsSectionTitle) {
      OtherAppsView { app in
        analytics.log(.otherAppTapped(appName: app.appName))
      }
    }
  }

  // MARK: - Settings Bindings & Actions

  private var defaultClipOrderBinding: Binding<ClipOrder> {
    Binding(
      get: { settings.defaultClipOrder },
      set: { newValue in
        Self.applyDefaultClipOrder(newValue, to: settings, analytics: analytics)
      }
    )
  }

  private var transitionStyleBinding: Binding<TransitionStyle> {
    Binding(
      get: { settings.transitionStyle },
      set: { newValue in
        Self.applyTransitionStyle(newValue, to: settings, analytics: analytics)
      }
    )
  }

  private var blurredBackgroundFillBinding: Binding<Bool> {
    Binding(
      get: { settings.blurredBackgroundFillEnabled },
      set: { newValue in
        Self.applyBlurredBackgroundFillEnabled(newValue, to: settings, analytics: analytics)
      }
    )
  }

  private var dateAndLocationStampsBinding: Binding<Bool> {
    Binding(
      get: { settings.dateAndLocationStampsEnabled },
      set: { newValue in
        Self.applyDateAndLocationStampsEnabled(newValue, to: settings, analytics: analytics)
      }
    )
  }

  private var highlightModeBinding: Binding<HighlightMode> {
    Binding(
      get: { settings.highlightMode },
      set: { newValue in
        Self.applyHighlightMode(newValue, to: settings, analytics: analytics)
      }
    )
  }

  private var autoTrimEnabledBinding: Binding<Bool> {
    Binding(
      get: { settings.autoTrimEnabled },
      set: { newValue in
        Self.applyAutoTrimEnabled(newValue, to: settings, analytics: analytics)
      }
    )
  }

  private var autoTrimIntervalBinding: Binding<TrimInterval> {
    Binding(
      get: { settings.autoTrimInterval },
      set: { newValue in
        Self.applyAutoTrimInterval(newValue, to: settings, analytics: analytics)
      }
    )
  }

  private var sourceCleanupBinding: Binding<Bool> {
    Binding(
      get: { settings.deleteSourceClipsAfterMerge },
      set: { newValue in
        Self.applySourceCleanupEnabled(newValue, to: settings, analytics: analytics)
      }
    )
  }

  static func applyDefaultClipOrder(
    _ newValue: ClipOrder,
    to settings: AppSettings,
    analytics: any AnalyticsLogging
  ) {
    let previous = settings.defaultClipOrder
    guard newValue != previous else {
      return
    }

    settings.defaultClipOrder = newValue
    analytics.setUserProperty(.preferredClipOrder(newValue))
    analytics.log(
      .settingChanged(
        setting: .defaultClipOrder,
        value: newValue.analyticsValue,
        previousValue: previous.analyticsValue
      )
    )
  }

  static func applyTransitionStyle(
    _ newValue: TransitionStyle,
    to settings: AppSettings,
    analytics: any AnalyticsLogging
  ) {
    let previous = settings.transitionStyle
    guard newValue != previous else {
      return
    }

    settings.transitionStyle = newValue
    analytics.setUserProperty(.preferredTransitionStyle(newValue))
    analytics.log(
      .settingChanged(
        setting: .transitionStyle,
        value: newValue.analyticsValue,
        previousValue: previous.analyticsValue
      )
    )
  }

  static func applyBlurredBackgroundFillEnabled(
    _ newValue: Bool,
    to settings: AppSettings,
    analytics: any AnalyticsLogging
  ) {
    let previous = settings.blurredBackgroundFillEnabled
    guard newValue != previous else {
      return
    }

    let previousText: String
    if previous {
      previousText = "true"
    } else {
      previousText = "false"
    }

    let newText: String
    if newValue {
      newText = "true"
    } else {
      newText = "false"
    }

    settings.blurredBackgroundFillEnabled = newValue
    analytics.setUserProperty(.preferredBlurredBackgroundFillEnabled(newValue))
    analytics.log(
      .settingChanged(
        setting: .blurredBackgroundFillEnabled,
        value: newText,
        previousValue: previousText
      )
    )
  }

  static func applyDateAndLocationStampsEnabled(
    _ newValue: Bool,
    to settings: AppSettings,
    analytics: any AnalyticsLogging
  ) {
    let previous = settings.dateAndLocationStampsEnabled
    guard newValue != previous else {
      return
    }

    let previousText: String
    if previous {
      previousText = "true"
    } else {
      previousText = "false"
    }

    let newText: String
    if newValue {
      newText = "true"
    } else {
      newText = "false"
    }

    settings.dateAndLocationStampsEnabled = newValue
    analytics.setUserProperty(.preferredDateAndLocationStampsEnabled(newValue))
    analytics.log(
      .settingChanged(
        setting: .dateAndLocationStampsEnabled,
        value: newText,
        previousValue: previousText
      )
    )
  }

  static func applyHighlightMode(
    _ newValue: HighlightMode,
    to settings: AppSettings,
    analytics: any AnalyticsLogging
  ) {
    let previous = settings.highlightMode
    guard newValue != previous else {
      return
    }

    settings.highlightMode = newValue
    analytics.setUserProperty(.preferredHighlightMode(newValue))
    analytics.log(
      .settingChanged(
        setting: .highlightMode,
        value: newValue.analyticsValue,
        previousValue: previous.analyticsValue
      )
    )
  }

  static func applyAutoTrimEnabled(
    _ newValue: Bool,
    to settings: AppSettings,
    analytics: any AnalyticsLogging
  ) {
    let previous = settings.autoTrimEnabled
    guard newValue != previous else {
      return
    }

    let previousText: String
    if previous {
      previousText = "true"
    } else {
      previousText = "false"
    }

    let newText: String
    if newValue {
      newText = "true"
    } else {
      newText = "false"
    }

    settings.autoTrimEnabled = newValue
    analytics.setUserProperty(.preferredAutoTrimEnabled(newValue))
    analytics.log(
      .settingChanged(
        setting: .autoTrimEnabled,
        value: newText,
        previousValue: previousText
      )
    )
  }

  static func applyAutoTrimInterval(
    _ newValue: TrimInterval,
    to settings: AppSettings,
    analytics: any AnalyticsLogging
  ) {
    let previous = settings.autoTrimInterval
    guard newValue != previous else {
      return
    }

    settings.autoTrimInterval = newValue
    analytics.setUserProperty(.preferredAutoTrimInterval(newValue))
    analytics.log(
      .settingChanged(
        setting: .autoTrimInterval,
        value: newValue.analyticsValue,
        previousValue: previous.analyticsValue
      )
    )
  }

  static func applySourceCleanupEnabled(
    _ newValue: Bool,
    to settings: AppSettings,
    analytics: any AnalyticsLogging
  ) {
    let previous = settings.deleteSourceClipsAfterMerge
    guard newValue != previous else {
      return
    }

    let previousText: String
    if previous {
      previousText = "true"
    } else {
      previousText = "false"
    }

    let newText: String
    if newValue {
      newText = "true"
    } else {
      newText = "false"
    }

    settings.deleteSourceClipsAfterMerge = newValue
    analytics.setUserProperty(.preferredSourceCleanupEnabled(newValue))
    analytics.log(
      .settingChanged(
        setting: .sourceCleanupEnabled,
        value: newText,
        previousValue: previousText
      )
    )
  }

  static func handleRatingPromptRateTap(
    settings: AppSettings,
    analytics: any AnalyticsLogging
  ) -> URL {
    let mergeCount = settings.completedMergeCount
    settings.dismissRatingPrompt()
    analytics.log(.ratingPromptAction(action: .rateTapped, completedMergeCount: mergeCount))
    return HostAppContent.writeReviewURL
  }

  static func handleRatingPromptDismiss(
    settings: AppSettings,
    analytics: any AnalyticsLogging
  ) {
    let mergeCount = settings.completedMergeCount
    settings.dismissRatingPrompt()
    analytics.log(.ratingPromptAction(action: .dismissed, completedMergeCount: mergeCount))
  }

  static func handleAboutRateAppTap(
    settings: AppSettings,
    analytics: any AnalyticsLogging
  ) -> URL {
    settings.dismissRatingPrompt()
    analytics.log(.aboutActionTapped(.rateApp))
    return HostAppContent.writeReviewURL
  }

  private func refreshState(logScreenView: Bool) {
    settings.reload()
    if logScreenView {
      analytics.log(.screenView(screenName: "host_settings", screenClass: "ContentView"))
    }

    analytics.syncSettingsProperties(from: settings.makeConfiguration())

    guard !AppSettings.isRunningInPreviews else {
      return
    }

    let currentStatus = PHPhotoLibrary.authorizationStatus(for: .readWrite)
    photoAuthStatus = currentStatus
    analytics.setUserProperty(.photoAuthorizationStatus(currentStatus))

    if PhotoAccessPresentation(status: currentStatus).showsStatusBanner {
      if lastLoggedBannerStatus != currentStatus {
        lastLoggedBannerStatus = currentStatus
        analytics.log(.photoAccessBannerShown(status: currentStatus))
      }
    } else {
      lastLoggedBannerStatus = nil
    }
  }

  private func openAppSettings() {
    analytics.log(.openSystemSettingsTapped(status: photoAuthStatus))
    if let settingsURL = URL(string: UIApplication.openSettingsURLString) {
      openURL(settingsURL)
    }
  }

  private func startHostMergePicker() {
    analytics.log(.hostSelectVideosTapped)
    pendingPickedResults = []
    isShowingHostVideoPicker = true
  }

  private func presentPendingHostMergeSessionIfNeeded() {
    guard !pendingPickedResults.isEmpty else {
      return
    }

    let picked = pendingPickedResults
    pendingPickedResults = []

    let sessionID = UUID()
    let viewModel = ShareExtensionViewModel(
      providers: picked.map(\.itemProvider),
      assetIdentifiers: picked.map(\.assetIdentifier),
      sessionOrigin: .hostApp,
      settings: settings,
      analytics: analytics,
      maxClipCount: ShareExtensionLimits.defaultMaxClipCount,
      onCancel: {
        dismissHostMergeSession(id: sessionID)
      },
      onComplete: {
        dismissHostMergeSession(id: sessionID)
      }
    )
    presentedHostMergeViewModel = viewModel
    activeHostMergeSession = HostMergeSession(id: sessionID, viewModel: viewModel)
  }

  private func dismissHostMergeSession(id: UUID) {
    if activeHostMergeSession?.id == id {
      activeHostMergeSession = nil
    }
  }

  @MainActor
  static func completeHostMergeSheetDismissal(
    for viewModel: ShareExtensionViewModel?,
    refreshHostState: () -> Void
  ) {
    viewModel?.handleHostDismissal()
    refreshHostState()
  }
}

private struct HostMergeSession: Identifiable {
  let id: UUID
  let viewModel: ShareExtensionViewModel
}

// MARK: - Setting Icon

/// Standalone SF Symbol icon tinted with the setting's semantic or accent color.
private struct SettingIcon: View {
  let systemImage: String
  let color: Color

  var body: some View {
    Image(systemName: systemImage)
      .font(.title3)
      .imageScale(.medium)
      .foregroundStyle(color)
      .frame(width: 28, height: 28)
      .accessibilityHidden(true)
  }
}

// MARK: - Setting Action Label

private struct SettingActionLabel: View {
  let title: String
  let systemImage: String
  var color: Color = .accentColor

  var body: some View {
    Label {
      Text(title)
        .foregroundStyle(Color.primary)
    } icon: {
      SettingIcon(
        systemImage: systemImage,
        color: color
      )
    }
  }
}

// MARK: - Setting Picker Row

private struct SettingPickerRow<Option: SettingOption>: View {
  let title: String
  var description: String? = nil
  let systemImage: String
  var color: Color = .accentColor
  var monospacedDigit: Bool = false
  @Binding var selection: Option

  var body: some View {
    if let description {
      Menu {
        Picker(title, selection: $selection) {
          ForEach(Array(Option.allCases)) { option in
            optionText(for: option)
              .tag(option)
          }
        }
      } label: {
        HStack(alignment: .center, spacing: 12) {
          SettingIcon(
            systemImage: systemImage,
            color: color
          )

          VStack(alignment: .leading, spacing: 2) {
            Text(title)
              .font(.body)
              .foregroundStyle(Color.primary)
              .multilineTextAlignment(.leading)

            Text(description)
              .font(.footnote)
              .foregroundStyle(Color.secondary)
              .multilineTextAlignment(.leading)
              .fixedSize(horizontal: false, vertical: true)
          }
          .frame(maxWidth: .infinity, alignment: .leading)

          HStack(spacing: 5) {
            optionText(for: selection)
              .font(.body)

            Image(systemName: "chevron.up.chevron.down")
              .font(.caption.weight(.semibold))
          }
          .foregroundStyle(Color.secondary)
          .fixedSize()
        }
      }
      .accessibilityLabel("\(title), \(selection.displayName)")
    } else {
      Picker(selection: $selection) {
        ForEach(Array(Option.allCases)) { option in
          optionText(for: option)
            .tag(option)
        }
      } label: {
        Label {
          Text(title)
        } icon: {
          SettingIcon(
            systemImage: systemImage,
            color: color
          )
        }
      }
    }
  }

  @ViewBuilder
  private func optionText(for option: Option) -> some View {
    if monospacedDigit {
      Text(option.displayName).monospacedDigit()
    } else {
      Text(option.displayName)
    }
  }
}

// MARK: - Setting Toggle Row

private struct SettingToggleRow: View {
  let title: String
  let description: String
  let systemImage: String
  let color: Color
  @Binding var isOn: Bool

  var body: some View {
    HStack(alignment: .center, spacing: 12) {
      SettingIcon(
        systemImage: systemImage,
        color: color
      )

      Toggle(isOn: $isOn) {
        Text(title)
        Text(description)
          .font(.footnote)
          .foregroundStyle(.secondary)
          .fixedSize(horizontal: false, vertical: true)
      }
    }
  }
}

// MARK: - Quick Guide Step Row

private struct QuickGuideStepRow: View {
  let symbolName: String
  let text: String

  var body: some View {
    HStack(spacing: 12) {
      Image(systemName: symbolName)
        .font(.callout)
        .foregroundStyle(Color.accentColor)
        .frame(width: 28)
        .accessibilityHidden(true)

      Text(text)
        .font(.callout)
        .foregroundStyle(.primary)
        .fixedSize(horizontal: false, vertical: true)
    }
  }
}

#Preview {
  ContentView()
}
