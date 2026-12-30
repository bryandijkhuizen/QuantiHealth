import Combine
import Foundation

/// Everything that runs while a workout is going on, apart from the screens. The parts are separate
/// objects, so a heart beat redraws the heart rate and not the whole set table.
@MainActor
final class LiveWorkoutModel: ObservableObject {
    let rest: RestTimer
    let sets: SetEntryStore
    let outdoor: OutdoorSession
    let heartRate: LiveHeartRate
    let health: StrengthHealthSync

    private weak var model: ProgressaModel?
    private let activity: WorkoutLiveActivity
    private var subscriptions: Set<AnyCancellable> = []

    init(
        defaults: UserDefaults = .standard,
        alerts: (any RestAlerting)? = nil,
        heartRateSource: (any HeartRateSource)? = nil,
        healthStore: (any StrengthHealthStoring)? = nil,
        outdoor: OutdoorSession? = nil
    ) {
        rest = RestTimer(defaults: defaults, alerts: alerts ?? RestAlerts())
        sets = SetEntryStore(defaults: defaults)
        self.outdoor = outdoor ?? OutdoorSession()
        heartRate = LiveHeartRate(source: heartRateSource ?? HealthHeartRateSource())
        health = StrengthHealthSync(store: healthStore ?? StrengthHealthStore(), defaults: defaults)
        activity = WorkoutLiveActivity()
        sets.onSetLogged = { [weak self] in
            guard let rest = self?.rest, rest.settings.startsAfterSet else { return }
            rest.start()
        }
    }

    func attach(to model: ProgressaModel) {
        self.model = model
        sets.writer = model
        health.link = { [weak model] found, workoutId, replacing in
            await model?.linkFoundHealthSession(found, workoutId: workoutId, replacing: replacing) ?? false
        }
        // These publish just before they change; the next turn sees the new values.
        let changes: [AnyPublisher<Void, Never>] = [
            rest.$countdown.map { _ in }.eraseToAnyPublisher(), heartRate.$reading.map { _ in }.eraseToAnyPublisher(),
            outdoor.$phase.map { _ in }.eraseToAnyPublisher(), outdoor.$track.map { _ in }.eraseToAnyPublisher(),
        ]
        Publishers.MergeMany(changes).dropFirst(changes.count).receive(on: RunLoop.main)
            .sink { [weak self] in self?.update() }.store(in: &subscriptions)
    }

    // MARK: What the model reports

    func workoutsChanged() { update() }

    func timingChanged(from before: ProgressaWorkout?, to workout: ProgressaWorkout) {
        if workout.endedAt != nil, before?.isInProgress == true {
            rest.stop()
            Task { await health.finished(workout) }
        } else {
            Task { await health.timesChanged(workout) }
        }
    }

    func workoutDeleted(id: String) {
        sets.forget(workoutId: id)
        if model?.activeWorkout == nil { rest.stop() }
        Task { await health.removed(workoutId: id) }
    }

    /// The app is in front again: catch up on what could not be done before.
    func cameToFront() async {
        rest.finishIfOver(inFront: false)
        update(retry: true)
        guard let model else { return }
        if let workout = model.activeWorkout { await sets.retry(in: workout.id) }
        await health.recheck(model.workouts)
    }

    /// An outdoor recording goes on: signing in again is enough to save it.
    func signedOut() {
        rest.stop()
        sets.forgetEverything()
        health.forgetEverything()
    }

    // MARK: Finishing

    /// Ends a workout at `end`. Returns what went wrong; the workout then stays in progress.
    func finish(_ workoutId: String, at end: Date) async -> String? {
        guard let model, let start = model.workouts.first(where: { $0.id == workoutId })?.startedAt else { return "This workout is not available any more." }
        if await model.saveWorkoutTiming(id: workoutId, startedAt: start, endedAt: end) {
            sets.forget(workoutId: workoutId)
            return nil
        }
        defer { model.message = nil }
        return model.message ?? "The workout could not be finished. Try again."
    }

    func finishOutdoor(inHealth: Bool = true) async {
        await outdoor.finish { [weak model] recording in
            await model?.saveRecording(recording, inHealth: inHealth) ?? nil
        }
    }

    // MARK: Heart rate and Live Activity

    private func update(retry: Bool = false) {
        let workout = model?.activeWorkout
        heartRate.setRunning(workout != nil || outdoor.isActive)
        let now = Date()
        var items: [LiveActivityItem] = []
        if let track = outdoor.track, outdoor.isActive {
            items.append(.outdoor(id: outdoor.id, activity: outdoor.activity, track: track, isPaused: outdoor.phase != .recording, heartRate: heartRate.reading, now: now))
        }
        if let workout, let item = LiveActivityItem.strength(workout, rest: rest.countdown, heartRate: heartRate.reading, now: now) {
            items.append(item)
        }
        activity.sync(items, retry: retry)
    }

    /// Reading heart rate only works from the moment the user allows it.
    func restartHeartRate() {
        heartRate.setRunning(false)
        update()
    }
}

extension ProgressaModel: WorkoutSetWriting {
    func workout(id: String) -> ProgressaWorkout? { workouts.first { $0.id == id } }

    func logSet(_ values: SetValues, id: String, workoutId: String, blockId: String) async -> Bool {
        var input = values.input(baseKg: 0)
        input.id = id
        return await addSet(input, workoutId: workoutId, blockId: blockId, quietly: true)
    }

    func updateSet(_ input: ProgressaSetInput, workoutId: String, blockId: String, setId: String) async -> Bool {
        await updateSet(input, workoutId: workoutId, blockId: blockId, setId: setId, quietly: true)
    }
}

extension ProgressaModel {
    var lastStrengthWorkout: ProgressaWorkout? {
        workouts.first { !$0.isInProgress && $0.source != "health_import" }
    }

    /// Starts a workout with the exercises and sets of the last strength workout.
    func repeatLastWorkout() async -> String? {
        guard let last = lastStrengthWorkout else { return nil }
        if last.exercises.isEmpty { await refreshWorkout(id: last.id) }
        guard let source = workout(id: last.id), !source.exercises.isEmpty else {
            message = "The last workout has no exercises, or could not be loaded."
            return nil
        }
        let inputs = source.exercises.map { exercise in
            ProgressaExerciseInput(
                exercise: ProgressaExerciseLibraryItem(id: exercise.exerciseId, name: exercise.name, muscleGroup: exercise.muscleGroup, weightType: exercise.weightType, isBuiltin: false),
                sets: exercise.sets.map { ProgressaSetInput(weightKg: $0.addedWeightKg, reps: $0.reps, side: $0.side, isWarmup: $0.isWarmup) }.filter(\.isValidForEntry)
            )
        }
        return await createWorkout(title: source.title, createdAt: .now, exercises: inputs)
    }

    /// The recorder covers the whole app, so a plan opened from a link closes first.
    func openRecorder(_ activity: RecordingActivity, target: String?) async {
        if linkedPlan != nil {
            linkedPlan = nil
            try? await Task.sleep(for: .milliseconds(600))
        }
        live.outdoor.open(activity, target: target)
    }
}
