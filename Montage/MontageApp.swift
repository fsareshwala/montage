import SwiftUI
import UICompatibility
import UIKit

final class AppDelegate: NSObject, UIApplicationDelegate {
  func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
  ) -> Bool {
    guard !AppSettings.isRunningInPreviews, !AppSettings.isRunningInTests else {
      return true
    }

    FirebaseAnalyticsLogger.handleApplicationDidFinishLaunching(
      applicationState: application.applicationState
    )

    return true
  }
}

@main struct MontageApp: App {
  @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
  @Environment(\.scenePhase) private var scenePhase

  var body: some Scene {
    WindowGroup {
      ContentView()
        .task {
          guard !AppSettings.isRunningInPreviews, !AppSettings.isRunningInTests else {
            return
          }

          await Task.detached(priority: .utility) {
            VideoMergeEngine.cleanupStaleTemporaryFiles()
          }.value
        }
        .compatibleOnChange(of: scenePhase) { newPhase in
          guard !AppSettings.isRunningInPreviews, !AppSettings.isRunningInTests else {
            return
          }

          if newPhase == .active {
            _ = FirebaseAnalyticsLogger.configureIfPossible()
            _ = FirebaseAnalyticsLogger.shared.flushQueuedEvents()
            AnalyticsRelayCredentialPublisher.publish(
              recordsSession: true,
              isCollectionEnabled: FirebaseAnalyticsLogger.isCollectionEnabled
            )
          } else if newPhase == .background, FirebaseAnalyticsLogger.isConfigured {
            AnalyticsRelayCredentialPublisher.publish(
              recordsSession: true,
              isCollectionEnabled: FirebaseAnalyticsLogger.isCollectionEnabled
            )
            AnalyticsBackgroundFlushScheduler.scheduleFlushIfNeeded()
          }
        }
    }
  }
}
