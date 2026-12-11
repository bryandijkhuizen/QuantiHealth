import CoreLocation
import Foundation
import HealthKit

/// Live outdoor run/ride/walk recording (dec11 handoff part 4, screen 37) — deliberately
/// separate from ActiveWorkoutSession, which is Progressa/strength-training-only and has
/// nothing to do with GPS. Owned at RDAppShell level (not inside RDTrainingTabs) so an
/// in-progress recording survives a Health↔Training mode switch, not just switching between
/// Training's own tabs.
///
/// Known scope cuts, not built in this pass (see the Part 4 report): iPhone-only — there is
/// no Watch-mirrored HKWorkoutSession here, so recording without the phone in hand isn't
/// supported yet; foreground location only (no "Always"/background mode, so locking the
/// phone or switching apps pauses GPS collection — no entitlement/background-mode change was
/// made without being able to verify it on a signed, real device); no live heart rate
/// (requires either a paired Watch or an HR accessory, neither wired up here); auto-pause is
/// not implemented.
@MainActor
final class ActiveOutdoorSession: NSObject, ObservableObject {
    enum ActivityKind: String, Codable, Equatable {
        case running, walking, cycling

        var hkActivityType: HKWorkoutActivityType {
            switch self {
            case .running: return .running
            case .walking: return .walking
            case .cycling: return .cycling
            }
        }

        var title: String {
            switch self {
            case .running: return "Run"
            case .walking: return "Walk"
            case .cycling: return "Ride"
            }
        }
    }

    enum GPSSignal { case none, weak, strong }

    @Published private(set) var isActive = false
    @Published private(set) var isPaused = false
    @Published private(set) var activityKind: ActivityKind = .running
    @Published private(set) var startedAt = Date()
    @Published private(set) var elapsedSeconds: TimeInterval = 0
    @Published private(set) var distanceMeters: Double = 0
    @Published private(set) var gpsSignal: GPSSignal = .none
    @Published private(set) var route: [CLLocationCoordinate2D] = []
    @Published var error: String?

    private let locationManager = CLLocationManager()
    private var rawLocations: [CLLocation] = []
    private var lastLocation: CLLocation?
    private var timer: Timer?

    override init() {
        super.init()
        locationManager.delegate = self
        locationManager.activityType = .fitness
        locationManager.desiredAccuracy = kCLLocationAccuracyBest
        locationManager.distanceFilter = 5
    }

    func start(kind: ActivityKind) {
        guard !isActive else { return }
        activityKind = kind
        error = nil
        rawLocations = []
        lastLocation = nil
        route = []
        distanceMeters = 0
        elapsedSeconds = 0
        startedAt = Date()
        gpsSignal = .none
        isActive = true
        isPaused = false
        startTimer()
        switch locationManager.authorizationStatus {
        case .notDetermined:
            locationManager.requestWhenInUseAuthorization()
        case .denied, .restricted:
            error = "Location access is off for Quantivita. Enable it in Settings to draw your route on the map."
        default:
            locationManager.startUpdatingLocation()
        }
    }

    func pause() {
        guard isActive, !isPaused else { return }
        isPaused = true
        locationManager.stopUpdatingLocation()
        stopTimer()
    }

    func resume() {
        guard isActive, isPaused else { return }
        isPaused = false
        locationManager.startUpdatingLocation()
        startTimer()
    }

    /// Saves the recorded route as an HKWorkout (dec11 handoff: "Finish → HKWorkout met
    /// route in Apple Health/Fitness"), via AppModel so the regular HealthKit write/refresh
    /// path is reused rather than duplicated here. Returns the newly saved Workout for the
    /// caller to navigate straight to its detail screen; nil on failure (model.message is
    /// set with why) or if nothing was ever actually recorded.
    func finish(model: AppModel) async -> Workout? {
        stopTimer()
        locationManager.stopUpdatingLocation()
        isActive = false
        guard !rawLocations.isEmpty else { return nil }
        return await model.saveOutdoorWorkout(
            activityType: activityKind.hkActivityType, start: startedAt, end: Date(),
            locations: rawLocations, distanceMeters: distanceMeters
        )
    }

    func discard() {
        stopTimer()
        locationManager.stopUpdatingLocation()
        isActive = false
        isPaused = false
        rawLocations = []
        route = []
        distanceMeters = 0
    }

    private func startTimer() {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.elapsedSeconds += 1 }
        }
    }

    private func stopTimer() {
        timer?.invalidate()
        timer = nil
    }
}

extension ActiveOutdoorSession: CLLocationManagerDelegate {
    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = manager.authorizationStatus
        Task { @MainActor in
            switch status {
            case .authorizedWhenInUse, .authorizedAlways:
                self.error = nil
                if self.isActive, !self.isPaused { manager.startUpdatingLocation() }
            case .denied, .restricted:
                self.error = "Location access is off for Quantivita. Enable it in Settings to draw your route on the map."
            default:
                break
            }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations newLocations: [CLLocation]) {
        Task { @MainActor in
            for location in newLocations {
                // Matches HealthKitService.routeSplits' own accuracy filter, for the same
                // reason: a wildly inaccurate fix would corrupt the distance total.
                guard location.horizontalAccuracy >= 0, location.horizontalAccuracy <= 50 else { continue }
                self.gpsSignal = location.horizontalAccuracy <= 15 ? .strong : .weak
                if let last = self.lastLocation {
                    self.distanceMeters += last.distance(from: location)
                }
                self.lastLocation = location
                self.rawLocations.append(location)
                self.route.append(location.coordinate)
            }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        Task { @MainActor in self.gpsSignal = .none }
    }
}
