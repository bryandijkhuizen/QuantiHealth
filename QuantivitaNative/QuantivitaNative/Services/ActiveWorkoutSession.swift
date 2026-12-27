import Foundation
import HealthKit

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
    /// Edited again while its first save was still on its way: saved once more when that
    /// save returns, as an update of the same server row rather than a second insert.
    var needsResave = false

    /// The two save flags are left out: a workout restored after the app quit mid-save must
    /// not come back with a set that looks like it is still being saved.
    private enum CodingKeys: String, CodingKey { case id, serverId, weightKg, reps, rir, side, isWarmup }

    var input: TrainingSetInput { TrainingSetInput(weightKg: weightKg, reps: reps, rir: rir, side: side, isWarmup: isWarmup) }
    var isValid: Bool { reps > 0 && weightKg >= 0 }
}

/// Validation for the inline kg/reps/RIR fields on RDActiveWorkoutScreen (Deel C "Sets
/// invullen op de iPhone") — kept free of SwiftUI so it's unit testable. Per spec: kg
/// 0–500, reps 0–100 whole numbers, RIR 0–10 in steps of 0.5; invalid input is reported,
/// never silently clamped or discarded. Accepts both "," and "." as the decimal separator.
enum ActiveSetFieldValidation {
    /// A plain-String-failure Result lookalike — Swift's own Result requires Failure: Error,
    /// which a bare validation message has no reason to conform to.
    enum Outcome<Success> {
        case success(Success)
        case failure(String)

        var value: Success? {
            if case .success(let value) = self { return value }
            return nil
        }
    }

    static func parseDecimal(_ raw: String) -> Double? {
        Double(raw.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: "."))
    }

    /// `Int(_:)` traps on NaN, infinity and anything outside Int's range, which a long
    /// enough string of digits in a number field produces.
    static func wholeNumber(_ value: Double) -> Int? {
        guard value.isFinite, abs(value) <= 1_000_000 else { return nil }
        return Int(value)
    }

    static func format(_ value: Double) -> String {
        value.truncatingRemainder(dividingBy: 1) == 0
            ? "\(Int(value))"
            : value.formatted(.number.precision(.fractionLength(0...1)))
    }

    static func validatedKg(_ raw: String) -> Outcome<Double> {
        guard let value = parseDecimal(raw) else { return .failure("Enter a number") }
        guard (0...500).contains(value) else { return .failure("0–500 kg") }
        return .success(value)
    }

    static func validatedReps(_ raw: String) -> Outcome<Int> {
        guard let value = parseDecimal(raw) else { return .failure("Whole number") }
        guard value == value.rounded() else { return .failure("Whole numbers only") }
        guard (0...100).contains(value) else { return .failure("0–100 reps") }
        return .success(Int(value))
    }

    /// RIR is optional — an empty field clears it rather than failing validation.
    static func validatedRir(_ raw: String) -> Outcome<Double?> {
        let trimmed = raw.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty { return .success(nil) }
        guard let value = parseDecimal(trimmed) else { return .failure("Enter a number") }
        guard (0...10).contains(value) else { return .failure("0–10 RIR") }
        guard (value * 2).rounded() == value * 2 else { return .failure("Steps of 0.5") }
        return .success(value)
    }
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
    @Published var workout: TrainingWorkout? { didSet { persist(); pushWatchSnapshot() } }
    @Published var startedAt = Date()
    // didSet fires for in-place mutations too (`exercises[i].sets[j] = ...`), not just whole
    // reassignment, so every set/exercise edit anywhere in the flow gets persisted for free.
    @Published var exercises: [ActiveExercise] = [] { didSet { persist(); pushWatchSnapshot() } }
    @Published var restEndDate: Date?
    @Published var error: String?
    /// Set instead of `error` for the one case that gets its own sheet (Resume/Finish/Discard/
    /// Cancel) rather than plain error text — dec11 handoff problem 3.
    @Published var conflict: ActiveWorkoutConflict?

    // Set once a workout actually starts (see `start`), so a watch-originated event that
    // arrives later — possibly while this screen isn't even on screen — still has a model to
    // write the set through. Weak: this session never needs to keep AppModel alive.
    private weak var model: AppModel?

    private static let snapshotKey = "activeWorkoutSession.snapshot"

    init() {
        // Registering here (rather than only while RDActiveWorkoutScreen is visible) means a
        // set logged on the watch is applied as soon as it arrives, not only while the user
        // happens to be looking at Workout in progress on the iPhone too.
        WorkoutLinkMessenger.shared.addEventHandler { [weak self] event in
            if let loggedSet = WatchLoggedSetEvent.decode(from: event) {
                Task { @MainActor in self?.applyWatchLoggedSet(loggedSet) }
            } else if let nextExercise = WatchNextExerciseEvent.decode(from: event) {
                Task { @MainActor in self?.applyWatchNextExercise(nextExercise) }
            } else if let startRequest = WatchStartWorkoutRequest.decode(from: event) {
                Task { @MainActor in await self?.applyWatchStartRequest(startRequest) }
            } else if let startRest = WatchStartRestEvent.decode(from: event) {
                Task { @MainActor in self?.startRest(seconds: startRest.seconds) }
            }
        }
    }

    /// Lets a watch-initiated "Strength"/"Run" tap create a real workout even before the
    /// user has tapped Start on the iPhone itself — `start(title:model:)` only captures
    /// `model` once a workout actually begins, which is too late for this. Safe to call
    /// repeatedly; harmless once a workout is already active.
    func attachModel(_ model: AppModel) {
        self.model = model
    }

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
        WorkoutLiveActivityController.shared.start(
            id: snapshot.workout.id, kind: .strength, title: snapshot.workout.title, startedAt: snapshot.startedAt
        )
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
        self.model = model
        error = nil
        conflict = nil
        let created: TrainingWorkout?
        do {
            created = try await model.createTrainingWorkout(title: title)
        } catch let apiError as APIError {
            // activeWorkoutConflict is the server-side version of the same situation the
            // guard above handles locally: there's already an active workout, just one this
            // device's own local state doesn't know about (a cleared/reinstalled app, or a
            // workout finished on another device). Shown as a dedicated sheet with real
            // actions (Resume/Finish/Discard), not raw error text — dec11 handoff problem 3.
            if case .activeWorkoutConflict(let activeWorkoutConflict) = apiError {
                self.conflict = activeWorkoutConflict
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
        WorkoutLiveActivityController.shared.start(id: created.id, kind: .strength, title: created.title, startedAt: startedAt)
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
        let exercise = exercises[exerciseIndex]
        await commitSet(id: exercise.sets[setIndex].id) { [workout] draft in
            if let serverId = draft.serverId {
                return await model.updateTrainingSet(serverId, set: draft.input)?.id
            }
            guard let workout else { return nil }
            return await model.addTrainingSet(
                workoutId: workout.id, exerciseId: exercise.exerciseId, exerciseBlockId: exercise.id, set: draft.input
            )?.id
        }
    }

    /// Saves one set through `save`, which returns the server id (nil when the write failed).
    /// A set that is edited again while its first save is still under way is not inserted a
    /// second time: it is marked and saved once more, as an update, when that save returns.
    /// Looks the set up by id on both sides of the wait, since rows can be added or removed.
    func commitSet(id: UUID, save: (ActiveSetDraft) async -> String?) async {
        guard let start = locateSet(id) else { return }
        let draft = exercises[start.exercise].sets[start.set]
        guard draft.isValid else { return }
        if draft.isSaving {
            exercises[start.exercise].sets[start.set].needsResave = true
            return
        }
        exercises[start.exercise].sets[start.set].isSaving = true
        let savedId = await save(draft)
        guard let end = locateSet(id) else { return }
        exercises[end.exercise].sets[end.set].isSaving = false
        if let savedId { exercises[end.exercise].sets[end.set].serverId = savedId }
        guard exercises[end.exercise].sets[end.set].needsResave else { return }
        exercises[end.exercise].sets[end.set].needsResave = false
        // Without a server row the retry would be the second insert this guards against.
        if savedId != nil { await commitSet(id: id, save: save) }
    }

    private func locateSet(_ id: UUID) -> (exercise: Int, set: Int)? {
        for (exerciseIndex, exercise) in exercises.enumerated() {
            if let setIndex = exercise.sets.firstIndex(where: { $0.id == id }) { return (exerciseIndex, setIndex) }
        }
        return nil
    }

    func startRest(seconds: TimeInterval = 90) {
        restEndDate = Date().addingTimeInterval(seconds)
        persist()
    }

    /// The workout as the log should show it the moment Finish is tapped, before the
    /// server round trip: only sets that were actually saved, empty or not.
    func finishedWorkoutSnapshot(endedAt: Date = .now) -> Workout? {
        guard let workout else { return nil }
        let exercises = self.exercises.map { exercise in
            ProgressaExercise(
                id: exercise.id, name: exercise.name, muscleGroup: exercise.muscleGroup,
                sets: exercise.sets.filter { $0.serverId != nil }.map { set in
                    ProgressaSet(totalWeightKg: set.weightKg, weightKg: set.weightKg, reps: set.reps, rir: set.rir, side: set.side, isWarmup: set.isWarmup, createdAt: nil)
                }
            )
        }
        let volume = totalVolumeKg
        return Workout(
            id: "progressa:\(workout.id)", source: "progressa", externalWorkoutId: workout.id,
            title: workout.title, startTime: startedAt,
            durationMinutes: max(0, endedAt.timeIntervalSince(startedAt) / 60), energyKcal: 0, typeCode: 5,
            progressaWorkoutTitle: workout.title,
            progressaDetails: ProgressaDetails(
                exerciseCount: exercises.count, totalSets: totalSetsLogged, totalVolumeKg: volume,
                hasVolumeData: volume > 0, exercises: exercises
            )
        )
    }

    func reset() {
        // isActive first, same reasoning as start(): persist() checks it before writing, so
        // clearing the other fields below can't resurrect a snapshot of the just-finished workout.
        isActive = false
        WorkoutLiveActivityController.shared.end()
        UserDefaults.standard.removeObject(forKey: Self.snapshotKey)
        workout = nil
        exercises = []
        restEndDate = nil
        error = nil
        model = nil
        WorkoutLinkMessenger.shared.updateSessionSnapshot { snapshot in
            snapshot.workoutTitle = nil; snapshot.exerciseId = nil; snapshot.exerciseName = nil
            snapshot.setNumber = nil; snapshot.setTotal = nil; snapshot.lastSetLabel = nil
        }
    }

    /// "Discard it" from the Workout in progress card/sheet — deletes the workout (Progressa
    /// row + any Quantivita-written HKWorkout, via the same deleteTrainingWorkout the manual
    /// delete flow already uses) rather than just abandoning it locally, so it doesn't keep
    /// blocking the next Start via the one-active-workout-per-user constraint.
    func discard(model: AppModel) async {
        guard let workoutId = workout?.id else { reset(); return }
        await model.deleteTrainingWorkout(workoutId)
        reset()
    }

    /// The active-workout-conflict sheet's 3 real actions (dec11 handoff problem 3), all
    /// acting directly on `conflict.workoutId` — this device's local session never had any
    /// draft state for it (that's exactly why the conflict happened: `start()`'s own
    /// already-active guard only catches a workout THIS device's session already knows
    /// about, so reaching the server at all means it doesn't).

    /// "Resume workout": adopts the conflicting workout as this session's active one, with
    /// no sets/exercises yet — there's no endpoint to fetch an existing workout's logged
    /// sets, so previously-logged sets won't reappear here, only new ones from this point.
    /// Flagged as a known limitation rather than built around silently.
    func resumeConflicting(model: AppModel) {
        guard let conflict else { return }
        self.model = model
        let startedAtDate = conflict.startedAt ?? Date()
        let iso = ISO8601DateFormatter().string(from: startedAtDate)
        workout = TrainingWorkout(id: conflict.workoutId, title: conflict.title ?? "Workout", startTime: iso, createdAt: iso)
        startedAt = startedAtDate
        exercises = []
        restEndDate = nil
        error = nil
        self.conflict = nil
        isActive = true
    }

    func finishConflicting(model: AppModel) async {
        guard let conflict else { return }
        await model.finishTrainingWorkout(conflict.workoutId)
        self.conflict = nil
    }

    func discardConflicting(model: AppModel) async {
        guard let conflict else { return }
        await model.deleteTrainingWorkout(conflict.workoutId)
        self.conflict = nil
    }

    /// Deel C "Sync iPhone ↔ watch": whenever the active workout's first (current) exercise
    /// or its set count changes, relay what the watch's Active/Log set screens show —
    /// exercise name, "Set N of M", and the last-time text for the set about to be logged.
    /// "M" has no fixed meaning here since Quantivita sets aren't capped upfront: this uses
    /// the count of sets logged last time as the natural reference, falling back to just the
    /// set being entered now if there's no history for this exercise yet.
    private func pushWatchSnapshot() {
        guard isActive, let workout, let active = exercises.first else { return }
        let loggedCount = active.sets.filter { $0.serverId != nil }.count
        WorkoutLinkMessenger.shared.updateSessionSnapshot { snapshot in
            snapshot.workoutTitle = workout.title
            snapshot.exerciseId = active.exerciseId
            snapshot.exerciseName = active.name
            snapshot.setNumber = loggedCount + 1
            snapshot.setTotal = max(active.previousSets.count, loggedCount + 1)
            snapshot.lastSetLabel = active.previousSets.indices.contains(loggedCount) ? active.previousSets[loggedCount] : active.previousSets.last
        }
    }

    /// Applies a set logged on the watch's Log Set screen (Deel C screen 31) to the matching
    /// exercise here, then commits it through the same AppModel write path as a set entered
    /// on the iPhone. `clientId` dedup (see WatchLoggedSetEvent) means a retried delivery of
    /// the same event is a no-op rather than a second set.
    private func applyWatchLoggedSet(_ event: WatchLoggedSetEvent) {
        guard let workout, workout.id == event.workoutId, let model else { return }
        guard let exerciseIndex = exercises.firstIndex(where: { $0.exerciseId == event.exerciseId }) else { return }
        guard !exercises[exerciseIndex].sets.contains(where: { $0.id == event.clientId }) else { return }
        exercises[exerciseIndex].sets.append(ActiveSetDraft(id: event.clientId, weightKg: event.weightKg, reps: event.reps, rir: event.rir))
        let setIndex = exercises[exerciseIndex].sets.count - 1
        Task { await commitSet(exerciseIndex: exerciseIndex, setIndex: setIndex, model: model) }
    }

    /// "Next exercise" tapped on the watch's Pause/End screen — rotates the current
    /// (first) exercise to the back, promoting whichever was next. No-op with fewer than
    /// two exercises; there's nothing to rotate to.
    private func applyWatchNextExercise(_ event: WatchNextExerciseEvent) {
        guard let workout, workout.id == event.workoutId, exercises.count > 1 else { return }
        exercises.append(exercises.removeFirst())
    }

    /// "Strength"/"Run" tapped on the watch's Start screen: create the real Quantivita
    /// workout the same way the iPhone's own Start button does. `start(title:model:)`
    /// already wakes the watch via HKHealthStore.startWatchApp(with:) carrying the real
    /// workout id once this succeeds — see WatchStartWorkoutRequest — so there's nothing
    /// further to send back here even on failure; the watch's own timeout covers that case
    /// by falling back to an unlinked local session.
    private func applyWatchStartRequest(_ request: WatchStartWorkoutRequest) async {
        guard let model, !isActive else { return }
        // Only strength becomes a Quantivita strength workout. A run the watch asks for used to be
        // started here as an indoor strength session; the watch now records a run by itself, outdoors.
        guard request.activityTypeRaw == HKWorkoutActivityType.traditionalStrengthTraining.rawValue else { return }
        await start(title: request.title, model: model)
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
