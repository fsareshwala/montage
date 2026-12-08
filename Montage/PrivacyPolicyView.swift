import SwiftUI
import UICompatibility

/// Displays the Montage privacy policy describing on-device processing, anonymous usage analytics,
/// and open-source transparency.
struct PrivacyPolicyView: View {
  static let title = "Privacy Policy"

  static let policyText = """
    **Effective Date:** December 8, 2026

    Your privacy is our priority. Montage is designed to combine your video clips locally on your device. Your personal videos, photos, filenames, capture dates, and GPS locations are never collected, stored remotely, or shared.

    **1. Local Processing**
    All video merging, transitions, orientation normalization, auto-trimming, and metadata preservation happen entirely on your device. None of your media or personal metadata is ever uploaded to a server or shared with third parties.

    **2. Photo Library Access**
    Photo Library access is used solely to read capture dates and GPS locations from your selected clips, save merged videos back to your library, and optionally prompt you to clean up the original source clips when enabled.

    **3. Open Source**
    To ensure total transparency, this app is fully open source. You can review its source code to verify these privacy claims and see exactly how your data is handled at https://github.com/fsareshwala/montage.

    **4. Anonymous Usage Analytics**
    To understand how features perform and guide future improvements, Montage uses Google Analytics for Firebase without advertising identifiers to collect anonymous, non-personal usage statistics such as feature preferences, clip counts, export performance, device model, and approximate region. Montage contains no ads, collects no advertising identifiers, and never tracks you across apps or websites.

    **5. Third-Party Services**
    Montage uses Google Analytics for Firebase solely for anonymous product analytics. No personal information, video content, filenames, capture timestamps, or GPS coordinates are ever sent to Google Analytics.

    **6. Changes to This Policy**
    This policy may be updated from time to time. Any changes will be reflected by the "Effective Date" at the top of this page.
    """

  @State private var hasLoggedAppearance = false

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
      if !hasLoggedAppearance {
        hasLoggedAppearance = true
        analytics.log(.aboutActionTapped(.privacyPolicy))
        analytics.log(.screenView(screenName: "privacy_policy", screenClass: "PrivacyPolicyView"))
      }
    }
  }
}

#Preview {
  CompatibleNavigationContainer {
    PrivacyPolicyView()
  }
}
