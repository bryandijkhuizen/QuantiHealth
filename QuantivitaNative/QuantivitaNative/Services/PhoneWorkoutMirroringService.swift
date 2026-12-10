import Foundation
import HealthKit
import WatchConnectivity

/// Starts the watch recording a Quantivita workout and mirrors session control back to the
/// iPhone, or falls back to a local (non-live) iPhone-only HKWorkout when no watch is
/// available. This is the "live write" path (bullets 1-3 of the HealthKit live-workouts
/// architecture) — separate from HealthKitService's exportMergedWorkout(), which stays as
/// the retroactive merge fallback for workouts recorded before this existed.
///
/// IMPORTANT iOS SDK finding (discovered while building this file, not assumed in Fase 0):
/// `HKWorkoutSession.associatedWorkoutBuilder()`, `HKLiveWorkoutBuilder` and
/// `HKLiveWorkoutDataSource` are gated `API_AVAILABLE(ios(26.0))` on iOS — NOT iOS 17 as
/// Fase 0 assumed. Session-level control (pause/resume/end/delegate state) IS iOS 17, so
/// mirroring the watch's session to control it from the phone still works at iOS 17 — but
/// reading LIVE heart rate/kcal numbers via HealthKit's live builder *on the phone* does
/// not, below iOS 26. This file deliberately does not read live stats from a builder on
/// iOS; see the Fase 2 report for the options this leaves (iOS 26 minimum, vs. relaying the
/// watch's own live numbers over WatchConnectivity, vs. no live number on the phone screen).
/// NOTE: the watch-launch + mirroring handshake can only be exercised on real paired
/// hardware — the Simulator has no heart rate and no watch mirroring transport.
@MainActor
final class PhoneWorkoutMirroringService: NSObject, ObservableObject {
    static let shared = PhoneWorkoutMirroringService()

    @Published var isRecordingOnWatch = false
    @Published var isRecordingOnPhone = false
    @Published var heartRateBpm: Double?
    @Published var activeEnergyKcal: Double = 0
    @Published var lastError: String?
    @Published var noticeText: String?

    private let store = HKHealthStore()
    private var mirroredSession: HKWorkoutSession?
    private var localBuilder: HKWorkoutBuilder?
    private var externalId: String?

    private override init() {
        super.init()
        if #available(iOS 17.0, *) {
            store.workoutSessionMirroringStartHandler = { [weak self] session in
                Task { @MainActor in self?.attachMirrored(session) }
            }
        }
        WorkoutLinkMessenger.shared.onContextChanged = { [weak self] context in
            guard let self, let bpm = context["heartRateBpm"] as? Double else { return }
            Task { @MainActor in
                self.heartRateBpm = bpm
                self.activeEnergyKcal = (context["activeEnergyKcal"] as? Double) ?? self.activeEnergyKcal
            }
        }
    }

    var isActive: Bool { isRecordingOnWatch || isRecordingOnPhone }

    /// Called from ActiveWorkoutSession.start(): tries the watch first, falls back to a
    /// local iPhone-only HKWorkout (no heart rate, but still a real Health/Fitness workout)
    /// when no watch is reachable. Never blocks the Quantivita workout itself on failure.
    func start(workoutId: String, activityType: HKWorkoutActivityType = .traditionalStrengthTraining) async {
        externalId = workoutId
        WorkoutLinkMessenger.shared.send(["externalId": workoutId])

        guard HKHealthStore.isHealthDataAvailable() else { return }
        let watchReachable = WCSession.isSupported() && WCSession.default.isPaired && WCSession.default.isWatchAppInstalled
        if watchReachable {
            let configuration = HKWorkoutConfiguration()
            configuration.activityType = activityType
            configuration.locationType = .indoor
            do {
                try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                    store.startWatchApp(with: configuration) { success, error in
                        if success { continuation.resume() }
                        else { continuation.resume(throwing: error ?? HealthKitError.unavailable) }
                    }
                }
                isRecordingOnWatch = true
                noticeText = "Recording on Apple Watch"
                return
            } catch {
                lastError = error.localizedDescription
            }
        }
        await startLocalFallback()
    }

    func pause() { mirroredSession?.pause() }
    func resume() { mirroredSession?.resume() }

    /// Ends whichever side is active. For the mirrored (watch) case this just relays the
    /// end command — the watch's own WatchWorkoutManager performs the actual
    /// endCollection/addMetadata/finishWorkout and saves the HKWorkout. For the local iPhone
    /// fallback, this device does that work itself (non-live HKWorkoutBuilder, same pattern
    /// HealthKitService.exportMergedWorkout already uses).
    func finish() async {
        if let mirroredSession {
            let end = Date()
            mirroredSession.stopActivity(with: end)
            mirroredSession.end()
            self.mirroredSession = nil
            isRecordingOnWatch = false
            return
        }
        guard let localBuilder else { return }
        let end = Date()
        do {
            try await localBuilder.endCollection(at: end)
            try await localBuilder.addMetadata(quantivitaMetadata())
            _ = try await localBuilder.finishWorkout()
        } catch {
            lastError = error.localizedDescription
        }
        self.localBuilder = nil
        isRecordingOnPhone = false
    }

    func discard() {
        mirroredSession?.stopActivity(with: Date())
        mirroredSession?.end()
        localBuilder?.discardWorkout()
        mirroredSession = nil
        localBuilder = nil
        isRecordingOnWatch = false
        isRecordingOnPhone = false
    }

    private func quantivitaMetadata() -> [String: Any] {
        var metadata: [String: Any] = [
            HKMetadataKeyIndoorWorkout: true,
            HKMetadataKeyWorkoutBrandName: "Quantivita",
        ]
        if let externalId { metadata[HKMetadataKeyExternalUUID] = externalId }
        return metadata
    }

    @available(iOS 17.0, *)
    private func attachMirrored(_ session: HKWorkoutSession) {
        session.delegate = self
        mirroredSession = session
        isRecordingOnWatch = true
        isRecordingOnPhone = false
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
    ) {}

    nonisolated func workoutSession(_ workoutSession: HKWorkoutSession, didFailWithError error: Error) {
        Task { @MainActor in self.lastError = error.localizedDescription }
    }
}
