import SwiftUI
import UICompatibility

/// Displays the Montage privacy policy describing on-device processing, anonymous usage analytics,
/// and open-source transparency.
struct PrivacyPolicyView: View {
  static let title = "Privacy Policy"

  static let policyText = """
    **Effective Date:** December 26, 2026

    Your privacy is our priority. Montage is designed to combine and trim your video clips and Live Photos locally on your device. Montage requires no user account, operates no account or media servers, and never collects, stores remotely, or shares your personal videos, Live Photos, audio, thumbnails, filenames, capture dates, or GPS coordinates.

    **1. Local Processing and On-Device Storage**
    All media processing—including video, Live Photo, and photo merging, orientation normalization, Slo-Mo speed-ramp and HDR/SDR color handling, audio loudness analysis and muting, transitions, previews, auto-trimming, and embedded or PhotoKit metadata preservation—happens entirely on your device using Apple's AVFoundation, PhotoKit, Vision, SoundAnalysis, and AppIntents frameworks (using on-device Vision face and saliency analysis for Ken Burns framing on photos, Vision and SoundAnalysis for Smart Highlight Mode clip scoring and automatic speech or laughter ducking behind optional background music beds synthesized on-device or picked from Files, AppIntents for optional Apple Shortcuts actions that return merged videos directly without modifying your Photo Library, and Apple's MapKit or CoreLocation reverse geocoding when optional Date and Location Stamps are enabled). Your saved preferences—along with a non-personal completed-merge count and dismissal flag for the optional in-app rating card—are stored locally in Montage's shared App Group UserDefaults container so both the app and the Share Sheet can read them. Selected clips, custom audio files chosen through iOS's document picker, and temporary exports are staged locally inside that App Group container (excluded from iCloud backups) and deleted automatically when changed, when a clip is removed, when your save completes, or when the sheet closes, with an automatic sweep removing any orphaned temporary files older than one hour. Saved merge presets are stored in that same App Group UserDefaults container, and any custom audio file attached to a saved preset is stored locally inside that backup-excluded App Group container and deleted automatically when replaced or when the preset is deleted.

    **2. Photo Library Access**
    When you choose clips in the app or add clips in the merge sheet, Montage uses Apple's system PHPickerViewController, which provides only the specific videos, Live Photos, and photos you select without granting access to the rest of your library. Montage requests Photo Library read and write permission only when saving. When granted (Full or Limited Access), Photo Library access is used on-device solely to match your selected clips to their library assets (comparing capture timestamps, durations, pixel dimensions, media subtypes, and resource filenames), read capture dates, GPS locations, Slo-Mo timing, and Live Photo paired video resources (allowing iOS PhotoKit to download your selected iCloud Photos media to your device when needed), save merged or trimmed videos back to your library, and—when Post-Merge Source Cleanup is enabled—verify that favorited items and items in user albums are excluded before showing iOS's native deletion prompt.

    **3. Open Source**
    Montage's source code is open source under the MIT License so you can inspect every PhotoKit query, media pipeline step, and analytics event directly at https://github.com/fsareshwala/montage.

    **4. Anonymous Usage Analytics**
    To understand feature reliability and guide future improvements, Montage uses Google Analytics for Firebase (FirebaseAnalyticsCore, linked without Apple's Advertising Identifier or AdSupport framework) to collect non-personal product telemetry that is not linked to your identity. Collected events and properties are limited to screen views and UI interactions, saved feature preferences, Photo Library authorization state, clip counts, rounded input and output durations, frame orientation category (portrait, landscape, or square), warning counts, export preset tier, clip-load and export latency, sanitized error codes (domain and numeric code only, with file paths removed), and boolean flags recording only whether a creation date or GPS location was preserved (never the date, time, or coordinates themselves). Google Analytics also automatically records standard technical metadata including app and iOS version, device model, language, a random installation-specific app-instance identifier, and approximate region (coarse country or city derived by Google from the network IP address, never from device Location Services or your media's GPS metadata). Events logged in the Share Extension or via Apple Shortcuts when the main app is inactive are sent over HTTPS through Montage's open-source stateless Cloud Function relay on Google Cloud, authenticated via Firebase App Check (Apple App Attest), storing no request payloads, tokens, identifiers, or IP logs, and truncating IPv4 addresses to /24 and IPv6 addresses to /48 before forwarding to Google Analytics for coarse country-level geolocation. When the device is offline, before the main app has been opened for the first time, or if a relay request cannot finish before iOS suspends the extension, those events fall back to a temporary local queue in Montage's App Group container (capped at 500 records) and are deleted as soon as the Montage app uploads them. Montage contains no ads, collects no advertising identifiers, does not use App Tracking Transparency, and never tracks you across apps or websites owned by other companies.

    **5. Third-Party Services and External Links**
    Google Analytics for Firebase (including Firebase App Check for request attestation and the stateless Google Cloud relay described in Section 4) is the only third-party service integrated into Montage and is used solely for the unlinked product analytics and diagnostics described above. No personal information, video or audio content, thumbnails, filenames, capture timestamps, or GPS coordinates are ever sent to the relay or Google Analytics. Details on how Google processes data are available in Google's Privacy Policy at https://policies.google.com/privacy. Tapping optional links in the app—such as GitHub for source code or issue reports, or the Apple App Store to rate Montage or view apps under Other Apps from the Developer—opens those external destinations under their respective privacy policies.

    **6. Changes to This Policy**
    This policy may be updated from time to time. Any changes will be reflected by updating the "Effective Date" at the top of this page.

    **7. Contact**
    If you have questions about this Privacy Policy or Montage's privacy practices, please open an issue at https://github.com/fsareshwala/montage/issues.
    """

  @State private var isCurrentlyVisible = false

  private let analytics: any AnalyticsLogging

  init(analytics: (any AnalyticsLogging)? = nil) {
    if let analytics {
      self.analytics = analytics
    } else if AppSettings.isRunningInTests || AppSettings.isRunningInPreviews {
      self.analytics = NoOpAnalyticsLogger()
    } else {
      self.analytics = FirebaseAnalyticsLogger.shared
    }
  }

  var body: some View {
    ScrollView {
      Text(LocalizedStringKey(Self.policyText))
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
    }
    .navigationTitle(Self.title)
    .navigationBarTitleDisplayMode(.inline)
    .onAppear {
      if !isCurrentlyVisible {
        isCurrentlyVisible = true
        analytics.log(.aboutActionTapped(.privacyPolicy))
        analytics.log(.screenView(screenName: "privacy_policy", screenClass: "PrivacyPolicyView"))
      }
    }
    .onDisappear {
      isCurrentlyVisible = false
    }
  }
}

#Preview {
  CompatibleNavigationContainer {
    PrivacyPolicyView()
  }
}
