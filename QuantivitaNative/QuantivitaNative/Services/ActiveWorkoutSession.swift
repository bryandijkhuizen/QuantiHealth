import Foundation

/// One exercise block within the in-progress workout, and the sets logged against it so
/// far — mirrors the server rows (TrainingExerciseBlock/TrainingSetRecord) but keeps
/// unsaved draft state (weight/reps typed, not yet committed) alongside them.
struct ActiveExercise: Identifiable, Codable {
    let id: String // workout_exercise_blocks id
    var exerciseId: String
    var name: String
    var weightType: String
    var muscleGroup: String?
    var sets: [ActiveSetDraft] = []
    /// Best-effort "last time" sets for this exercise name, read from training history —
    /// nil when the exercise has never been logged before.
    var previousSets: [String] = []
}

struct ActiveSetDraft: Identifiable, Equatable, Codable {
    var id = UUID()
    var serverId: String?
    var weightKg: Double = 0
    var reps: Int = 0
    var rir: Double?
    var side: String?
    var isWarmup = false
    var isSaving = false

    var input: TrainingSetInput { TrainingSetInput(weightKg: weightKg, reps: reps, rir: rir, side: side, isWarmup: isWarmup) }
    var isValid: Bool { reps > 0 && weightKg >= 0 }
}

/// The single in-progress workout, shared across TrainingToday → ActiveWorkout →
/// AddExercise → SetEntry → FinishWorkout via @EnvironmentObject so the state survives
/// pushing between those screens. Owns both the local draft state and the calls into
/// AppModel's /training/* write endpoints that persist it as a real Progressa workout.
/// Moved here from the old UI's ActiveWorkoutFlowViews.swift in Fase 6 — this is
/// service/session state, not a View, so it survives the old UI's removal.
@MainActor
final class ActiveWorkoutSession: ObservableObject {
    @Published var isActive = false
    @Published var workout: TrainingWorkout? { didSet { persist() } }
    @Published var startedAt = Date()
    // didSet fires for in-place mutations too (`exercises[i].sets[j] = ...`), not just whole
    // reassignment, so every set/exercise edit anywhere in the flow gets persisted for free.
    @Published var exercises: [ActiveExercise] = [] { didSet { persist() } }
    @Published var restEndDate: Date?
    @Published var error: String?

    private static let snapshotKey = "activeWorkoutSession.snapshot"

    private struct Snapshot: Codable {
        let workout: TrainingWorkout
        let startedAt: Date
        let exercises: [ActiveExercise]
        let restEndDate: Date?
    }

    /// Whether a workout was left in progress last time the app quit — checked once at
    /// launch, before any session exists, to decide whether to open straight into Training
    /// mode's active workout instead of the usual Health landing tab.
    static func hasPersistedSession() -> Bool {
        UserDefaults.standard.data(forKey: snapshotKey) != nil
    }

    /// Title/start time of a workout left in progress, without instantiating a session —
    /// lets a screen that doesn't own one (e.g. Health mode's Today, which has no
    /// ActiveWorkoutSession of its own) show a "resume" card for it.
    static func persistedSummary() -> (title: String, startedAt: Date)? {
        guard let data = UserDefaults.standard.data(forKey: snapshotKey),
              let snapshot = try? JSONDecoder().decode(Snapshot.self, from: data) else { return nil }
        return (snapshot.workout.title, snapshot.startedAt)
    }

    private func persist() {
        guard isActive, let workout else { return }
        let snapshot = Snapshot(workout: workout, startedAt: startedAt, exercises: exercises, restEndDate: restEndDate)
        guard let data = try? JSONEncoder().encode(snapshot) else { return }
        UserDefaults.standard.set(data, forKey: Self.snapshotKey)
    }

    /// Resumes a workout left in progress when the app last quit, if any — call once, right
    /// after creating the session. No-op when there is nothing saved.
    func resumeIfNeeded() {
        guard let data = UserDefaults.standard.data(forKey: Self.snapshotKey),
              let snapshot = try? JSONDecoder().decode(Snapshot.self, from: data) else { return }
        startedAt = snapshot.startedAt
        restEndDate = snapshot.restEndDate
        exercises = snapshot.exercises
        workout = snapshot.workout
        isActive = true
    }

    var totalSetsLogged: Int { exercises.reduce(0) { $0 + $1.sets.filter { $0.serverId != nil }.count } }
    var totalVolumeKg: Double {
        exercises.reduce(0.0) { total, exercise in
            total + exercise.sets.filter { $0.serverId != nil }.reduce(0.0) { $0 + $1.weightKg * Double($1.reps) }
        }
    }

    func start(title: String, model: AppModel) async {
        // The header's "+" and the Today "Start workout" button both call this with no
        // guard of their own, so a second tap while a workout is already active (e.g.
        // after navigating back to Today mid-workout) would otherwise try to create a
        // second row for the same user and hit the DB's one-active-workout-per-user
        // constraint — a confusing 500 that then sits in `error`, shown unchanged on every
        // later screen since nothing else clears it. Already-active callers just want back
        // in, not a new workout.
        guard !isActive else { return }
        error = nil
        let created: TrainingWorkout?
        do {
            created = try await model.createTrainingWorkout(title: title)
        } catch let apiError as APIError {
            // The 409 case below is exactly the server-side version of the same situation
            // the guard above handles locally: there's already an active workout, just one
            // this device's own local state doesn't know about (a cleared/reinstalled app,
            // or a workout finished on another device). The server already composes a clean,
            // specific message ("You already have an active workout (...)") for this case —
            // show it as-is rather than wrapping the constraint-violation case in "Server
            // error 409: ...Couldn't start the workout..." noise.
            if case .server(409, let message) = apiError {
                self.error = message
            } else {
                self.error = "Couldn't start the workout. \(apiError.localizedDescription)"
            }
            return
        } catch {
            self.error = "Couldn't start the workout. \(error.localizedDescription)"
            return
        }
        guard let created else {
            error = "Couldn't start the workout. Try again."
            return
        }
        // isActive first: workout/exercises' didSet persists only once this is true, so the
        // freshly-started (still empty) workout is itself saved immediately, not just once
        // the first exercise or set is added.
        isActive = true
        workout = created
        startedAt = Date()
        exercises = []
        restEndDate = nil
        // Not awaited: starting the watch app / waiting for the mirroring handshake can take
        // a while (or time out) if the watch is asleep or unreachable, and none of that should
        // block the user from seeing their workout start. PhoneWorkoutMirroringService's own
        // @Published state (read reactively by RDActiveWorkoutScreen) reflects whatever happens
        // once this finishes, whether that's success, failure, or a silent local fallback.
        Task { await PhoneWorkoutMirroringService.shared.start(workoutId: created.id) }
    }

    /// "Repeat last": starts a new workout with the same exercises as `previous` (sets
    /// start empty — only the exercise list repeats, not the numbers).
    func startRepeatingLast(from previous: Workout, model: AppModel) async {
        await start(title: previous.title, model: model)
        guard isActive, let details = previous.progressaDetails else { return }
        for exercise in details.exercises {
            let matches = await model.searchTrainingExercises(exercise.name)
            if let match = matches.first(where: { $0.name.caseInsensitiveCompare(exercise.name) == .orderedSame }) ?? matches.first {
                await addExercise(match, model: model, history: model.displayWorkouts)
            }
        }
    }

    /// "Start workout from this" (Training plans): starts a new workout named after the plan
    /// day and adds each `PlannedExercise`, matched to the real exercise catalog by name. Sets
    /// start as empty drafts — nothing is logged until the user actually commits a set — but can
    /// be pre-seeded with the plan's target reps/RIR and/or the last logged weight for that
    /// exercise, per the two toggles on RDUseAsTemplateScreen. This makes a fully independent
    /// copy: nothing here writes back to `day` or the plan it came from.
    func startFromPlanDay(_ day: PlanDay, model: AppModel, includeTargets: Bool, includeLastTimeWeights: Bool, history: [Workout]) async {
        await start(title: day.name, model: model)
        guard isActive else { return }
        for planned in day.exercises.sorted(by: { $0.order < $1.order }) {
            let matches = await model.searchTrainingExercises(planned.exerciseName)
            guard let match = matches.first(where: { $0.name.caseInsensitiveCompare(planned.exerciseName) == .orderedSame }) ?? matches.first else { continue }
            let countBeforeAdd = exercises.count
            await addExercise(match, model: model, history: history)
            // addExercise only appends on success; if the server call failed, exercises.count
            // is unchanged — fall through without touching whatever exercise happened to be last.
            guard exercises.count > countBeforeAdd, let exerciseIndex = exercises.indices.last else { continue }
            let lastWeight = includeLastTimeWeights ? Self.lastTopWeight(for: planned.exerciseName, in: history) : nil
            for _ in 0..<max(planned.targetSets, 0) {
                var draft = ActiveSetDraft()
                if includeTargets {
                    draft.reps = planned.repRangeLow
                    draft.rir = planned.targetRIR.map(Double.init)
                }
                if let lastWeight { draft.weightKg = lastWeight }
                exercises[exerciseIndex].sets.append(draft)
            }
        }
    }

    func addExercise(_ option: TrainingExerciseOption, model: AppModel, history: [Workout]) async {
        guard let workout else { return }
        guard let result = await model.addTrainingExercise(
            workoutId: workout.id, exerciseId: option.id, sortOrder: exercises.count, sets: []
        ) else {
            error = "Couldn't add \(option.name)."
            return
        }
        var exercise = ActiveExercise(id: result.block.id, exerciseId: option.id, name: option.name, weightType: option.weightType, muscleGroup: option.primaryMuscleName)
        exercise.previousSets = Self.previousSets(for: option.name, in: history)
        exercises.append(exercise)
    }

    func addSet(exerciseIndex: Int) {
        guard exercises.indices.contains(exerciseIndex) else { return }
        let last = exercises[exerciseIndex].sets.last
        var draft = ActiveSetDraft()
        draft.weightKg = last?.weightKg ?? 0
        draft.reps = last?.reps ?? 0
        exercises[exerciseIndex].sets.append(draft)
    }

    func removeSet(exerciseIndex: Int, setIndex: Int, model: AppModel) async {
        guard exercises.indices.contains(exerciseIndex), exercises[exerciseIndex].sets.indices.contains(setIndex) else { return }
        let draft = exercises[exerciseIndex].sets[setIndex]
        exercises[exerciseIndex].sets.remove(at: setIndex)
        if let serverId = draft.serverId { await model.deleteTrainingSet(serverId) }
    }

    func commitSet(exerciseIndex: Int, setIndex: Int, model: AppModel) async {
        guard exercises.indices.contains(exerciseIndex), exercises[exerciseIndex].sets.indices.contains(setIndex) else { return }
        var draft = exercises[exerciseIndex].sets[setIndex]
        guard draft.isValid else { return }
        draft.isSaving = true
        exercises[exerciseIndex].sets[setIndex] = draft
        let saved: TrainingSetRecord?
        if let serverId = draft.serverId {
            saved = await model.updateTrainingSet(serverId, set: draft.input)
        } else if let workout {
            saved = await model.addTrainingSet(workoutId: workout.id, exerciseId: exercises[exerciseIndex].exerciseId, exerciseBlockId: exercises[exerciseIndex].id, set: draft.input)
        } else {
            saved = nil
        }
        guard exercises.indices.contains(exerciseIndex), exercises[exerciseIndex].sets.indices.contains(setIndex) else { return }
        exercises[exerciseIndex].sets[setIndex].isSaving = false
        if let saved { exercises[exerciseIndex].sets[setIndex].serverId = saved.id }
    }

    func startRest(seconds: TimeInterval = 90) {
        restEndDate = Date().addingTimeInterval(seconds)
        persist()
    }

    func reset() {
        // isActive first, same reasoning as start(): persist() checks it before writing, so
        // clearing the other fields below can't resurrect a snapshot of the just-finished workout.
        isActive = false
        UserDefaults.standard.removeObject(forKey: Self.snapshotKey)
        workout = nil
        exercises = []
        restEndDate = nil
        error = nil
    }

    /// Reads "last time" set values for an exercise name out of cached training history —
    /// no dedicated API, so this is a best-effort scan of already-loaded workouts.
    static func previousSets(for name: String, in history: [Workout], excluding workoutId: String? = nil) -> [String] {
        let match = history
            .filter { $0.id != workoutId }
            .sorted { $0.startTime > $1.startTime }
            .compactMap { $0.progressaDetails?.exercises.first { $0.name.caseInsensitiveCompare(name) == .orderedSame } }
            .first
        guard let match else { return [] }
        return match.sets.map { set in
            let weight = set.totalWeightKg ?? set.weightKg ?? 0
            let reps = set.reps ?? 0
            return "\(Int(weight)) × \(reps)"
        }
    }

    /// The heaviest set logged last time this exercise appeared, for pre-filling a planned
    /// session's weight fields — same history scan as `previousSets`, just reduced to a number.
    static func lastTopWeight(for name: String, in history: [Workout]) -> Double? {
        let match = history
            .sorted { $0.startTime > $1.startTime }
            .compactMap { $0.progressaDetails?.exercises.first { $0.name.caseInsensitiveCompare(name) == .orderedSame } }
            .first
        return match?.sets.compactMap { $0.totalWeightKg ?? $0.weightKg }.max()
    }
}
