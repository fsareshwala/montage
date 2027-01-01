import Foundation
import OtherApps
import Photos
import SwiftUI
import Testing
import UIKit

@testable import Montage

@Suite("Host App Presentation & Content")
struct HostAppPresentationTests {

  private static let allPhotoAuthorizationStatuses: [PHAuthorizationStatus] = [
    .authorized,
    .limited,
    .notDetermined,
    .denied,
    .restricted,
  ]

  @Test("PhotoAccessPresentation hides banner when authorized or notDetermined")
  func photoAccessBannerVisibility() {
    #expect(!PhotoAccessPresentation(status: .authorized).showsStatusBanner)
    #expect(!PhotoAccessPresentation(status: .notDetermined).showsStatusBanner)
    #expect(PhotoAccessPresentation(status: .limited).showsStatusBanner)
    #expect(PhotoAccessPresentation(status: .denied).showsStatusBanner)
    #expect(PhotoAccessPresentation(status: .restricted).showsStatusBanner)
  }

  @Test("PhotoAccessPresentation shows Open Settings button only for limited and denied")
  func photoAccessOpenSettingsButtonVisibility() {
    #expect(PhotoAccessPresentation(status: .limited).showsOpenSettingsButton)
    #expect(PhotoAccessPresentation(status: .denied).showsOpenSettingsButton)
    #expect(!PhotoAccessPresentation(status: .authorized).showsOpenSettingsButton)
    #expect(!PhotoAccessPresentation(status: .notDetermined).showsOpenSettingsButton)
    #expect(!PhotoAccessPresentation(status: .restricted).showsOpenSettingsButton)
  }

  @Test("PhotoAccessPresentation provides valid badges, colors, and copy for every status")
  func photoAccessMetadataForAllStatuses() {
    let authorized = PhotoAccessPresentation(status: .authorized)
    #expect(authorized.badgeSymbol == "checkmark.circle")
    #expect(authorized.badgeColor == .green)
    #expect(authorized.title == "Full Photo Access Enabled")

    let limited = PhotoAccessPresentation(status: .limited)
    #expect(limited.badgeSymbol == "info.circle")
    #expect(limited.badgeColor == .accentColor)
    #expect(limited.title == "Limited Photo Access")

    let notDetermined = PhotoAccessPresentation(status: .notDetermined)
    #expect(notDetermined.badgeSymbol == "photo.on.rectangle.angled")
    #expect(notDetermined.badgeColor == .accentColor)
    #expect(notDetermined.title == "Photo Library Access")

    let denied = PhotoAccessPresentation(status: .denied)
    #expect(denied.badgeSymbol == "lock")
    #expect(denied.badgeColor == .red)
    #expect(denied.title == "Photo Access Denied")

    let restricted = PhotoAccessPresentation(status: .restricted)
    #expect(restricted.badgeSymbol == "lock")
    #expect(restricted.badgeColor == .red)
    #expect(restricted.title == "Photo Access Restricted")

    for status in Self.allPhotoAuthorizationStatuses {
      let presentation = PhotoAccessPresentation(status: status)
      #expect(!presentation.title.isEmpty)
      #expect(!presentation.subtitle.isEmpty)
      #expect(UIImage(systemName: presentation.badgeSymbol) != nil)
    }
  }

  @Test("HostAppContent quick guide defines three ordered steps with valid SF Symbols")
  func quickGuideStepsAreValid() {
    let steps = HostAppContent.quickGuideSteps
    #expect(steps.count == 3)
    #expect(steps.map(\.text) == [
      "Select 2 or more clips in Photos",
      "Tap Share and pick Montage",
      "Reorder and Merge into one video",
    ])

    let uniqueIDs = Set(steps.map(\.id))
    #expect(uniqueIDs.count == steps.count)

    for step in steps {
      #expect(!step.symbolName.isEmpty)
      #expect(UIImage(systemName: step.symbolName) != nil)
    }

    #expect(HostAppContent.selectVideosButtonTitle == "Select Videos to Merge")
    #expect(HostAppContent.defaultClipOrderTitle == "Default Clip Order")
    #expect(HostAppContent.blurredBackgroundFillTitle == "Blurred Background Fill")
    #expect(UIImage(systemName: "rectangle.inset.filled") != nil)
    #expect(HostAppContent.dateAndLocationStampsTitle == "Date and Location Stamps")
    #expect(UIImage(systemName: "mappin.and.ellipse") != nil)
    #expect(HostAppContent.highlightModeTitle == "Highlight Mode")
    #expect(UIImage(systemName: "bolt.fill") != nil)
    #expect(HostAppContent.sourceCleanupDescription.contains("Favorited items"))
    #expect(HostAppContent.sourceCleanupDescription.contains("albums"))
  }

  @Test("HostAppContent external links point to valid App Store and GitHub HTTPS URLs")
  func externalLinksAreValidHTTPS() {
    #expect(HostAppContent.rateAppTitle == "Rate on the App Store")
    #expect(HostAppContent.appStoreURL == DeveloperAppInfo.montage.appStoreURL)
    #expect(HostAppContent.writeReviewURL == DeveloperAppInfo.montage.writeReviewURL)
    #expect(HostAppContent.appStoreURL.scheme == "https")
    #expect(HostAppContent.appStoreURL.host == "apps.apple.com")
    #expect(HostAppContent.appStoreURL.absoluteString.hasSuffix("/id6837926533"))
    #expect(HostAppContent.writeReviewURL.scheme == "https")
    #expect(HostAppContent.writeReviewURL.host == "apps.apple.com")
    #expect(HostAppContent.writeReviewURL.absoluteString.contains("/id6837926533"))
    #expect(HostAppContent.writeReviewURL.query == "action=write-review")
    #expect(HostAppContent.githubURL.scheme == "https")
    #expect(HostAppContent.githubURL.host == "github.com")
    #expect(HostAppContent.issuesURL.scheme == "https")
    #expect(HostAppContent.issuesURL.host == "github.com")
    #expect(HostAppContent.issuesURL.absoluteString.hasPrefix(HostAppContent.githubURL.absoluteString))
  }

  @Test("OtherAppsView excludes Montage and lists Forecash and Clean Dial with valid icons and URLs")
  func otherAppsCatalogIsValid() throws {
    let view = OtherAppsView()
    let apps = view.apps
    #expect(apps.map(\.appName) == ["Forecash", "Clean Dial"])
    #expect(!apps.contains(where: { $0.bundleIdentifier == Bundle.main.bundleIdentifier }))

    let uniqueIDs = Set(apps.map(\.id))
    #expect(uniqueIDs.count == apps.count)

    for app in apps {
      #expect(!app.description.isEmpty)
      let url = try #require(app.appStoreURL)
      #expect(url.scheme == "https")
      #expect(url.host == "apps.apple.com")
      #expect(app.iconUIImage != nil)
    }
  }

  @Test("PrivacyPolicyView describes local processing, no data collection, and links to source repository")
  func privacyPolicyContentIsComplete() {
    let text = PrivacyPolicyView.policyText
    #expect(!text.isEmpty)
    #expect(text.contains("January 1, 2027"))
    #expect(text.contains("Local Processing and On-Device Storage"))
    #expect(text.contains("1.5× and 2×"))
    #expect(text.contains("MapKit"))
    #expect(text.contains("CoreLocation"))
    #expect(text.contains("0.01-degree"))
    #expect(text.contains("Photo Library Access"))
    #expect(text.contains("PHPickerViewController"))
    #expect(text.contains("No Data Collection or Third-Party Tracking"))
    #expect(text.contains("External Links"))
    #expect(!text.contains("Google Analytics"))
    #expect(!text.contains("Firebase"))
    #expect(text.contains(HostAppContent.githubURL.absoluteString))
    #expect(text.contains(HostAppContent.issuesURL.absoluteString))
  }

  @Test("PrivacyPolicyView stays verbatim in sync with PRIVACY.md")
  func privacyPolicyMatchesMarkdownSource() throws {
    let privacyURL = try #require(
      Bundle(for: BundleToken.self).url(forResource: "PRIVACY", withExtension: "md"),
      "PRIVACY.md must be bundled as a resource in MontageTests"
    )
    let markdown = try String(contentsOf: privacyURL, encoding: .utf8)

    let rawBlocks = markdown
      .trimmingCharacters(in: .whitespacesAndNewlines)
      .components(separatedBy: "\n\n")
    let titleBlock = try #require(rawBlocks.first)
    #expect(titleBlock == "# \(PrivacyPolicyView.title)")

    let linkRegex = try NSRegularExpression(pattern: #"\[([^\]]+)\]\([^)]+\)"#)
    var renderedSections: [String] = []
    var pendingHeading: String?

    for block in rawBlocks.dropFirst() {
      let unwrapped = block
        .components(separatedBy: .newlines)
        .map { $0.trimmingCharacters(in: .whitespaces) }
        .joined(separator: " ")
      let normalized = linkRegex.stringByReplacingMatches(
        in: unwrapped,
        range: NSRange(unwrapped.startIndex..., in: unwrapped),
        withTemplate: "$1"
      )

      if normalized.hasPrefix("## ") {
        pendingHeading = "**\(normalized.dropFirst(3))**"
      } else if let heading = pendingHeading {
        renderedSections.append("\(heading)\n\(normalized)")
        pendingHeading = nil
      } else {
        renderedSections.append(normalized)
      }
    }

    #expect(pendingHeading == nil)
    #expect(renderedSections.joined(separator: "\n\n") == PrivacyPolicyView.policyText)
  }

  @Test("All host app user-facing copy satisfies wording constraints")
  func userFacingCopySatisfiesConstraints() {
    var allCopy = HostAppContent.allUserFacingStrings
    allCopy.append(PrivacyPolicyView.title)
    allCopy.append(PrivacyPolicyView.policyText)

    for status in Self.allPhotoAuthorizationStatuses {
      let presentation = PhotoAccessPresentation(status: status)
      allCopy.append(presentation.title)
      allCopy.append(presentation.subtitle)
    }

    for app in OtherAppsView().apps {
      allCopy.append(app.appName)
      allCopy.append(app.description)
    }

    for copy in allCopy {
      expectValidUserFacingCopy(copy)
    }

    #expect(HostAppContent.newPresetButtonTitle == "New Preset")
    #expect(HostAppContent.mergeDefaultsSectionTitle == "Merge Defaults")
    #expect(HostAppContent.settingsSectionTitle == "Settings")
    #expect(
      HostAppContent.mergeDefaultsRowTitles == [
        "Highlight Mode",
        "Date and Location Stamps",
        "Blurred Background Fill",
      ]
    )
    #expect(
      HostAppContent.settingsRowTitles(autoTrimEnabled: false) == [
        "Default Clip Order",
        "Transition Style",
        "Auto-Trim to Fixed Intervals",
        "Post-Merge Source Cleanup",
      ]
    )
    #expect(
      HostAppContent.settingsRowTitles(autoTrimEnabled: true) == [
        "Default Clip Order",
        "Transition Style",
        "Auto-Trim to Fixed Intervals",
        "Trim Interval",
        "Post-Merge Source Cleanup",
      ]
    )
  }

  @Test("Rating prompt card and About Rate on the App Store actions dismiss prompt and return write-review URL")
  @MainActor
  func ratingActionsDismissPromptAndReturnWriteReviewURL() {
    let suiteA = "com.sareshwala.faraaz.montage.tests.host.rate.\(UUID().uuidString)"
    let defaultsA = UserDefaults(suiteName: suiteA)!
    defaultsA.removePersistentDomain(forName: suiteA)
    defer {
      defaultsA.removePersistentDomain(forName: suiteA)
    }

    let settingsA = AppSettings(defaults: defaultsA)
    _ = settingsA.recordCompletedMerge()
    _ = settingsA.recordCompletedMerge()
    _ = settingsA.recordCompletedMerge()
    #expect(settingsA.shouldShowRatingPrompt == true)

    let cardReviewURL = ContentView.handleRatingPromptRateTap(settings: settingsA)
    #expect(cardReviewURL == HostAppContent.writeReviewURL)
    #expect(settingsA.shouldShowRatingPrompt == false)
    #expect(settingsA.isRatingPromptDismissed == true)

    let suiteB = "com.sareshwala.faraaz.montage.tests.host.dismiss.\(UUID().uuidString)"
    let defaultsB = UserDefaults(suiteName: suiteB)!
    defaultsB.removePersistentDomain(forName: suiteB)
    defer {
      defaultsB.removePersistentDomain(forName: suiteB)
    }

    let settingsB = AppSettings(defaults: defaultsB)
    for _ in 0..<4 {
      _ = settingsB.recordCompletedMerge()
    }

    ContentView.handleRatingPromptDismiss(settings: settingsB)
    #expect(settingsB.shouldShowRatingPrompt == false)

    let suiteC = "com.sareshwala.faraaz.montage.tests.host.about.\(UUID().uuidString)"
    let defaultsC = UserDefaults(suiteName: suiteC)!
    defaultsC.removePersistentDomain(forName: suiteC)
    defer {
      defaultsC.removePersistentDomain(forName: suiteC)
    }

    let settingsC = AppSettings(defaults: defaultsC)
    let aboutReviewURL = ContentView.handleAboutRateAppTap(settings: settingsC)
    #expect(aboutReviewURL == HostAppContent.writeReviewURL)
    #expect(settingsC.isRatingPromptDismissed == true)
    for _ in 0..<3 {
      _ = settingsC.recordCompletedMerge()
    }

    #expect(settingsC.shouldShowRatingPrompt == false)
  }

  @Test("Host app views host cleanly in UIHostingController")
  @MainActor
  func hostAppViewsRenderSafely() {
    let suiteName = "com.sareshwala.faraaz.montage.tests.host.render.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suiteName)!
    defaults.removePersistentDomain(forName: suiteName)
    defer {
      defaults.removePersistentDomain(forName: suiteName)
    }

    let eligibleSettings = AppSettings(defaults: defaults)
    for _ in 0..<AppSettings.requiredMergesForRatingPrompt {
      _ = eligibleSettings.recordCompletedMerge()
    }

    eligibleSettings.highlightMode = .fiveSeconds
    eligibleSettings.autoTrimEnabled = true

    expectRendersSafely(ContentView(), in: CGSize(width: 390, height: 844))
    expectRendersSafely(
      ContentView(settings: eligibleSettings),
      in: CGSize(width: 390, height: 844)
    )
    expectRendersSafely(
      PresetEditorView(defaultSettings: eligibleSettings, onSave: { _ in }, onCancel: {}),
      in: CGSize(width: 390, height: 844)
    )
    expectRendersSafely(PrivacyPolicyView(), in: CGSize(width: 390, height: 844))
    expectRendersSafely(Form { OtherAppsView() }, in: CGSize(width: 390, height: 400))
  }
}

private final class BundleToken {}
