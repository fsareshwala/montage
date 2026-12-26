import Foundation
import Testing

@testable import Montage

@Suite("AppSettings and Shared Preferences")
@MainActor
struct AppSettingsTests {
  private func makeIsolatedDefaults() -> (UserDefaults, String) {
    let suiteName = "com.sareshwala.faraaz.montage.tests.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suiteName)!
    defaults.removePersistentDomain(forName: suiteName)
    return (defaults, suiteName)
  }

  @Test("Fresh store uses expected defaults")
  func defaultsOnFreshStore() {
    let (defaults, suiteName) = makeIsolatedDefaults()
    defer { defaults.removePersistentDomain(forName: suiteName) }

    let settings = AppSettings(defaults: defaults)

    #expect(settings.defaultClipOrder == .selectionOrder)
    #expect(settings.transitionStyle == .none)
    #expect(settings.blurredBackgroundFillEnabled == true)
    #expect(settings.dateAndLocationStampsEnabled == false)
    #expect(settings.highlightMode == .off)
    #expect(settings.deleteSourceClipsAfterMerge == false)
    #expect(settings.autoTrimEnabled == false)
    #expect(settings.autoTrimInterval == .thirtySeconds)
    #expect(settings.completedMergeCount == 0)
    #expect(settings.isRatingPromptDismissed == false)
    #expect(settings.shouldShowRatingPrompt == false)
  }

  @Test("Changes persist across separate AppSettings instances sharing UserDefaults")
  func persistenceAcrossInstances() {
    let (defaults, suiteName) = makeIsolatedDefaults()
    defer { defaults.removePersistentDomain(forName: suiteName) }

    let hostSettings = AppSettings(defaults: defaults)
    hostSettings.defaultClipOrder = .chronological
    hostSettings.transitionStyle = .crossDissolve
    hostSettings.blurredBackgroundFillEnabled = false
    hostSettings.dateAndLocationStampsEnabled = true
    hostSettings.highlightMode = .fiveSeconds
    hostSettings.deleteSourceClipsAfterMerge = true
    hostSettings.autoTrimEnabled = true
    hostSettings.autoTrimInterval = .fiveSeconds

    // Simulate the Share Extension loading preferences from the same shared suite.
    let extensionSettings = AppSettings(defaults: defaults)

    #expect(extensionSettings.defaultClipOrder == .chronological)
    #expect(extensionSettings.transitionStyle == .crossDissolve)
    #expect(extensionSettings.blurredBackgroundFillEnabled == false)
    #expect(extensionSettings.dateAndLocationStampsEnabled == true)
    #expect(extensionSettings.highlightMode == .fiveSeconds)
    #expect(extensionSettings.deleteSourceClipsAfterMerge == true)
    #expect(extensionSettings.autoTrimEnabled == true)
    #expect(extensionSettings.autoTrimInterval == .fiveSeconds)
  }

  @Test("reload() picks up external UserDefaults updates")
  func reloadPicksUpExternalChanges() {
    let (defaults, suiteName) = makeIsolatedDefaults()
    defer { defaults.removePersistentDomain(forName: suiteName) }

    let settings = AppSettings(defaults: defaults)
    #expect(settings.transitionStyle == .none)

    defaults.set(ClipOrder.chronological.rawValue, forKey: "defaultClipOrder")
    defaults.set(TransitionStyle.slide.rawValue, forKey: "transitionStyle")
    defaults.set(false, forKey: "blurredBackgroundFillEnabled")
    defaults.set(true, forKey: "dateAndLocationStampsEnabled")
    defaults.set(HighlightMode.tenSeconds.rawValue, forKey: "highlightMode")
    defaults.set(true, forKey: "deleteSourceClipsAfterMerge")
    defaults.set(true, forKey: "autoTrimEnabled")
    defaults.set(TrimInterval.fiveSeconds.rawValue, forKey: "autoTrimInterval")

    settings.reload()

    #expect(settings.defaultClipOrder == .chronological)
    #expect(settings.transitionStyle == .slide)
    #expect(settings.blurredBackgroundFillEnabled == false)
    #expect(settings.dateAndLocationStampsEnabled == true)
    #expect(settings.highlightMode == .tenSeconds)
    #expect(settings.deleteSourceClipsAfterMerge == true)
    #expect(settings.autoTrimEnabled == true)
    #expect(settings.autoTrimInterval == .fiveSeconds)
  }

  @Test("reload() safely falls back to defaults for invalid, removed, or missing raw values")
  func reloadFallsBackOnInvalidValues() {
    let (defaults, suiteName) = makeIsolatedDefaults()
    defer { defaults.removePersistentDomain(forName: suiteName) }

    let settings = AppSettings(defaults: defaults)
    settings.defaultClipOrder = .chronological
    settings.transitionStyle = .dipToBlack
    settings.blurredBackgroundFillEnabled = false
    settings.deleteSourceClipsAfterMerge = true
    settings.autoTrimInterval = .fiveSeconds

    defaults.set("unknown_order", forKey: "defaultClipOrder")
    defaults.set("unknown_style", forKey: "transitionStyle")
    defaults.removeObject(forKey: "blurredBackgroundFillEnabled")
    defaults.removeObject(forKey: "dateAndLocationStampsEnabled")
    defaults.set(99, forKey: "highlightMode")
    defaults.removeObject(forKey: "deleteSourceClipsAfterMerge")
    defaults.set(60, forKey: "autoTrimInterval")

    settings.reload()

    #expect(settings.defaultClipOrder == .selectionOrder)
    #expect(settings.transitionStyle == .none)
    #expect(settings.blurredBackgroundFillEnabled == true)
    #expect(settings.dateAndLocationStampsEnabled == false)
    #expect(settings.highlightMode == .off)
    #expect(settings.deleteSourceClipsAfterMerge == false)
    #expect(settings.autoTrimInterval == .thirtySeconds)

    defaults.set("not_a_bool", forKey: "blurredBackgroundFillEnabled")
    settings.reload()
    #expect(settings.blurredBackgroundFillEnabled == true)
  }

  @Test("makeConfiguration() returns an immutable snapshot matching current settings")
  func makeConfigurationSnapshot() {
    let (defaults, suiteName) = makeIsolatedDefaults()
    defer { defaults.removePersistentDomain(forName: suiteName) }

    let settings = AppSettings(defaults: defaults)
    settings.defaultClipOrder = .chronological
    settings.transitionStyle = .dipToBlack
    settings.blurredBackgroundFillEnabled = false
    settings.dateAndLocationStampsEnabled = true
    settings.highlightMode = .threeSeconds
    settings.deleteSourceClipsAfterMerge = true
    settings.autoTrimEnabled = true
    settings.autoTrimInterval = .fiveSeconds

    let snapshot = settings.makeConfiguration()

    // Mutating settings afterwards must not affect the captured snapshot.
    settings.defaultClipOrder = .selectionOrder
    settings.transitionStyle = .none
    settings.blurredBackgroundFillEnabled = true
    settings.dateAndLocationStampsEnabled = false
    settings.highlightMode = .off
    settings.autoTrimEnabled = false

    #expect(MergeConfiguration.transitionDuration == 0.5)
    #expect(snapshot.defaultClipOrder == .chronological)
    #expect(snapshot.withAutoTrimEnabled(false).defaultClipOrder == .chronological)
    #expect(snapshot.withAutoTrimEnabled(false).blurredBackgroundFillEnabled == false)
    #expect(snapshot.withAutoTrimEnabled(false).dateAndLocationStampsEnabled == true)
    #expect(snapshot.withAutoTrimEnabled(false).highlightMode == .threeSeconds)
    #expect(snapshot.withHighlightMode(.fiveSeconds).highlightMode == .fiveSeconds)
    #expect(snapshot.withBackgroundMusic(.builtIn(.gentlePiano)).backgroundMusic == .builtIn(.gentlePiano))
    #expect(
      MergeConfiguration(backgroundMusic: .builtIn(.sunnyUpbeat))
        .backgroundMusic == .builtIn(.sunnyUpbeat)
    )
    #expect(
      MergeConfiguration(highlightMode: .fiveSeconds).highlightMode == .fiveSeconds
    )
    #expect(snapshot.transitionStyle == .dipToBlack)
    #expect(snapshot.blurredBackgroundFillEnabled == false)
    #expect(snapshot.dateAndLocationStampsEnabled == true)
    #expect(snapshot.deleteSourceClipsAfterMerge == true)
    #expect(snapshot.autoTrimEnabled == true)
    #expect(snapshot.autoTrimInterval == .fiveSeconds)
  }

  @Test("App Group identifier and shared container URL are valid")
  func appGroupConfiguration() {
    #expect(AppSettings.appGroupIdentifier == "group.com.sareshwala.faraaz.montage")
    #expect(AppSettings.sharedContainerURL.isFileURL)
  }

  @Test("Setting option enums expose complete, clean display names and values")
  func optionEnumsMetadata() {
    #expect(ClipOrder.allCases == [.selectionOrder, .chronological])
    #expect(ClipOrder.selectionOrder.displayName == "Selection Order")
    #expect(ClipOrder.chronological.displayName == "Chronological")
    for order in ClipOrder.allCases {
      #expect(order.id == order.rawValue)
      expectValidUserFacingCopy(order.displayName)
    }

    #expect(TransitionStyle.allCases == [.none, .crossDissolve, .dipToBlack, .slide])
    #expect(TransitionStyle.none.displayName == "None")
    for style in TransitionStyle.allCases {
      #expect(style.id == style.rawValue)
      expectValidUserFacingCopy(style.displayName)
    }

    #expect(TrimInterval.allCases == [.fiveSeconds, .fifteenSeconds, .thirtySeconds])
    #expect(TrimInterval.fiveSeconds.seconds == 5)
    #expect(TrimInterval.fiveSeconds.displayName == "5 seconds")
    #expect(TrimInterval.fiveSeconds.markLabel == "5-second")
    #expect(TrimInterval.fifteenSeconds.seconds == 15)
    #expect(TrimInterval.fifteenSeconds.displayName == "15 seconds")
    #expect(TrimInterval.fifteenSeconds.markLabel == "15-second")
    #expect(TrimInterval.thirtySeconds.seconds == 30)
    #expect(TrimInterval.thirtySeconds.displayName == "30 seconds")
    #expect(TrimInterval.thirtySeconds.markLabel == "30-second")
    for interval in TrimInterval.allCases {
      #expect(interval.id == interval.rawValue)
      expectValidUserFacingCopy(interval.displayName)
      expectValidUserFacingCopy(interval.markLabel)
    }

    #expect(HighlightMode.allCases == [.off, .threeSeconds, .fiveSeconds, .tenSeconds])
    #expect(HighlightMode.off.isEnabled == false)
    #expect(HighlightMode.off.targetDurationSeconds == nil)
    #expect(HighlightMode.threeSeconds.targetDurationSeconds == 3.0)
    #expect(HighlightMode.fiveSeconds.targetDurationSeconds == 5.0)
    #expect(HighlightMode.tenSeconds.targetDurationSeconds == 10.0)
    for mode in HighlightMode.allCases {
      #expect(mode.id == mode.rawValue)
      expectValidUserFacingCopy(mode.displayName)
      expectValidUserFacingCopy(mode.shortLabel)
    }

    #expect(
      BuiltInMusicMood.allCases == [.warmAcoustic, .sunnyUpbeat, .gentlePiano, .calmAmbient]
    )
    for mood in BuiltInMusicMood.allCases {
      #expect(mood.id == mood.rawValue)
      expectValidUserFacingCopy(mood.displayName)
    }

    #expect(BackgroundMusicSelection.none.isEnabled == false)
    #expect(BackgroundMusicSelection.none.displayName == "None")
    #expect(BackgroundMusicSelection.builtIn(.warmAcoustic).isEnabled == true)
    #expect(BackgroundMusicSelection.builtIn(.warmAcoustic).displayName == "Warm Acoustic")
    #expect(
      BackgroundMusicSelection.customFile(
        url: URL(fileURLWithPath: "/tmp/song.m4a"),
        displayName: "Summer Track"
      ).displayName == "Summer Track"
    )
  }

  @Test("ClipOrder.sorted orders timestamped clips oldest-first, breaks ties stably, and trails untimestamped clips")
  func clipOrderSortingBehavior() {
    let base = Date(timeIntervalSince1970: 1_750_000_000)
    let newer = ClipItem(
      fileURL: URL(fileURLWithPath: "/tmp/newer.mov"),
      duration: 4.0,
      naturalSize: CGSize(width: 1080, height: 1920),
      creationDate: base.addingTimeInterval(120)
    )
    let untimestampedA = ClipItem(
      fileURL: URL(fileURLWithPath: "/tmp/no_date_a.mov"),
      duration: 3.0,
      naturalSize: CGSize(width: 1080, height: 1920),
      creationDate: nil
    )
    let olderTie1 = ClipItem(
      fileURL: URL(fileURLWithPath: "/tmp/older_1.mov"),
      duration: 5.0,
      naturalSize: CGSize(width: 1080, height: 1920),
      creationDate: base
    )
    let olderTie2 = ClipItem(
      fileURL: URL(fileURLWithPath: "/tmp/older_2.mov"),
      duration: 6.0,
      naturalSize: CGSize(width: 1080, height: 1920),
      creationDate: base
    )
    let untimestampedB = ClipItem(
      fileURL: URL(fileURLWithPath: "/tmp/no_date_b.mov"),
      duration: 2.0,
      naturalSize: CGSize(width: 1080, height: 1920),
      creationDate: nil
    )

    let input = [newer, untimestampedA, olderTie1, olderTie2, untimestampedB]

    #expect(ClipOrder.selectionOrder.sorted(input).map(\.id) == input.map(\.id))
    #expect(
      ClipOrder.chronological.sorted(input).map(\.id) == [
        olderTie1.id,
        olderTie2.id,
        newer.id,
        untimestampedA.id,
        untimestampedB.id,
      ]
    )
    #expect(ClipOrder.chronological.sorted([newer]).map(\.id) == [newer.id])
  }

  @Test("Rating prompt becomes eligible at 3 completed merges, syncs across reload, and dismisses permanently")
  func ratingPromptMilestoneAndDismissalPersistence() {
    let (defaults, suiteName) = makeIsolatedDefaults()
    defer {
      defaults.removePersistentDomain(forName: suiteName)
    }

    let extensionSettings = AppSettings(defaults: defaults)
    let hostSettings = AppSettings(defaults: defaults)

    #expect(AppSettings.requiredMergesForRatingPrompt == 3)
    #expect(hostSettings.shouldShowRatingPrompt == false)

    #expect(extensionSettings.recordCompletedMerge() == 1)
    #expect(extensionSettings.shouldShowRatingPrompt == false)

    #expect(extensionSettings.recordCompletedMerge() == 2)
    hostSettings.reload()
    #expect(hostSettings.completedMergeCount == 2)
    #expect(hostSettings.shouldShowRatingPrompt == false)

    #expect(extensionSettings.recordCompletedMerge() == 3)
    #expect(extensionSettings.shouldShowRatingPrompt == true)

    hostSettings.reload()
    #expect(hostSettings.completedMergeCount == 3)
    #expect(hostSettings.isRatingPromptDismissed == false)
    #expect(hostSettings.shouldShowRatingPrompt == true)

    hostSettings.dismissRatingPrompt()
    #expect(hostSettings.isRatingPromptDismissed == true)
    #expect(hostSettings.shouldShowRatingPrompt == false)

    // Subsequent merges or reloads must never resurrect a dismissed rating prompt.
    #expect(extensionSettings.recordCompletedMerge() == 4)
    extensionSettings.reload()
    #expect(extensionSettings.isRatingPromptDismissed == true)
    #expect(extensionSettings.shouldShowRatingPrompt == false)

    let freshHostSettings = AppSettings(defaults: defaults)
    #expect(freshHostSettings.completedMergeCount == 4)
    #expect(freshHostSettings.isRatingPromptDismissed == true)
    #expect(freshHostSettings.shouldShowRatingPrompt == false)
  }
}
