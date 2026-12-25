import CoreLocation
import Foundation
import HealthKit
import WatchConnectivity

/// Starts the watch recording a Quantivita workout and mirrors it back to the iPhone for
/// live display and control, or falls back to a local (non-live) iPhone-only HKWorkout
/// when no watch is reachable. This is the "live write" path (bullets 1-3 of the HealthKit
/// live-workouts architecture) — separate from HealthKitService's exportMergedWorkout(),
/// which stays as the retroactive merge fallback for workouts recorded before this existed.
///
/// Minimum iOS is 26.0 (raised from the Fase 0 assumption of 17.0): that's what
/// `HKWorkoutSession.associatedWorkoutBuilder()` / `HKLiveWorkoutBuilder` /
/// `HKLiveWorkoutDataSource` actually require on iOS, per the SDK headers — needed here to
/// read live heart rate/kcal from the mirrored session's builder, not just control it.
///
/// NOTE: the watch-launch + mirroring handshake can only be exercised on real paired
/// hardware — the Simulator has no heart rate and no watch mirroring transport.
@MainActor
final class PhoneWorkoutMirroringService: NSObject, ObservableObject {
    static let shared = PhoneWorkoutMirroringService()

    @Published var isRecordingOnWatch = false
    @Published var isRecordingOnPhone = false
    @Published var heartRateBpm: Double?
    /// Latest heart-rate reading (heartRateBpm is the session average, for the Finish screen).
    @Published var currentHeartRateBpm: Double?
    @Published var activeEnergyKcal: Double = 0
    // Read along from the mirrored session, for Quantivita for Mac (LiveWorkoutForwarder).
    // nil until the watch has measured it; power and cadence only where the watch records them.
    @Published private(set) var distanceMeters: Double?
    @Published private(set) var speedMetersPerSecond: Double?
    @Published private(set) var powerWatts: Double?
    @Published private(set) var cadence: Double?
    /// The watch's latest GPS fix, which it sends along while it records an outdoor workout.
    @Published private(set) var watchPosition: CLLocationCoordinate2D?
    /// What the watch is recording, and since when: set while a mirrored session is attached.
    @Published private(set) var mirroredActivity: HKWorkoutActivityType?
    @Published private(set) var mirroredStart: Date?
    @Published private(set) var isPaused = false
    @Published var lastError: String?
    @Published var noticeText: String?
    /// Set when the mirrored session reaches .ended without this device's own finish()
    /// having cleared mirroredSession first — i.e. the watch's own End button ended it,
    /// not a tap on this iPhone's Finish screen. A view observes this to auto-navigate to
    /// Finish, since otherwise ending from the watch left the iPhone's workout screen
    /// running forever with no idea the workout was actually over.
    @Published var endedRemotely = false

    private let store = HKHealthStore()
    private var mirroredSession: HKWorkoutSession?
    private var mirroredBuilder: HKLiveWorkoutBuilder?
    private var localBuilder: HKWorkoutBuilder?
    private var externalId: String?
    /// The id of the mirrored recording: the Quantivita workout id when this iPhone started it,
    /// otherwise one made up when the watch's own session attached.
    private(set) var mirroredId: String?
    /// True between asking the watch to start and its session attaching: that session is ours.
    private var awaitingMirror = false
    /// False for a session the watch started by itself (a run from its Start screen).
    private var ownsMirroredSession = false
    /// WatchFinishedWorkoutEvent per externalId, plus anyone awaiting one (outdoor Finish).
    private var finishedEvents: [String: WatchFinishedWorkoutEvent] = [:]
    private var finishedWaiters: [String: [CheckedContinuation<WatchFinishedWorkoutEvent?, Never>]] = [:]

    /// "Control from Apple Watch" (RDYouScreen). Off (default): the watch only measures and
    /// every control stays on the iPhone.
    nonisolated static var watchShowsControls: Bool { UserDefaults.standard.bool(forKey: "watchShowsControls") }

    private override init() {
        super.init()
        WorkoutLinkMessenger.shared.addEventHandler { [weak self] event in
            guard let finished = WatchFinishedWorkoutEvent.decode(from: event), let id = finished.externalId else { return }
            Task { @MainActor in self?.deliverFinished(finished, for: id) }
        }
        // HKHealthStore only calls one workoutSessionMirroringStartHandler per app, so this
        // single registration also dispatches Mindfulness's .mindAndBody mirrored sessions to
        // PhoneMindMirroringService — see its attachIfMindSession(_:).
        store.workoutSessionMirroringStartHandler = { [weak self] session in
            Task { @MainActor in
                if PhoneMindMirroringService.attachIfMindSession(session) { return }
                self?.attachMirrored(session)
            }
        }
    }

    var isActive: Bool { isRecordingOnWatch || isRecordingOnPhone }

    /// Called from ActiveWorkoutSession.start(): tries the watch first, falls back to a
    /// local iPhone-only HKWorkout (no heart rate, but still a real Health/Fitness workout)
    /// when no watch is reachable. Records nothing when "Record with Apple Watch" is off. Never blocks the Quantivita workout itself on failure.
    /// `localFallback` false (outdoor recordings): no iPhone-only HKWorkout when the watch is
    /// unreachable, because ActiveOutdoorSession saves its own GPS workout in that case.
    func start(
        workoutId: String, activityType: HKWorkoutActivityType = .traditionalStrengthTraining,
        locationType: HKWorkoutSessionLocationType = .indoor, localFallback: Bool = true
    ) async {
        externalId = workoutId
        heartRateBpm = nil
        currentHeartRateBpm = nil
        activeEnergyKcal = 0
        WorkoutLinkMessenger.shared.send(["externalId": workoutId, "watchControls": Self.watchShowsControls])

        guard HKHealthStore.isHealthDataAvailable() else { return }
        // "Record with Apple Watch" toggle in the You tab (RDYouScreen) — same UserDefaults
        // key as its @AppStorage, default on.
        let watchRecordingEnabled = UserDefaults.standard.object(forKey: "recordWithAppleWatch") as? Bool ?? true
        // Off means the user records the workout themselves (e.g. the Workout app on their
        // watch) and links it afterwards from the training log — so no iPhone fallback
        // either, which would otherwise put a second, duplicate workout in Health.
        guard watchRecordingEnabled else { return }
        let watchReachable = WCSession.isSupported() && WCSession.default.isPaired && WCSession.default.isWatchAppInstalled
        if watchReachable {
            // Asks only for write types not decided yet (e.g. running power and cycling
            // cadence, added for watch-recorded runs/rides); a no-op once answered.
            try? await HealthKitService().requestAuthorization()
            let configuration = HKWorkoutConfiguration()
            configuration.activityType = activityType
            configuration.locationType = locationType
            do {
                try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                    store.startWatchApp(with: configuration) { success, error in
                        if success { continuation.resume() }
                        else { continuation.resume(throwing: error ?? HealthKitError.unavailable) }
                    }
                }
                isRecordingOnWatch = true
                awaitingMirror = true
                noticeText = "Recording on Apple Watch"
                return
            } catch {
                lastError = error.localizedDescription
            }
        }
        guard localFallback else { return }
        await startLocalFallback()
    }

    /// Waits for the watch to report the HKWorkout it saved for `externalId` (after a
    /// finish() relayed the end), or nil after `timeout`.
    func awaitFinishedWorkout(externalId: String, timeout: TimeInterval = 20) async -> WatchFinishedWorkoutEvent? {
        if let known = finishedEvents[externalId] { return known }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
            self.resumeWaiters(for: externalId, with: nil)
        }
        return await withCheckedContinuation { continuation in
            finishedWaiters[externalId, default: []].append(continuation)
        }
    }

    private func deliverFinished(_ event: WatchFinishedWorkoutEvent, for externalId: String) {
        finishedEvents[externalId] = event
        resumeWaiters(for: externalId, with: event)
    }

    private func resumeWaiters(for externalId: String, with event: WatchFinishedWorkoutEvent?) {
        let waiters = finishedWaiters.removeValue(forKey: externalId) ?? []
        for waiter in waiters { waiter.resume(returning: event) }
    }

    func pause() { mirroredSession?.pause() }
    func resume() { mirroredSession?.resume() }

    /// Ends whichever side is active. For the mirrored (watch) case this just relays the
    /// end command — the watch's own WatchWorkoutManager performs the actual
    /// endCollection/addMetadata/finishWorkout and saves the HKWorkout; this device's
    /// mirrored builder is only ever used to read along, never to save. For the local
    /// iPhone fallback, this device does that work itself (non-live HKWorkoutBuilder, same
    /// pattern HealthKitService.exportMergedWorkout already uses).
    ///
    /// `extraMetadata` is the Deel B §6 custom metadata (name/exercises/sets/volume, see
    /// LiveWorkoutLink.sessionMetadata) built from ActiveWorkoutSession at Finish time. For
    /// the mirrored case the iPhone has no builder of its own to stamp it onto, so it's
    /// relayed to the watch over WorkoutLinkMessenger for WatchWorkoutManager.defaultMetadata()
    /// to pick up — this is a best-effort handoff (same category of race as the externalId
    /// handoff at start time: unverifiable without real hardware), given a moment to land
    /// before the end is relayed.
    func finish(extraMetadata: [String: Any] = [:]) async {
        if let mirroredSession {
            // Cleared before .end(): same reentrancy reasoning as WatchWorkoutManager —
            // ending can loop back through this device's own HKWorkoutSessionDelegate
            // callback, and clearing first makes that callback's "did the watch end this,
            // not us" check correctly see it as self-initiated.
            self.mirroredSession = nil
            self.mirroredBuilder = nil
            isRecordingOnWatch = false
            LiveWorkoutForwarder.shared.stop(ended: true)
            if !extraMetadata.isEmpty, let externalId {
                // Tagged with the externalId it belongs to, not just sent bare: WCSession's
                // application context is a single replaced-in-place dictionary, so without
                // this a workout finished straight from the watch (no iPhone Finish screen
                // involved) could otherwise pick up a *previous* workout's stale summary —
                // WatchWorkoutManager.defaultMetadata() checks this tag before merging.
                WorkoutLinkMessenger.shared.send(["summaryMetadata": extraMetadata, "summaryExternalId": externalId])
                try? await Task.sleep(nanoseconds: 300_000_000)
            }
            let end = Date()
            // Same HKWorkoutSession.h constraint as WatchWorkoutManager.finish(): end()
            // only works from .running or .stopped, not .paused. Pausing from this iPhone
            // screen then tapping Finish without resuming first would otherwise fail to
            // relay the end to the watch's real session at all.
            if mirroredSession.state == .paused {
                mirroredSession.resume()
                try? await Task.sleep(nanoseconds: 300_000_000)
            }
            mirroredSession.stopActivity(with: end)
            mirroredSession.end()
            return
        }
        guard let localBuilder else { return }
        let end = Date()
        do {
            // Same create-vs-update rule as the watch side (WatchWorkoutManager.finish): a
            // repeated finish for this externalId replaces the earlier local-fallback
            // workout instead of duplicating it.
            if let externalId, let previous = await existingOwnWorkout(externalId: externalId) {
                try? await store.delete(previous)
            }
            try await localBuilder.endCollection(at: end)
            try await localBuilder.addMetadata(quantivitaMetadata().merging(extraMetadata) { _, new in new })
            _ = try await localBuilder.finishWorkout()
        } catch {
            lastError = error.localizedDescription
        }
        self.localBuilder = nil
        isRecordingOnPhone = false
    }

    func discard() {
        let endingSession = mirroredSession
        mirroredSession = nil
        mirroredBuilder = nil
        if endingSession != nil { LiveWorkoutForwarder.shared.stop(ended: true) }
        localBuilder?.discardWorkout()
        localBuilder = nil
        isRecordingOnWatch = false
        isRecordingOnPhone = false
        endingSession?.stopActivity(with: Date())
        endingSession?.end()
    }

    /// Mirrors HealthKitService.existingLiveWorkout — only ever matches a workout carrying
    /// Quantivita's own brand metadata, never another app's recording.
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

    private func quantivitaMetadata() -> [String: Any] {
        var metadata: [String: Any] = [
            HKMetadataKeyIndoorWorkout: true,
            HKMetadataKeyWorkoutBrandName: "Quantivita",
        ]
        if let externalId { metadata[HKMetadataKeyExternalUUID] = externalId }
        return metadata
    }

    private func attachMirrored(_ session: HKWorkoutSession) {
        let builder = session.associatedWorkoutBuilder()
        session.delegate = self
        builder.delegate = self
        mirroredSession = session
        mirroredBuilder = builder
        ownsMirroredSession = awaitingMirror
        awaitingMirror = false
        mirroredId = ownsMirroredSession ? externalId ?? UUID().uuidString : UUID().uuidString
        mirroredActivity = session.workoutConfiguration.activityType
        mirroredStart = session.startDate ?? Date()
        isPaused = session.state == .paused
        distanceMeters = nil; speedMetersPerSecond = nil; powerWatts = nil; cadence = nil; watchPosition = nil
        isRecordingOnWatch = true
        isRecordingOnPhone = false
        LiveWorkoutForwarder.shared.start()
        noticeText = "Recording on Apple Watch"
    }

    /// No watch reachable: still save a real HKWorkout (duration + whatever kcal HealthKit
    /// can infer later), using the same non-live HKWorkoutBuilder exportMergedWorkout
    /// already uses — no heart rate, since the iPhone has no sensor for it.
    private func startLocalFallback() async {
        let configuration = HKWorkoutConfiguration()
        configuration.activityType = .traditionalStrengthTraining
        configuration.locationType = .indoor
        let builder = HKWorkoutBuilder(healthStore: store, configuration: configuration, device: nil)
        do {
            try await builder.beginCollection(at: Date())
            localBuilder = builder
            isRecordingOnPhone = true
            noticeText = "Apple Watch not reachable – recording on iPhone (no heart rate)"
        } catch {
            lastError = error.localizedDescription
        }
    }
}

extension PhoneWorkoutMirroringService: HKWorkoutSessionDelegate {
    nonisolated func workoutSession(
        _ workoutSession: HKWorkoutSession, didChangeTo toState: HKWorkoutSessionState,
        from fromState: HKWorkoutSessionState, date: Date
    ) {
        guard toState == .ended else {
            Task { @MainActor in self.isPaused = toState == .paused }
            return
        }
        Task { @MainActor in
            // finish()/discard() on this device both clear mirroredSession *before*
            // calling .end() (same reentrancy reasoning as the watch side), so seeing it
            // still set here means the watch ended this on its own, not us.
            guard self.mirroredSession != nil else { return }
            self.mirroredSession = nil
            self.mirroredBuilder = nil
            self.isRecordingOnWatch = false
            LiveWorkoutForwarder.shared.stop(ended: true)
            // Only a workout this iPhone started has a screen waiting to move on to Finish. A run the
            // watch started by itself must not leave this set for the next strength workout to find.
            self.endedRemotely = self.ownsMirroredSession
        }
    }

    nonisolated func workoutSession(_ workoutSession: HKWorkoutSession, didFailWithError error: Error) {
        Task { @MainActor in self.lastError = error.localizedDescription }
    }

    /// The watch sends its latest GPS fix along (WatchWorkoutManager.sendPosition).
    nonisolated func workoutSession(_ workoutSession: HKWorkoutSession, didReceiveDataFromRemoteWorkoutSession data: [Data]) {
        guard let position = data.compactMap(WatchLivePosition.decode).last else { return }
        Task { @MainActor in
            self.watchPosition = CLLocationCoordinate2D(latitude: position.latitude, longitude: position.longitude)
        }
    }
}

extension PhoneWorkoutMirroringService: HKLiveWorkoutBuilderDelegate {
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
                    // Average, not most-recent: this doubles as the Finish screen's "avg N bpm".
                    self.heartRateBpm = statistics.averageQuantity()?.doubleValue(for: unit)
                    self.currentHeartRateBpm = statistics.mostRecentQuantity()?.doubleValue(for: unit)
                case HKQuantityTypeIdentifier.activeEnergyBurned.rawValue:
                    self.activeEnergyKcal = statistics.sumQuantity()?.doubleValue(for: .kilocalorie()) ?? 0
                case HKQuantityTypeIdentifier.distanceWalkingRunning.rawValue, HKQuantityTypeIdentifier.distanceCycling.rawValue:
                    self.distanceMeters = statistics.sumQuantity()?.doubleValue(for: .meter())
                case HKQuantityTypeIdentifier.runningSpeed.rawValue, HKQuantityTypeIdentifier.cyclingSpeed.rawValue:
                    self.speedMetersPerSecond = statistics.mostRecentQuantity()?.doubleValue(for: HKUnit.meter().unitDivided(by: .second()))
                case HKQuantityTypeIdentifier.runningPower.rawValue, HKQuantityTypeIdentifier.cyclingPower.rawValue:
                    self.powerWatts = statistics.mostRecentQuantity()?.doubleValue(for: .watt())
                case HKQuantityTypeIdentifier.cyclingCadence.rawValue:
                    self.cadence = statistics.mostRecentQuantity()?.doubleValue(for: HKUnit.count().unitDivided(by: .minute()))
                default:
                    break
                }
            }
        }
    }
}
