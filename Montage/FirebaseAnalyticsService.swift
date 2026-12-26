import BackgroundTasks
import FirebaseAnalytics
import FirebaseCore
import Foundation
import UIKit

/// Host-app Google Analytics bridge backed by `FirebaseAnalyticsCore` (without IDFA/AdSupport).
///
/// Configures Firebase safely when a real `GoogleService-Info.plist` is bundled, disables
/// collection in `DEBUG` builds unless Firebase DebugView launch flags are present, explicitly
/// re-enables collection in `Release` builds, and drains Share Extension events spooled into
/// the shared App Group container.
nonisolated struct FirebaseAnalyticsLogger: AnalyticsLogging {
  struct HostScreenContext: Equatable, Sendable {
    let screenName: String
    let screenClass: String
  }

  static let shared = FirebaseAnalyticsLogger()

  private static let configurationLock = NSLock()
  private static let registrationLock = NSLock()
  private static let activeScreenLock = NSLock()
  nonisolated(unsafe) private static var didRegisterBackgroundTask = false
  nonisolated(unsafe) private static var isCollectionEnabledStorage = false
  nonisolated(unsafe) private static var activeHostScreenStorage: HostScreenContext?

  static var activeHostScreen: HostScreenContext? {
    get {
      activeScreenLock.lock()
      defer {
        activeScreenLock.unlock()
      }

      return activeHostScreenStorage
    }
    set {
      activeScreenLock.lock()
      activeHostScreenStorage = newValue
      activeScreenLock.unlock()
    }
  }

  static var isConfigured: Bool {
    configurationLock.lock()
    defer {
      configurationLock.unlock()
    }

    if FirebaseApp.app() != nil {
      return true
    } else {
      return false
    }
  }

  static var isCollectionEnabled: Bool {
    configurationLock.lock()
    defer {
      configurationLock.unlock()
    }

    return isCollectionEnabledStorage
  }

  /// Configures the default `FirebaseApp` once when a non-placeholder `GoogleService-Info.plist`
  /// is present in `bundle`.
  @discardableResult
  static func configureIfPossible(in bundle: Bundle = .main) -> Bool {
    guard !AppSettings.isRunningInPreviews else {
      return false
    }

    configurationLock.lock()
    defer {
      configurationLock.unlock()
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

    AnalyticsRelayCredentialPublisher.installAppCheckProvider()
    FirebaseApp.configure()

    let isDebugBuild: Bool
    #if DEBUG
      isDebugBuild = true
    #else
      isDebugBuild = false
    #endif

    let enableCollection = FirebaseConfigurationValidator.shouldEnableCollection(
      isDebugBuild: isDebugBuild,
      arguments: ProcessInfo.processInfo.arguments
    )
    isCollectionEnabledStorage = enableCollection
    Analytics.setAnalyticsCollectionEnabled(enableCollection)

    return true
  }

  /// Registers the background refresh launch handler and, when the app did not launch silently in
  /// the background, configures Firebase immediately and drains any spooled Share Extension
  /// events. Silent background launches defer queue draining to the `BGAppRefreshTask` handler so
  /// foreground-only `screen_view` records stay queued on disk and Firebase's worker barrier
  /// finishes before `setTaskCompleted(success:)` runs.
  static func handleApplicationDidFinishLaunching(
    applicationState: UIApplication.State,
    from queue: AppGroupAnalyticsQueue = .shared,
    registerBackgroundTask: () -> Void = {
      Self.registerBackgroundFlushTaskIfNeeded()
    },
    configure: () -> Bool = {
      return Self.configureIfPossible()
    },
    flushForegroundEvents: (AppGroupAnalyticsQueue) -> Int = { targetQueue in
      return Self.shared.flushQueuedEvents(from: targetQueue)
    },
    scheduleRemainingFlush: (AppGroupAnalyticsQueue) -> Void = { targetQueue in
      AnalyticsBackgroundFlushScheduler.scheduleFlushIfNeeded(for: targetQueue)
    }
  ) {
    registerBackgroundTask()
    guard applicationState != .background else {
      return
    }

    if configure() {
      _ = flushForegroundEvents(queue)
      scheduleRemainingFlush(queue)
      AnalyticsRelayCredentialPublisher.publish(
        recordsSession: true,
        isCollectionEnabled: Self.isCollectionEnabled
      )
    }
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
      let taskBox = UncheckedSendableBox(task)
      let taskState = BackgroundFlushTaskState { success in
        taskBox.value.setTaskCompleted(success: success)
      }
      task.expirationHandler = {
        taskState.markExpiredAndCompleteIfNeeded()
      }

      Self.performBackgroundFlush(taskState: taskState)
    }
  }

  /// Coordinates one background analytics drain pass: configures Firebase, drains spooled App
  /// Group records while the task remains unexpired, reschedules a follow-up refresh only when
  /// records remain queued, and awaits Firebase's serial worker queue before marking the task
  /// finished whenever records were logged.
  static func performBackgroundFlush(
    from queue: AppGroupAnalyticsQueue = .shared,
    taskState: BackgroundFlushTaskState,
    configure: () -> Bool = {
      return Self.configureIfPossible()
    },
    drainQueue: (AppGroupAnalyticsQueue, () -> Bool) -> Int = { targetQueue, shouldContinue in
      return Self.shared.flushQueuedEvents(
        from: targetQueue,
        includeScreenViews: false,
        while: shouldContinue
      )
    },
    scheduleRemainingFlush: (AppGroupAnalyticsQueue) -> Void = { targetQueue in
      AnalyticsBackgroundFlushScheduler.scheduleFlushIfNeeded(for: targetQueue)
    },
    awaitWorkerBarrier: (@escaping @Sendable () -> Void) -> Void = { completion in
      Analytics.sessionID { _, _ in
        completion()
      }
    }
  ) {
    var drainedCount = 0
    var isConfigured = false
    if taskState.shouldContinueDraining {
      isConfigured = configure()
      if isConfigured {
        drainedCount = drainQueue(queue) {
          return taskState.shouldContinueDraining
        }
      }
    }

    if isConfigured {
      scheduleRemainingFlush(queue)
      AnalyticsRelayCredentialPublisher.publish(
        recordsSession: false,
        isCollectionEnabled: Self.isCollectionEnabled
      )
    }

    if drainedCount > 0 && isConfigured && taskState.shouldContinueDraining {
      awaitWorkerBarrier {
        taskState.markFinishedIfNeeded()
      }
    } else {
      taskState.markFinishedIfNeeded()
    }
  }

  func log(_ event: AnalyticsEvent) {
    if case .screenView(let screenName, let screenClass) = event {
      Self.activeHostScreen = HostScreenContext(screenName: screenName, screenClass: screenClass)
    }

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
  func flushQueuedEvents(
    from queue: AppGroupAnalyticsQueue = .shared,
    includeScreenViews: Bool = true,
    while shouldContinue: () -> Bool = {
      return true
    }
  ) -> Int {
    guard !AppSettings.isRunningInPreviews, Self.isConfigured else {
      return 0
    }

    return Self.deliverQueuedEvents(
      from: queue,
      includeScreenViews: includeScreenViews,
      activeScreen: Self.activeHostScreen,
      while: shouldContinue,
      logEvent: { name, parameters in
        Analytics.logEvent(name, parameters: parameters)
      },
      setUserProperty: { value, name in
        Analytics.setUserProperty(value, forName: name)
      }
    )
  }

  /// Drains queued records into `logEvent` and `setUserProperty`, skipping `screen_view` records
  /// during background refreshes and restoring `activeScreen` afterward if a foreground drain
  /// replayed a Share Extension `screen_view`.
  @discardableResult
  static func deliverQueuedEvents(
    from queue: AppGroupAnalyticsQueue,
    includeScreenViews: Bool,
    activeScreen: HostScreenContext?,
    while shouldContinue: () -> Bool = {
      return true
    },
    logEvent: (String, [String: Any]) -> Void,
    setUserProperty: (String?, String) -> Void
  ) -> Int {
    var didReplayExtensionScreenView = false
    let drainedCount = queue.drain(
      includeScreenViews: includeScreenViews,
      while: shouldContinue
    ) { record in
      switch record.kind {
      case .event:
        if record.isScreenViewEvent {
          didReplayExtensionScreenView = true
        }

        let parameters = AnalyticsEvent.makeFirebaseParameters(from: record.parameters ?? [:])
        logEvent(record.name, parameters)

      case .userProperty:
        setUserProperty(record.userPropertyValue, record.name)
      }
    }

    if includeScreenViews, didReplayExtensionScreenView, let activeScreen {
      let hostScreenEvent = AnalyticsEvent.screenView(
        screenName: activeScreen.screenName,
        screenClass: activeScreen.screenClass
      )
      logEvent(hostScreenEvent.name, hostScreenEvent.firebaseParameters)
    }

    return drainedCount
  }
}

/// Thread-safe completion and expiration coordinator ensuring `BGTask.setTaskCompleted(success:)`
/// is invoked at most once and halts in-flight queue draining immediately on task expiration.
nonisolated final class BackgroundFlushTaskState: @unchecked Sendable {
  private let lock = NSLock()
  private var expired = false
  private var completed = false
  private let onComplete: @Sendable (Bool) -> Void

  init(onComplete: @escaping @Sendable (Bool) -> Void) {
    self.onComplete = onComplete
  }

  var shouldContinueDraining: Bool {
    lock.lock()
    let isExpired = expired
    lock.unlock()

    if isExpired {
      return false
    } else {
      return true
    }
  }

  func markExpiredAndCompleteIfNeeded() {
    let shouldInvokeComplete: Bool
    lock.lock()
    expired = true
    if completed {
      shouldInvokeComplete = false
    } else {
      completed = true
      shouldInvokeComplete = true
    }

    lock.unlock()

    if shouldInvokeComplete {
      onComplete(false)
    }
  }

  func markFinishedIfNeeded() {
    let shouldInvokeComplete: Bool
    let succeeded: Bool
    lock.lock()
    if completed {
      shouldInvokeComplete = false
      succeeded = false
    } else {
      completed = true
      shouldInvokeComplete = true
      if expired {
        succeeded = false
      } else {
        succeeded = true
      }
    }

    lock.unlock()

    if shouldInvokeComplete {
      onComplete(succeeded)
    }
  }
}
