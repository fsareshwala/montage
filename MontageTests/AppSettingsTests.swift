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

    #expect(settings.transitionStyle == .none)
    #expect(settings.preserveMetadata == true)
    #expect(settings.deleteSourceClipsAfterMerge == false)
    #expect(settings.autoTrimEnabled == false)
    #expect(settings.autoTrimInterval == .thirtySeconds)
  }

  @Test("Changes persist across separate AppSettings instances sharing UserDefaults")
  func persistenceAcrossInstances() {
    let (defaults, suiteName) = makeIsolatedDefaults()
    defer { defaults.removePersistentDomain(forName: suiteName) }

    let hostSettings = AppSettings(defaults: defaults)
    hostSettings.transitionStyle = .crossDissolve
    hostSettings.preserveMetadata = false
    hostSettings.deleteSourceClipsAfterMerge = true
    hostSettings.autoTrimEnabled = true
    hostSettings.autoTrimInterval = .fiveSeconds

    // Simulate the Share Extension loading preferences from the same shared suite.
    let extensionSettings = AppSettings(defaults: defaults)

    #expect(extensionSettings.transitionStyle == .crossDissolve)
    #expect(extensionSettings.preserveMetadata == false)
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

    defaults.set(TransitionStyle.slide.rawValue, forKey: "transitionStyle")
    defaults.set(false, forKey: "preserveMetadata")
    defaults.set(true, forKey: "deleteSourceClipsAfterMerge")
    defaults.set(true, forKey: "autoTrimEnabled")
    defaults.set(TrimInterval.fiveSeconds.rawValue, forKey: "autoTrimInterval")

    settings.reload()

    #expect(settings.transitionStyle == .slide)
    #expect(settings.preserveMetadata == false)
    #expect(settings.deleteSourceClipsAfterMerge == true)
    #expect(settings.autoTrimEnabled == true)
    #expect(settings.autoTrimInterval == .fiveSeconds)
  }

  @Test("reload() safely falls back to defaults for invalid, removed, or missing raw values")
  func reloadFallsBackOnInvalidValues() {
    let (defaults, suiteName) = makeIsolatedDefaults()
    defer { defaults.removePersistentDomain(forName: suiteName) }

    let settings = AppSettings(defaults: defaults)
    settings.transitionStyle = .dipToBlack
    settings.preserveMetadata = false
    settings.autoTrimInterval = .fiveSeconds

    defaults.set("unknown_style", forKey: "transitionStyle")
    defaults.removeObject(forKey: "preserveMetadata")
    defaults.set(60, forKey: "autoTrimInterval")

    settings.reload()

    #expect(settings.transitionStyle == .none)
    #expect(settings.preserveMetadata == true)
    #expect(settings.autoTrimInterval == .thirtySeconds)
  }

  @Test("makeConfiguration() returns an immutable snapshot matching current settings")
  func makeConfigurationSnapshot() {
    let (defaults, suiteName) = makeIsolatedDefaults()
    defer { defaults.removePersistentDomain(forName: suiteName) }

    let settings = AppSettings(defaults: defaults)
    settings.transitionStyle = .dipToBlack
    settings.preserveMetadata = true
    settings.deleteSourceClipsAfterMerge = true
    settings.autoTrimEnabled = true
    settings.autoTrimInterval = .fiveSeconds

    let snapshot = settings.makeConfiguration()

    // Mutating settings afterwards must not affect the captured snapshot.
    settings.transitionStyle = .none
    settings.autoTrimEnabled = false

    #expect(MergeConfiguration.transitionDuration == 0.5)
    #expect(snapshot.transitionStyle == .dipToBlack)
    #expect(snapshot.preserveMetadata == true)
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
  }
}
