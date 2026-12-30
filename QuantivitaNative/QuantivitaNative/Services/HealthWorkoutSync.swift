import BackgroundTasks
import Foundation
import HealthKit
import os
import UIKit

extension Notification.Name {
    /// HealthKit says workouts changed; nothing has been read yet. For showing them at once.
    static let healthWorkoutsObserved = Notification.Name("HealthWorkoutSync.workoutsObserved")
    /// HealthKit reported new/changed/deleted workouts (posted before their upload finishes).
    static let healthWorkoutsDidChange = Notification.Name("HealthWorkoutSync.workoutsDidChange")
    /// The upload queue changed: something was queued, uploaded or dropped.
    static let healthWorkoutUploadsDidChange = Notification.Name("HealthWorkoutSync.uploadsDidChange")
}

/// Near real-time Apple Health → Quantivita backend sync for workouts.
///
/// HealthKit background delivery wakes the app (HKObserverQuery, `.immediate`) whenever a
/// workout lands in Health — Watch, iPhone, Zwift, anything. Each pass reads only what
/// changed since the persisted HKQueryAnchor (new *and* deleted workouts), writes it to a
/// persistent on-disk queue, then uploads it to `/healthkit/workouts`: first directly, and if
/// that fails for lack of network, through a background URLSession that retries on its own.
/// The observer's completion handler is called only after that upload finished or was handed
/// to the background session. Strava/Progressa enrichment and duplicate collapse happen on
/// the server after the raw Health workout is stored, so they never delay it.
///
/// Fallback triggers: app foreground, pull-to-refresh, BGAppRefreshTask, and device unlock —
/// HealthKit can't be read while the device is locked, so a pass attempted then is
/// remembered and run on `protectedDataDidBecomeAvailable`.
///
/// Debug latency with Console.app, subsystem `com.bryandijkh.quantivita`, category
/// `HealthSync`, and the server's `healthkit_changes_received` log line.
final class HealthWorkoutSync: NSObject, @unchecked Sendable {
    static let shared = HealthWorkoutSync()

    static let backgroundSessionIdentifier = "com.bryandijkh.quantivita.health-upload"
    static let refreshTaskIdentifier = "com.bryandijkh.quantivita.health-sync"
    static let log = Logger(subsystem: "com.bryandijkh.quantivita", category: "HealthSync")

    enum Trigger: String {
        case launch, observer, foreground, refresh, bgRefresh = "bg-refresh", unlock, watch
    }

    /// First anchored pass per account only looks this far back; older history still comes
    /// from the app's full sync (forceSyncAllWorkouts / ingest).
    static let initialWindowDays = 30
    /// Bounded per pass so a background wake (≈30 s) finishes with time to spare.
    static let pageSize = 10
    static let passBudget: TimeInterval = 20
    /// The Watch often hands its heart-rate samples to the iPhone after the workout itself,
    /// and the anchored query never reports that workout again. A workout uploaded without
    /// heart rate is therefore read and uploaded again on later passes, until it has heart
    /// rate or is this old.
    static let heartRateBackfillWindow: TimeInterval = 48 * 3600

    static func lacksHeartRate(_ workout: Workout) -> Bool {
        workout.durationMinutes >= 2
            && workout.averageHeartRate <= 0
            && (workout.telemetry?.heartRateSamples.isEmpty ?? true)
    }

    /// Splits remembered workouts (id -> end) into those to read again and those too old.
    static func heartRateBackfillPlan(_ pending: [String: Date], now: Date = .now) -> (retry: [String], expired: [String]) {
        let cutoff = now.addingTimeInterval(-heartRateBackfillWindow)
        let retry = pending.filter { $0.value >= cutoff }.map(\.key).sorted()
        let expired = pending.filter { $0.value < cutoff }.map(\.key).sorted()
        return (retry, expired)
    }

    private let health = HealthKitService()
    private let accounts = SecureAccountStore()
    private let api = APIClient()
    private let defaults = UserDefaults.standard
    private let passes = PassQueue()
    private let fileManager = FileManager.default
    private let stateLock = NSLock()
    private var observerQuery: HKObserverQuery?
    private var backgroundEventsCompletion: (() -> Void)?

    private lazy var backgroundSession: URLSession = {
        let configuration = URLSessionConfiguration.background(withIdentifier: Self.backgroundSessionIdentifier)
        configuration.sessionSendsLaunchEvents = true
        configuration.isDiscretionary = false
        configuration.waitsForConnectivity = true
        return URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
    }()

    private lazy var directSession: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 15
        configuration.waitsForConnectivity = false
        return URLSession(configuration: configuration)
    }()

    private override init() { super.init() }

    // MARK: - Launch wiring

    /// Call from `application(_:didFinishLaunchingWithOptions:)` — also on background launches
    /// by HealthKit, which only delivers to an observer registered before launch completes.
    func start() {
        stateLock.lock()
        let alreadyStarted = observerQuery != nil
        stateLock.unlock()
        guard !alreadyStarted, HKHealthStore.isHealthDataAvailable() else { return }
        _ = backgroundSession // reconnect to uploads the system kept running while we were gone
        BGTaskScheduler.shared.register(forTaskWithIdentifier: Self.refreshTaskIdentifier, using: nil) { [weak self] task in
            guard let self, let task = task as? BGAppRefreshTask else { task.setTaskCompleted(success: false); return }
            self.handleRefreshTask(task)
        }
        let query = health.observeWorkoutsInBackground { [weak self] completion, error in
            guard let self else { completion(); return }
            let observedAt = Date()
            if error == nil { NotificationCenter.default.post(name: .healthWorkoutsObserved, object: nil) }
            Self.log.notice("observer fired at \(observedAt.ISO8601Format(), privacy: .public) error=\(error?.localizedDescription ?? "none", privacy: .public)")
            Task {
                await self.sync(trigger: .observer, observedAt: observedAt)
                Self.log.notice("observer completion after \(Date().timeIntervalSince(observedAt), format: .fixed(precision: 2), privacy: .public)s")
                completion()
            }
        }
        stateLock.lock()
        observerQuery = query
        stateLock.unlock()
        Task {
            do {
                try await health.enableWorkoutBackgroundDelivery()
                Self.log.notice("background delivery enabled (immediate)")
            } catch {
                Self.log.error("enableBackgroundDelivery failed: \(error.localizedDescription, privacy: .public)")
            }
        }
        NotificationCenter.default.addObserver(
            self, selector: #selector(protectedDataBecameAvailable),
            name: UIApplication.protectedDataDidBecomeAvailableNotification, object: nil
        )
        WorkoutLinkMessenger.shared.addEventHandler { [weak self] event in
            guard let finished = WatchFinishedWorkoutEvent.decode(from: event) else { return }
            Task { await self?.handleWatchFinishedWorkout(finished) }
        }
        scheduleRefreshTask()
    }

    /// Fire-and-forget variant for UI triggers (foreground, pull-to-refresh).
    func syncSoon(trigger: Trigger) {
        Task { await sync(trigger: trigger, observedAt: Date()) }
    }

    /// `application(_:handleEventsForBackgroundURLSession:completionHandler:)`.
    func handleBackgroundSessionEvents(identifier: String, completion: @escaping () -> Void) {
        guard identifier == Self.backgroundSessionIdentifier else { completion(); return }
        stateLock.lock()
        backgroundEventsCompletion = completion
        stateLock.unlock()
        _ = backgroundSession
    }

    // MARK: - Sync pass

    /// One serialized pass: read HealthKit changes since the anchor, queue them, upload the
    /// queue. Safe to call from any trigger at any time.
    func sync(trigger: Trigger, observedAt: Date = Date()) async {
        await passes.run { [self] in
            let backgroundTask = await beginBackgroundTask()
            defer { Task { await self.endBackgroundTask(backgroundTask) } }
            let started = Date()
            guard let account = try? accounts.load() else {
                Self.log.notice("[\(trigger.rawValue, privacy: .public)] no account available (signed out or keychain locked)")
                if !(await protectedDataAvailable()) { markPendingUnlock() }
                return
            }
            if await protectedDataAvailable() {
                await readChanges(account: account, trigger: trigger, observedAt: observedAt, started: started)
            } else {
                Self.log.notice("[\(trigger.rawValue, privacy: .public)] device locked, Health unreadable — deferring to unlock")
                markPendingUnlock()
            }
            await flushQueue(account: account)
            scheduleRefreshTask()
            Self.log.notice("[\(trigger.rawValue, privacy: .public)] pass done in \(Date().timeIntervalSince(started), format: .fixed(precision: 2), privacy: .public)s")
        }
    }

    private func readChanges(account: QuantivitaAccount, trigger: Trigger, observedAt: Date, started: Date) async {
        var anchor = loadAnchor(accountId: account.accountId)
        let since = windowStart(accountId: account.accountId)
        var changed = false
        while Date().timeIntervalSince(started) < Self.passBudget {
            let changes: HealthKitService.WorkoutChanges
            do {
                changes = try await health.workoutChanges(after: anchor, since: since, limit: Self.pageSize)
            } catch let error as HKError where error.code == .errorDatabaseInaccessible {
                Self.log.notice("[\(trigger.rawValue, privacy: .public)] Health database inaccessible (locked) — deferring to unlock")
                markPendingUnlock()
                break
            } catch {
                Self.log.error("[\(trigger.rawValue, privacy: .public)] anchored query failed: \(error.localizedDescription, privacy: .public)")
                break
            }
            clearPendingUnlock()
            if changes.added.isEmpty && changes.deletedIds.isEmpty {
                if let newAnchor = changes.anchor { saveAnchor(newAnchor, accountId: account.accountId) }
                break
            }
            let workouts = await health.detailedWorkouts(changes.added)
            rememberMissingHeartRate(workouts, accountId: account.accountId)
            let newestEndAge: Double = changes.added.map(\.endDate).max().map { Date().timeIntervalSince($0) } ?? -1
            Self.log.notice("[\(trigger.rawValue, privacy: .public)] anchored query: \(changes.added.count) new/updated, \(changes.deletedIds.count) deleted; newest workout ended \(newestEndAge, format: .fixed(precision: 0), privacy: .public)s ago")
            do {
                try enqueue(UploadItem(
                    accountId: account.accountId, trigger: trigger.rawValue, observedAt: observedAt,
                    upserts: workouts.map { api.workoutPayload($0) }, deletedIds: changes.deletedIds
                ))
            } catch {
                // Anchor not advanced: the same changes are read again next pass.
                Self.log.error("could not persist upload queue item: \(error.localizedDescription, privacy: .public)")
                break
            }
            if let newAnchor = changes.anchor { saveAnchor(newAnchor, accountId: account.accountId) }
            anchor = changes.anchor
            changed = true
            if changes.added.count < Self.pageSize { break }
        }
        if await backfillHeartRate(account: account, trigger: trigger, observedAt: observedAt) { changed = true }
        if changed {
            await MainActor.run { NotificationCenter.default.post(name: .healthWorkoutsDidChange, object: nil) }
        }
    }

    private func heartRateBackfillKey(_ accountId: String) -> String { "healthSync.heartRateBackfill.\(accountId)" }

    private func pendingHeartRate(accountId: String) -> [String: Date] {
        let raw = defaults.dictionary(forKey: heartRateBackfillKey(accountId)) as? [String: Double] ?? [:]
        return raw.mapValues { Date(timeIntervalSince1970: $0) }
    }

    private func savePendingHeartRate(_ pending: [String: Date], accountId: String) {
        if pending.isEmpty { defaults.removeObject(forKey: heartRateBackfillKey(accountId)); return }
        defaults.set(pending.mapValues(\.timeIntervalSince1970), forKey: heartRateBackfillKey(accountId))
    }

    private func rememberMissingHeartRate(_ workouts: [Workout], accountId: String) {
        var pending = pendingHeartRate(accountId: accountId)
        for workout in workouts {
            if Self.lacksHeartRate(workout) {
                pending[workout.id] = workout.startTime.addingTimeInterval(workout.durationMinutes * 60)
            } else {
                pending.removeValue(forKey: workout.id)
            }
        }
        savePendingHeartRate(pending, accountId: accountId)
    }

    /// Reads remembered workouts again and queues the ones that now have heart rate.
    /// Returns true when something was queued.
    private func backfillHeartRate(account: QuantivitaAccount, trigger: Trigger, observedAt: Date) async -> Bool {
        // Workouts uploaded before this backfill existed were never remembered: send the
        // last 48 hours once more, one time per account.
        let seedKey = "healthSync.heartRateBackfillSeeded.v1.\(account.accountId)"
        if !defaults.bool(forKey: seedKey),
           let recent = try? await health.workoutChanges(after: nil, since: Date().addingTimeInterval(-Self.heartRateBackfillWindow), limit: 50) {
            let workouts = await health.detailedWorkouts(recent.added)
            if !workouts.isEmpty {
                try? enqueue(UploadItem(
                    accountId: account.accountId, trigger: "\(trigger.rawValue)-hr-seed", observedAt: observedAt,
                    upserts: workouts.map { api.workoutPayload($0) }, deletedIds: []
                ))
            }
            rememberMissingHeartRate(workouts, accountId: account.accountId)
            defaults.set(true, forKey: seedKey)
        }
        var pending = pendingHeartRate(accountId: account.accountId)
        let plan = Self.heartRateBackfillPlan(pending)
        for id in plan.expired { pending.removeValue(forKey: id) }
        guard !plan.retry.isEmpty, let found = try? await health.workouts(withIds: plan.retry) else {
            savePendingHeartRate(pending, accountId: account.accountId)
            return false
        }
        let foundIds = Set(found.map(\.uuid.uuidString))
        for id in plan.retry where !foundIds.contains(id) { pending.removeValue(forKey: id) }
        let filled = await health.detailedWorkouts(found).filter { !Self.lacksHeartRate($0) }
        guard !filled.isEmpty else {
            savePendingHeartRate(pending, accountId: account.accountId)
            return false
        }
        do {
            try enqueue(UploadItem(
                accountId: account.accountId, trigger: "\(trigger.rawValue)-hr-backfill", observedAt: observedAt,
                upserts: filled.map { api.workoutPayload($0) }, deletedIds: []
            ))
        } catch {
            Self.log.error("could not queue heart-rate backfill: \(error.localizedDescription, privacy: .public)")
            savePendingHeartRate(pending, accountId: account.accountId)
            return false
        }
        for workout in filled { pending.removeValue(forKey: workout.id) }
        savePendingHeartRate(pending, accountId: account.accountId)
        Self.log.notice("[\(trigger.rawValue, privacy: .public)] heart-rate backfill: \(filled.count) workout(s) re-uploaded")
        return true
    }

    private func handleWatchFinishedWorkout(_ event: WatchFinishedWorkoutEvent) async {
        let lag = Date().timeIntervalSince(event.finishedAt)
        Self.log.notice("[watch] workout \(event.hkWorkoutUUID, privacy: .public) finished \(lag, format: .fixed(precision: 1), privacy: .public)s ago")
        let workout = HealthKitService.watchFinishedWorkout(event)
        rememberWatchWorkout(workout)
        let accountId = try? accounts.load()?.accountId
        try? enqueue(UploadItem(
            accountId: accountId, trigger: Trigger.watch.rawValue, observedAt: event.finishedAt,
            upserts: [api.workoutPayload(workout)], deletedIds: []
        ))
        await MainActor.run { NotificationCenter.default.post(name: .healthWorkoutsDidChange, object: nil) }
        await sync(trigger: .watch, observedAt: event.finishedAt)
    }

    private static let watchWorkoutsKey = "healthSync.recentWatchWorkouts"

    /// Watch-direct rows from the last two days, so the in-app log shows a just-finished
    /// Watch workout before its HKWorkout has synced to the phone. HealthKit's own row (same
    /// id) replaces it as soon as it's there.
    func recentWatchWorkouts(now: Date = .now) -> [Workout] {
        guard let data = defaults.data(forKey: Self.watchWorkoutsKey),
              let rows = try? JSONDecoder().decode([Workout].self, from: data) else { return [] }
        return rows.filter { now.timeIntervalSince($0.startTime) < 2 * 86_400 }
    }

    private func rememberWatchWorkout(_ workout: Workout) {
        let rows = [workout] + recentWatchWorkouts().filter { $0.id != workout.id }
        if let data = try? JSONEncoder().encode(Array(rows.prefix(10))) { defaults.set(data, forKey: Self.watchWorkoutsKey) }
    }

    // MARK: - Upload queue (one JSON file per batch, survives relaunches)

    struct UploadItem: Codable {
        var accountId: String?
        var trigger: String
        var observedAt: Date
        var upserts: [[String: Any]]
        var deletedIds: [String]

        init(accountId: String?, trigger: String, observedAt: Date, upserts: [[String: Any]], deletedIds: [String]) {
            self.accountId = accountId; self.trigger = trigger; self.observedAt = observedAt
            self.upserts = upserts; self.deletedIds = deletedIds
        }

        enum CodingKeys: String, CodingKey { case accountId, trigger, observedAt, upserts, deletedIds }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            accountId = try container.decodeIfPresent(String.self, forKey: .accountId)
            trigger = try container.decode(String.self, forKey: .trigger)
            observedAt = try container.decode(Date.self, forKey: .observedAt)
            deletedIds = try container.decode([String].self, forKey: .deletedIds)
            let raw = try container.decode(Data.self, forKey: .upserts)
            upserts = (try JSONSerialization.jsonObject(with: raw) as? [[String: Any]]) ?? []
        }

        func encode(to encoder: Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encodeIfPresent(accountId, forKey: .accountId)
            try container.encode(trigger, forKey: .trigger)
            try container.encode(observedAt, forKey: .observedAt)
            try container.encode(deletedIds, forKey: .deletedIds)
            try container.encode(JSONSerialization.data(withJSONObject: upserts), forKey: .upserts)
        }

        var workoutIds: [String] { upserts.compactMap { $0["id"] as? String } }

        /// Request body for POST /healthkit/workouts.
        func body(sentAt: Date = Date()) throws -> Data {
            try JSONSerialization.data(withJSONObject: [
                "upserts": upserts, "deletedIds": deletedIds, "trigger": trigger,
                "observedAt": observedAt.ISO8601Format(), "sentAt": sentAt.ISO8601Format(),
            ])
        }
    }

    private var queueDirectory: URL {
        let base = (try? fileManager.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true))
            ?? fileManager.temporaryDirectory
        let directory = base.appendingPathComponent("HealthSyncQueue", isDirectory: true)
        try? fileManager.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [
            // Writable/readable after first unlock, so a locked-phone Watch event and the
            // background URLSession can still use the queue.
            .protectionKey: FileProtectionType.completeUntilFirstUserAuthentication,
        ])
        return directory
    }

    private func enqueue(_ item: UploadItem) throws {
        let name = "\(Int(Date().timeIntervalSince1970 * 1000))-\(UUID().uuidString).json"
        let url = queueDirectory.appendingPathComponent(name)
        try JSONEncoder().encode(item).write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        Self.log.notice("queued \(name, privacy: .public): \(item.upserts.count) upserts, \(item.deletedIds.count) deletes [\(item.trigger, privacy: .public)]")
        postUploadsChanged()
    }

    private func queuedFiles() -> [URL] {
        ((try? fileManager.contentsOfDirectory(at: queueDirectory, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.pathExtension == "json" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    /// Workout ids still waiting for the backend — shown as "Health ⏳" in the log.
    func pendingWorkoutIds() -> Set<String> {
        Set(queuedFiles().flatMap { url in
            (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode(UploadItem.self, from: $0) }?.workoutIds ?? []
        })
    }

    /// When the backend last accepted a Health upload from this device.
    var lastUploadAt: Date? { defaults.object(forKey: "healthSync.lastUploadAt") as? Date }

    private func flushQueue(account: QuantivitaAccount) async {
        let inFlight = Set(await backgroundSession.allTasks.compactMap(\.taskDescription))
        for url in queuedFiles() where !inFlight.contains(url.lastPathComponent) {
            guard let data = try? Data(contentsOf: url), var item = try? JSONDecoder().decode(UploadItem.self, from: data) else {
                Self.log.error("dropping unreadable queue file \(url.lastPathComponent, privacy: .public)")
                try? fileManager.removeItem(at: url)
                continue
            }
            if item.accountId == nil { item.accountId = account.accountId }
            guard item.accountId == account.accountId else {
                Self.log.notice("dropping queue file of another account \(url.lastPathComponent, privacy: .public)")
                try? fileManager.removeItem(at: url)
                continue
            }
            guard let body = try? item.body() else { try? fileManager.removeItem(at: url); continue }
            var request = api.healthKitChangesRequest(account: account)
            let started = Date()
            do {
                let (_, response) = try await directSession.upload(for: request, from: body)
                let status = (response as? HTTPURLResponse)?.statusCode ?? 0
                finish(url: url, item: item, status: status, error: nil, via: "direct", started: started)
            } catch {
                // No network (or a timeout): let the system retry it in the background.
                let bodyFile = url.deletingPathExtension().appendingPathExtension("body")
                do {
                    try body.write(to: bodyFile, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
                    request.httpBody = nil
                    let task = backgroundSession.uploadTask(with: request, fromFile: bodyFile)
                    task.taskDescription = url.lastPathComponent
                    task.resume()
                    Self.log.notice("direct upload failed (\(error.localizedDescription, privacy: .public)); handed \(url.lastPathComponent, privacy: .public) to background session")
                } catch {
                    Self.log.error("could not schedule background upload: \(error.localizedDescription, privacy: .public)")
                }
            }
        }
    }

    private func finish(url: URL, item: UploadItem, status: Int, error: Error?, via: String, started: Date) {
        let bodyFile = url.deletingPathExtension().appendingPathExtension("body")
        if error == nil, 200..<300 ~= status {
            try? fileManager.removeItem(at: url)
            try? fileManager.removeItem(at: bodyFile)
            defaults.set(Date(), forKey: "healthSync.lastUploadAt")
            Self.log.notice("uploaded \(url.lastPathComponent, privacy: .public) via \(via, privacy: .public): HTTP \(status) in \(Date().timeIntervalSince(started), format: .fixed(precision: 2), privacy: .public)s, \(Date().timeIntervalSince(item.observedAt), format: .fixed(precision: 1), privacy: .public)s after trigger [\(item.trigger, privacy: .public)]")
        } else if [400, 413, 422].contains(status) {
            // The server will never accept this batch; retrying forever would block nothing
            // but would spam. The next full sync still carries these workouts.
            try? fileManager.removeItem(at: url)
            try? fileManager.removeItem(at: bodyFile)
            Self.log.error("server rejected \(url.lastPathComponent, privacy: .public) with HTTP \(status); dropped")
        } else {
            try? fileManager.removeItem(at: bodyFile)
            Self.log.error("upload \(url.lastPathComponent, privacy: .public) via \(via, privacy: .public) failed: HTTP \(status) \(error?.localizedDescription ?? "", privacy: .public); kept for retry")
            scheduleRefreshTask(soon: true)
        }
        postUploadsChanged()
    }

    private func postUploadsChanged() {
        DispatchQueue.main.async { NotificationCenter.default.post(name: .healthWorkoutUploadsDidChange, object: nil) }
    }

    // MARK: - Anchor persistence

    private func anchorKey(_ accountId: String) -> String { "healthSync.workoutAnchor.\(accountId)" }

    private func loadAnchor(accountId: String) -> HKQueryAnchor? {
        guard let data = defaults.data(forKey: anchorKey(accountId)) else { return nil }
        return try? NSKeyedUnarchiver.unarchivedObject(ofClass: HKQueryAnchor.self, from: data)
    }

    private func saveAnchor(_ anchor: HKQueryAnchor, accountId: String) {
        guard let data = try? NSKeyedArchiver.archivedData(withRootObject: anchor, requiringSecureCoding: true) else { return }
        defaults.set(data, forKey: anchorKey(accountId))
    }

    /// Fixed per account (the anchor is only valid together with the same predicate).
    private func windowStart(accountId: String) -> Date {
        let key = "healthSync.windowStart.\(accountId)"
        if let date = defaults.object(forKey: key) as? Date { return date }
        let date = Calendar.current.date(byAdding: .day, value: -Self.initialWindowDays, to: .now) ?? .now
        defaults.set(date, forKey: key)
        return date
    }

    // MARK: - Locked device

    private static let pendingUnlockKey = "healthSync.pendingUnlock"
    private func markPendingUnlock() { defaults.set(true, forKey: Self.pendingUnlockKey) }
    private func clearPendingUnlock() { defaults.removeObject(forKey: Self.pendingUnlockKey) }

    @objc private func protectedDataBecameAvailable() {
        guard defaults.bool(forKey: Self.pendingUnlockKey) else { return }
        Self.log.notice("device unlocked — running deferred sync")
        syncSoon(trigger: .unlock)
    }

    @MainActor private func protectedDataAvailable() -> Bool { UIApplication.shared.isProtectedDataAvailable }

    @MainActor private func beginBackgroundTask() -> UIBackgroundTaskIdentifier {
        UIApplication.shared.beginBackgroundTask(withName: "HealthWorkoutSync")
    }

    @MainActor private func endBackgroundTask(_ identifier: UIBackgroundTaskIdentifier) {
        if identifier != .invalid { UIApplication.shared.endBackgroundTask(identifier) }
    }

    // MARK: - BGAppRefreshTask fallback

    private func scheduleRefreshTask(soon: Bool = false) {
        let request = BGAppRefreshTaskRequest(identifier: Self.refreshTaskIdentifier)
        request.earliestBeginDate = Date(timeIntervalSinceNow: soon ? 5 * 60 : 30 * 60)
        do { try BGTaskScheduler.shared.submit(request) }
        catch { Self.log.debug("BGAppRefreshTask not scheduled: \(error.localizedDescription, privacy: .public)") }
    }

    private func handleRefreshTask(_ task: BGAppRefreshTask) {
        Self.log.notice("BGAppRefreshTask started")
        let work = Task { await sync(trigger: .bgRefresh) }
        task.expirationHandler = { work.cancel() }
        Task {
            await work.value
            task.setTaskCompleted(success: !work.isCancelled)
        }
    }
}

extension HealthWorkoutSync: URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let name = task.taskDescription else { return }
        let url = queueDirectory.appendingPathComponent(name)
        guard let data = try? Data(contentsOf: url), let item = try? JSONDecoder().decode(UploadItem.self, from: data) else { return }
        let status = (task.response as? HTTPURLResponse)?.statusCode ?? 0
        finish(url: url, item: item, status: status, error: error, via: "background", started: item.observedAt)
    }

    func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        stateLock.lock()
        let completion = backgroundEventsCompletion
        backgroundEventsCompletion = nil
        stateLock.unlock()
        DispatchQueue.main.async { completion?() }
    }
}

/// Runs async passes one after another, so an observer wake, a foreground sync and a Watch
/// event never read the same anchor twice or upload the same queue file in parallel.
private actor PassQueue {
    private var tail: Task<Void, Never>?

    func run(_ operation: @escaping @Sendable () async -> Void) async {
        let previous = tail
        let task = Task {
            await previous?.value
            await operation()
        }
        tail = task
        await task.value
    }
}

// MARK: - New workouts on screen

/// Which workouts to add to the log before a full refresh has read them (AppModel).
enum WorkoutArrivals {
    /// Up to this many new workouts get their details right away.
    static let detailLimit = 5

    /// Workouts in Apple Health that are not on screen yet.
    static func missing(from shown: [Workout], in health: [Workout]) -> [Workout] {
        let ids = Set(shown.map(\.id))
        return health.filter { !ids.contains($0.id) }
    }

    /// Workouts put on screen while a refresh was reading Health, and so not in its result.
    static func late(_ arrivedIds: Set<String>, shown: [Workout], fresh: [Workout]) -> [Workout] {
        let freshIds = Set(fresh.map(\.id))
        return shown.filter { arrivedIds.contains($0.id) && !freshIds.contains($0.id) }
    }
}

// MARK: - Sync status shown in the log

struct WorkoutSyncState: Codable, Equatable {
    var id: String
    var health: String
    var strava: String?
    var progressa: String?
}

struct HealthSyncStatusResponse: Codable {
    var lastHealthSyncAt: String?
    var workouts: [WorkoutSyncState]

    var lastHealthSyncDate: Date? {
        guard let lastHealthSyncAt else { return nil }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.date(from: lastHealthSyncAt) ?? ISO8601DateFormatter().date(from: lastHealthSyncAt)
    }
}

enum WorkoutSyncLabel {
    /// "Health ✓ · Strava ⏳ · Progressa ⏳". nil when there's nothing known about the
    /// workout (older than the status window, or not a Health workout).
    static func text(state: WorkoutSyncState?, pendingUpload: Bool) -> String? {
        guard pendingUpload || state != nil else { return nil }
        var parts = [pendingUpload ? "Health ⏳" : "Health ✓"]
        if let strava = state?.strava { parts.append("Strava \(symbol(strava))") }
        if let progressa = state?.progressa { parts.append("Progressa \(symbol(progressa))") }
        return parts.joined(separator: " · ")
    }

    static func isComplete(state: WorkoutSyncState?, pendingUpload: Bool) -> Bool {
        !pendingUpload && state != nil && state?.strava != "pending" && state?.progressa != "pending"
    }

    private static func symbol(_ value: String) -> String {
        switch value {
        case "linked": return "✓"
        case "pending": return "⏳"
        default: return "–"
        }
    }
}
