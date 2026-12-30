import CoreLocation
import Foundation

/// Outdoor recording. It belongs to the app and not to a screen, so it goes on while the recording
/// screen is minimised, on another tab, or with the phone locked.
@MainActor
final class OutdoorSession: NSObject, ObservableObject {
    enum Phase { case idle, recording, paused, saving }

    @Published private(set) var phase: Phase = .idle
    @Published private(set) var track: OutdoorTrack?
    @Published private(set) var permissionDenied = false
    @Published var activity: RecordingActivity = .run
    /// Whether the recording screen is open; false with a running recording means minimised.
    @Published var isPresented = false
    /// What a planned session asks for, such as "8 km · Zone 2".
    @Published private(set) var target: String?
    /// Saving failed; the recording is still here.
    @Published var saveProblem: String?

    private(set) var id = UUID().uuidString.lowercased()
    var isActive: Bool { phase != .idle }

    private let now: () -> Date
    private lazy var manager: CLLocationManager = {
        let manager = CLLocationManager()
        manager.delegate = self
        manager.activityType = .fitness
        manager.desiredAccuracy = kCLLocationAccuracyBest
        manager.distanceFilter = 5
        manager.pausesLocationUpdatesAutomatically = false
        return manager
    }()
    /// Off in tests and previews, which feed locations themselves.
    private let usesGPS: Bool

    init(usesGPS: Bool = true, now: @escaping () -> Date = { Date() }) {
        self.usesGPS = usesGPS
        self.now = now
    }

    /// Opens the recording screen, on the running recording when there is one.
    func open(_ activity: RecordingActivity = .run, target: String? = nil) {
        if !isActive {
            self.activity = activity
            self.target = target
            saveProblem = nil
        }
        guard isPresented else { isPresented = true; return }
        // Asked for while it should already be open: iOS did not show it, so ask again.
        isPresented = false
        Task {
            try? await Task.sleep(for: .milliseconds(100)) // time for the screen to notice
            isPresented = true
        }
    }

    func start() {
        guard phase == .idle else { return }
        id = UUID().uuidString.lowercased()
        track = OutdoorTrack(startedAt: now())
        saveProblem = nil
        phase = .recording
        startGPS()
    }

    func pause() {
        guard phase == .recording else { return }
        track?.pause(at: now())
        phase = .paused
        stopGPS()
    }

    func resume() {
        guard phase == .paused else { return }
        track?.resume(at: now())
        saveProblem = nil
        phase = .recording
        startGPS()
    }

    func receive(_ locations: [CLLocation]) {
        guard phase == .recording, var updated = track else { return }
        locations.forEach { updated.add($0) }
        track = updated
    }

    /// Stops and hands over the recording. It is only let go of when `save` succeeds; otherwise it
    /// waits, paused at the moment of finishing, to be saved again, resumed or discarded.
    /// `finishedAt` is the moment the user finished on the Apple Watch.
    func finish(at finishedAt: Date? = nil, save: (OutdoorRecording) async -> String?) async {
        guard phase == .recording || phase == .paused, let track else { return }
        // A paused workout ended when it was paused; the wait after it is not part of the workout.
        let end = track.isPaused ? track.pauses.last?.start ?? now() : max(track.startedAt, min(finishedAt ?? now(), now()))
        pause()
        phase = .saving
        saveProblem = nil
        if let problem = await save(OutdoorRecording(activity: activity, track: track, end: end)) {
            saveProblem = problem
            phase = .paused
        } else {
            reset()
        }
    }

    func discard() { reset() }

    private func reset() {
        stopGPS()
        phase = .idle
        track = nil
        target = nil
        saveProblem = nil
        isPresented = false
    }

    private func startGPS() {
        guard usesGPS else { return }
        switch manager.authorizationStatus {
        case .notDetermined: manager.requestWhenInUseAuthorization()
        case .denied, .restricted: permissionDenied = true
        default: permissionDenied = false
        }
        // Needs "location" in UIBackgroundModes: a locked phone in a pocket keeps recording.
        manager.allowsBackgroundLocationUpdates = true
        manager.showsBackgroundLocationIndicator = true
        manager.startUpdatingLocation()
    }

    private func stopGPS() {
        guard usesGPS else { return }
        manager.stopUpdatingLocation()
        manager.allowsBackgroundLocationUpdates = false
    }
}

extension OutdoorSession: CLLocationManagerDelegate {
    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = manager.authorizationStatus
        Task { @MainActor in
            self.permissionDenied = status == .denied || status == .restricted
            if self.phase == .recording, status == .authorizedWhenInUse || status == .authorizedAlways { self.manager.startUpdatingLocation() }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        Task { @MainActor in self.receive(locations) }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        Task { @MainActor in if self.phase == .recording { self.track?.lostSignal() } }
    }
}
