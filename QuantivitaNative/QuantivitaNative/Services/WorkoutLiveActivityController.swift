import ActivityKit
import Combine
import Foundation

/// Starts, updates and ends the workout Live Activity (QuantivitaWorkoutAttributes) that
/// ActiveWorkoutSession and ActiveOutdoorSession show on the Lock Screen, in the Dynamic
/// Island and, via watchOS, in the Apple Watch Smart Stack. Purely informative: a denied or
/// failed request never blocks recording.
@MainActor
final class WorkoutLiveActivityController {
    static let shared = WorkoutLiveActivityController()

    enum Kind: Equatable {
        case strength
        /// ActiveOutdoorSession.ActivityKind raw value: running, walking or cycling.
        case outdoor(String)

        var symbol: String {
            switch self {
            case .strength: return "dumbbell.fill"
            case .outdoor("cycling"): return "figure.outdoor.cycle"
            case .outdoor("walking"): return "figure.walk"
            case .outdoor: return "figure.run"
            }
        }

        var showsDistance: Bool { self != .strength }
    }

    private var activity: Activity<QuantivitaWorkoutAttributes>?
    private var state: QuantivitaWorkoutAttributes.ContentState?
    private var lastPush = Date.distantPast
    private var heartRateSubscription: AnyCancellable?

    private init() {
        heartRateSubscription = PhoneWorkoutMirroringService.shared.$currentHeartRateBpm
            .removeDuplicates()
            .sink { [weak self] bpm in
                Task { @MainActor in self?.setHeartRate(bpm) }
            }
    }

    /// Starts the activity for workout `id`, or re-adopts one that survived an app relaunch.
    func start(id: String, kind: Kind, title: String, startedAt: Date) {
        let existing = Activity<QuantivitaWorkoutAttributes>.activities
        for stray in existing where stray.attributes.workoutID != id {
            Task { await stray.end(nil, dismissalPolicy: .immediate) }
        }
        let state = QuantivitaWorkoutAttributes.ContentState(
            title: String(title.prefix(60)), timerStart: startedAt, pausedElapsed: nil, heartRate: nil, distanceMeters: nil
        )
        self.state = state
        if let current = existing.first(where: { $0.attributes.workoutID == id }) {
            activity = current
            push(force: true)
            return
        }
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        let attributes = QuantivitaWorkoutAttributes(workoutID: id, symbol: kind.symbol, showsDistance: kind.showsDistance)
        activity = try? Activity.request(
            attributes: attributes,
            content: ActivityContent(state: state, staleDate: startedAt.addingTimeInterval(12 * 3600)),
            pushType: nil
        )
    }

    func setPaused(_ paused: Bool, elapsed: TimeInterval) {
        guard var state else { return }
        if paused {
            state.pausedElapsed = elapsed
        } else {
            state.pausedElapsed = nil
            state.timerStart = Date().addingTimeInterval(-elapsed)
        }
        self.state = state
        push(force: true)
    }

    func updateDistance(_ meters: Double) {
        guard var state, abs((state.distanceMeters ?? 0) - meters) >= 10 else { return }
        state.distanceMeters = meters
        self.state = state
        push(force: false)
    }

    func updateTitle(_ title: String) {
        guard var state, state.title != title else { return }
        state.title = String(title.prefix(60))
        self.state = state
        push(force: true)
    }

    private func setHeartRate(_ bpm: Double?) {
        guard var state else { return }
        let rounded = bpm.map { Int($0.rounded()) }
        guard rounded != state.heartRate else { return }
        state.heartRate = rounded
        self.state = state
        push(force: false)
    }

    /// Ends this activity and any stray one (e.g. left over after the app was killed).
    func end() {
        activity = nil
        state = nil
        for current in Activity<QuantivitaWorkoutAttributes>.activities {
            Task { await current.end(nil, dismissalPolicy: .immediate) }
        }
    }

    /// Heart rate and distance arrive every second or so; the activity only needs a fresh
    /// value every few seconds (and ActivityKit budgets frequent updates).
    private func push(force: Bool) {
        guard let activity, let state else { return }
        let now = Date()
        guard force || now.timeIntervalSince(lastPush) >= 5 else { return }
        lastPush = now
        let content = ActivityContent(state: state, staleDate: now.addingTimeInterval(12 * 3600))
        Task { await activity.update(content) }
    }
}
