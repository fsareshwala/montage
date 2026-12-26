import FirebaseAnalytics
import FirebaseAppCheck
import FirebaseCore
import Foundation

/// Supplies Apple's `AppAttestProvider` on devices and `AppCheckDebugProvider` in the Simulator.
nonisolated final class MontageAppCheckProviderFactory: NSObject, AppCheckProviderFactory {
  func createProvider(with app: FirebaseApp) -> AppCheckProvider? {
    #if targetEnvironment(simulator)
      return AppCheckDebugProvider(app: app)
    #else
      return AppAttestProvider(app: app)
    #endif
  }
}

/// Publishes the App Check token, Firebase `app_instance_id`, and active Firebase session into the
/// shared App Group container so the Share Extension and Apple Shortcuts runner can authenticate
/// requests to the analytics relay.
nonisolated enum AnalyticsRelayCredentialPublisher {
  private static let providerLock = NSLock()
  nonisolated(unsafe) private static var didInstallProviderFactory = false
  nonisolated(unsafe) private static var providerFactoryStorage: MontageAppCheckProviderFactory?

  /// Installs `MontageAppCheckProviderFactory` once per process before `FirebaseApp.configure()`.
  static func installAppCheckProvider() {
    providerLock.lock()
    defer {
      providerLock.unlock()
    }

    if didInstallProviderFactory {
      return
    }

    let factory = MontageAppCheckProviderFactory()
    providerFactoryStorage = factory
    didInstallProviderFactory = true
    AppCheck.setAppCheckProviderFactory(factory)
  }

  /// Refreshes all shared relay credentials. Pass `recordsSession = true` only during foreground
  /// transitions because Firebase Analytics sessions only advance while the host app is foregrounded.
  static func publish(recordsSession: Bool, isCollectionEnabled: Bool) {
    guard
      !AppSettings.isRunningInPreviews,
      !AppSettings.isRunningInTests,
      FirebaseAnalyticsLogger.isConfigured,
      let googleAppID = FirebaseApp.app()?.options.googleAppID
    else {
      return
    }

    let defaults = AnalyticsRelayCredentials.sharedDefaults
    guard isCollectionEnabled else {
      AnalyticsRelayCredentials.clearToken(in: defaults)
      return
    }

    if let appInstanceID = Analytics.appInstanceID() {
      AnalyticsRelayCredentials.saveAppInstanceID(
        appInstanceID,
        googleAppID: googleAppID,
        to: defaults
      )
    }

    if recordsSession {
      publishSession(googleAppID: googleAppID, attemptsRemaining: 5)
    }

    AppCheck.appCheck().token(forcingRefresh: false) { token, error in
      guard error == nil, let token else {
        return
      }

      AnalyticsRelayCredentials.saveToken(
        token.token,
        expiry: token.expirationDate,
        googleAppID: googleAppID,
        to: defaults
      )
    }
  }

  /// Saves the current Firebase session, retrying briefly because `Analytics.sessionID` reports
  /// "Analytics uninitialized" during the first moments after `FirebaseApp.configure()`.
  private static func publishSession(googleAppID: String, attemptsRemaining: Int) {
    let observedAt = Date()
    Analytics.sessionID { sessionID, error in
      guard error == nil, sessionID > 0 else {
        if attemptsRemaining > 1 {
          DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 2) {
            publishSession(googleAppID: googleAppID, attemptsRemaining: attemptsRemaining - 1)
          }
        }

        return
      }

      AnalyticsRelayCredentials.saveSession(
        sessionID,
        at: observedAt,
        googleAppID: googleAppID,
        to: AnalyticsRelayCredentials.sharedDefaults
      )
    }
  }
}
