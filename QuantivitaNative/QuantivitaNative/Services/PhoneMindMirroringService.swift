import Foundation
import HealthKit
import WatchConnectivity

/// The Mindfulness equivalent of PhoneWorkoutMirroringService: starts the Watch recording a
/// `.mindAndBody` HKWorkoutSession (heart rate only — never saved, see
/// docs/design/mind/PROMPT.md §4) and mirrors it back to the iPhone for live heart rate
/// display and pause/resume/end control. Falls back to a plain local timer (no heart rate)
/// when no watch is reachable — MindSessionController owns that fallback, this service only
/// ever represents "the watch path."
///
/// Same minimum-iOS reasoning as PhoneWorkoutMirroringService: reading live heart rate off
/// the mirrored session needs `associatedWorkoutBuilder()`/`HKLiveWorkoutBuilder`, already
/// covered by the app's iOS 26.0 deployment target.
@MainActor
final class PhoneMindMirroringService: NSObject, ObservableObject {
    static let shared = PhoneMindMirroringService()

    @Published var isRecordingOnWatch = false
    @Published var heartRateBpm: Double?
    @Published var lastError: String?
    /// Mirrors PhoneWorkoutMirroringService.endedRemotely: set when the Watch's own End
    /// button ended the mirrored session, not a tap on this iPhone's own End/minimize UI.
    @Published var endedRemotely = false
    /// Filled in once the Watch relays WatchMindSessionSavedEvent after actually saving the
    /// mindfulSession — MindSessionController reads this to build the summary screen.
    @Published var lastSavedStats: WatchMindSessionSavedEvent?

    private let store = HKHealthStore()
    private var mirroredSession: HKWorkoutSession?
    private var mirroredBuilder: HKLiveWorkoutBuilder?
    private var externalId: String?

    private override init() {
        super.init()
        WorkoutLinkMessenger.shared.addEventHandler { [weak self] event in
            if let saved = WatchMindSessionSavedEvent.decode(from: event) {
                Task { @MainActor in self?.lastSavedStats = saved }
            }
        }
    }

    var isActive: Bool { isRecordingOnWatch }

    /// Mirrors PhoneWorkoutMirroringService.start(workoutId:activityType:) but never falls
    /// back to a local HKWorkoutBuilder — MindSessionController's own timer is the no-watch
    /// fallback for Mind, since there's no "workout" to create locally for a mindful moment.
    /// Returns whether the watch actually picked it up.
    @discardableResult
    func start(type: MindSessionType, externalId: String) async -> Bool {
        self.externalId = externalId
        guard HKHealthStore.isHealthDataAvailable() else { return false }
        let watchRecordingEnabled = UserDefaults.standard.object(forKey: "recordWithAppleWatch") as? Bool ?? true
        guard watchRecordingEnabled,
              WCSession.isSupported(), WCSession.default.isPaired, WCSession.default.isWatchAppInstalled
        else { return false }

        // Relayed ahead of startWatchApp, same pattern as PhoneWorkoutMirroringService's own
        // externalId send — HKWorkoutConfiguration itself carries no room for app metadata,
        // so QuantivitaWatchDelegate.handle(_:) reads the type back out of this context.
        WorkoutLinkMessenger.shared.send(["externalId": externalId, "mindType": type.rawValue])

        let configuration = HKWorkoutConfiguration()
        configuration.activityType = .mindAndBody
        configuration.locationType = .indoor
        do {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                store.startWatchApp(with: configuration) { success, error in
                    if success { continuation.resume() }
                    else { continuation.resume(throwing: error ?? HealthKitError.unavailable) }
                }
            }
            // The actual attach happens in workoutSessionMirroringStartHandler once the watch's
            // session reaches .running — set once here optimistically isn't right, so wait for
            // that handler instead. A short grace period covers the handshake; if it never
            // attaches, the caller's own timeout (MindSessionController) falls back to local.
            return true
        } catch {
            lastError = error.localizedDescription
            return false
        }
    }

    func pause() { mirroredSession?.pause() }
    func resume() { mirroredSession?.resume() }

    /// Relays "save" to the Watch, then ends the mirrored session — same two-step shape as
    /// PhoneWorkoutMirroringService.finish(), needed because `.end()` alone can't tell the
    /// Watch whether to save or discard (see WatchMindEndCommand).
    func finish() async {
        guard let mirroredSession, let externalId else { return }
        WorkoutLinkMessenger.shared.sendEvent(WatchMindEndCommand(action: .save, externalId: externalId).asEventPayload)
        try? await Task.sleep(nanoseconds: 300_000_000)
        await endMirroredSession(mirroredSession)
    }

    /// Relays "discard" (session ran under the minimum duration, or the user explicitly
    /// discarded) — the Watch must not save a mindfulSession in this case.
    func discard() async {
        guard let mirroredSession, let externalId else {
            self.mirroredSession = nil; self.mirroredBuilder = nil; isRecordingOnWatch = false
            return
        }
        WorkoutLinkMessenger.shared.sendEvent(WatchMindEndCommand(action: .discard, externalId: externalId).asEventPayload)
        try? await Task.sleep(nanoseconds: 300_000_000)
        await endMirroredSession(mirroredSession)
    }

    private func endMirroredSession(_ session: HKWorkoutSession) async {
        // Cleared before .end(): same reentrancy reasoning as PhoneWorkoutMirroringService —
        // this device's own HKWorkoutSessionDelegate callback can fire from .end() itself.
        mirroredSession = nil
        mirroredBuilder = nil
        isRecordingOnWatch = false
        if session.state == .paused {
            session.resume()
            try? await Task.sleep(nanoseconds: 300_000_000)
        }
        let end = Date()
        session.stopActivity(with: end)
        session.end()
    }

    func reset() {
        lastSavedStats = nil
        endedRemotely = false
        heartRateBpm = nil
        externalId = nil
    }

    private func attachMirrored(_ session: HKWorkoutSession) {
        let builder = session.associatedWorkoutBuilder()
        session.delegate = self
        builder.delegate = self
        mirroredSession = session
        mirroredBuilder = builder
        isRecordingOnWatch = true
    }
}

extension PhoneMindMirroringService: HKWorkoutSessionDelegate {
    nonisolated func workoutSession(
        _ workoutSession: HKWorkoutSession, didChangeTo toState: HKWorkoutSessionState,
        from fromState: HKWorkoutSessionState, date: Date
    ) {
        guard toState == .ended else { return }
        Task { @MainActor in
            guard self.mirroredSession != nil else { return }
            self.mirroredSession = nil
            self.mirroredBuilder = nil
            self.isRecordingOnWatch = false
            self.endedRemotely = true
        }
    }

    nonisolated func workoutSession(_ workoutSession: HKWorkoutSession, didFailWithError error: Error) {
        Task { @MainActor in self.lastError = error.localizedDescription }
    }
}

extension PhoneMindMirroringService: HKLiveWorkoutBuilderDelegate {
    nonisolated func workoutBuilderDidCollectEvent(_ workoutBuilder: HKLiveWorkoutBuilder) {}

    nonisolated func workoutBuilder(
        _ workoutBuilder: HKLiveWorkoutBuilder, didCollectDataOf collectedTypes: Set<HKSampleType>
    ) {
        Task { @MainActor in
            for type in collectedTypes {
                guard let quantityType = type as? HKQuantityType,
                      quantityType.identifier == HKQuantityTypeIdentifier.heartRate.rawValue,
                      let statistics = workoutBuilder.statistics(for: quantityType) else { continue }
                let unit = HKUnit.count().unitDivided(by: .minute())
                self.heartRateBpm = statistics.mostRecentQuantity()?.doubleValue(for: unit)
            }
        }
    }
}

extension PhoneMindMirroringService {
    /// Registered once at app launch (see QuantivitaNativeApp.init) alongside
    /// PhoneWorkoutMirroringService's own handler — HKHealthStore only allows one
    /// `workoutSessionMirroringStartHandler` at a time, so both features share it and
    /// dispatch by activity type.
    static func attachIfMindSession(_ session: HKWorkoutSession) -> Bool {
        guard session.workoutConfiguration.activityType == .mindAndBody else { return false }
        Task { @MainActor in shared.attachMirrored(session) }
        return true
    }
}
