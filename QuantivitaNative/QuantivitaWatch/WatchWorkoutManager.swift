import CoreLocation
import Foundation
import HealthKit
import WidgetKit

/// Owns the live HKWorkoutSession/HKLiveWorkoutBuilder on the watch and is the single
/// source of truth for the HKWorkout that gets saved to Apple Health. The iPhone only
/// ever drives this through a *mirrored* HKWorkoutSession (see PhoneWorkoutMirroringService
/// in the iOS app) — pause/resume/end issued there arrive here via the session delegate
/// and are handled the same way a tap on the watch itself would be.
@MainActor
final class WatchWorkoutManager: NSObject, ObservableObject {
    @Published var heartRateBpm: Double?
    @Published var activeEnergyKcal: Double = 0
    @Published var elapsedSeconds: TimeInterval = 0
    @Published var runningState: HKWorkoutSessionState = .notStarted
    @Published var lastError: String?
    /// Set once a finish() actually saves an HKWorkout — WatchWorkoutView shows a brief
    /// summary of it (using the same heartRateBpm/activeEnergyKcal/elapsedSeconds this
    /// already tracks) instead of dropping straight back to a bare Start button with no
    /// indication the workout was saved. Cleared by dismissSummary(), which is also what
    /// resets the stats back to zero for the next workout.
    @Published var justFinished = false
    /// What the Active/Log set/Summary screens show — relayed from the iPhone (Deel C
    /// screens 28/30), see WatchSessionSnapshot. Updated live as WorkoutLinkMessenger's
    /// context changes.
    @Published var snapshot = WatchSessionSnapshot()
    /// Incremented by the Log Set screen on every "Save set" tap, regardless of which
    /// exercise — the snapshot's own setNumber only counts sets for the single current
    /// exercise, so this is the one accurate "how many sets this workout" the watch has.
    @Published var setsLoggedThisWorkout = 0
    /// True for a session the iPhone started while "Control from Apple Watch" is off: the
    /// watch only measures (heart rate, energy, distance, route) and shows a passive screen,
    /// every control stays on the iPhone. Cleared once that session is finished/discarded.
    @Published var isSilent = false

    private let store = HKHealthStore()
    private var session: HKWorkoutSession?
    private var builder: HKLiveWorkoutBuilder?
    private var externalId: String?
    private var startDate: Date?
    private var timer: Timer?
    private var locationType: HKWorkoutSessionLocationType = .indoor
    /// Outdoor sessions record their own GPS route on the watch, so the HKWorkout the watch
    /// saves carries heart rate, energy, distance *and* the map in one workout.
    private var routeBuilder: HKWorkoutRouteBuilder?
    private var locationManager: CLLocationManager?
    private var routePointCount = 0
    /// When the last GPS fix went to the iPhone: at most one every few seconds.
    private var positionSentAt = Date.distantPast

    var isActive: Bool { runningState == .running || runningState == .paused }
    /// The Quantivita workout id this session is recording against — needed by the Log Set
    /// screen to tag a logged set with the workout it belongs to.
    var currentWorkoutId: String? { externalId }

    override init() {
        super.init()
        WorkoutLinkMessenger.shared.onContextChanged = { [weak self] context in
            guard let decoded = WatchSessionSnapshot.decode(from: context) else { return }
            Task { @MainActor in
                self?.snapshot = decoded
                self?.syncWidgetState()
            }
        }
    }

    /// Deel C screen 34 (complication/Smart Stack widget): a WidgetKit extension runs as its
    /// own process and can't read `snapshot` directly, so this writes the fields it needs
    /// into the App Group-shared BodyBatterySharedState and asks WidgetKit to refresh —
    /// but only when the Body Battery fields actually changed, not on every snapshot push
    /// (most of which are the Active screen's set-count updates), per "niet vaker dan
    /// nodig" (no more often than needed).
    private func syncWidgetState() {
        guard let percent = snapshot.bodyBatteryPercent else { return }
        let next = BodyBatterySharedState(bodyBatteryPercent: percent, tip: snapshot.bodyBatteryTip ?? "", nextWorkoutLabel: nil)
        guard BodyBatterySharedState.load() != next else { return }
        next.save()
        WidgetCenter.shared.reloadAllTimelines()
    }

    /// Starts a brand-new session for `externalId` (the Quantivita workout id) — called
    /// either from a watch-local "Start" action or right after `startWatchApp` wakes this
    /// app from the iPhone.
    func start(
        activityType: HKWorkoutActivityType, externalId: String,
        locationType: HKWorkoutSessionLocationType = .indoor, silent: Bool = false
    ) {
        let configuration = HKWorkoutConfiguration()
        configuration.activityType = activityType
        configuration.locationType = locationType == .outdoor ? .outdoor : .indoor
        do {
            let session = try HKWorkoutSession(healthStore: store, configuration: configuration)
            let builder = session.associatedWorkoutBuilder()
            builder.dataSource = HKLiveWorkoutDataSource(healthStore: store, workoutConfiguration: configuration)
            session.delegate = self
            builder.delegate = self
            self.session = session
            self.builder = builder
            self.externalId = externalId
            self.setsLoggedThisWorkout = 0
            self.isSilent = silent
            self.locationType = configuration.locationType
            self.justFinished = false
            // Clears out whatever exercise/set text a *previous* workout's snapshot left
            // behind — a watch-started session (no linked iPhone ActiveWorkoutSession, see
            // start screen) never gets a fresh push of its own to overwrite it otherwise.
            self.snapshot.exerciseId = nil; self.snapshot.exerciseName = nil
            self.snapshot.setNumber = nil; self.snapshot.setTotal = nil; self.snapshot.lastSetLabel = nil
            let now = Date()
            self.startDate = now
            session.startActivity(with: now)
            Task {
                try? await builder.beginCollection(at: now)
                try? await session.startMirroringToCompanionDevice()
            }
            startTimer()
            if configuration.locationType == .outdoor { startRoute() }
        } catch {
            lastError = error.localizedDescription
        }
    }

    private func startRoute() {
        routeBuilder = HKWorkoutRouteBuilder(healthStore: store, device: nil)
        routePointCount = 0
        let manager = CLLocationManager()
        manager.delegate = self
        manager.activityType = .fitness
        manager.desiredAccuracy = kCLLocationAccuracyBest
        manager.distanceFilter = 5
        locationManager = manager
        if manager.authorizationStatus == .notDetermined { manager.requestWhenInUseAuthorization() }
        manager.startUpdatingLocation()
    }

    /// Passes the latest fix to the iPhone for the live map on the Mac. Losing one does not matter.
    private func sendPosition(_ location: CLLocation) {
        guard Date().timeIntervalSince(positionSentAt) >= 4, let session,
              let data = WatchLivePosition(latitude: location.coordinate.latitude, longitude: location.coordinate.longitude).encoded else { return }
        positionSentAt = Date()
        session.sendToRemoteWorkoutSession(data: data) { _, _ in }
    }

    private func stopRoute() {
        locationManager?.stopUpdatingLocation()
        locationManager = nil
    }

    /// Re-attaches to a session HealthKit kept running after the app was killed/relaunched.
    func recoverIfNeeded() {
        guard session == nil else { return }
        store.recoverActiveWorkoutSession { [weak self] recovered, error in
            guard let self, let recovered else { return }
            Task { @MainActor in
                let builder = recovered.associatedWorkoutBuilder()
                recovered.delegate = self
                builder.delegate = self
                self.session = recovered
                self.builder = builder
                self.runningState = recovered.state
                self.startTimer()
            }
        }
    }

    func pause() { session?.pause() }
    func resume() { session?.resume() }

    /// Standard Quantivita metadata for the HKWorkout being finished — brand/source so
    /// Fitness shows "Quantivita", plus the externalId so the iPhone side (and a future
    /// launch of this same session) can recognize this workout unambiguously. Also merges
    /// in the Deel B §6 custom metadata (name/exercises/sets/volume) if the iPhone managed
    /// to relay it before this was called — see PhoneWorkoutMirroringService.finish().
    func defaultMetadata() -> [String: Any] {
        var metadata: [String: Any] = [
            HKMetadataKeyIndoorWorkout: locationType != .outdoor,
            HKMetadataKeyWorkoutBrandName: "Quantivita",
        ]
        if let externalId {
            metadata[HKMetadataKeyExternalUUID] = externalId
        }
        // Only merged in when it's tagged for *this* workout — otherwise a workout ended
        // straight from the watch, with no iPhone Finish screen involved, could pick up a
        // stale summary left over from a previous one (see finish(extraMetadata:) above).
        let context = WorkoutLinkMessenger.shared.lastKnownContext
        if let summary = context["summaryMetadata"] as? [String: Any],
           context["summaryExternalId"] as? String == externalId {
            metadata.merge(summary) { _, new in new }
        }
        return metadata
    }

    /// Ends collection, stamps Quantivita's metadata and saves the HKWorkout. `metadata`
    /// should at minimum carry HKMetadataKeyWorkoutBrandName / HKMetadataKeyExternalUUID —
    /// see PhoneWorkoutMirroringService.quantivitaMetadata(for:).
    func finish(metadata: [String: Any]) async {
        guard let session, let builder else { return }
        let wasSilent = isSilent
        let routeBuilder = self.routeBuilder
        self.routeBuilder = nil
        stopRoute()
        // Cleared *before* any await: session.end() below can itself trigger the
        // HKWorkoutSessionDelegate callback (didChangeTo .ended), which also calls
        // finish(metadata:) — since this type is @MainActor, that re-entrant call only
        // runs once this function first suspends, so clearing state now (synchronously)
        // makes its guard fail instead of racing this call to double-call
        // endCollection/finishWorkout on the same builder.
        self.session = nil
        self.builder = nil
        let end = Date()
        // Per HKWorkoutSession.h: stopActivity only takes effect "if it is currently
        // running", and end() only ends a session "if it is currently running or
        // stopped" — neither lists .paused. Ending straight from a paused workout (Pause,
        // then End, without Resume first) left the session stuck in .paused, and end()
        // failed with "Unable to perform end for workout session", so the workout was
        // never actually saved. Resuming first (then giving HealthKit a moment to apply
        // it) makes the same stop+end sequence valid regardless of which state we're in.
        if session.state == .paused {
            session.resume()
            try? await Task.sleep(nanoseconds: 300_000_000)
        }
        session.stopActivity(with: end)
        session.end()
        do {
            // HealthKit can't update a saved HKWorkout in place, so a repeated finish for
            // the same externalId (e.g. after an app-kill-and-recover) deletes the earlier
            // one first — LiveWorkoutLink.resolution() is the matching decision logic,
            // tested on the iOS side where it's unit testable without a real HealthKit store.
            if let externalId, let previous = await existingOwnWorkout(externalId: externalId) {
                try? await store.delete(previous)
            }
            try await builder.endCollection(at: end)
            try await builder.addMetadata(metadata)
            let saved = try await builder.finishWorkout()
            var savedRoutePoints = 0
            if let saved, let routeBuilder {
                if routePointCount > 0, (try? await routeBuilder.finishRoute(with: saved, metadata: nil)) != nil {
                    savedRoutePoints = routePointCount
                } else {
                    routeBuilder.discard()
                }
            }
            if let saved, let externalId {
                WorkoutLinkMessenger.shared.send([
                    "externalId": externalId,
                    "hkWorkoutUUID": saved.uuid.uuidString,
                ])
            }
            // Straight to the iPhone (which uploads it), without waiting for this HKWorkout
            // to sync to the phone's Health store.
            if let saved { sendFinishedWorkout(saved, routePointCount: savedRoutePoints) }
            // A silent session has no summary to tap away on the watch: the iPhone shows it.
            if saved != nil, !wasSilent { justFinished = true }
        } catch {
            lastError = error.localizedDescription
        }
        stopTimer()
        if wasSilent {
            dismissSummary()
            isSilent = false
        }
    }

    private func sendFinishedWorkout(_ workout: HKWorkout, routePointCount: Int) {
        let bpm = HKUnit.count().unitDivided(by: .minute())
        let heartRate = workout.statistics(for: HKQuantityType(.heartRate))
        let energy = workout.statistics(for: HKQuantityType(.activeEnergyBurned))?.sumQuantity()?.doubleValue(for: .kilocalorie())
        let event = WatchFinishedWorkoutEvent(
            hkWorkoutUUID: workout.uuid.uuidString,
            externalId: externalId,
            title: snapshot.workoutTitle,
            activityTypeRaw: workout.workoutActivityType.rawValue,
            start: workout.startDate, end: workout.endDate,
            durationSeconds: workout.duration,
            energyKcal: energy ?? activeEnergyKcal,
            distanceMeters: workout.totalDistance?.doubleValue(for: .meter()) ?? 0,
            averageHeartRate: heartRate?.averageQuantity()?.doubleValue(for: bpm),
            maxHeartRate: heartRate?.maximumQuantity()?.doubleValue(for: bpm),
            finishedAt: .now,
            routePointCount: routePointCount
        )
        WorkoutLinkMessenger.shared.sendUrgentEvent(event.asEventPayload)
    }

    /// Dismisses the just-finished summary and resets the stats it showed, so the next
    /// Start begins from a clean idle screen instead of carrying over the last workout's
    /// numbers.
    func dismissSummary() {
        justFinished = false
        heartRateBpm = nil
        activeEnergyKcal = 0
        elapsedSeconds = 0
        setsLoggedThisWorkout = 0
    }

    func discard() {
        // Cleared before session?.end(): that call can trigger the same didChangeTo
        // .ended delegate callback that drives the auto-finish in finish()'s own state
        // transition — nilling these first makes that callback's guard fail, so a
        // discard is never turned into a save. (This function has no await, so it runs
        // to completion before that callback's queued Task gets a turn either way, but
        // keep the order defensive in case that stops being true.)
        let endingSession = session
        let endingBuilder = builder
        session = nil
        builder = nil
        let end = Date()
        endingSession?.stopActivity(with: end)
        endingSession?.end()
        endingBuilder?.discardWorkout()
        routeBuilder?.discard()
        routeBuilder = nil
        stopRoute()
        stopTimer()
        if isSilent {
            dismissSummary()
            isSilent = false
        }
    }

    /// Mirrors HealthKitService.existingLiveWorkout on the iOS side — only ever matches a
    /// workout carrying Quantivita's own brand metadata, never another app's recording.
    private func existingOwnWorkout(externalId: String) async -> HKWorkout? {
        await withCheckedContinuation { continuation in
            let predicate = HKQuery.predicateForObjects(withMetadataKey: HKMetadataKeyExternalUUID, allowedValues: [externalId])
            let query = HKSampleQuery(sampleType: .workoutType(), predicate: predicate, limit: 1, sortDescriptors: nil) { _, samples, _ in
                guard let workout = samples?.first as? HKWorkout,
                      workout.metadata?[HKMetadataKeyWorkoutBrandName] as? String == "Quantivita" else {
                    continuation.resume(returning: nil)
                    return
                }
                continuation.resume(returning: workout)
            }
            store.execute(query)
        }
    }

    private func startTimer() {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, let start = self.startDate else { return }
                self.elapsedSeconds = Date().timeIntervalSince(start)
            }
        }
    }

    private func stopTimer() {
        timer?.invalidate()
        timer = nil
    }
}

extension WatchWorkoutManager: HKWorkoutSessionDelegate {
    nonisolated func workoutSession(
        _ workoutSession: HKWorkoutSession, didChangeTo toState: HKWorkoutSessionState,
        from fromState: HKWorkoutSessionState, date: Date
    ) {
        Task { @MainActor in
            self.runningState = toState
            // The iPhone's "Save"/"Discard" only call .end() on its *mirrored* session,
            // which ends this real session remotely — it never calls finish(metadata:)
            // itself (that's watch-only code). Without this, ending from the iPhone left
            // the workout "running" forever on the watch (and in Health), only the local
            // watch UI's own "End" button actually saved it. finish(metadata:) already
            // guards on session/builder being non-nil, so this is a no-op if the watch's
            // own End button already finished it moments earlier.
            if toState == .ended { await self.finish(metadata: self.defaultMetadata()) }
        }
    }

    nonisolated func workoutSession(_ workoutSession: HKWorkoutSession, didFailWithError error: Error) {
        Task { @MainActor in self.lastError = error.localizedDescription }
    }
}

extension WatchWorkoutManager: HKLiveWorkoutBuilderDelegate {
    nonisolated func workoutBuilderDidCollectEvent(_ workoutBuilder: HKLiveWorkoutBuilder) {}

    nonisolated func workoutBuilder(
        _ workoutBuilder: HKLiveWorkoutBuilder, didCollectDataOf collectedTypes: Set<HKSampleType>
    ) {
        Task { @MainActor in
            for type in collectedTypes {
                guard let quantityType = type as? HKQuantityType,
                      let statistics = workoutBuilder.statistics(for: quantityType) else { continue }
                switch quantityType.identifier {
                case HKQuantityTypeIdentifier.heartRate.rawValue:
                    let unit = HKUnit.count().unitDivided(by: .minute())
                    self.heartRateBpm = statistics.mostRecentQuantity()?.doubleValue(for: unit)
                case HKQuantityTypeIdentifier.activeEnergyBurned.rawValue:
                    self.activeEnergyKcal = statistics.sumQuantity()?.doubleValue(for: .kilocalorie()) ?? 0
                default:
                    break
                }
            }
        }
    }
}

extension WatchWorkoutManager: CLLocationManagerDelegate {
    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        // Same accuracy filter as the iPhone's ActiveOutdoorSession: a wild fix would bend the route.
        let usable = locations.filter { $0.horizontalAccuracy >= 0 && $0.horizontalAccuracy <= 50 }
        guard !usable.isEmpty else { return }
        Task { @MainActor in
            guard let routeBuilder = self.routeBuilder, self.runningState == .running else { return }
            if (try? await routeBuilder.insertRouteData(usable)) != nil {
                self.routePointCount += usable.count
            }
            if let last = usable.last { self.sendPosition(last) }
        }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = manager.authorizationStatus
        Task { @MainActor in
            if status == .authorizedWhenInUse || status == .authorizedAlways { self.locationManager?.startUpdatingLocation() }
        }
    }
}
