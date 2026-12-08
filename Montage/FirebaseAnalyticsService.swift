import BackgroundTasks
import FirebaseAnalytics
import FirebaseCore
import Foundation

/// Host-app Google Analytics bridge backed by `FirebaseAnalyticsCore` (without IDFA/AdSupport).
///
/// Configures Firebase safely when a real `GoogleService-Info.plist` is bundled, disables
/// collection in `DEBUG` builds unless Firebase DebugView launch flags are present, and drains
/// Share Extension events spooled into the shared App Group container.
nonisolated struct FirebaseAnalyticsLogger: AnalyticsLogging {
  static let shared = FirebaseAnalyticsLogger()

  private static let registrationLock = NSLock()
  nonisolated(unsafe) private static var didRegisterBackgroundTask = false

  static var isConfigured: Bool {
    return FirebaseApp.app() != nil
  }

  /// Configures the default `FirebaseApp` once when a non-placeholder `GoogleService-Info.plist`
  /// is present in `bundle`.
  @discardableResult
  static func configureIfPossible(in bundle: Bundle = .main) -> Bool {
    guard !AppSettings.isRunningInPreviews else {
      return false
    }

    if FirebaseApp.app() != nil {
      return true
    }

    guard
      let plistURL = bundle.url(forResource: "GoogleService-Info", withExtension: "plist"),
      FirebaseConfigurationValidator.isValidConfigurationPlist(at: plistURL)
    else {
      return false
    }

    FirebaseApp.configure()

    #if DEBUG
      let enableInDebug = FirebaseConfigurationValidator.shouldEnableCollectionInDebug(
        arguments: ProcessInfo.processInfo.arguments
      )
      Analytics.setAnalyticsCollectionEnabled(enableInDebug)
    #endif

    return true
  }

  /// Registers the `BGAppRefreshTask` handler used to upload spooled Share Extension analytics
  /// in the background. Safe to call multiple times; registration runs at most once per process.
  static func registerBackgroundFlushTaskIfNeeded() {
    guard !AppSettings.isRunningInPreviews else {
      return
    }

    registrationLock.lock()
    if didRegisterBackgroundTask {
      registrationLock.unlock()
      return
    }

    didRegisterBackgroundTask = true
    registrationLock.unlock()

    _ = BGTaskScheduler.shared.register(
      forTaskWithIdentifier: AnalyticsBackgroundFlushScheduler.taskIdentifier,
      using: nil
    ) { task in
      AnalyticsBackgroundFlushScheduler.scheduleFlushIfSupported()
      task.expirationHandler = {}

      _ = Self.configureIfPossible()
      _ = Self.shared.flushQueuedEvents()
      task.setTaskCompleted(success: true)
    }
  }

  func log(_ event: AnalyticsEvent) {
    guard !AppSettings.isRunningInPreviews, Self.isConfigured else {
      return
    }

    Analytics.logEvent(event.name, parameters: event.firebaseParameters)
  }

  func setUserProperty(_ property: AnalyticsUserProperty) {
    guard !AppSettings.isRunningInPreviews, Self.isConfigured else {
      return
    }

    Analytics.setUserProperty(property.value, forName: property.name)
  }

  /// Drains spooled Share Extension events and user properties from the shared App Group queue
  /// into Firebase Analytics once Firebase is configured.
  @discardableResult
  func flushQueuedEvents(from queue: AppGroupAnalyticsQueue = .shared) -> Int {
    guard !AppSettings.isRunningInPreviews, Self.isConfigured else {
      return 0
    }

    return queue.drain { record in
      switch record.kind {
      case .event:
        let parameters = AnalyticsEvent.makeFirebaseParameters(from: record.parameters ?? [:])
        Analytics.logEvent(record.name, parameters: parameters)

      case .userProperty:
        Analytics.setUserProperty(record.userPropertyValue, forName: record.name)
      }
    }
  }
}
