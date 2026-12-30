import CoreLocation
import Foundation
import HealthKit
import os

/// Reads along with a workout the Apple Watch is recording, so LiveWorkoutForwarder can show it
/// on the Mac. The watch starts, controls and saves the workout by itself.
///
/// NOTE: mirroring only works on real paired hardware — the Simulator has no heart rate and no
/// watch mirroring transport.
@MainActor
final class PhoneWorkoutMirroringService: NSObject, ObservableObject {
    static let shared = PhoneWorkoutMirroringService()

    @Published var isRecordingOnWatch = false
    @Published var currentHeartRateBpm: Double?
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
    nonisolated private static let log = Logger(subsystem: "com.bryandijkh.quantivita", category: "live")
    private let store = HKHealthStore()
    private var mirroredSession: HKWorkoutSession?
    private var mirroredBuilder: HKLiveWorkoutBuilder?
    /// Made up when the watch's session attached.
    private(set) var mirroredId: String?

    private override init() {
        super.init()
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

    /// Ends the workout the watch is recording: used when a workout from before training moved to
    /// Progressa is finished on this iPhone (TrainingHandoff). The watch saves it.
    func endMirrored() {
        guard let session = mirroredSession else { return }
        mirroredSession = nil
        mirroredBuilder = nil
        isRecordingOnWatch = false
        LiveWorkoutForwarder.shared.stop(ended: true)
        Task {
            // end() only works from .running or .stopped, not .paused.
            if session.state == .paused {
                session.resume()
                try? await Task.sleep(nanoseconds: 300_000_000)
            }
            session.stopActivity(with: Date())
            session.end()
        }
    }

    private func attachMirrored(_ session: HKWorkoutSession) {
        let builder = session.associatedWorkoutBuilder()
        session.delegate = self
        builder.delegate = self
        mirroredSession = session
        mirroredBuilder = builder
        mirroredId = UUID().uuidString
        currentHeartRateBpm = nil
        mirroredActivity = session.workoutConfiguration.activityType
        mirroredStart = session.startDate ?? Date()
        isPaused = session.state == .paused
        distanceMeters = nil; speedMetersPerSecond = nil; powerWatts = nil; cadence = nil; watchPosition = nil
        isRecordingOnWatch = true
        LiveWorkoutForwarder.shared.start()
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
            // endMirrored() clears this before ending, so then there is nothing left to do.
            guard self.mirroredSession != nil else { return }
            self.mirroredSession = nil
            self.mirroredBuilder = nil
            self.isRecordingOnWatch = false
            LiveWorkoutForwarder.shared.stop(ended: true)
        }
    }

    nonisolated func workoutSession(_ workoutSession: HKWorkoutSession, didFailWithError error: Error) {
        Self.log.error("mirrored session failed: \(error.localizedDescription, privacy: .public)")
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
                    self.currentHeartRateBpm = statistics.mostRecentQuantity()?.doubleValue(for: unit)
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
