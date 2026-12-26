import Foundation

// MARK: - Shared Relay Credentials

/// App Check token and Firebase Analytics identity published by the host app into the shared App
/// Group `UserDefaults` suite so the Share Extension can authenticate relay requests and stitch
/// its telemetry onto the same GA4 installation and active session.
public nonisolated struct AnalyticsRelayCredentials: Sendable, Equatable {
  /// Production `GOOGLE_APP_ID` from `GoogleService-Info.plist`.
  public static let productionGoogleAppID = "1:577482600282:ios:833fd8cf9b653eb1cb0d63"

  /// Firebase Analytics ends a session 30 minutes after the app leaves the foreground.
  public static let sessionTimeout: TimeInterval = 30 * 60

  /// Tokens within this margin of expiration are treated as unusable to avoid in-flight expiry.
  public static let tokenExpiryMargin: TimeInterval = 60

  /// Allowed clock skew if a host-recorded session timestamp slightly leads the extension event.
  public static let maxFutureSessionSkew: TimeInterval = 300

  public let googleAppID: String
  public let appCheckToken: String
  public let appCheckTokenExpiry: Date
  public let appInstanceID: String
  public let sessionID: Int64?
  public let sessionUpdatedAt: Date?

  private enum Keys {
    static let googleAppID = "analyticsRelay.googleAppID"
    static let token = "analyticsRelay.appCheckToken"
    static let tokenExpiry = "analyticsRelay.appCheckTokenExpiry"
    static let appInstanceID = "analyticsRelay.appInstanceID"
    static let sessionID = "analyticsRelay.sessionID"
    static let sessionUpdatedAt = "analyticsRelay.sessionUpdatedAt"

    static let all = [
      googleAppID,
      token,
      tokenExpiry,
      appInstanceID,
      sessionID,
      sessionUpdatedAt,
    ]
  }

  public init(
    googleAppID: String = Self.productionGoogleAppID,
    appCheckToken: String,
    appCheckTokenExpiry: Date,
    appInstanceID: String,
    sessionID: Int64? = nil,
    sessionUpdatedAt: Date? = nil
  ) {
    self.googleAppID = googleAppID
    self.appCheckToken = appCheckToken
    self.appCheckTokenExpiry = appCheckTokenExpiry
    self.appInstanceID = appInstanceID
    self.sessionID = sessionID
    self.sessionUpdatedAt = sessionUpdatedAt
  }

  public static var sharedDefaults: UserDefaults? {
    return UserDefaults(suiteName: AppSettings.appGroupIdentifier)
  }

  public static func load(
    from defaults: UserDefaults?,
    expectedGoogleAppID: String = productionGoogleAppID
  ) -> AnalyticsRelayCredentials? {
    guard
      let defaults,
      let storedGoogleAppID = defaults.string(forKey: Keys.googleAppID),
      storedGoogleAppID == expectedGoogleAppID,
      let token = defaults.string(forKey: Keys.token),
      !token.isEmpty,
      let appInstanceID = defaults.string(forKey: Keys.appInstanceID),
      !appInstanceID.isEmpty,
      defaults.object(forKey: Keys.tokenExpiry) != nil
    else {
      return nil
    }

    let expiry = Date(timeIntervalSince1970: defaults.double(forKey: Keys.tokenExpiry))
    var sessionID: Int64?
    var sessionUpdatedAt: Date?
    if let storedSessionNumber = defaults.object(forKey: Keys.sessionID) as? NSNumber,
      defaults.object(forKey: Keys.sessionUpdatedAt) != nil
    {
      let parsedSessionID = storedSessionNumber.int64Value
      if parsedSessionID > 0 {
        sessionID = parsedSessionID
        sessionUpdatedAt = Date(
          timeIntervalSince1970: defaults.double(forKey: Keys.sessionUpdatedAt)
        )
      }
    }

    return AnalyticsRelayCredentials(
      googleAppID: storedGoogleAppID,
      appCheckToken: token,
      appCheckTokenExpiry: expiry,
      appInstanceID: appInstanceID,
      sessionID: sessionID,
      sessionUpdatedAt: sessionUpdatedAt
    )
  }

  public static func saveToken(
    _ token: String,
    expiry: Date,
    googleAppID: String,
    to defaults: UserDefaults?
  ) {
    guard let prepared = prepareDefaults(defaults, for: googleAppID), !token.isEmpty else {
      return
    }

    prepared.set(token, forKey: Keys.token)
    prepared.set(expiry.timeIntervalSince1970, forKey: Keys.tokenExpiry)
  }

  public static func saveAppInstanceID(
    _ appInstanceID: String,
    googleAppID: String,
    to defaults: UserDefaults?
  ) {
    guard let prepared = prepareDefaults(defaults, for: googleAppID), !appInstanceID.isEmpty else {
      return
    }

    prepared.set(appInstanceID, forKey: Keys.appInstanceID)
  }

  public static func saveSession(
    _ sessionID: Int64,
    at date: Date,
    googleAppID: String,
    to defaults: UserDefaults?
  ) {
    guard let prepared = prepareDefaults(defaults, for: googleAppID), sessionID > 0 else {
      return
    }

    prepared.set(NSNumber(value: sessionID), forKey: Keys.sessionID)
    prepared.set(date.timeIntervalSince1970, forKey: Keys.sessionUpdatedAt)
  }

  public static func clearToken(in defaults: UserDefaults?) {
    guard let defaults else {
      return
    }

    defaults.removeObject(forKey: Keys.token)
    defaults.removeObject(forKey: Keys.tokenExpiry)
  }

  public func isTokenUsable(now: Date) -> Bool {
    if appCheckToken.isEmpty {
      return false
    }

    if appCheckTokenExpiry.timeIntervalSince(now) > Self.tokenExpiryMargin {
      return true
    } else {
      return false
    }
  }

  /// Returns the host's Firebase session when it was active within the 30-minute timeout, or a
  /// relay-local session identifier derived from the extension session's start timestamp.
  public func resolvedSessionID(now: Date, fallbackSessionStart: Date) -> Int64 {
    if let sessionID, let sessionUpdatedAt, sessionID > 0 {
      let elapsed = now.timeIntervalSince(sessionUpdatedAt)
      if elapsed >= -Self.maxFutureSessionSkew && elapsed < Self.sessionTimeout {
        return sessionID
      }
    }

    return max(1, Int64(fallbackSessionStart.timeIntervalSince1970))
  }

  private static func prepareDefaults(
    _ defaults: UserDefaults?,
    for googleAppID: String
  ) -> UserDefaults? {
    guard let defaults, !googleAppID.isEmpty else {
      return nil
    }

    if defaults.string(forKey: Keys.googleAppID) != googleAppID {
      for key in Keys.all {
        defaults.removeObject(forKey: key)
      }

      defaults.set(googleAppID, forKey: Keys.googleAppID)
    }

    return defaults
  }
}

// MARK: - Transport Abstraction

/// Cancellable handle for an in-flight relay request.
public nonisolated protocol AnalyticsRelayCancellable: Sendable {
  func cancel()
}

/// Abstracts HTTP POST delivery so `AnalyticsRelayDispatcher` can be unit tested deterministically.
public nonisolated protocol AnalyticsRelayTransport: Sendable {
  func send(
    _ request: URLRequest,
    completion: @escaping @Sendable (Int?, Error?) -> Void
  ) -> any AnalyticsRelayCancellable
}

private nonisolated final class RelayDataTaskHandle: AnalyticsRelayCancellable, @unchecked Sendable {
  private let task: URLSessionDataTask

  init(task: URLSessionDataTask) {
    self.task = task
  }

  func cancel() {
    task.cancel()
  }
}

/// Ephemeral, cookie-less `URLSession` transport for forwarding analytics payloads to the relay.
public nonisolated final class URLSessionAnalyticsRelayTransport: AnalyticsRelayTransport,
  @unchecked Sendable
{
  private let session: URLSession

  public init(requestTimeout: TimeInterval = AnalyticsRelayDispatcher.defaultRequestTimeout) {
    let configuration = URLSessionConfiguration.ephemeral
    configuration.timeoutIntervalForRequest = requestTimeout
    configuration.timeoutIntervalForResource = requestTimeout + 2.0
    configuration.waitsForConnectivity = false
    configuration.httpCookieStorage = nil
    configuration.urlCache = nil
    self.session = URLSession(configuration: configuration)
  }

  public func send(
    _ request: URLRequest,
    completion: @escaping @Sendable (Int?, Error?) -> Void
  ) -> any AnalyticsRelayCancellable {
    let task = session.dataTask(with: request) { _, response, error in
      let statusCode = (response as? HTTPURLResponse)?.statusCode
      completion(statusCode, error)
    }
    task.resume()
    return RelayDataTaskHandle(task: task)
  }
}

// MARK: - Relay Dispatcher

/// Delivers Share Extension analytics events in batches through the App Check-authenticated relay
/// inside an expiring background activity, falling back to `AppGroupAnalyticsQueue` whenever
/// delivery is unavailable, fails, times out, or the extension is about to be suspended.
public nonisolated final class AnalyticsRelayDispatcher: @unchecked Sendable {
  public typealias ExpiringActivityRunner = @Sendable (
    _ reason: String,
    _ handler: @escaping @Sendable (Bool) -> Void
  ) -> Void

  public static let productionEndpoint = URL(
    string: "https://us-central1-montage-91827.cloudfunctions.net/collect"
  )!
  public static let defaultRequestTimeout: TimeInterval = 4.0
  public static let maxBatchEvents = 25
  public static let maxEngagementMsec: Int64 = 60 * 60 * 1000

  public static let shared = AnalyticsRelayDispatcher()

  private let lock = NSLock()
  private let endpoint: URL?
  private let defaultsProvider: @Sendable () -> UserDefaults?
  private let expectedGoogleAppID: String
  private let isCollectionEnabled: @Sendable () -> Bool
  private let extensionSessionStart: Date
  private let requestTimeout: TimeInterval
  private let transport: any AnalyticsRelayTransport
  private let performExpiringActivity: ExpiringActivityRunner

  private var lastEventAt: Date?
  private var pendingEvents: [PendingEvent] = []
  private var pendingUserProperties: [String: PendingUserProperty] = [:]
  private var activeRun: DrainRun?

  public convenience init() {
    self.init(
      endpoint: Self.productionEndpoint,
      defaultsProvider: {
        return AnalyticsRelayCredentials.sharedDefaults
      },
      expectedGoogleAppID: AnalyticsRelayCredentials.productionGoogleAppID,
      isCollectionEnabled: {
        let isDebugBuild: Bool
        #if DEBUG
          isDebugBuild = true
        #else
          isDebugBuild = false
        #endif

        return FirebaseConfigurationValidator.shouldEnableCollection(
          isDebugBuild: isDebugBuild,
          arguments: ProcessInfo.processInfo.arguments
        )
      },
      extensionSessionStart: Date(),
      requestTimeout: Self.defaultRequestTimeout,
      transport: URLSessionAnalyticsRelayTransport(requestTimeout: Self.defaultRequestTimeout),
      performExpiringActivity: { reason, handler in
        ProcessInfo.processInfo.performExpiringActivity(withReason: reason, using: handler)
      }
    )
  }

  init(
    endpoint: URL?,
    defaultsProvider: @escaping @Sendable () -> UserDefaults?,
    expectedGoogleAppID: String = AnalyticsRelayCredentials.productionGoogleAppID,
    isCollectionEnabled: @escaping @Sendable () -> Bool,
    extensionSessionStart: Date = Date(),
    requestTimeout: TimeInterval = AnalyticsRelayDispatcher.defaultRequestTimeout,
    transport: any AnalyticsRelayTransport,
    performExpiringActivity: @escaping ExpiringActivityRunner
  ) {
    self.endpoint = endpoint
    self.defaultsProvider = defaultsProvider
    self.expectedGoogleAppID = expectedGoogleAppID
    self.isCollectionEnabled = isCollectionEnabled
    self.extensionSessionStart = extensionSessionStart
    self.requestTimeout = requestTimeout
    self.transport = transport
    self.performExpiringActivity = performExpiringActivity
  }

  /// Stages a user property to be sent alongside the next outgoing event batch, or immediately
  /// passes it to `fallback` when collection is disabled or relay credentials are unusable.
  public func stageUserProperty(
    _ record: QueuedAnalyticsRecord,
    fallback: @escaping @Sendable ([QueuedAnalyticsRecord]) -> Void
  ) {
    let credentials = usableCredentials(at: record.queuedAt)
    guard endpoint != nil, credentials != nil else {
      fallback([record])
      return
    }

    lock.lock()
    pendingUserProperties[record.name] = PendingUserProperty(record: record, fallback: fallback)
    lock.unlock()
  }

  /// Schedules `record` for real-time relay delivery, falling back immediately when relay
  /// delivery is disabled or lacks valid credentials, or asynchronously if sending fails or expires.
  public func dispatchEvent(
    _ record: QueuedAnalyticsRecord,
    fallback: @escaping @Sendable ([QueuedAnalyticsRecord]) -> Void
  ) {
    let credentials = usableCredentials(at: record.queuedAt)
    var runToStart: DrainRun?
    var immediateFallbackRecords: [QueuedAnalyticsRecord] = []

    lock.lock()
    let engagementMsec = nextEngagementMsecLocked(now: record.queuedAt)
    if endpoint == nil || credentials == nil {
      immediateFallbackRecords = drainAllPendingUserPropertyRecordsLocked()
      immediateFallbackRecords.append(record)
    } else {
      pendingEvents.append(
        PendingEvent(
          record: record,
          engagementMsec: engagementMsec,
          fallback: fallback
        )
      )
      if activeRun == nil {
        let newRun = DrainRun()
        activeRun = newRun
        runToStart = newRun
      }
    }

    lock.unlock()

    if !immediateFallbackRecords.isEmpty {
      fallback(immediateFallbackRecords)
      return
    }

    if let runToStart {
      performExpiringActivity("Montage analytics relay delivery") { expired in
        if expired {
          self.handleExpiration(for: runToStart)
        } else {
          self.drainLoop(for: runToStart)
        }
      }
    }
  }

  static func makeRequestBody(
    events: [(record: QueuedAnalyticsRecord, engagementMsec: Int64)],
    userProperties: [QueuedAnalyticsRecord],
    appInstanceID: String,
    sessionID: Int64
  ) -> Data? {
    var encodedEvents: [[String: Any]] = []
    encodedEvents.reserveCapacity(events.count)

    for entry in events {
      var params: [String: Any] = [:]
      for (key, value) in entry.record.parameters ?? [:] {
        params[key] = value.relayJSONValue
      }

      let timestampMicros = Int64(
        (entry.record.queuedAt.timeIntervalSince1970 * 1_000_000.0).rounded()
      )
      encodedEvents.append([
        "name": entry.record.name,
        "timestamp_micros": timestampMicros,
        "engagement_time_msec": entry.engagementMsec,
        "params": params,
      ])
    }

    var body: [String: Any] = [
      "app_instance_id": appInstanceID,
      "session_id": sessionID,
      "events": encodedEvents,
    ]

    if !userProperties.isEmpty {
      var encodedProperties: [String: Any] = [:]
      for property in userProperties {
        if let value = property.userPropertyValue {
          encodedProperties[property.name] = value
        } else {
          encodedProperties[property.name] = NSNull()
        }
      }

      body["user_properties"] = encodedProperties
    }

    return try? JSONSerialization.data(withJSONObject: body)
  }

  private func usableCredentials(at date: Date) -> AnalyticsRelayCredentials? {
    guard isCollectionEnabled() else {
      return nil
    }

    guard
      let credentials = AnalyticsRelayCredentials.load(
        from: defaultsProvider(),
        expectedGoogleAppID: expectedGoogleAppID
      ),
      credentials.isTokenUsable(now: date)
    else {
      return nil
    }

    return credentials
  }

  private func drainLoop(for run: DrainRun) {
    while true {
      if run.isExpired {
        return
      }

      guard let endpoint else {
        fallbackEverything(for: run)
        return
      }

      var batchEvents: [PendingEvent] = []
      var batchUserProperties: [PendingUserProperty] = []
      var credentialsForBatch: AnalyticsRelayCredentials?
      var fallbackAllRecords: [QueuedAnalyticsRecord] = []
      var fallbackAllHandler: (@Sendable ([QueuedAnalyticsRecord]) -> Void)?

      lock.lock()
      if run.isExpired || activeRun !== run {
        lock.unlock()
        return
      }

      if pendingEvents.isEmpty {
        activeRun = nil
        lock.unlock()
        return
      }

      let candidateBatch = Array(pendingEvents.prefix(Self.maxBatchEvents))
      let batchReferenceDate = candidateBatch.last?.record.queuedAt ?? Date()
      lock.unlock()

      credentialsForBatch = usableCredentials(at: batchReferenceDate)

      lock.lock()
      if run.isExpired || activeRun !== run {
        lock.unlock()
        return
      }

      if pendingEvents.isEmpty {
        activeRun = nil
        lock.unlock()
        return
      }

      guard let credentials = credentialsForBatch else {
        let userPropRecords = drainAllPendingUserPropertyRecordsLocked()
        let eventRecords = pendingEvents.map(\.record)
        fallbackAllHandler = pendingEvents.last?.fallback ?? pendingUserProperties.values.first?.fallback
        pendingEvents.removeAll()
        activeRun = nil
        fallbackAllRecords = userPropRecords + eventRecords
        lock.unlock()

        if !fallbackAllRecords.isEmpty {
          fallbackAllHandler?(fallbackAllRecords)
        }

        return
      }

      let popCount = min(Self.maxBatchEvents, pendingEvents.count)
      batchEvents = Array(pendingEvents.prefix(popCount))
      pendingEvents.removeFirst(popCount)
      batchUserProperties = drainAllPendingUserPropertiesLocked()
      lock.unlock()

      let batchRecords = batchUserProperties.map(\.record) + batchEvents.map(\.record)
      let batchFallback = batchEvents.last?.fallback
      let batchEndDate = batchEvents.last?.record.queuedAt ?? Date()
      let sessionID = credentials.resolvedSessionID(
        now: batchEndDate,
        fallbackSessionStart: extensionSessionStart
      )

      guard
        let requestBody = Self.makeRequestBody(
          events: batchEvents.map { ($0.record, $0.engagementMsec) },
          userProperties: batchUserProperties.map(\.record),
          appInstanceID: credentials.appInstanceID,
          sessionID: sessionID
        )
      else {
        batchFallback?(batchRecords)
        continue
      }

      var request = URLRequest(url: endpoint)
      request.httpMethod = "POST"
      request.httpBody = requestBody
      request.setValue("application/json", forHTTPHeaderField: "Content-Type")
      request.setValue(credentials.appCheckToken, forHTTPHeaderField: "X-Firebase-AppCheck")

      let attempt = RelayAttempt(records: batchRecords, fallback: batchFallback)
      guard run.installActiveAttempt(attempt) else {
        batchFallback?(batchRecords)
        return
      }

      let cancellable = transport.send(request) { statusCode, error in
        let succeeded: Bool
        if let statusCode, (200..<300).contains(statusCode), error == nil {
          succeeded = true
        } else {
          succeeded = false
        }

        attempt.finishFromTransport(succeeded: succeeded)
      }
      attempt.setCancelHandle(cancellable)

      let timedOut = attempt.wait(timeout: requestTimeout + 2.0)
      run.clearActiveAttemptIfMatching(attempt)

      if let failed = attempt.consumeFailureFallback(didTimeOut: timedOut) {
        failed.fallback?(failed.records)
      }
    }
  }

  private func fallbackEverything(for run: DrainRun) {
    var records: [QueuedAnalyticsRecord] = []
    var fallbackHandler: (@Sendable ([QueuedAnalyticsRecord]) -> Void)?

    lock.lock()
    if activeRun === run {
      activeRun = nil
    }

    let userPropFallbacks = drainAllPendingUserPropertiesLocked()
    let eventFallbacks = pendingEvents
    pendingEvents.removeAll()
    fallbackHandler = eventFallbacks.last?.fallback ?? userPropFallbacks.last?.fallback
    records = userPropFallbacks.map(\.record) + eventFallbacks.map(\.record)
    lock.unlock()

    if !records.isEmpty {
      fallbackHandler?(records)
    }
  }

  private func handleExpiration(for run: DrainRun) {
    let cancelledBatch = run.expireAndCancelActiveAttempt()
    var remainingRecords: [QueuedAnalyticsRecord] = []
    var remainingFallback: (@Sendable ([QueuedAnalyticsRecord]) -> Void)?

    lock.lock()
    if activeRun === run {
      activeRun = nil
    }

    let userPropFallbacks = drainAllPendingUserPropertiesLocked()
    let eventFallbacks = pendingEvents
    pendingEvents.removeAll()
    remainingFallback = eventFallbacks.last?.fallback ?? userPropFallbacks.last?.fallback
    remainingRecords = userPropFallbacks.map(\.record) + eventFallbacks.map(\.record)
    lock.unlock()

    if let cancelledBatch {
      cancelledBatch.fallback?(cancelledBatch.records)
    }

    if !remainingRecords.isEmpty {
      remainingFallback?(remainingRecords)
    }
  }

  private func nextEngagementMsecLocked(now: Date) -> Int64 {
    let reference = lastEventAt ?? extensionSessionStart
    if now > reference {
      lastEventAt = now
    } else if lastEventAt == nil {
      lastEventAt = reference
    }

    let elapsed = Int64((now.timeIntervalSince(reference) * 1000.0).rounded())
    return min(max(1, elapsed), Self.maxEngagementMsec)
  }

  private func drainAllPendingUserPropertiesLocked() -> [PendingUserProperty] {
    guard !pendingUserProperties.isEmpty else {
      return []
    }

    let sorted = pendingUserProperties.values.sorted { lhs, rhs in
      return lhs.record.queuedAt < rhs.record.queuedAt
    }
    pendingUserProperties.removeAll()
    return sorted
  }

  private func drainAllPendingUserPropertyRecordsLocked() -> [QueuedAnalyticsRecord] {
    return drainAllPendingUserPropertiesLocked().map(\.record)
  }
}

// MARK: - Private Models & Coordination Helpers

private nonisolated struct PendingEvent {
  let record: QueuedAnalyticsRecord
  let engagementMsec: Int64
  let fallback: @Sendable ([QueuedAnalyticsRecord]) -> Void
}

private nonisolated struct PendingUserProperty {
  let record: QueuedAnalyticsRecord
  let fallback: @Sendable ([QueuedAnalyticsRecord]) -> Void
}

private nonisolated final class DrainRun: @unchecked Sendable {
  private let lock = NSLock()
  private var expired = false
  private var activeAttempt: RelayAttempt?

  var isExpired: Bool {
    lock.lock()
    let value = expired
    lock.unlock()
    return value
  }

  func installActiveAttempt(_ attempt: RelayAttempt) -> Bool {
    lock.lock()
    defer {
      lock.unlock()
    }

    if expired {
      return false
    }

    activeAttempt = attempt
    return true
  }

  func clearActiveAttemptIfMatching(_ attempt: RelayAttempt) {
    lock.lock()
    if activeAttempt === attempt {
      activeAttempt = nil
    }

    lock.unlock()
  }

  func expireAndCancelActiveAttempt() -> (
    records: [QueuedAnalyticsRecord],
    fallback: (@Sendable ([QueuedAnalyticsRecord]) -> Void)?
  )? {
    lock.lock()
    expired = true
    let attempt = activeAttempt
    activeAttempt = nil
    lock.unlock()

    return attempt?.cancelFromExpiration()
  }
}

private nonisolated final class RelayAttempt: @unchecked Sendable {
  private enum State {
    case inFlight
    case succeeded
    case failedByTransport
    case claimed
  }

  private let lock = NSLock()
  private let semaphore = DispatchSemaphore(value: 0)
  private let records: [QueuedAnalyticsRecord]
  private let fallback: (@Sendable ([QueuedAnalyticsRecord]) -> Void)?

  private var state: State = .inFlight
  private var cancelHandle: (any AnalyticsRelayCancellable)?

  init(
    records: [QueuedAnalyticsRecord],
    fallback: (@Sendable ([QueuedAnalyticsRecord]) -> Void)?
  ) {
    self.records = records
    self.fallback = fallback
  }

  func setCancelHandle(_ handle: any AnalyticsRelayCancellable) {
    var shouldCancel = false
    lock.lock()
    if state == .claimed {
      shouldCancel = true
    } else if state == .inFlight {
      cancelHandle = handle
    }

    lock.unlock()

    if shouldCancel {
      handle.cancel()
    }
  }

  func finishFromTransport(succeeded: Bool) {
    lock.lock()
    if state == .inFlight {
      if succeeded {
        state = .succeeded
      } else {
        state = .failedByTransport
      }

      cancelHandle = nil
    }

    lock.unlock()
    semaphore.signal()
  }

  func wait(timeout: TimeInterval) -> Bool {
    let result = semaphore.wait(timeout: .now() + timeout)
    if result == .timedOut {
      return true
    } else {
      return false
    }
  }

  func consumeFailureFallback(
    didTimeOut: Bool
  ) -> (
    records: [QueuedAnalyticsRecord],
    fallback: (@Sendable ([QueuedAnalyticsRecord]) -> Void)?
  )? {
    var handleToCancel: (any AnalyticsRelayCancellable)?
    var shouldFallback = false

    lock.lock()
    switch state {
    case .inFlight:
      if didTimeOut {
        state = .claimed
        handleToCancel = cancelHandle
        cancelHandle = nil
        shouldFallback = true
      }

    case .failedByTransport:
      state = .claimed
      shouldFallback = true

    case .succeeded, .claimed:
      break
    }

    lock.unlock()

    handleToCancel?.cancel()

    if shouldFallback {
      return (records, fallback)
    } else {
      return nil
    }
  }

  func cancelFromExpiration() -> (
    records: [QueuedAnalyticsRecord],
    fallback: (@Sendable ([QueuedAnalyticsRecord]) -> Void)?
  )? {
    var handleToCancel: (any AnalyticsRelayCancellable)?
    var shouldFallback = false

    lock.lock()
    switch state {
    case .inFlight, .failedByTransport:
      state = .claimed
      handleToCancel = cancelHandle
      cancelHandle = nil
      shouldFallback = true

    case .succeeded, .claimed:
      break
    }

    lock.unlock()

    handleToCancel?.cancel()
    semaphore.signal()

    if shouldFallback {
      return (records, fallback)
    } else {
      return nil
    }
  }
}

extension AnalyticsParameterValue {
  /// JSON-compatible value forwarded to the analytics relay.
  nonisolated var relayJSONValue: Any {
    switch self {
    case .string(let text):
      return String(text.prefix(Self.maxStringLength))
    case .int(let number):
      return number
    case .double(let number):
      return number
    case .bool(let flag):
      return flag
    }
  }
}
