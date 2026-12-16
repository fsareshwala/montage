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

    FirebaseAnalyticsLogger.registerBackgroundFlushTaskIfNeeded()
    if FirebaseAnalyticsLogger.configureIfPossible() {
      _ = FirebaseAnalyticsLogger.shared.flushQueuedEvents()
      AnalyticsBackgroundFlushScheduler.scheduleFlushIfNeeded()
    }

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
          guard !AppSettings.isRunningInPreviews else {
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
          } else if newPhase == .background, FirebaseAnalyticsLogger.isConfigured {
            AnalyticsBackgroundFlushScheduler.scheduleFlushIfNeeded()
          }
        }
    }
  }
}
