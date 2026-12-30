import CoreLocation
import Foundation
import WidgetKit
import HealthKit
import os
import UIKit

@MainActor
final class AppModel: ObservableObject {
    enum Stage { case authentication, permissions, dashboard }

    @Published var stage: Stage = .authentication
    /// True when this launch restored an account saved by an earlier session (not a fresh install).
    @Published private(set) var launchedWithSavedAccount = false
    @Published var summary = HealthSummary()
    @Published var workouts: [Workout] = []
    @Published private var mergeState = WorkoutMergeState()
    var displayWorkouts: [Workout] { mergeState.applying(to: workouts) }
    /// Every training workout straight from the shared `workouts` table, empty ones included,
    /// like Progressa's own list. Kept apart from `workouts`, which every Health refresh
    /// rebuilds and which only carries a training workout once it is linked to Health.
    @Published private(set) var trainingWorkouts: [Workout] = []
    /// The log's list, newest first: every activity, plus the Progressa workouts no Health
    /// activity belongs to. Only for showing: scores and uploads keep using `workouts`.
    var logWorkouts: [Workout] {
        Self.logWorkouts(display: displayWorkouts, all: workouts, training: trainingWorkouts)
    }

    /// `all` also holds activities hidden by a merge: a workout linked to one of those is
    /// already represented, so it doesn't come back as a row of its own. Empty logs stay out.
    nonisolated static func logWorkouts(display: [Workout], all: [Workout], training: [Workout]) -> [Workout] {
        let linked = Set(all.compactMap(\.externalWorkoutId))
        let unlinked = training.filter { workout in
            workout.progressaDetails?.hasRealSets != false && !linked.contains(workout.externalWorkoutId ?? workout.id)
        }
        return (display + unlinked).sorted { $0.startTime > $1.startTime }
    }

    nonisolated static func uniqueTrainingWorkouts(_ workouts: [Workout]) -> [Workout] {
        var seen = Set<String>()
        return workouts.filter { seen.insert($0.id).inserted }.sorted { $0.startTime > $1.startTime }
    }

    /// What the dashboard cache stores: `workouts` plus training rows not already in it, so the
    /// whole log is there on the next launch before the server answers.
    private var cachedWorkouts: [Workout] {
        let ids = Set(workouts.map(\.id))
        return workouts + trainingWorkouts.filter { !ids.contains($0.id) }
    }

    @Published var weightHistory: [WeightSample] = []
    @Published var bodyMeasurements: BodyMeasurements?
    /// Lap times from Vitaskate and the plan from Vitaplate; nil until the server answered.
    @Published private(set) var vitaApps: VitaAppsData?
    @Published var hrvHistory: [BiomarkerSample] = []
    @Published var restingHeartHistory: [BiomarkerSample] = []
    /// Daily-averaged history behind personal baselines (docs/design/insights/PROMPT.md §1).
    @Published var baselineHistory = BaselineHistory()
    @Published var recovery = RecoveryScorer.calculate(summary: HealthSummary())
    /// Today's estimated stress (StressScorer), nil until an hour of still, awake time is measured.
    @Published var stress: StressResult? { didSet { pushWidgetState() } }
    // Deel C watch Home screen (screen 28): Body Battery ring, recovery %, sleep duration.
    // The watch has no HealthKit/scoring access of its own for this, so it's relayed
    // whenever it changes here, for its Home screen.
    @Published var dailyScores = DailyScoringEngine.calculate(summary: HealthSummary(), workouts: []) { didSet { pushWatchHomeSnapshot(); pushWidgetState() } }
    @Published var isLoading = false
    @Published var isSyncingProgressa = false
    @Published var isLoadingMoreWorkouts = false
    @Published var progressaConnected = false
    /// Progressa is part of this account (hard link): always on, no Connect/Disconnect.
    @Published var progressaShared = false
    @Published var stravaConnected = false
    /// Strava's own FTP for this athlete — StravaMetricsCalculator's fallback when the user
    /// hasn't set one in TrainingSettingsStore yet. Refreshed alongside stravaConnected.
    @Published var stravaFTPWatts: Double?
    @Published var healthConnectionLabel = "Not connected"
    /// Log status per Health workout ("Health ✓ · Strava ⏳ · Progressa ⏳"), from the
    /// server's /healthkit/sync-status plus this device's not-yet-uploaded queue.
    @Published var healthSyncStates: [String: WorkoutSyncState] = [:]
    @Published var pendingHealthUploadIds: Set<String> = []
    /// Latest of the server's last Health sync and this device's last accepted upload.
    @Published var lastHealthSyncAt: Date?
    @Published var message: String?

    /// Hard link (docs/progressa-integration.md §10.8): the shared Quantivita/Progressa user
    /// this account is signed in as, once the server has shared sign-in switched on.
    @Published var sharedUserId: String?
    /// True right after a first Apple sign-in created a new, empty shared user: the person may
    /// already have a Progressa account with email/password that this should join instead.
    @Published var offerAccountMerge = false

    private let accounts = SecureAccountStore()
    private let cache = DashboardCacheStore()
    private let planHandoff = PlanHandoff()
    private let api = APIClient()
    private let health = HealthKitService()
    private let progressaAuth = ProgressaAuthService()
    private let stravaAuth = StravaAuthService()
    private let stravaEnrichmentService = StravaEnrichmentService()
    private let sharedAccounts = SharedAccountService()
    private var account: QuantivitaAccount?
    private var sessionGeneration = 0
    private var stravaGeneration = 0
    private var loadedWorkoutDays = 30
    private var healthSyncObservers: [NSObjectProtocol] = []
    /// False until the first full refresh of this launch has finished.
    private var hasRefreshedOnce = false
    /// Workouts shown straight from Apple Health that no full refresh has read yet.
    private var arrivedWorkoutIds: Set<String> = []
    /// The arrived workouts that still lack their details; not uploaded in that state.
    private var basicWorkoutIds: Set<String> = []
    /// Health changed while the app was not in front, so the log on screen is behind.
    private var healthChangedInBackground = false
    private let homeserverSyncGate = SerialGate()

    func bootstrap() async {
#if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-uiTestingCycling") {
            let start = Date.now.addingTimeInterval(-7200)
            var first = Workout(id: "cycling-a", title: "Indoor Cycling · Part 1", startTime: start, durationMinutes: 20, energyKcal: 180, distanceMeters: 8000, typeCode: 3, sourceName: "Strava")
            first.avgPowerWatts = 185; first.maxPowerWatts = 360
            first.avgCadenceRpm = 82; first.maxCadenceRpm = 105
            first.importedVia = "healthkit"
            var second = Workout(id: "cycling-b", title: "Indoor Cycling · Part 2", startTime: start.addingTimeInterval(1800), durationMinutes: 20, energyKcal: 200, distanceMeters: 8500, typeCode: 3, sourceName: "Strava")
            second.energyAvailable = false
            second.distanceAvailable = false
            second.avgPowerWatts = 0
            workouts = [second, first]
            stage = .dashboard
            return
        }
        if ProcessInfo.processInfo.arguments.contains("-uiTestingVitaApps") {
            (workouts, summary, vitaApps) = VitaAppsData.sample()
            stage = .dashboard
            return
        }
        if ProcessInfo.processInfo.arguments.contains("-uiTestingLinkedProgressa") {
            let start = ISO8601DateFormatter().date(from: "2026-06-18T18:00:00Z")!
            workouts = [Workout(
                id: "health-ui-test", title: "Strength Training", startTime: start,
                durationMinutes: 60, energyKcal: 320, typeCode: 3,
                progressaWorkoutTitle: "Push day", healthActivityLink: HealthActivityLink(
                    healthStart: "2026-06-18T18:00:00Z", healthEnd: "2026-06-18T19:00:00Z",
                    activityType: "Traditional Strength Training", durationSeconds: 3_600
                ),
                progressaDetails: ProgressaDetails(
                    exerciseCount: 1, totalSets: 1, totalVolumeKg: 800, hasVolumeData: true,
                    exercises: [ProgressaExercise(
                        id: "bench", name: "Bench Press", muscleGroup: "Chest",
                        sets: [ProgressaSet(weightKg: 80, reps: 10, rir: 2, side: nil, isWarmup: false, createdAt: nil)]
                    )]
                )
            )]
            stage = .dashboard
            return
        }
#endif
        do {
            account = try accounts.load()
            launchedWithSavedAccount = account != nil
            if let account {
                // Show the saved dashboard right away: a slow or unreachable homeserver must
                // not leave a signed-in user on the sign-in screen.
                stage = restoreCachedDashboard(for: account) ? .dashboard : .permissions
                // Before anything that waits for the server.
                startObservingWorkoutsIfNeeded()
                Task { await showNewWorkouts() }
                do { try await api.register(account) }
                catch { if !Self.isCancellation(error) { message = Self.offlineMessage } }
                await refreshAfterSignIn()
            }
        } catch where !Self.isCancellation(error) {
            message = error.localizedDescription
        } catch {}
    }

    /// Puts an account's cached dashboard back on screen, the same way for a
    /// launch and for a sign-in. False when this device has no cache for the account yet.
    private func restoreCachedDashboard(for account: QuantivitaAccount) -> Bool {
        guard let cached = cache.load(accountId: account.accountId) else { return false }
        mergeState = cached.workoutMerges ?? WorkoutMergeState()
        summary = cached.summary
        workouts = cached.workouts.filter { !$0.isProgressa }
        trainingWorkouts = Self.uniqueTrainingWorkouts(cached.workouts.filter(\.isProgressa))
        dailyScores = DailyScoringEngine.calculate(summary: summary, workouts: displayWorkouts, history: baselineHistory, stressScore: stress?.score)
        recovery = dailyScores.recovery
        healthConnectionLabel = cached.summary.hasAnyHealthData ? "Data available" : "Permission reviewed"
        return true
    }

    /// What every way into a session ends with (launch, Apple sign-in, offline): connection
    /// status, then a full refresh once the dashboard is showing. Must run with `isLoading`
    /// cleared, or refreshAll() skips itself and the log stays empty until the next launch.
    private func refreshAfterSignIn() async {
        guard account != nil else { return }
        startObservingWorkoutsIfNeeded()
        await refreshProgressaStatus()
        await refreshStravaStatus()
        if stage == .dashboard { await refreshAll(showErrors: false) }
    }

    private static let offlineMessage = "Offline mode is active. Server sync will retry when the homeserver is available."

    func continueOffline() async {
        guard !isLoading else { return }
        isLoading = true
        do {
            let account = try accounts.ensureLocalAccount()
            self.account = account
            stage = restoreCachedDashboard(for: account) ? .dashboard : .permissions
            do { try await api.register(account) }
            catch { message = Self.offlineMessage }
        } catch { message = error.localizedDescription }
        isLoading = false
        await refreshAfterSignIn()
    }

    func signInWithApple(userIdentifier: String, identityToken: Data? = nil, nonce: String? = nil) async {
        guard !isLoading else { return }
        isLoading = true
        do {
            let account = try accounts.linkAppleUser(userIdentifier)
            self.account = account
            stage = restoreCachedDashboard(for: account) ? .dashboard : .permissions
            do {
                try await api.register(account)
                await linkSharedAccount(identityToken: identityToken, nonce: nonce)
            }
            catch { message = "Signed in. Server sync will retry when the homeserver is available." }
        } catch { message = error.localizedDescription }
        isLoading = false
        await refreshAfterSignIn()
    }

    /// Signs in to the shared Quantivita/Progressa user with the same Apple ID and binds this
    /// account to it. Silent no-op while the server has shared sign-in off; never blocks the
    /// Apple sign-in itself.
    private func linkSharedAccount(identityToken: Data?, nonce: String?) async {
        guard let account else { return }
        do {
            let config = try await api.sharedSignInConfig()
            guard config.endpoint != nil else { return }
            guard let identityToken, let idToken = String(data: identityToken, encoding: .utf8), let nonce else {
                throw SharedAccountError.missingAppleToken
            }
            let session = try await sharedAccounts.signInWithApple(idToken: idToken, nonce: nonce, config: config)
            try sharedAccounts.save(session)
            let bound = try await api.bindSharedIdentity(account: account, accessToken: session.accessToken)
            sharedUserId = bound.userId
            offerAccountMerge = bound.canMergeIntoExistingAccount == true
        } catch where !Self.isCancellation(error) {
            message = "Signed in, but linking with Progressa failed: \(error.localizedDescription)"
        } catch {}
    }

    /// Joins this (new, empty) Apple sign-in onto an existing Progressa email/password account,
    /// so both apps use that one account from now on. Returns nil on success, otherwise a
    /// message for the merge sheet to show inline.
    func mergeIntoProgressaAccount(email: String, password: String) async -> String? {
        guard let account else { return SharedAccountError.disabled.localizedDescription }
        isLoading = true
        defer { isLoading = false }
        do {
            let config = try await api.sharedSignInConfig()
            guard let current = try await sharedAccounts.validSession(config: config) else {
                throw SharedAccountError.disabled
            }
            let target = try await sharedAccounts.signInWithPassword(email: email, password: password, config: config)
            let merged = try await api.mergeSharedIdentity(
                account: account, accessToken: current.accessToken, targetAccessToken: target.accessToken
            )
            try sharedAccounts.save(target)
            sharedUserId = merged.userId
            offerAccountMerge = false
            return nil
        } catch {
            if case let APIError.server(_, serverMessage) = error { return serverMessage }
            return error.localizedDescription
        }
    }

    /// Clears the active session and returns to authentication without destroying
    /// the cached account/dashboard, so the user can sign back in offline.
    func signOut() {
        sessionGeneration += 1
        account = nil
        sharedAccounts.clear()
        resetSessionState()
        stage = .authentication
        message = "Signed out. Your cached data stays on this device."
    }

    /// Drops the on-device dashboard cache and re-reads from Apple Health.
    func resetLocalData() async {
        guard let account else { return }
        cache.clear(accountId: account.accountId)
        UserDefaults.standard.removeObject(forKey: Self.dayRowsHistoryKey(account.accountId))
        summary = HealthSummary()
        workouts = []
        trainingWorkouts = []
        dailyScores = DailyScoringEngine.calculate(summary: summary, workouts: displayWorkouts, history: baselineHistory, stressScore: stress?.score)
        recovery = dailyScores.recovery
        await refreshAll(showErrors: true)
        message = "Cached data was reset from Apple Health."
    }

    /// Permanently deletes the account server-side and wipes all local identity and cache.
    func deleteAccount() async {
        guard let account else { return }
        isLoading = true
        defer { isLoading = false }
        do { try await api.deleteAccount(account) }
        catch where !Self.isCancellation(error) {
            message = "Account deletion failed: \(error.localizedDescription)"
            return
        } catch {}
        cache.clear(accountId: account.accountId)
        planHandoff.clear(accountId: account.accountId)
        TrainingHandoff.shared.clear()
        try? accounts.clear()
        sharedAccounts.clear()
        self.account = nil
        resetSessionState()
        stage = .authentication
        message = "Your account and local data were deleted."
    }

    private func resetSessionState() {
        mergeState = WorkoutMergeState()
        summary = HealthSummary()
        stress = nil
        workouts = []
        trainingWorkouts = []
        dailyScores = DailyScoringEngine.calculate(summary: summary, workouts: displayWorkouts, history: baselineHistory, stressScore: stress?.score)
        recovery = dailyScores.recovery
        progressaConnected = false
        progressaShared = false
        sharedUserId = nil
        offerAccountMerge = false
        stravaConnected = false
        stravaFTPWatts = nil
        vitaApps = nil
        healthConnectionLabel = "Not connected"
        healthSyncStates = [:]
        pendingHealthUploadIds = []
        lastHealthSyncAt = nil
        isLoading = false
        isSyncingProgressa = false
        isLoadingMoreWorkouts = false
        loadedWorkoutDays = 30
        arrivedWorkoutIds = []
        basicWorkoutIds = []
        healthChangedInBackground = false
    }

    func authorizeHealth() async {
        isLoading = true
        do {
            try await health.requestAuthorization()
            healthConnectionLabel = "Permission reviewed"
            stage = .dashboard
            isLoading = false
            await refreshAll(showErrors: true)
        } catch {
            isLoading = false
            message = error.localizedDescription
            stage = .dashboard
        }
    }

    func refreshHealth(showErrors: Bool = true) async {
        await refreshAll(showErrors: showErrors)
    }

    func refreshAll(showErrors: Bool = true) async {
        // A refresh that is already running has read Health before this request: show what
        // arrived since, and let the running refresh do another pass for it.
        guard !isLoading else { await showNewWorkouts(); return }
        while await performRefresh(showErrors: showErrors) {}
    }

    /// One full refresh. True when a workout arrived too late for it, so another is needed.
    private func performRefresh(showErrors: Bool) async -> Bool {
        // Pull-to-refresh and every other full refresh also run the incremental Health
        // upload, so a workout the background observer missed still lands right away.
        HealthWorkoutSync.shared.syncSoon(trigger: .refresh)
        let generation = sessionGeneration
        isLoading = true
        defer { isLoading = false; hasRefreshedOnce = true }
        let arrivedBefore = arrivedWorkoutIds
        var loaded = false
        do {
            healthChangedInBackground = false
            let result = try await health.load(days: 30)
            guard generation == sessionGeneration, account != nil else { return false }
            loaded = true
            summary = result.0
            healthConnectionLabel = result.0.hasAnyHealthData ? "Data available" : "Permission reviewed"
            var fresh = ProgressaWorkoutLinker.preserveLinks(from: workouts, on: result.1)
            fresh = StravaEnrichmentService.preserveEnrichment(from: workouts, on: fresh)
            // Arrived while Health was being read: not in this result, but already on screen.
            let late = WorkoutArrivals.late(arrivedWorkoutIds.subtracting(arrivedBefore), shown: workouts, fresh: fresh)
            arrivedWorkoutIds = Set(late.map(\.id))
            basicWorkoutIds.formIntersection(arrivedWorkoutIds)
            workouts = merge(fresh, with: late)
            dailyScores = DailyScoringEngine.calculate(summary: summary, workouts: displayWorkouts, history: baselineHistory, stressScore: stress?.score)
            recovery = dailyScores.recovery
        } catch where showErrors && !Self.isCancellation(error) {
            message = error.localizedDescription
        } catch {}
        await loadTrendsHistory()
        if progressaConnected { await loadProgressa(showErrors: showErrors) }
        await refreshTrainingWorkouts(showErrors: false)
        if let account { cache.save(accountId: account.accountId, summary: summary, workouts: cachedWorkouts, workoutMerges: mergeState) }
        await syncHomeserver()
        startObservingWorkoutsIfNeeded()
        await refreshHealthSyncStatus()
        triggerStravaEnrichment(for: workouts)
        triggerStravaBackfillIfNeeded()
        await handOverPlans()
        return loaded && generation == sessionGeneration && !arrivedWorkoutIds.isEmpty
    }

    /// Puts workouts that are in Apple Health but not on screen yet in the log right away,
    /// from one light query, and then adds heart rate, route and splits for just those.
    /// A full refresh reads every workout of the last 30 days first, which takes far longer.
    /// True when something new was found.
    @discardableResult
    func showNewWorkouts() async -> Bool {
        guard account != nil, stage == .dashboard else { return false }
        let generation = sessionGeneration
        let since = Calendar.current.date(byAdding: .day, value: -30, to: .now) ?? .distantPast
        let inHealth = await health.workoutSummaries(since: since)
        guard generation == sessionGeneration, account != nil else { return false }
        let new = WorkoutArrivals.missing(from: workouts, in: inHealth)
        guard !new.isEmpty else { return false }
        let newIds = Set(new.map(\.id))
        arrivedWorkoutIds.formUnion(newIds)
        basicWorkoutIds.formUnion(newIds)
        workouts = (workouts + new).sorted { $0.startTime > $1.startTime }
        dailyScores = DailyScoringEngine.calculate(summary: summary, workouts: displayWorkouts, history: baselineHistory, stressScore: stress?.score)
        recovery = dailyScores.recovery
        // Many at once is a first load or a long gap: the full refresh reads those.
        guard new.count <= WorkoutArrivals.detailLimit,
              let found = try? await health.workouts(withIds: Array(newIds)) else { return true }
        let detailed = await health.detailedWorkouts(found)
        guard generation == sessionGeneration, let account else { return true }
        // Only rows still in their basic form: a full refresh may have replaced them meanwhile.
        let rows = Dictionary(uniqueKeysWithValues: detailed.filter { basicWorkoutIds.contains($0.id) }.map { ($0.id, $0) })
        workouts = workouts.map { rows[$0.id] ?? $0 }
        basicWorkoutIds.subtract(rows.keys)
        cache.save(accountId: account.accountId, summary: summary, workouts: cachedWorkouts, workoutMerges: mergeState)
        return true
    }

    /// The app is back in front. Workouts that came in meanwhile were already read (and
    /// uploaded) by HealthWorkoutSync in the background, so its next pass reports no change.
    func catchUpWithHealth() async {
        let foundNew = await showNewWorkouts()
        // Before the first refresh of this launch, that refresh is still on its way.
        guard hasRefreshedOnce, foundNew || healthChangedInBackground else { return }
        await refreshAll(showErrors: false)
    }

    /// Reloads the log's per-workout sync status and "last sync" time.
    func refreshHealthSyncStatus() async {
        pendingHealthUploadIds = HealthWorkoutSync.shared.pendingWorkoutIds()
        let localUpload = HealthWorkoutSync.shared.lastUploadAt
        guard let account else { lastHealthSyncAt = localUpload; return }
        let generation = sessionGeneration
        let response = try? await api.healthSyncStatus(account: account)
        guard generation == sessionGeneration else { return }
        if let response {
            healthSyncStates = Dictionary(response.workouts.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        }
        lastHealthSyncAt = [response?.lastHealthSyncDate, localUpload].compactMap { $0 }.max()
    }

    func loadMoreWorkouts() async {
        guard !isLoadingMoreWorkouts, account != nil else { return }
        let generation = sessionGeneration
        isLoadingMoreWorkouts = true
        defer { isLoadingMoreWorkouts = false }
        let nextDays = loadedWorkoutDays + 30
        do {
            let fresh = try await health.load(days: nextDays).1
            guard generation == sessionGeneration, account != nil else { return }
            var merged = ProgressaWorkoutLinker.preserveLinks(from: workouts, on: fresh)
            merged = StravaEnrichmentService.preserveEnrichment(from: workouts, on: merged)
            workouts = merged
            loadedWorkoutDays = nextDays
            if progressaConnected { await loadProgressa(showErrors: false, days: nextDays) }
            if let account { cache.save(accountId: account.accountId, summary: summary, workouts: cachedWorkouts, workoutMerges: mergeState) }
            triggerStravaEnrichment(for: workouts)
        } catch where !Self.isCancellation(error) { message = error.localizedDescription }
        catch {}
    }

    func forceSyncAllWorkouts() async {
        guard !isLoading, account != nil else { return }
        let generation = sessionGeneration
        isLoading = true
        defer { isLoading = false }
        do {
            try await health.requestAuthorization()
            let result = try await health.load(days: nil)
            guard generation == sessionGeneration, account != nil else { return }
            summary = result.0
            var fresh = ProgressaWorkoutLinker.preserveLinks(from: workouts, on: result.1)
            fresh = StravaEnrichmentService.preserveEnrichment(from: workouts, on: fresh)
            workouts = fresh
            if progressaConnected { await loadProgressa(showErrors: true, days: nil) }
            dailyScores = DailyScoringEngine.calculate(summary: summary, workouts: displayWorkouts, history: baselineHistory, stressScore: stress?.score)
            recovery = dailyScores.recovery
            if let account { cache.save(accountId: account.accountId, summary: summary, workouts: cachedWorkouts, workoutMerges: mergeState) }
            if await syncHomeserver(fullHistory: true) { message = "All workouts and your daily history are synced." }
            triggerStravaEnrichment(for: workouts)
        } catch where !Self.isCancellation(error) { message = error.localizedDescription }
        catch {}
    }

    /// HealthWorkoutSync owns the (background-capable) workout observer and uploads changes
    /// itself; the model only follows along: a Health change refreshes the visible log
    /// while the app is in front, and queue changes refresh the per-workout status.
    private func startObservingWorkoutsIfNeeded() {
        guard healthSyncObservers.isEmpty else { return }
        let center = NotificationCenter.default
        healthSyncObservers = [
            center.addObserver(forName: .healthWorkoutsObserved, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in
                    guard UIApplication.shared.applicationState == .active else { return }
                    await self?.showNewWorkouts()
                }
            },
            center.addObserver(forName: .healthWorkoutsDidChange, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in
                    guard let self, self.stage == .dashboard else { return }
                    self.healthChangedInBackground = true
                    guard UIApplication.shared.applicationState == .active else { return }
                    await self.catchUpWithHealth()
                }
            },
            center.addObserver(forName: .healthWorkoutUploadsDidChange, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in await self?.refreshHealthSyncStatus() }
            },
        ]
    }

    private func stravaBackfillCompletedKey(for accountId: String) -> String { "strava.enrichmentBackfillCompleted.\(accountId)" }

    /// Runs once per account: a full-history HealthKit fetch so Strava rides recorded
    /// before this feature shipped still get enriched, not just newly observed ones.
    private func triggerStravaBackfillIfNeeded() {
        guard let account else { return }
        let key = stravaBackfillCompletedKey(for: account.accountId)
        guard !UserDefaults.standard.bool(forKey: key) else { return }
        let generation = sessionGeneration
        Task { [weak self] in
            guard let self, let allWorkouts = try? await self.health.load(days: nil).1 else { return }
            await self.performStravaEnrichment(for: allWorkouts, generation: generation)
            UserDefaults.standard.set(true, forKey: key)
        }
    }

    /// Fire-and-forget: matches/fetches in the background and merges only the workouts
    /// still present in `workouts` once it's done, never blocking whatever called this.
    private func triggerStravaEnrichment(for candidates: [Workout]) {
        guard account != nil else { return }
        let generation = sessionGeneration
        Task { [weak self] in await self?.performStravaEnrichment(for: candidates, generation: generation) }
    }

    /// Retries Strava enrichment that is still missing — for one workout (its detail screen)
    /// or for the whole list (app back in front). A request that failed earlier, e.g. while
    /// the app was suspended, otherwise waited for the next full refresh.
    func retryMissingStravaEnrichment(for workout: Workout? = nil) async {
        let candidates = (workout.map { [$0] } ?? workouts).filter(StravaEnrichmentService.needsEnrichment)
        guard !candidates.isEmpty else { return }
        await performStravaEnrichment(for: candidates, generation: sessionGeneration)
    }

    private func performStravaEnrichment(for candidates: [Workout], generation: Int) async {
        guard let account, generation == sessionGeneration else { return }
        let enriched = await stravaEnrichmentService.enrich(candidates, api: api, account: account)
        guard !enriched.isEmpty, generation == sessionGeneration else { return }
        var byId = Dictionary(uniqueKeysWithValues: enriched.map { ($0.id, $0) })
        workouts = workouts.map { byId.removeValue(forKey: $0.id) ?? $0 }
        cache.save(accountId: account.accountId, summary: summary, workouts: cachedWorkouts, workoutMerges: mergeState)
    }

    func saveHealthProfile(
        birthdate: Date?, biologicalSex: Int, bodyMassKg: Double?,
        heightCm: Double?, bodyFatPercent: Double?
    ) async {
        // Typed measurements go to Apple Health as samples of now, before the summary changes.
        let typed = HealthKitService.typedMeasurements(
            bodyMassKg: bodyMassKg, heightCm: heightCm, bodyFatPercent: bodyFatPercent, current: summary
        )
        let savedToHealth = await health.saveTypedMeasurements(typed)
        if let birthdate {
            let parts = Calendar.current.dateComponents([.year, .month, .day], from: birthdate)
            summary.birthYear = parts.year ?? 0
            summary.birthMonth = parts.month ?? 0
            summary.birthDay = parts.day ?? 0
        } else {
            summary.birthYear = 0; summary.birthMonth = 0; summary.birthDay = 0
        }
        summary.biologicalSex = biologicalSex
        summary.bodyMassKg = bodyMassKg ?? 0
        summary.heightCm = heightCm ?? 0
        summary.bodyFatPercent = bodyFatPercent ?? 0
        dailyScores = DailyScoringEngine.calculate(summary: summary, workouts: displayWorkouts, history: baselineHistory, stressScore: stress?.score)
        recovery = dailyScores.recovery
        if let account { cache.save(accountId: account.accountId, summary: summary, workouts: cachedWorkouts, workoutMerges: mergeState) }
        await syncHomeserver()
        message = savedToHealth
            ? "Health profile saved."
            : "Saved here, but Apple Health did not accept the measurements. Allow Quantivita to write them in the Health app."
    }

    func loadWeightHistory() async {
        weightHistory = await health.weightHistory(since: .distantPast)
    }

    /// Loads the history behind Trends and personal baselines, then rescores today with it.
    /// 420 days covers a 90-day view, the 90 days before it and a 60-day baseline window.
    func loadTrendsHistory() async {
        let since = Calendar.current.date(byAdding: .day, value: -420, to: .now) ?? .distantPast
        async let hrv = health.hrvHistory(since: since)
        async let rhr = health.restingHeartHistory(since: since)
        async let respiratory = health.respiratoryRateHistory(since: since)
        async let oxygen = health.oxygenSaturationHistory(since: since)
        async let wrist = health.wristTemperatureHistory(since: since)
        // The main sleep of each night (SleepMath), the same rule as the sleep screen and
        // the day rows sent to the server.
        async let sleep = health.sleepNightDetails(since: since)
        let (hrvSamples, rhrSamples, respiratorySamples, oxygenSamples, wristSamples, sleepNights) = await (hrv, rhr, respiratory, oxygen, wrist, sleep)
        hrvHistory = hrvSamples
        restingHeartHistory = rhrSamples
        baselineHistory = BaselineHistory(
            hrv: hrvSamples.dailyAveraged(),
            restingHeartRate: rhrSamples.dailyAveraged(),
            respiratoryRate: respiratorySamples.dailyAveraged(),
            oxygenSaturation: oxygenSamples.dailyAveraged(),
            wristTemperature: wristSamples.dailyAveraged(),
            sleepMinutes: sleepNights.map { BiomarkerSample(date: $0.date, value: $0.asleepMinutes) },
            sleepDetail: sleepNights.map(\.dayDetail)
        )
        await refreshStress()
        dailyScores = DailyScoringEngine.calculate(summary: summary, workouts: displayWorkouts, history: baselineHistory, stressScore: stress?.score)
        recovery = dailyScores.recovery
    }

    /// Daily values for the shared metric detail screen: nightly vitals from the baseline
    /// history, daily totals straight from HealthKit.
    func metricHistory(_ metric: HealthMetric, days: Int) async -> [BiomarkerSample] {
        let since = Calendar.current.date(byAdding: .day, value: -(days - 1), to: .now) ?? .distantPast
        switch metric {
        case .respiratoryRate: return baselineHistory.respiratoryRate
        case .wristTemperature: return baselineHistory.wristTemperature
        case .oxygenSaturation: return baselineHistory.oxygenSaturation
        case .steps: return await health.dailyTotals(.stepCount, unit: .count(), since: since)
        case .activeEnergy: return await health.dailyTotals(.activeEnergyBurned, unit: .kilocalorie(), since: since)
        case .restingEnergy: return await health.dailyTotals(.basalEnergyBurned, unit: .kilocalorie(), since: since)
        case .totalEnergy:
            async let active = health.dailyTotals(.activeEnergyBurned, unit: .kilocalorie(), since: since)
            async let resting = health.dailyTotals(.basalEnergyBurned, unit: .kilocalorie(), since: since)
            return HealthMetric.summedByDay(await active, await resting)
        case .exerciseMinutes: return await health.dailyTotals(.appleExerciseTime, unit: .minute(), since: since)
        case .distance: return await health.dailyTotals(.distanceWalkingRunning, unit: .meterUnit(with: .kilo), since: since)
        case .flightsClimbed: return await health.dailyTotals(.flightsClimbed, unit: .count(), since: since)
        case .dietaryEnergy: return await health.dailyTotals(.dietaryEnergyConsumed, unit: .kilocalorie(), since: since)
        case .water: return await health.dailyTotals(.dietaryWater, unit: .literUnit(with: .milli), since: since)
        }
    }

    /// Today's extra activity totals for Today's activity grid (not part of HealthSummary,
    /// so cached summaries keep decoding).
    func todayActivity() async -> TodayActivity {
        async let exercise = health.todayTotal(.appleExerciseTime, unit: .minute())
        async let distance = health.todayTotal(.distanceWalkingRunning, unit: .meterUnit(with: .kilo))
        async let flights = health.todayTotal(.flightsClimbed, unit: .count())
        return await TodayActivity(exerciseMinutes: exercise, distanceKm: distance, flightsClimbed: flights)
    }

    /// Nights with stages and bed/wake times for the sleep screen.
    func sleepNights(days: Int) async -> [SleepNight] {
        let since = Calendar.current.date(byAdding: .day, value: -(days + 1), to: .now) ?? .distantPast
        return await health.sleepNightDetails(since: since)
    }

    /// Recovery and strain per day for Recovery's chart, recomputed from history.
    /// Recomputes today's stress from heart rate and HRV (HeartMetricsService.todayStress).
    func refreshStress() async {
        let restingBaseline = BaselineEngine.baseline(baselineHistory.restingHeartRate, before: .now)?.median
        stress = await HeartMetricsService.shared.todayStress(
            workouts: displayWorkouts, hrvReadings: hrvHistory,
            restingHeartRate: restingBaseline ?? (summary.restingHeartBpm > 0 ? summary.restingHeartBpm : nil)
        )
    }

    /// Rescores today with the current summary, history and stress.
    func rescoreToday() {
        dailyScores = DailyScoringEngine.calculate(summary: summary, workouts: displayWorkouts, history: baselineHistory, stressScore: stress?.score)
        recovery = dailyScores.recovery
    }

    func scoreHistory(days: Int) -> [DailyScorePoint] {
        ScoreHistory.build(days: days, history: baselineHistory, workouts: displayWorkouts)
    }

    func connectProgressa() async {
        guard let account else { return }
        isLoading = true
        defer { isLoading = false }
        do {
            let code = try await progressaAuth.authorize()
            try await api.exchangeProgressaCode(code, account: account)
            progressaConnected = true
            await syncProgressa()
        } catch { message = error.localizedDescription }
    }

    func disconnectProgressa() async {
        guard let account, !progressaShared else { return }
        do {
            try await api.disconnectProgressa(account: account)
            progressaConnected = false
            workouts = ProgressaWorkoutLinker.attach([], to: workouts)
            cache.save(accountId: account.accountId, summary: summary, workouts: cachedWorkouts, workoutMerges: mergeState)
        } catch { message = error.localizedDescription }
    }

    /// Keeps what was shown when the server cannot be reached.
    func loadBodyMeasurements() async {
        guard let account, let loaded = try? await api.bodyMeasurements(account: account) else { return }
        if loaded != bodyMeasurements { bodyMeasurements = loaded }
    }

    /// Keeps what was shown when the server cannot be reached.
    func loadVitaApps() async {
        guard let account else { return }
        let generation = sessionGeneration
        guard let loaded = try? await api.vitaApps(account: account, revision: vitaApps?.revision),
              generation == sessionGeneration else { return }
        vitaApps = loaded
    }

    /// The days with a food log, oldest first; today included as soon as something is logged.
    var foodDays: [VitaAppsData.FoodRow] { vitaApps?.foodDays(today: DailyHealthRows.dayKey(.now), summary: summary) ?? [] }
    var foodToday: VitaAppsData.FoodRow? { foodDays.last { $0.date == DailyHealthRows.dayKey(.now) } }

    func syncProgressa() async {
        await loadProgressa(showErrors: true)
    }

    private func loadProgressa(showErrors: Bool, days: Int? = 30) async {
        guard let account, !isSyncingProgressa else { return }
        isSyncingProgressa = true
        defer { isSyncingProgressa = false }
        do {
            let incoming = try await api.fetchProgressaWorkouts(
                account: account,
                from: days.flatMap { Calendar.current.date(byAdding: .day, value: -$0, to: .now) },
                to: .now
            )
            workouts = ProgressaWorkoutLinker.attach(incoming, to: workouts)
            cache.save(accountId: account.accountId, summary: summary, workouts: cachedWorkouts, workoutMerges: mergeState)
        } catch let error as APIError where error.statusCode == 401 {
            progressaConnected = false
            message = "Your Progressa connection expired and could not be refreshed. Connect Progressa again; cached linked workout details remain available."
        } catch where showErrors && !Self.isCancellation(error) {
            message = "Progressa sync failed. Cached workouts remain available. \(error.localizedDescription)"
        } catch {}
        if !isLoading {
            await syncHomeserver()
        }
    }

    // MARK: - Strength workouts from Progressa

    /// Reads the strength workouts straight from the shared `workouts` table (the homeserver's
    /// /training/* routes), which works whether or not the older Progressa connection
    /// (`syncProgressa()`) is set up.
    func refreshTrainingWorkouts(showErrors: Bool = true) async {
        guard let account else { return }
        let generation = sessionGeneration
        do {
            let incoming = try await api.fetchTrainingWorkouts(account: account)
            guard generation == sessionGeneration else { return }
            trainingWorkouts = Self.uniqueTrainingWorkouts(incoming)
            workouts = ProgressaWorkoutLinker.attach(incoming, to: workouts)
            await storeInferredHealthLinks(incoming, account: account)
            cache.save(accountId: account.accountId, summary: summary, workouts: cachedWorkouts, workoutMerges: mergeState)
        } catch where showErrors && !Self.isCancellation(error) {
            message = "Could not refresh the workout list. \(error.localizedDescription)"
        } catch {}
        // Every full refresh passes here, so a finish that failed earlier is retried soon.
        await retryPendingTrainingWorkoutFinishes()
    }

    /// Workouts for the last `days` days for long views (training load, reports). Loaded
    /// workouts keep their full detail; older ones come from HealthKit's light summaries.
    /// Merged duplicates are hidden the same way as everywhere else.
    func workoutHistory(days: Int) async -> [Workout] {
        let since = Calendar.current.date(byAdding: .day, value: -days, to: .now) ?? .distantPast
        guard days > loadedWorkoutDays else { return displayWorkouts.filter { $0.startTime >= since } }
        let summaries = await health.workoutSummaries(since: since)
        let loadedIds = Set(workouts.map(\.id))
        let combined = workouts + summaries.filter { !loadedIds.contains($0.id) }
        return mergeState.applying(to: combined).filter { $0.startTime >= since }
    }

    /// Makes sure full workout detail (splits, samples, Strava data) covers `days` days, for
    /// Performance's pace and power bests. Same fetch as "Load more", in one step.
    func ensureWorkoutsLoaded(days: Int) async {
        guard days > loadedWorkoutDays, !isLoadingMoreWorkouts, account != nil else { return }
        let generation = sessionGeneration
        isLoadingMoreWorkouts = true
        defer { isLoadingMoreWorkouts = false }
        do {
            let fresh = try await health.load(days: days).1
            guard generation == sessionGeneration, account != nil else { return }
            var merged = ProgressaWorkoutLinker.preserveLinks(from: workouts, on: fresh)
            merged = StravaEnrichmentService.preserveEnrichment(from: workouts, on: merged)
            workouts = merged
            loadedWorkoutDays = days
            if let account { cache.save(accountId: account.accountId, summary: summary, workouts: cachedWorkouts, workoutMerges: mergeState) }
            triggerStravaEnrichment(for: workouts)
        } catch {}
    }

    /// A training log matched to a Health activity by its own times has no stored link yet:
    /// store it, so Progressa and the assistant see the same pairing. Best effort; the match
    /// is made again on the next refresh if this fails.
    private func storeInferredHealthLinks(_ training: [Workout], account: QuantivitaAccount) async {
        for log in training where log.healthActivityLink == nil && log.progressaDetails?.hasRealSets != false {
            guard let workoutId = log.externalWorkoutId,
                  let health = workouts.first(where: { !$0.isProgressa && $0.externalWorkoutId == workoutId }) else { continue }
            try? await api.linkTrainingWorkoutHealth(workoutId, health: health, account: account)
        }
    }

    private static let finishLogger = Logger(subsystem: "com.bryandijkh.quantivita", category: "training-finish")
    private static let pendingFinishesKey = "pendingTrainingWorkoutFinishes"

    /// Marks the shared workouts row ended — without this, the next Start hits the
    /// one-active-workout-per-user constraint regardless of how this one actually ended.
    /// Never fails silently (dec11 handoff problem 1: this used to be `catch {}`, which is
    /// exactly how "Finish" could say "Workout complete" while Progressa kept the workout
    /// open, with zero visibility into why): every attempt is logged (request workoutId,
    /// and either the read-back result or the failure), a response that doesn't actually
    /// carry end_time is treated as a failure even though the request didn't throw, and a
    /// failure queues the workoutId for retry (persisted, so it survives the app quitting)
    /// instead of just being dropped. Still doesn't block the user from leaving the Finish
    /// screen — the workout itself is already saved by this point — but it no longer hides
    /// that the row in Progressa is still open.
    func finishTrainingWorkout(_ workoutId: String) async {
        guard let account else { queuePendingTrainingWorkoutFinish(workoutId); return }
        Self.finishLogger.log("finish request: workoutId=\(workoutId, privacy: .public)")
        do {
            let result = try await api.finishTrainingWorkout(workoutId, account: account)
            guard result.endTime != nil else {
                Self.finishLogger.error("finish read-back missing end_time: workoutId=\(workoutId, privacy: .public), response=\(String(describing: result), privacy: .public)")
                queuePendingTrainingWorkoutFinish(workoutId)
                return
            }
            Self.finishLogger.log("finish confirmed: workoutId=\(workoutId, privacy: .public), end_time=\(result.endTime ?? "", privacy: .public)")
            unqueuePendingTrainingWorkoutFinish(workoutId)
        } catch {
            Self.finishLogger.error("finish request failed: workoutId=\(workoutId, privacy: .public), error=\(String(describing: error), privacy: .public)")
            queuePendingTrainingWorkoutFinish(workoutId)
        }
    }

    private func queuePendingTrainingWorkoutFinish(_ workoutId: String) {
        var pending = Set(UserDefaults.standard.stringArray(forKey: Self.pendingFinishesKey) ?? [])
        pending.insert(workoutId)
        UserDefaults.standard.set(Array(pending), forKey: Self.pendingFinishesKey)
    }

    private func unqueuePendingTrainingWorkoutFinish(_ workoutId: String) {
        var pending = Set(UserDefaults.standard.stringArray(forKey: Self.pendingFinishesKey) ?? [])
        guard pending.remove(workoutId) != nil else { return }
        UserDefaults.standard.set(Array(pending), forKey: Self.pendingFinishesKey)
    }

    /// Retries any workout whose Finish call previously failed or couldn't be confirmed,
    /// so a transient failure (network blip, a timeout, an expired token) resolves itself
    /// on the next natural opportunity instead of leaving Progressa's workout stuck open
    /// forever. Safe to call often: an already-finished workout's retry just re-confirms
    /// end_time and clears the queue entry.
    func retryPendingTrainingWorkoutFinishes() async {
        let pending = UserDefaults.standard.stringArray(forKey: Self.pendingFinishesKey) ?? []
        guard !pending.isEmpty, account != nil else { return }
        for workoutId in pending {
            await finishTrainingWorkout(workoutId)
        }
    }

    // MARK: - Hand-over of the removed Training section (see TrainingHandoff)

    /// Saves one set that was typed but not saved yet. Returns an error text, nil on success.
    func addTrainingSet(workoutId: String, exerciseId: String, exerciseBlockId: String, set: TrainingSetInput) async -> String? {
        guard let account else { return "Sign in to save this set." }
        do {
            try await api.addTrainingSet(workoutId: workoutId, exerciseId: exerciseId, exerciseBlockId: exerciseBlockId, set: set, account: account)
            return nil
        } catch { return "Could not save the set. \(error.localizedDescription)" }
    }

    /// Sends plan changes an older version left on this device. Silent when it fails: the file
    /// stays and the next refresh tries again.
    private func handOverPlans() async {
        guard let account else { return }
        let generation = sessionGeneration
        guard let outcome = try? await planHandoff.run(accountId: account.accountId, api: PlanHandoff.API(
            fetch: { try await self.api.trainingPlansJSON(account: account) },
            upload: { try await self.api.uploadTrainingPlansJSON($0, account: account) }
        )), generation == sessionGeneration, outcome.calendarDiffers else { return }
        message = "Training plans are now in Progressa. The calendar on this iPhone was not the same as the one in your account: check your planned sessions in Progressa."
    }

    // MARK: - Correcting a workout's name and times
    // Acts on the workout's existing server id. Exercises and sets are edited in Progressa.

    func fetchTrainingWorkoutDetail(_ workoutId: String) async -> TrainingWorkoutDetail? {
        guard let account else { return nil }
        do { return try await api.fetchTrainingWorkoutDetail(workoutId: workoutId, account: account) }
        catch {
            message = "Could not load this workout. \(error.localizedDescription)"
            return nil
        }
    }

    func updateTrainingWorkoutMeta(_ workoutId: String, title: String? = nil, startTime: Date? = nil, endTime: Date? = nil) async -> Bool {
        guard let account else { return false }
        do { _ = try await api.updateTrainingWorkout(workoutId, title: title, startTime: startTime, endTime: endTime, account: account); return true }
        catch {
            message = "Could not save the workout. \(error.localizedDescription)"
            return false
        }
    }

    func handle(url: URL) {
        // Links from before training moved to Progressa.
        if url.scheme == "quantivita", url.host == "plans" {
            message = "Training plans are now in Progressa. Open your plan there."
            return
        }
        if url.scheme == "quantivita", url.host == "workout" { return }
        if progressaAuth.handleCallback(url) { return }
        _ = stravaAuth.handle(url)
    }

    func connectStrava() async {
        guard let account else { return }
        stravaGeneration += 1
        let generation = (sessionGeneration, stravaGeneration)
        do {
            let state = stravaAuth.newState()
            let url = try await api.stravaAuthorizeURL(account: account, state: state)
            let authorization = try await stravaAuth.authorize(url: url, state: state)
            guard authorization.scopes.contains("activity:read_all") else {
                throw StravaAuthError.denied("permission to read activities was not granted")
            }
            guard generation == (sessionGeneration, stravaGeneration) else { return }
            try await api.exchangeStravaCode(authorization.code, scopes: authorization.scopes, account: account)
            let status = try await api.stravaStatus(account: account)
            guard generation == (sessionGeneration, stravaGeneration) else { return }
            stravaConnected = status.connected
            message = "Strava connected."
        } catch { message = error.localizedDescription }
    }

    func disconnectStrava() async {
        guard let account else { return }
        stravaGeneration += 1
        do { try await api.disconnectStrava(account: account); stravaConnected = false }
        catch { message = error.localizedDescription }
    }

    func mergedRouteCoordinates(ids: Set<String>) async -> [CLLocationCoordinate2D] {
#if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-uiTestingRoute"), ids.contains("cycling-a") {
            return [
                CLLocationCoordinate2D(latitude: 52.09, longitude: 5.11),
                CLLocationCoordinate2D(latitude: 52.095, longitude: 5.12),
                CLLocationCoordinate2D(latitude: 52.10, longitude: 5.115),
                CLLocationCoordinate2D(latitude: 52.09, longitude: 5.11),
            ]
        }
#endif
        return await health.routeCoordinates(for: workouts.filter { ids.contains($0.id) })
    }

    /// For RDOutdoorActivityDetailScreen/RDRouteThumbnail — nil when this workout has no
    /// route to show. Falls back to Strava's map polyline when HealthKit has none, which is
    /// always the case for a virtual/trainer ride (Zwift still generates GPS-shaped
    /// coordinates, just never recorded as an HKWorkoutRoute).
    func outdoorRoute(for workout: Workout) async -> [CLLocationCoordinate2D]? {
        await health.route(for: workout) ?? workout.stravaEnrichment?.detail?.routeCoordinates
    }

    func exportMergedWorkout(ids: Set<String>) async -> Bool {
        let selected = workouts.filter { ids.contains($0.id) }
        guard selected.count >= 2 else { return false }
        do {
            try await health.exportMergedWorkout(selected)
            message = "Merged workout exported to Apple Health."
            return true
        } catch {
            message = "Merge Lab export failed: \(error.localizedDescription)"
            return false
        }
    }

    private func refreshProgressaStatus() async {
        guard let account else { return }
        let status = try? await api.progressaStatus(account: account)
        progressaConnected = status?.connected ?? false
        progressaShared = status?.shared ?? false
    }

    private func refreshStravaStatus() async {
        guard let account else { return }
        guard let status = try? await api.stravaStatus(account: account) else {
            stravaConnected = false
            return
        }
        stravaConnected = status.connected
        if stravaConnected {
            stravaFTPWatts = try? await api.stravaAthlete(account: account).ftp
        }
    }

    private func applyMergeState(_ state: WorkoutMergeState, account: QuantivitaAccount) {
        mergeState = state
        cache.save(accountId: account.accountId, summary: summary, workouts: cachedWorkouts, workoutMerges: state)
        dailyScores = DailyScoringEngine.calculate(summary: summary, workouts: displayWorkouts, history: baselineHistory, stressScore: stress?.score)
        recovery = dailyScores.recovery
    }

    func previewWorkoutMerge(ids: [String], strategy: String) async throws -> WorkoutMergePreview {
        guard let account else { throw APIError.invalidResponse }
        guard await syncHomeserver() else { throw APIError.server(503, "Sync your workouts before combining them.") }
        return try await api.previewMerge(account: account, ids: ids, strategy: strategy)
    }
    func confirmWorkoutMerge(ids: [String], strategy: String) async throws {
        guard let account else { throw APIError.invalidResponse }
        let generation = sessionGeneration
        let state = try await api.mergeWorkouts(account: account, ids: ids, strategy: strategy)
        guard generation == sessionGeneration else { return }
        applyMergeState(state, account: account)
    }
    func undoWorkoutMerge(id: String) async throws {
        guard let account else { throw APIError.invalidResponse }
        let generation = sessionGeneration
        let state = try await api.undoMerge(account: account, id: id)
        guard generation == sessionGeneration else { return }
        applyMergeState(state, account: account)
    }

    /// Reloads Apple Health when the summary on screen was read for another day (the app
    /// stayed in memory past midnight), so yesterday is never shown as today.
    func refreshIfDayChanged() async {
        // Not during launch: the cached summary has an old (or no) day then, and the first
        // refresh is already on its way.
        guard hasRefreshedOnce, !isLoading, account != nil, stage == .dashboard,
              summary.day != DailyHealthRows.dayKey(.now) else { return }
        await refreshAll(showErrors: false)
    }

    /// Day rows for the server, computed from Apple Health for the last 30 days (longer after
    /// a gap) or, with `fullHistory`, for everything. Empty when Apple Health could not be
    /// read: the server then keeps what it has.
    private func dayRowsForUpload(lastSync: Date?, fullHistory: Bool) async -> [[String: Any]] {
        let calendar = Calendar.current
        let now = Date()
        let today = calendar.startOfDay(for: now)
        let days = DailyHealthRows.windowDays(lastSync: lastSync, now: now, calendar: calendar)
        let from = fullHistory ? nil : calendar.date(byAdding: .day, value: -(days - 1), to: today)
        // The scores need the baseline window before the first uploaded day.
        let readFrom = from.flatMap { calendar.date(byAdding: .day, value: -(BaselineEngine.windowDays + 1), to: $0) } ?? .distantPast
        guard let input = try? await health.dayRowInput(since: readFrom, calendar: calendar) else { return [] }
        return await Task.detached(priority: .utility) {
            DailyHealthRows.rows(from: input, from: from, now: now, calendar: calendar)
        }.value
    }

    private static func dayRowsHistoryKey(_ accountId: String) -> String {
        "dayRowsHistorySent.v\(ScoreHistory.scoreVersion).\(accountId)"
    }

    /// One upload at a time: a second caller waits for the running one and then sends its
    /// own, so the full history never goes up twice at once and a later caller's fresh
    /// values (a typed weight) are not skipped.
    @discardableResult
    private func syncHomeserver(fullHistory: Bool = false) async -> Bool {
        await homeserverSyncGate.run { await self.performHomeserverSync(fullHistory: fullHistory) }
    }

    private func performHomeserverSync(fullHistory: Bool) async -> Bool {
        guard let account else { return false }
        let generation = sessionGeneration
        let syncedKey = "dayRowsSyncedAt.\(account.accountId)"
        // The whole history goes up once per account and score version, so the server's
        // older rows are replaced; "Reset cached data" sends it again.
        let historyKey = Self.dayRowsHistoryKey(account.accountId)
        let sendHistory = fullHistory || !UserDefaults.standard.bool(forKey: historyKey)
        let dayRows = await dayRowsForUpload(lastSync: UserDefaults.standard.object(forKey: syncedKey) as? Date, fullHistory: sendHistory)
        do {
            try await api.ingest(account: account, summary: summary, dayRows: dayRows, workouts: workouts.filter { !basicWorkoutIds.contains($0.id) })
            if !dayRows.isEmpty {
                UserDefaults.standard.set(Date(), forKey: syncedKey)
                if sendHistory { UserDefaults.standard.set(true, forKey: historyKey) }
            }
            let state = try await api.workoutMerges(account: account)
            guard generation == sessionGeneration else { return false }
            applyMergeState(state, account: account)
            return true
        } catch where !Self.isCancellation(error) {
            message = "Health data is saved locally; server sync is unavailable."
            return false
        } catch { return false }
    }

    /// A cancelled URLSession request (or a cancelled Swift task, e.g. when SwiftUI
    /// tears down a `.task`/`.refreshable`) is benign and must not surface as a failure.
    static func isCancellation(_ error: Error) -> Bool {
        if error is CancellationError { return true }
        let nsError = error as NSError
        return nsError.domain == NSURLErrorDomain && nsError.code == NSURLErrorCancelled
    }

    private func merge(_ first: [Workout], with second: [Workout]) -> [Workout] {
        var indexed = Dictionary(uniqueKeysWithValues: first.map { ($0.id, $0) })
        for workout in second { indexed[workout.id] = workout }
        return indexed.values.sorted { $0.startTime > $1.startTime }
    }

    /// Deel C watch Home (screen 28): Body Battery %, recovery %, "7h19"-style sleep label.
    private func pushWatchHomeSnapshot() {
        let minutes = Int(summary.sleepMinutes.rounded())
        let sleepLabel = "\(minutes / 60)h\(String(format: "%02d", minutes % 60))"
        WorkoutLinkMessenger.shared.updateSessionSnapshot { snapshot in
            snapshot.bodyBatteryPercent = dailyScores.bodyBattery.score
            snapshot.recoveryPercent = dailyScores.recovery.score
            snapshot.sleepLabel = sleepLabel
            snapshot.bodyBatteryTip = dailyScores.bodyBattery.title
        }
    }

    /// Today's scores and energy for the Home Screen widgets (VitalsWidgetState). An empty
    /// summary is not written: that is the app starting up, signing out or reading Apple Health
    /// while the phone is locked, not a day without data, and the widgets drop yesterday's
    /// values at midnight by themselves.
    private func pushWidgetState() {
        guard summary.hasAnyHealthData else { return }
        let state = VitalsWidgetState.make(
            updatedAt: .now, hasEnoughRecoveryData: dailyScores.recovery.confidence > 0.1,
            bodyBattery: dailyScores.bodyBattery.score, bodyBatteryTitle: dailyScores.bodyBattery.title,
            recovery: dailyScores.recovery.score, recoveryLabel: dailyScores.recovery.label,
            stress: stress.map { .init(score: $0.score, level: $0.level.rawValue, label: $0.level.label) },
            activeEnergyKcal: summary.activeEnergyKcal, restingEnergyKcal: summary.basalEnergyKcal
        )
        if let stored = VitalsWidgetState.load(), stored.isCurrent(at: state.updatedAt), stored.hasSameValues(as: state) { return }
        state.save()
        WidgetCenter.shared.reloadAllTimelines()
    }
}
