#if DEBUG
import Foundation

/// Made-up data behind `--watch-preview`, to look at the screens without a phone, sensors or an account.
/// `--strength`, `--run`, `--passive` and `--summary` choose what is going on.
@MainActor
enum WatchPreview {
    static let isActive = has("--watch-preview")
    private static func has(_ argument: String) -> Bool { ProcessInfo.processInfo.arguments.contains(argument) }
    private static let link = PreviewTransport()

    static func makeModel() -> WatchSessionModel {
        let defaults = UserDefaults(suiteName: "progressa.watch-preview")!
        defaults.removePersistentDomain(forName: "progressa.watch-preview")
        let alerts = WatchRestAlerts()
        alerts.isAwake = { true } // no question about notifications over the screens
        return WatchSessionModel(transport: link, recorder: PreviewRecorder(), alerts: alerts, defaults: defaults)
    }

    static func start(_ model: WatchSessionModel) {
        Task {
            await model.launched()
            link.onPacket(.state(state()), nil)
            if has("--strength") || has("--passive") { await model.recordHere(); model.rest.start(seconds: 75) }
            if has("--run") { await model.startOutdoor(.run, title: "Easy run", target: "8 km · Zone 2") }
            if has("--summary") { await model.recordHere(); await model.finish() }
        }
    }

    private static func state() -> PhoneState {
        func sets(_ values: [(Double?, Int, Double?)]) -> [WatchSet] { values.map { WatchSet(id: WatchLinkID.new(), values: SetValues(weightKg: $0.0, reps: $0.1, rir: $0.2)) } }
        var warmup = SetValues(weightKg: 40, reps: 10)
        warmup.isWarmup = true
        let bench = WatchExercise(id: "bench", exerciseId: "bench", name: "Bench Press", muscleGroup: "chest",
                                  sets: [WatchSet(id: "warm", values: warmup)] + sets([(80, 8, 2), (82.5, 7, 1.5)]), previous: [warmup] + sets([(80, 8, 2), (80, 7, 1), (77.5, 8, 1)]).map(\.values))
        let dips = WatchExercise(id: "dips", exerciseId: "dips", name: "Dips", muscleGroup: "chest", weightType: .bodyweight, previous: sets([(nil, 12, nil)]).map(\.values))
        let row = WatchExercise(id: "row", exerciseId: "row", name: "Seated Cable Row", muscleGroup: "back", previous: sets([(65, 10, 2)]).map(\.values))
        var state = PhoneState(sentAt: .now, userId: "preview")
        state.settings.changedAt = .now
        state.settings.watchHasControls = !has("--passive")
        state.planned = [
            WatchPlannedSession(id: "p1", date: .now, title: "Push Day", subtitle: "Strength base · week 2", activity: .strength, exercises: [bench, dips]),
            WatchPlannedSession(id: "p2", date: .now, title: "Easy run", subtitle: "Half marathon · week 5", activity: .run, target: "8 km · Zone 2"),
        ]
        state.recentExercises = [bench, dips, row]
        if has("--strength") || has("--passive") || has("--summary") {
            state.workout = WatchActiveWorkout(id: "now", activity: .strength, title: "Push Day", startedAt: .now.addingTimeInterval(-1_260), exercises: [bench, dips], unloggedSets: 1)
        }
        return state
    }
}

@MainActor
private final class PreviewTransport: WatchTransport {
    let isReachable = true, isCounterpartInstalled = true
    var onPacket: (WatchPacket, ((WatchPacket) -> Void)?) -> Void = { _, _ in }
    var onChange: () -> Void = {}
    func send(_ packet: WatchPacket, reply: ((WatchPacket?) -> Void)?) {}
    func queue(_ packet: WatchPacket) -> Bool { true }
    func publish(_ packet: WatchPacket) {}
}

@MainActor
private final class PreviewRecorder: WatchRecording {
    var live: WatchLive?
    var onLive: () -> Void = {}
    var onEnded: (WatchRecordingResult) -> Void = { _ in }

    func start(_ request: WatchRecordingRequest) async throws {
        live = WatchLive(workoutId: request.workoutId, activity: request.activity, date: .now, activeSeconds: 1_452, isPaused: false, heartRate: 132,
                         heartRateDate: .now, distanceMeters: request.activity == .strength ? nil : 4_310, energyKcal: 214)
    }
    func recover(_ request: WatchRecordingRequest) async -> Bool { false }
    func setPaused(_ paused: Bool) { live?.isPaused = paused; onLive() }
    func finish(_ request: WatchRecordingRequest, at end: Date, details: WatchRecordingDetails) async -> WatchRecordingResult {
        WatchRecordingResult(workoutId: request.workoutId, healthUUID: UUID(), activity: request.activity, start: request.startedAt, end: end, activeSeconds: live?.activeSeconds ?? 0,
                             energyKcal: 214, distanceMeters: live?.distanceMeters, averageHeartRate: 124, maxHeartRate: 158)
    }
    func discard() async { live = nil }
    func delete(_ recordings: [UUID]) async {}
}
#endif
