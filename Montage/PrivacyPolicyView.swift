import SwiftUI
import UICompatibility

/// Displays the Montage privacy policy describing on-device processing and open-source transparency.
struct PrivacyPolicyView: View {
  static let title = "Privacy Policy"

  static let policyText = """
    **Effective Date:** January 1, 2027

    Montage combines, trims, and adjusts playback speed on your video clips, Live Photos, and photos locally on your device. Montage requires no user account, operates no developer or media servers, and never collects, stores remotely, or transmits your videos, Live Photos, photos, audio, thumbnails, filenames, capture dates, or GPS coordinates to the developer or any third party.

    **1. Local Processing and On-Device Storage**
    Media processing runs locally on your device using Apple's AVFoundation, PhotoKit, CoreImage, ImageIO, Vision, SoundAnalysis, and AppIntents frameworks. This includes merging videos, Live Photos, and static photos, manual clip trimming, per-clip playback speed changes (1.5× and 2×), orientation normalization and blurred background fill, Slo-Mo speed ramps, HDR/SDR color handling, audio loudness leveling and muting, transitions, previews, auto-trimming, and QuickTime, EXIF/TIFF, or PhotoKit metadata preservation. Montage uses on-device Vision face and saliency detection to frame Ken Burns motion on static photos, on-device Vision and SoundAnalysis to score Smart Highlight Mode windows and duck optional background music (synthesized on-device or picked from Files) under speech or laughter, and AppIntents for optional Apple Shortcuts merges that return a video file directly without modifying your Photo Library.

    Date and Location Stamps is off by default. When you turn it on and a clip carries GPS coordinates, Montage passes those coordinates to Apple's MapKit or CoreLocation reverse-geocoding API so Apple Maps can resolve a city or region name for the stamp. Resolved place names are cached only in memory on a coarse 0.01-degree coordinate grid for the active session and are never saved to disk as a location log; when offline, stamps show the capture date alone.

    Your preferences, saved merge presets, and a non-personal completed-merge count and dismissal flag for the optional in-app rating card are stored locally in Montage's shared App Group UserDefaults container so both the app and the Share Sheet can read them. Synthesized built-in ambient music loops and any custom audio file attached to a saved preset are stored locally inside Montage's shared App Group container (excluded from iCloud backups), and preset audio files are deleted automatically when replaced or when the preset is deleted. Selected clips, custom audio files picked from Files for a single merge (with iOS's temporary document-picker inbox copy deleted immediately), and temporary exports are staged locally inside that backup-excluded App Group container alongside a local session timestamp file and deleted automatically when replaced, when a clip is removed, when your save finishes, or when the sheet closes. Montage also sweeps orphaned temporary files older than one hour on launch and load, and keeps short-lived track metadata, audio analysis, and stamp caches in memory only for the active session.

    **2. Photo Library Access**
    When you share items from Apple Photos or pick items in the app or merge sheet through Apple's system PHPickerViewController, iOS provides only the specific videos, Live Photos, and photos you select without granting access to the rest of your library. Montage never prompts for Photo Library access on launch; it requests read and write permission only when you save a video. When granted (Full or Limited Access), Montage uses Photo Library access on-device solely to match your selected videos, Live Photos, and photos to their library assets (comparing capture timestamps, untrimmed durations, pixel dimensions, media subtypes, and resource filenames), read original capture dates, GPS locations, Slo-Mo timing, and Live Photo paired video resources (allowing iOS PhotoKit to download selected iCloud Photos media to your device when needed), save exported videos back to your library, and, when Post-Merge Source Cleanup is enabled, verify that favorited items and items saved in user albums are excluded before showing iOS's native deletion confirmation prompt.

    **3. Open Source**
    Montage is open source under the MIT License so you can inspect every PhotoKit query, file operation, and media pipeline step directly at https://github.com/fsareshwala/montage.

    **4. No Data Collection or Third-Party Tracking**
    Montage does not collect personal information, usage analytics, crash telemetry, or device identifiers. Montage operates no servers, includes no third-party analytics or advertising SDKs, does not use App Tracking Transparency, and does not track you across apps or websites owned by other companies.

    **5. External Links**
    Tapping optional links in the app, such as GitHub for source code or issue reports, the system Share sheet to share Montage's App Store link, or the Apple App Store to rate Montage or view other apps under Other Apps from the Developer, opens those destinations under their own privacy policies.

    **6. Changes to This Policy**
    This policy may be updated as Montage evolves. Any changes will be reflected by updating the "Effective Date" at the top of this page.

    **7. Contact**
    If you have questions about this Privacy Policy or Montage's privacy practices, please open an issue at https://github.com/fsareshwala/montage/issues.
    """

  var body: some View {
    ScrollView {
      Text(LocalizedStringKey(Self.policyText))
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
    }
    .navigationTitle(Self.title)
    .navigationBarTitleDisplayMode(.inline)
  }
}

#Preview {
  CompatibleNavigationContainer {
    PrivacyPolicyView()
  }
}
