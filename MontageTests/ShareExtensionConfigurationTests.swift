import Foundation
import Testing

@testable import Montage

@Suite("App and Share Extension Bundle Configuration")
struct ShareExtensionConfigurationTests {

  @Test("Host app Info.plist has expected display name, bundle ID, and clean usage description")
  func hostAppPhotoUsageDescription() throws {
    #expect(Bundle.main.bundleIdentifier == "com.sareshwala.faraaz.montage")
    #expect(
      Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String == "Montage")
    #expect(
      Bundle.main.object(forInfoDictionaryKey: "ITSAppUsesNonExemptEncryption") as? Bool == false)

    let usage = try #require(
      Bundle.main.object(forInfoDictionaryKey: "NSPhotoLibraryUsageDescription") as? String
    )
    expectValidUserFacingCopy(usage)

    let backgroundModes = try #require(
      Bundle.main.object(forInfoDictionaryKey: "UIBackgroundModes") as? [String]
    )
    #expect(backgroundModes.contains("fetch"))

    let bgTaskIDs = try #require(
      Bundle.main.object(forInfoDictionaryKey: "BGTaskSchedulerPermittedIdentifiers") as? [String]
    )
    #expect(bgTaskIDs.contains(AnalyticsBackgroundFlushScheduler.taskIdentifier))
    #expect(Bundle.main.url(forResource: "GoogleService-Info", withExtension: "plist") != nil)
  }

  @Test("Embedded ShareExtension declares valid Photos Share Sheet activation rules")
  func shareExtensionActivationRuleAndMetadata() throws {
    let extensionBundle = try Bundle.embeddedShareExtension()
    let info = try #require(extensionBundle.infoDictionary)

    #expect(extensionBundle.bundleIdentifier == "com.sareshwala.faraaz.montage.share")
    #expect(info["CFBundleDisplayName"] as? String == "Montage")
    #expect(info["ITSAppUsesNonExemptEncryption"] as? Bool == false)

    let usage = try #require(info["NSPhotoLibraryUsageDescription"] as? String)
    expectValidUserFacingCopy(usage)

    let nsExtension = try #require(info["NSExtension"] as? [String: Any])
    #expect(nsExtension["NSExtensionPointIdentifier"] as? String == "com.apple.share-services")
    #expect(nsExtension["NSExtensionPrincipalClass"] as? String == "ShareViewController")
    #expect(nsExtension["NSExtensionMainStoryboard"] == nil)

    let attributes = try #require(nsExtension["NSExtensionAttributes"] as? [String: Any])

    // Must be a dictionary activation rule (not a predicate string) with movie support >= 2
    // and without NSExtensionActivationSupportsAttachmentsWithMinCount, which prevents the
    // extension from appearing in the iOS Photos Share Sheet.
    let activationRule = try #require(attributes["NSExtensionActivationRule"] as? [String: Any])
    let maxMovieCount = try #require(
      activationRule["NSExtensionActivationSupportsMovieWithMaxCount"] as? Int
    )
    #expect(maxMovieCount >= 2)
    #expect(activationRule["NSExtensionActivationSupportsAttachmentsWithMinCount"] == nil)
    #expect(ShareExtensionLimits.maxClipCount(in: extensionBundle) == maxMovieCount)
    #expect(ShareExtensionLimits.defaultMaxClipCount == maxMovieCount)
    #expect(ShareExtensionLimits.maxClipCount(in: Bundle.main) == ShareExtensionLimits.defaultMaxClipCount)
  }

  @Test("Both host app and ShareExtension bundle a valid PrivacyInfo.xcprivacy manifest")
  func privacyManifestsPresentAndValid() throws {
    let extensionBundle = try Bundle.embeddedShareExtension()

    for bundle in [Bundle.main, extensionBundle] {
      let manifestURL = try #require(
        bundle.url(forResource: "PrivacyInfo", withExtension: "xcprivacy"),
        "Missing PrivacyInfo.xcprivacy in \(bundle.bundleURL.lastPathComponent)"
      )
      let data = try Data(contentsOf: manifestURL)
      let plist = try #require(
        PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
      )

      #expect(plist["NSPrivacyTracking"] as? Bool == false)
      #expect((plist["NSPrivacyTrackingDomains"] as? [String])?.isEmpty == true)

      let collectedTypes = try #require(
        plist["NSPrivacyCollectedDataTypes"] as? [[String: Any]]
      )
      let declaredTypeNames = Set(
        collectedTypes.compactMap { $0["NSPrivacyCollectedDataType"] as? String }
      )
      #expect(
        declaredTypeNames == [
          "NSPrivacyCollectedDataTypeProductInteraction",
          "NSPrivacyCollectedDataTypeCoarseLocation",
          "NSPrivacyCollectedDataTypeDeviceID",
        ]
      )

      for entry in collectedTypes {
        #expect(entry["NSPrivacyCollectedDataTypeLinked"] as? Bool == false)
        #expect(entry["NSPrivacyCollectedDataTypeTracking"] as? Bool == false)
        let purposes = try #require(entry["NSPrivacyCollectedDataTypePurposes"] as? [String])
        #expect(purposes == ["NSPrivacyCollectedDataTypePurposeAnalytics"])
      }

      let apiTypes = try #require(plist["NSPrivacyAccessedAPITypes"] as? [[String: Any]])
      let userDefaultsEntry = try #require(
        apiTypes.first {
          $0["NSPrivacyAccessedAPIType"] as? String == "NSPrivacyAccessedAPICategoryUserDefaults"
        }
      )
      let reasons = try #require(userDefaultsEntry["NSPrivacyAccessedAPITypeReasons"] as? [String])
      #expect(reasons.contains("1C8F.1"))
      #expect(reasons.contains("CA92.1"))
    }
  }
}
