import CoreLocation
import Foundation
import HealthKit
import os

/// What the iPhone tells the server about a workout in progress, for Quantivita for Mac.
struct LiveWorkoutReport: Equatable {
    enum State: String { case running, paused, ended }

    var id: String
    var sport: String
    var state: State
    var startedAt: Date
    var elapsedSeconds: Double
    var heartRate: Double?
    var distanceMeters: Double?
    var speedMetersPerSecond: Double?
    var powerWatts: Double?
    var cadence: Double?
    var position: CLLocationCoordinate2D?

    static func == (a: LiveWorkoutReport, b: LiveWorkoutReport) -> Bool { a.body as NSDictionary == b.body as NSDictionary }

    /// The sport names the server and the Mac know.
    static func sport(for activity: HKWorkoutActivityType) -> String {
        switch activity {
        case .running: "running"
        case .cycling: "cycling"
        case .walking, .hiking: "walking"
        case .skatingSports: "skating"
        case .traditionalStrengthTraining, .functionalStrengthTraining, .coreTraining: "strength"
        default: "other"
        }
    }

    /// Only what was measured goes along: a missing value is left out, never sent as zero.
    var body: [String: Any] {
        var body: [String: Any] = [
            "id": id, "sport": sport, "state": state.rawValue,
            "startedAt": startedAt.ISO8601Format(), "elapsedSeconds": elapsedSeconds.rounded(),
        ]
        if let heartRate, heartRate > 0 { body["heartRate"] = heartRate.rounded() }
        if let distanceMeters, distanceMeters > 0 { body["distanceMeters"] = distanceMeters.rounded() }
        if let speedMetersPerSecond, speedMetersPerSecond > 0 { body["speedMetersPerSecond"] = (speedMetersPerSecond * 100).rounded() / 100 }
        if let powerWatts, powerWatts > 0 { body["powerWatts"] = powerWatts.rounded() }
        if let cadence, cadence > 0 { body["cadence"] = cadence.rounded() }
        if let position, CLLocationCoordinate2DIsValid(position) {
            body["position"] = [(position.latitude * 100_000).rounded() / 100_000, (position.longitude * 100_000).rounded() / 100_000]
        }
        return body
    }
}

/// Sends the values of the workout the watch is recording to the server every few seconds, so
/// Quantivita for Mac can show it while it happens. The server passes them on and stores nothing;
/// the finished workout still arrives through the normal Apple Health upload.
///
/// This only runs while a mirrored workout session is attached. Whether iOS keeps the app running
/// for the whole workout while it is in the background is not documented: it has to be measured on
/// a device. A report that fails is dropped; the next one carries the current values anyway.
@MainActor
final class LiveWorkoutForwarder {
    static let shared = LiveWorkoutForwarder()
    static let interval: TimeInterval = 5
    private static let log = Logger(subsystem: "com.bryandijkh.quantivita", category: "live")

    /// The iPhone's own GPS fix, set by ActiveOutdoorSession while it records. Used when the watch sends none.
    var phonePosition: CLLocationCoordinate2D?

    private let api = APIClient()
    private let accounts = SecureAccountStore()
    private var timer: Timer?
    private var last: (id: String, sport: String, startedAt: Date)?
    private var sending = false

    func start() {
        guard timer == nil else { return }
        phonePosition = nil
        let timer = Timer(timeInterval: Self.interval, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.send(state: nil) }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        send(state: nil)
    }

    /// Stops reporting. `ended` tells the Mac that the workout is over, so it does not show "connection lost".
    func stop(ended: Bool) {
        timer?.invalidate()
        timer = nil
        if ended { send(state: .ended) }
        last = nil
    }

    private func send(state forced: LiveWorkoutReport.State?) {
        let watch = PhoneWorkoutMirroringService.shared
        let report: LiveWorkoutReport
        if let id = watch.mirroredId, let activity = watch.mirroredActivity, let startedAt = watch.mirroredStart, watch.isRecordingOnWatch || forced == nil {
            last = (id, LiveWorkoutReport.sport(for: activity), startedAt)
        }
        guard let last else { return }
        report = LiveWorkoutReport(
            id: last.id, sport: last.sport, state: forced ?? (watch.isPaused ? .paused : .running), startedAt: last.startedAt,
            elapsedSeconds: Date().timeIntervalSince(last.startedAt), heartRate: watch.currentHeartRateBpm, distanceMeters: watch.distanceMeters,
            speedMetersPerSecond: watch.speedMetersPerSecond, powerWatts: watch.powerWatts, cadence: watch.cadence,
            position: watch.watchPosition ?? phonePosition)
        // One at a time: on a slow connection the reports must not pile up. The end is always sent.
        guard !sending || forced == .ended, let account = try? accounts.load() else { return }
        sending = true
        let body = report.body
        Task {
            do { try await api.sendLiveWorkout(account: account, report: body) }
            catch { Self.log.notice("live report failed: \(error.localizedDescription, privacy: .public)") }
            self.sending = false
        }
    }
}
