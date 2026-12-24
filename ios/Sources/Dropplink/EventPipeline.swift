import Foundation
#if canImport(UIKit) && !os(watchOS)
import UIKit
#endif

/// Spec §11: `track`, `identify`, `logout`, the contact calls and `setTrackingEnabled`, the on-disk queue behind them and
/// the flushes that empty it.
///
/// Public calls validate on the caller's thread (cheap, and `props` isn't Sendable), then hand the entry
/// to `workQueue`, so the caller never waits on disk. Flushes run on a detached task, one at a time.
final class EventPipeline: @unchecked Sendable {
    // @unchecked: every mutable property below is read and written only while holding `lock`.

    enum Trigger {
        /// 1 s after the last `track` / `identify` / `logout`. Waits for a pending backoff.
        case debounce
        /// The app went to the background: last chance before a possible kill, so it skips the backoff.
        case background
        /// A `/v1/init` just succeeded.
        case initialized
        /// A backoff timer fired.
        case retry
    }

    static let debounceDelay: TimeInterval = 1

    private let storage: Storage
    private let store: QueueFileStore
    private let scheduler: Scheduler
    private let now: @Sendable () -> Date
    private let random: @Sendable () -> Double
    private let notificationsEnabled: @Sendable () async -> Bool
    /// Serial: applies queued entries and writes the file, in call order.
    private let workQueue = DispatchQueue(label: "app.ondropp.dropplink.events", qos: .utility)
    private let lock = NSLock()

    private var log: Log
    /// Loaded from disk on first use (`loadQueueIfNeeded`), off the caller's thread.
    private var queue = EventQueue()
    private var queueLoaded = false
    private var api: APIClient?
    private var installId: String?
    private var reinitialize: (@Sendable () async -> Bool)?
    /// Nothing is sent before this launch's init has succeeded: the server must know the install.
    private var initSucceeded = false
    /// A `401` (other than `stale_timestamp`) or another unexpected `4xx`: nothing more is sent this launch.
    private var stoppedUntilNextLaunch = false
    private var flushTask: Task<Void, Never>?
    private var debounceWork: ScheduledWork?
    private var retryWork: ScheduledWork?
    /// Failed attempts since the last `200`, for the backoff.
    private var retryCount = 0
    private var writeScheduled = false
    private var backgroundObserver: NSObjectProtocol?
    private var foregroundObserver: NSObjectProtocol?

    init(storage: Storage, store: QueueFileStore, scheduler: Scheduler,
         now: @escaping @Sendable () -> Date, random: @escaping @Sendable () -> Double,
         notificationsEnabled: @escaping @Sendable () async -> Bool = { true },
         logSink: (@Sendable (Log.Level, String) -> Void)?) {
        self.storage = storage
        self.store = store
        self.scheduler = scheduler
        self.now = now
        self.random = random
        self.notificationsEnabled = notificationsEnabled
        self.log = Log(enabled: false, sink: logSink)
    }

    /// Called once by `DropplinkCore.initialize`, before `/v1/init` is sent.
    func configure(api: APIClient, installId: String, reinitialize: @escaping @Sendable () async -> Bool) {
        lock.locked {
            self.api = api
            self.installId = installId
            self.log = api.log
            self.reinitialize = reinitialize
        }
        // Load the queue now, on the work queue, so the first `track` on the main thread doesn't.
        workQueue.async { [self] in lock.locked { loadQueueIfNeeded() } }
        observeAppLifecycle()
    }

    /// Returns the flush task (the init task awaits it), or `nil` when there's nothing to do.
    @discardableResult
    func initDidSucceed() -> Task<Void, Never>? {
        lock.locked { initSucceeded = true }
        // The permission may have changed while the app was closed.
        syncPush()
        return flush(.initialized)
    }

    /// The key is unusable (`invalid_key`, `platform_mismatch`): send nothing more this launch.
    func stopUntilNextLaunch() {
        lock.locked {
            stoppedUntilNextLaunch = true
            retryWork?.cancel()
            retryWork = nil
        }
    }

    private var currentLog: Log { lock.locked { log } }

    // MARK: Public calls

    var isTrackingEnabled: Bool { storage.trackingEnabled }

    func setTrackingEnabled(_ enabled: Bool) {
        storage.trackingEnabled = enabled
        currentLog.info(enabled ? "tracking enabled" : "tracking disabled; event queue cleared")
        guard !enabled else { return }
        // On the work queue, after any entry handed over before this call, so those are cleared too.
        workQueue.async { [self] in
            lock.locked {
                loadQueueIfNeeded()
                queue.removeAll()
                debounceWork?.cancel()
                debounceWork = nil
                retryWork?.cancel()
                retryWork = nil
                persist()
            }
        }
    }

    func track(_ name: String, props: [String: Any]?, revenue: Revenue?) {
        let log = currentLog
        guard isTrackingEnabled else {
            log.info("tracking is disabled; event \"\(name.truncated(to: 64))\" not tracked")
            return
        }
        var notes: [String] = []
        let outcome = EventValidation.event(
            name: name, props: props, revenue: revenue,
            eventId: UUID().uuidString.lowercased(), ts: Int64(now().timeIntervalSince1970), notes: &notes
        )
        guard case .valid(let event) = outcome else {
            if case .dropped(let reason) = outcome { log.info("event \"\(name.truncated(to: 64))\" dropped: \(reason)") }
            return
        }
        for note in notes { log.info("event \(name): \(note)") }

        workQueue.async { [self] in
            let (result, waiting) = lock.locked { () -> (EventQueue.AppendResult, Int) in
                loadQueueIfNeeded()
                let result = queue.append(event)
                if case .added = result { persist() }
                return (result, queue.count)
            }
            switch result {
            case .added(let evicted):
                if evicted > 0 { log.info("event queue full; dropped the \(evicted) oldest event(s)") }
                log.info("track \(event.name) (queued, \(waiting) waiting)")
                scheduleDebouncedFlush()
            case .rejected:
                log.info("event queue full of revenue events; \(event.name) dropped")
            }
        }
    }

    func identify(userId: String, email: String?, phone: String?) {
        let log = currentLog
        guard isTrackingEnabled else {
            log.info("tracking is disabled; identify ignored")
            return
        }
        var notes: [String] = []
        let outcome = EventValidation.identify(userId: userId, email: email, phone: phone, notes: &notes)
        guard case .valid(let identify) = outcome else {
            if case .dropped(let reason) = outcome { log.info("identify dropped: \(reason)") }
            return
        }
        for note in notes { log.info("identify: \(note)") }
        enqueue(identify, log: log)
    }

    func logout() {
        let log = currentLog
        guard isTrackingEnabled else {
            log.info("tracking is disabled; logout ignored")
            return
        }
        enqueue(QueuedIdentify(userId: nil, traits: nil), log: log)
    }

    private func enqueue(_ identify: QueuedIdentify, log: Log) {
        workQueue.async { [self] in
            let queued: Bool = lock.locked {
                loadQueueIfNeeded()
                // Same user as last time (traits included): a no-op, so apps can call it on every launch.
                if let userId = identify.userId, userId == queue.lastUserId { return false }
                queue.append(identify)
                queue.lastUserId = identify.userId
                // The server detaches this device's push tokens from the previous user.
                queue.pushSent = nil
                persist()
                return true
            }
            guard queued else {
                log.info("identify \(identify.userId ?? "") already sent; ignored")
                return
            }
            log.info(identify.userId.map { "identify \($0) queued" } ?? "logout queued")
            // The server moved this device's push token off the previous user: send it for this one.
            if identify.userId != nil { syncPush() }
            scheduleDebouncedFlush()
        }
    }

    // MARK: Contacts and push (spec §11, Contacts)

    func setEmail(_ email: String?) {
        if let email {
            switch ContactValidation.email(email) {
            case .valid(let value): enqueueContact(QueuedContact(email: .set(value)), call: "setEmail")
            case .dropped(let reason): currentLog.info("setEmail dropped: \(reason)")
            }
        } else {
            enqueueContact(QueuedContact(email: .remove), call: "setEmail")
        }
    }

    func setPhone(_ phone: String?) {
        if let phone {
            switch ContactValidation.phone(phone) {
            case .valid(let value): enqueueContact(QueuedContact(phone: .set(value)), call: "setPhone")
            case .dropped(let reason): currentLog.info("setPhone dropped: \(reason)")
            }
        } else {
            enqueueContact(QueuedContact(phone: .remove), call: "setPhone")
        }
    }

    func setConsent(email: Bool?, sms: Bool?, whatsapp: Bool?, version: String?) {
        let consent = QueuedContact.Consent(email: email, sms: sms, whatsapp: whatsapp)
        guard !consent.isEmpty else {
            currentLog.info("setConsent ignored: no channel given")
            return
        }
        if version != nil, ContactValidation.version(version) == nil {
            currentLog.info("setConsent: version omitted: must be 1–\(ContactValidation.maxVersionLength) characters")
        }
        enqueueContact(QueuedContact(consent: consent, consentVersion: ContactValidation.version(version)), call: "setConsent")
    }

    /// `provider` is `fcm` or `apns`; a `nil` token removes it.
    func setPushToken(_ token: String?, provider: String) {
        if let token, !ContactValidation.tokenLength.contains(token.utf8.count) {
            currentLog.info("setPushToken dropped: a push token is 16–4096 characters")
            return
        }
        workQueue.async { [self] in
            let removedForUser: Bool = lock.locked {
                loadQueueIfNeeded()
                if token == nil {
                    let had = queue.pushToken != nil
                    queue.pushToken = nil
                    queue.pushProvider = nil
                    queue.pushSent = nil
                    let identified = had && storage.trackingEnabled && queue.lastUserId != nil
                    if identified { queue.append(QueuedContact(push: .remove)) }
                    persist()
                    return identified
                }
                queue.pushToken = token
                queue.pushProvider = provider
                persist()
                return false
            }
            if removedForUser {
                currentLog.info("push token removed (queued)")
                scheduleDebouncedFlush()
            } else if token != nil {
                syncPush()
            }
        }
    }

    /// Reads the notification permission, then queues the push token for the identified user when the
    /// token or the permission differs from what was last queued for them. Returns the task (tests await it).
    @discardableResult
    func syncPush() -> Task<Void, Never> {
        Task.detached(priority: .utility) { [self] in
            let permission = await notificationsEnabled()
            await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
                workQueue.async { [self] in
                    let queued: Bool = lock.locked {
                        loadQueueIfNeeded()
                        guard storage.trackingEnabled, queue.lastUserId != nil, let token = queue.pushToken else { return false }
                        let provider = queue.pushProvider ?? "fcm"
                        let key = "\(provider):\(token)|\(permission)"
                        guard queue.pushSent != key else { return false }
                        queue.append(QueuedContact(push: .set(.init(token: token, provider: provider, permission: permission))))
                        queue.pushSent = key
                        persist()
                        return true
                    }
                    if queued {
                        currentLog.info("push token queued (notifications \(permission ? "allowed" : "off"))")
                        scheduleDebouncedFlush()
                    }
                    done.resume()
                }
            }
        }
    }

    private func enqueueContact(_ contact: QueuedContact, call: String) {
        let log = currentLog
        guard isTrackingEnabled else {
            log.info("tracking is disabled; \(call) ignored")
            return
        }
        workQueue.async { [self] in
            let queued: Bool = lock.locked {
                loadQueueIfNeeded()
                guard queue.lastUserId != nil else { return false }
                queue.append(contact)
                persist()
                return true
            }
            guard queued else {
                log.info("\(call) dropped: call identify first (contacts belong to a user)")
                return
            }
            log.info("\(call) queued")
            scheduleDebouncedFlush()
        }
    }

    // MARK: Flushing

    /// Starts a flush unless one is running or sending isn't allowed yet. Returns its task (tests await it).
    @discardableResult
    func flush(_ trigger: Trigger) -> Task<Void, Never>? {
        lock.locked {
            guard flushTask == nil, canSend else { return nil }
            if retryWork != nil {
                guard trigger != .debounce else { return nil }
                retryWork?.cancel()
                retryWork = nil
            }
            let task = Task.detached(priority: .utility) { [self] in await runFlush() }
            flushTask = task
            return task
        }
    }

    /// Waits for the running flush, if any. For tests.
    func waitUntilIdle() async {
        while let task = lock.locked({ flushTask }) { await task.value }
    }

    /// Waits until entries handed to the work queue are applied and written. For tests.
    func drain() {
        workQueue.sync {}
        workQueue.sync {} // the write each entry schedules
    }

    /// The queue as it is now. For tests.
    var snapshot: EventQueue {
        lock.locked {
            loadQueueIfNeeded()
            return queue
        }
    }

    /// Call with `lock` held.
    private var canSend: Bool {
        initSucceeded && !stoppedUntilNextLaunch && api != nil && installId != nil && storage.trackingEnabled
    }

    private func scheduleDebouncedFlush() {
        lock.locked {
            debounceWork?.cancel()
            debounceWork = scheduler.schedule(after: Self.debounceDelay) { [weak self] in
                self?.flush(.debounce)
            }
        }
    }

    private enum Next {
        /// Sent; carry on with the rest of the queue.
        case next
        case backoff(retryAfter: TimeInterval?)
        case reinitialize
        case stop
    }

    private func runFlush() async {
        var reinitialized = false
        while let (api, installId, batch) = takeBatch() {
            guard let body = Self.encode(batch, installId: installId) else {
                // Can't happen with validated values; dropping beats retrying the same failure forever.
                api.log.error("couldn't encode an event batch; dropped")
                remove(batch)
                continue
            }
            let path = batch.path
            let attempt = await api.send(path, body: body)
            switch handle(attempt, batch: batch, log: api.log) {
            case .next:
                reinitialized = false
            case .reinitialize:
                if !reinitialized, let reinitialize = lock.locked({ self.reinitialize }), await reinitialize() {
                    reinitialized = true
                    continue
                }
                finishFlush(backoff: true, retryAfter: nil)
                return
            case .backoff(let retryAfter):
                finishFlush(backoff: true, retryAfter: retryAfter)
                return
            case .stop:
                finishFlush(backoff: false, retryAfter: nil)
                return
            }
        }
    }

    /// The head batch, after dropping events too old to send; `nil` (and the flush ends) when there's
    /// nothing to send or sending stopped meanwhile.
    private func takeBatch() -> (APIClient, String, EventQueue.Batch)? {
        let (result, pruned, log): ((APIClient, String, EventQueue.Batch)?, Int, Log) = lock.locked {
            loadQueueIfNeeded()
            let pruned = queue.prune(now: now())
            if pruned > 0 { persist() }
            guard canSend, let api, let installId, let batch = queue.nextBatch() else {
                flushTask = nil
                return (nil, pruned, self.log)
            }
            return ((api, installId, batch), pruned, self.log)
        }
        if pruned > 0 { log.info("dropped \(pruned) event(s) older than 7 days") }
        return result
    }

    private func finishFlush(backoff: Bool, retryAfter: TimeInterval?) {
        let (delay, log): (TimeInterval?, Log) = lock.locked {
            flushTask = nil
            guard backoff, canSend else { return (nil, self.log) }
            let delay = RetryPolicy.queueDelay(beforeRetry: retryCount, random: random(), retryAfter: retryAfter)
            retryCount += 1
            retryWork?.cancel()
            retryWork = scheduler.schedule(after: delay) { [weak self] in
                guard let self else { return }
                self.lock.locked { self.retryWork = nil }
                self.flush(.retry)
            }
            return (delay, self.log)
        }
        if let delay { log.info("events will be retried in \(String(format: "%.1f", delay)) s") }
    }

    /// Spec §11 response table.
    private func handle(_ attempt: APIClient.Attempt, batch: EventQueue.Batch, log: Log) -> Next {
        if attempt.isSuccess {
            lock.locked { retryCount = 0 }
            remove(batch)
            switch batch {
            case .identify(let identify):
                log.info(identify.userId.map { "identify \($0) sent" } ?? "logout sent")
            case .contact(let contact):
                log.info("contact sent (\(contact.fieldNames))")
                if let response = try? JSONDecoder().decode(ContactResponse.self, from: attempt.body) {
                    for warning in response.warnings {
                        log.info("contact: \(warning.code) (\(warning.channel)): \(warning.message)")
                    }
                }
            case .events:
                logEventsResponse(attempt.body, log: log)
            }
            return .next
        }

        let code = attempt.serverError?.code
        guard let statusCode = attempt.statusCode else { return .backoff(retryAfter: nil) }
        switch statusCode {
        case 429, 500...599:
            return .backoff(retryAfter: attempt.retryAfter)
        case 401 where code == "stale_timestamp":
            return .backoff(retryAfter: attempt.retryAfter) // the clock warning is logged by APIClient
        case 404 where code == "unknown_install":
            log.info("server doesn't know this install; sending init again")
            return .reinitialize
        case 401:
            // Bad key or signature: retrying won't help, but the entries may be fine, so keep them for
            // the next launch.
            lock.locked { stoppedUntilNextLaunch = true }
            log.error("⚠️ events and identify paused until next launch (\(statusCode) \(code ?? "unknown")); \(batch.summary) kept")
            return .stop
        case 400...499:
            // 400 and any other 4xx (413, 403, …): this batch will never be accepted. Keeping it would
            // block every entry behind it, so drop it, as Android does.
            remove(batch)
            let hint = code == "not_identified" ? " (call identify first)" : ""
            log.error("\(batch.summary) dropped after \(statusCode) \(code ?? "unknown")\(hint)")
            return .next
        default:
            return .backoff(retryAfter: attempt.retryAfter)
        }
    }

    private func logEventsResponse(_ body: Data, log: Log) {
        guard let response = try? JSONDecoder().decode(EventsResponse.self, from: body) else {
            log.error("events 200 with a response this SDK can't read")
            return
        }
        log.info("events 200: \(response.accepted) accepted, \(response.duplicates) duplicates, \(response.rejected.count) rejected")
        for rejected in response.rejected {
            log.info("event \(rejected.eventId ?? "#\(rejected.index)") rejected: \(rejected.code) \(rejected.message)")
        }
        for warning in response.warnings {
            log.info("event \(warning.eventId) warning \(warning.code): \(warning.props.joined(separator: ", "))")
        }
    }

    private func remove(_ batch: EventQueue.Batch) {
        lock.locked {
            loadQueueIfNeeded()
            switch batch {
            case .events(let events): queue.removeEvents(Set(events.map(\.eventId)))
            case .identify(let identify): queue.removeIdentify(identify)
            case .contact(let contact): queue.removeContact(contact)
            }
            persist()
        }
    }

    static func encode(_ batch: EventQueue.Batch, installId: String) -> Data? {
        let encoder = APIClient.makeEncoder()
        switch batch {
        case .events(let events): return try? encoder.encode(EventsRequest(installId: installId, events: events))
        case .identify(let identify): return try? encoder.encode(IdentifyRequest(installId: installId, identify: identify))
        case .contact(let contact): return try? encoder.encode(ContactRequest(installId: installId, contact: contact))
        }
    }

    // MARK: Storage

    /// Reads the file the first time the queue is needed, dropping events too old to send. Call with
    /// `lock` held.
    private func loadQueueIfNeeded() {
        guard !queueLoaded else { return }
        queueLoaded = true
        queue = EventQueue(file: store.load(log: log))
        let pruned = queue.prune(now: now())
        if pruned > 0 {
            log.info("dropped \(pruned) queued event(s) older than 7 days")
            persist()
        }
    }

    /// Writes the queue on the work queue. Call with `lock` held. Coalesces: a write that hasn't started
    /// yet will pick up later changes too, since it snapshots the queue when it runs.
    private func persist() {
        guard !writeScheduled else { return }
        writeScheduled = true
        workQueue.async { [self] in
            let (file, log): (QueueFile, Log) = lock.locked {
                writeScheduled = false
                return (queue.file, self.log)
            }
            store.save(file, log: log)
        }
    }

    // MARK: App lifecycle

    private func observeAppLifecycle() {
        #if canImport(UIKit) && !os(watchOS)
        guard lock.locked({ backgroundObserver == nil }) else { return }
        let observer = NotificationCenter.default.addObserver(
            forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main
        ) { [weak self] notification in
            // The notification's object is the application, which avoids `UIApplication.shared`
            // (unavailable in app extensions).
            guard let self, let application = notification.object as? UIApplication else { return }
            MainActor.assumeIsolated { self.flushInBackground(application) }
        }
        // Back in the foreground: the user may have changed the notification permission in Settings.
        let foreground = NotificationCenter.default.addObserver(
            forName: UIApplication.willEnterForegroundNotification, object: nil, queue: nil
        ) { [weak self] _ in
            self?.syncPush()
        }
        lock.locked {
            backgroundObserver = observer
            foregroundObserver = foreground
        }
        #endif
    }

    #if canImport(UIKit) && !os(watchOS)
    @MainActor
    private func flushInBackground(_ application: UIApplication) {
        guard let task = flush(.background) else { return }
        // Asks iOS for time to finish the request after the app leaves the foreground.
        let backgroundTask = BackgroundTask()
        backgroundTask.id = application.beginBackgroundTask(withName: "Dropplink events") {
            MainActor.assumeIsolated { backgroundTask.end(application) }
        }
        Task { @MainActor in
            await task.value
            backgroundTask.end(application)
        }
    }
    #endif
}

#if canImport(UIKit) && !os(watchOS)
/// Ends a background task exactly once, whichever comes first: the flush or iOS's expiry.
@MainActor
private final class BackgroundTask {
    var id = UIBackgroundTaskIdentifier.invalid

    func end(_ application: UIApplication) {
        guard id != .invalid else { return }
        application.endBackgroundTask(id)
        id = .invalid
    }
}
#endif

extension EventQueue.Batch {
    var isIdentify: Bool {
        if case .identify = self { return true }
        return false
    }

    var path: String {
        switch self {
        case .events: return "v1/events"
        case .identify: return "v1/identify"
        case .contact: return "v1/contact"
        }
    }

    /// For logs: never prop values or traits.
    var summary: String {
        switch self {
        case .events(let events): return "batch of \(events.count) event(s)"
        case .identify(let identify): return identify.userId.map { "identify \($0)" } ?? "logout"
        case .contact(let contact): return "contact update (\(contact.fieldNames))"
        }
    }
}
