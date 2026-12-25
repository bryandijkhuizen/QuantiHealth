import CoreLocation
import Foundation
import HealthKit

/// Live outdoor run/ride/walk recording (dec11 handoff part 4, screen 37) — deliberately
/// separate from ActiveWorkoutSession, which is Progressa/strength-training-only and has
/// nothing to do with GPS. Owned at RDAppShell level (not inside RDTrainingTabs) so an
/// in-progress recording survives a Health↔Training mode switch, not just switching between
/// Training's own tabs.
///
/// With "Record with Apple Watch" on, the iPhone also starts a (silent by default) outdoor
/// HKWorkoutSession on the watch via PhoneWorkoutMirroringService: the watch measures heart
/// rate, energy, distance, running/cycling metrics and its own route, and saves the one
/// HKWorkout; this iPhone keeps all controls and its GPS track (live map, and the route
/// fallback if the watch couldn't record one). Without a watch it saves its own GPS-only
/// workout, as before. Location keeps running while the phone is locked (background mode
/// "location", When-In-Use authorization). Auto-pause is not implemented.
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
    /// Quantivita id for this recording; tags the watch's HKWorkout (HKMetadataKeyExternalUUID).
    private(set) var externalId: String?
    /// True once this recording asked the watch to record alongside it.
    private var usesWatch = false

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
        // UIBackgroundModes "location": a pocketed, locked phone keeps tracking the route.
        locationManager.allowsBackgroundLocationUpdates = true
        locationManager.showsBackgroundLocationIndicator = true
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
        let id = UUID().uuidString
        externalId = id
        usesWatch = !PhoneWorkoutMirroringService.shared.isActive
        if usesWatch {
            Task {
                await PhoneWorkoutMirroringService.shared.start(
                    workoutId: id, activityType: kind.hkActivityType, locationType: .outdoor, localFallback: false
                )
            }
        }
        WorkoutLiveActivityController.shared.start(
            id: id, kind: .outdoor(kind.rawValue), title: kind.title, startedAt: startedAt
        )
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
        if usesWatch { PhoneWorkoutMirroringService.shared.pause() }
        WorkoutLiveActivityController.shared.setPaused(true, elapsed: elapsedSeconds)
    }

    func resume() {
        guard isActive, isPaused else { return }
        isPaused = false
        locationManager.startUpdatingLocation()
        startTimer()
        if usesWatch { PhoneWorkoutMirroringService.shared.resume() }
        WorkoutLiveActivityController.shared.setPaused(false, elapsed: elapsedSeconds)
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
        WorkoutLiveActivityController.shared.end()
        let mirroring = PhoneWorkoutMirroringService.shared
        if usesWatch, mirroring.isRecordingOnWatch, let externalId {
            // The watch saves the one HKWorkout (heart rate, energy, distance, route).
            await mirroring.finish()
            usesWatch = false
            guard let event = await mirroring.awaitFinishedWorkout(externalId: externalId) else {
                model.message = "Saved on your Apple Watch. It shows up once Health has synced."
                return nil
            }
            let needsPhoneRoute = (event.routePointCount ?? 0) == 0
            if let workout = await model.adoptWatchOutdoorWorkout(
                uuid: event.hkWorkoutUUID, routeLocations: needsPhoneRoute ? rawLocations : []
            ) {
                return workout
            }
            model.message = "Saved on your Apple Watch. It shows up once Health has synced."
            return nil
        }
        if usesWatch { mirroring.discard() }
        usesWatch = false
        guard !rawLocations.isEmpty else { return nil }
        return await model.saveOutdoorWorkout(
            activityType: activityKind.hkActivityType, start: startedAt, end: Date(),
            locations: rawLocations, distanceMeters: distanceMeters
        )
    }

    func discard() {
        if usesWatch { PhoneWorkoutMirroringService.shared.discard() }
        usesWatch = false
        WorkoutLiveActivityController.shared.end()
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
            Task { @MainActor in
                guard let self else { return }
                self.elapsedSeconds += 1
                WorkoutLiveActivityController.shared.updateDistance(self.distanceMeters)
            }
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
                LiveWorkoutForwarder.shared.phonePosition = location.coordinate
            }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        Task { @MainActor in self.gpsSignal = .none }
    }
}
