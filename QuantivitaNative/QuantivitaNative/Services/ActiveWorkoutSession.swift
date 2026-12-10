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
    var sortOrder: Int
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
    /// When this set was actually committed to the server — nil for a draft never saved.
    /// Used to find the workout's true "last activity" time for the 12h-stale-workout prompt,
    /// since the workout's own startedAt only reflects when it began, not when it was last used.
    var committedAt: Date?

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
    /// A workout left open on the server with no matching local session (checked once at
    /// launch by checkForOrphanedWorkout) — surfaced so the UI can offer Resume/Finish
    /// instead of silently starting a second workout into the one-active-per-user conflict.
    @Published var orphanedWorkout: TrainingWorkout?
    /// A persisted workout whose last activity is more than 12h old — surfaced once at
    /// launch (instead of silently resuming) so the user can decide what to do with a
    /// session that's probably stale rather than one still actually in progress.
    @Published var staleWorkoutPrompt: StaleWorkoutPrompt?

    struct StaleWorkoutPrompt {
        let workoutTitle: String
        let lastActivityAt: Date
    }

    private static let snapshotKey = "activeWorkoutSession.snapshot"
    private static let staleThreshold: TimeInterval = 12 * 3600

    private struct Snapshot: Codable {
        let workout: TrainingWorkout
        let startedAt: Date
        let exercises: [ActiveExercise]
        let restEndDate: Date?
    }

    /// A snapshot found stale by resumeIfNeeded(), held here until the user answers the
    /// staleWorkoutPrompt (Resume/Finish/Discard) — resumeStaleWorkout()/finishStaleWorkout()/
    /// discardStaleWorkout() below all act on this rather than re-reading UserDefaults.
    private var pendingStaleSnapshot: Snapshot?

    /// The most recent set commit, or the workout's start if nothing was ever logged — the
    /// "last-set-time" the stale-workout prompt offers to finish at, since that's closer to
    /// when the user actually stopped than "now" (which could be hours after they walked away).
    private static func lastActivity(in snapshot: Snapshot) -> Date {
        snapshot.exercises.flatMap(\.sets).compactMap(\.committedAt).max() ?? snapshot.startedAt
    }

    private func apply(_ snapshot: Snapshot) {
        startedAt = snapshot.startedAt
        restEndDate = snapshot.restEndDate
        exercises = snapshot.exercises
        workout = snapshot.workout
        isActive = true
    }

    /// Safe reads for a captured (exerciseIndex, setIndex)/exerciseIndex pair — for SwiftUI
    /// Binding getters and sheet-presentation closures in RDActiveWorkoutScreen/
    /// RDSetEntryScreen, which capture a raw index when a row is built and can be
    /// re-invoked by SwiftUI's attribute graph during the same render pass that empties
    /// `exercises` (Finish/Discard/removeSet), before the row itself is torn down. A direct
    /// array subscript there traps — confirmed via a TestFlight crash (build 57): "Index out
    /// of range" inside weightBinding's getter, right after Finish workout called reset().
    /// Returns nil instead for that one stale frame; callers show a harmless placeholder.
    func exercise(at exerciseIndex: Int) -> ActiveExercise? {
        exercises.indices.contains(exerciseIndex) ? exercises[exerciseIndex] : nil
    }

    func set(exerciseIndex: Int, setIndex: Int) -> ActiveSetDraft? {
        guard let exercise = exercise(at: exerciseIndex), exercise.sets.indices.contains(setIndex) else { return nil }
        return exercise.sets[setIndex]
    }

    /// Whether a workout was left in progress last time the app quit — checked once at
    /// launch, before any session exists, to decide whether to open straight into Training
    /// mode's active workout instead of the usual Health landing tab.
    static func hasPersistedSession() -> Bool {
        UserDefaults.standard.data(forKey: snapshotKey) != nil
    }

#if DEBUG
    /// Seeds a persisted in-progress workout, via the exact same UserDefaults snapshot
    /// resumeIfNeeded() reads — not a separate test-only branch — so UI tests exercise the
    /// real resume path instead of a parallel fixture. Called from AppModel.bootstrap()'s
    /// -uiTestingActiveWorkout branch, before RDAppShell (and its session) is ever created.
    static func seedForUITesting(title: String, startedAt: Date, exercises: [ActiveExercise]) {
        let iso = ISO8601DateFormatter().string(from: startedAt)
        let workout = TrainingWorkout(id: "ui-test-workout", title: title, startTime: iso, endTime: nil, createdAt: iso)
        let snapshot = Snapshot(workout: workout, startedAt: startedAt, exercises: exercises, restEndDate: nil)
        guard let data = try? JSONEncoder().encode(snapshot) else { return }
        UserDefaults.standard.set(data, forKey: snapshotKey)
    }

    /// Undoes seedForUITesting(...) — called for every OTHER -uiTesting* launch, since the
    /// snapshot lives in UserDefaults and would otherwise leak from one simulator run into
    /// the next unrelated UI test (or a normal debug launch on the same simulator).
    static func clearPersistedSessionForUITesting() {
        UserDefaults.standard.removeObject(forKey: snapshotKey)
    }
#endif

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
        let lastActivity = Self.lastActivity(in: snapshot)
        guard Date().timeIntervalSince(lastActivity) <= Self.staleThreshold else {
            pendingStaleSnapshot = snapshot
            staleWorkoutPrompt = StaleWorkoutPrompt(workoutTitle: snapshot.workout.title, lastActivityAt: lastActivity)
            return
        }
        apply(snapshot)
    }

    /// User chose "Resume" on the stale-workout prompt: picks the session back up exactly
    /// as left, same as a normal resumeIfNeeded() would have below the 12h threshold.
    func resumeStaleWorkout() {
        guard let pendingStaleSnapshot else { return }
        apply(pendingStaleSnapshot)
        self.pendingStaleSnapshot = nil
        staleWorkoutPrompt = nil
    }

    /// User chose "Finish at <lastActivityAt>": loads the session so finish() has a workout
    /// to act on, then ends it on the server at the last-logged-set time rather than now.
    @discardableResult
    func finishStaleWorkout(model: AppModel) async -> Bool {
        guard let pendingStaleSnapshot else { return false }
        let lastActivity = Self.lastActivity(in: pendingStaleSnapshot)
        apply(pendingStaleSnapshot)
        self.pendingStaleSnapshot = nil
        staleWorkoutPrompt = nil
        return await finish(model: model, endTime: lastActivity)
    }

    /// User chose "Discard": loads the session so discard() has a workout to act on, then
    /// deletes it exactly as a normal in-progress discard would.
    @discardableResult
    func discardStaleWorkout(model: AppModel) async -> Bool {
        guard let pendingStaleSnapshot else { return false }
        apply(pendingStaleSnapshot)
        self.pendingStaleSnapshot = nil
        staleWorkoutPrompt = nil
        return await discard(model: model)
    }

    /// Call once at launch, after resumeIfNeeded(), only while no local session is active —
    /// if resumeIfNeeded() already restored one, that IS the workout the server has open,
    /// so there's nothing orphaned to find.
    func checkForOrphanedWorkout(model: AppModel) async {
        guard !isActive else { return }
        orphanedWorkout = try? await model.fetchActiveTrainingWorkout()
    }

    /// Continues the orphaned workout rather than starting a second one. Exercises already
    /// logged against it stay correctly saved server-side (they'll show once it's finished)
    /// but aren't re-fetched into this editable session — the set/exercise-block ids that
    /// would need are not exposed by the read model this app uses for history display.
    func adoptOrphaned(model: AppModel) {
        guard let orphanedWorkout else { return }
        workout = orphanedWorkout
        startedAt = ISO8601DateFormatter().date(from: orphanedWorkout.startTime) ?? Date()
        exercises = []
        restEndDate = nil
        error = nil
        isActive = true
        self.orphanedWorkout = nil
    }

    @discardableResult
    func finishOrphaned(model: AppModel) async -> Bool {
        guard let orphanedWorkout else { return false }
        do {
            _ = try await model.finishTrainingWorkout(orphanedWorkout.id)
        } catch {
            self.error = trainingFriendlyMessage("finish that workout", error: error)
            return false
        }
        self.orphanedWorkout = nil
        return true
    }

    var totalSetsLogged: Int { exercises.reduce(0) { $0 + $1.sets.filter { $0.serverId != nil }.count } }

    /// What the Today "workout in progress" card and the cross-tab resume bar show —
    /// nil whenever there's no active workout to summarize.
    struct WorkoutResumeSummary {
        let title: String
        let startedAt: Date
        let exerciseCount: Int
        let setCount: Int
        let lastSetDescription: String?
    }

    var resumeSummary: WorkoutResumeSummary? {
        guard isActive, let workout else { return nil }
        let lastExercise = exercises.last { exercise in exercise.sets.contains { $0.serverId != nil } }
        var lastSetDescription: String?
        if let lastExercise, let lastSet = lastExercise.sets.last(where: { $0.serverId != nil }) {
            lastSetDescription = "\(lastExercise.name) · \(Int(lastSet.weightKg)) kg × \(lastSet.reps)"
        }
        return WorkoutResumeSummary(
            title: workout.title, startedAt: startedAt,
            exerciseCount: exercises.count, setCount: totalSetsLogged,
            lastSetDescription: lastSetDescription
        )
    }

    /// The live elapsed time shown on the Today card and the cross-tab resume bar — always
    /// computed from `startedAt`, never from a separately-ticking counter, so it stays
    /// correct across app restarts and backgrounding instead of drifting or resetting.
    static func elapsedSeconds(startedAt: Date, now: Date = .now) -> Int {
        max(0, Int(now.timeIntervalSince(startedAt)))
    }

    // Warm-up sets are deliberately excluded here (and from bestEstimated1RM below) — they
    // don't represent working effort, so counting them would inflate volume/PR tracking.
    var totalVolumeKg: Double {
        exercises.reduce(0.0) { total, exercise in
            total + exercise.sets.filter { $0.serverId != nil && !$0.isWarmup }.reduce(0.0) { $0 + $1.weightKg * Double($1.reps) }
        }
    }

    /// The heaviest estimated 1RM (Epley) among an exercise's committed, non-warm-up sets so
    /// far this workout — nil while there are none yet.
    func bestEstimated1RM(exerciseIndex: Int) -> Double? {
        guard exercises.indices.contains(exerciseIndex) else { return nil }
        let committed = exercises[exerciseIndex].sets.filter { $0.serverId != nil && !$0.isWarmup }
        guard !committed.isEmpty else { return nil }
        return committed.map { epley1RM(weight: $0.weightKg, reps: $0.reps) }.max()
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
        } catch {
            self.error = trainingFriendlyMessage("start the workout", error: error)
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

    /// The new block's position in the workout: one past whatever is already there, not just
    /// `exercises.count` — those only coincide while nothing is ever removed from the array.
    static func nextSortOrder(after exercises: [ActiveExercise]) -> Int {
        (exercises.map(\.sortOrder).max() ?? -1) + 1
    }

    func addExercise(_ option: TrainingExerciseOption, model: AppModel, history: [Workout]) async {
        guard let workout else { return }
        error = nil
        guard let result = await model.addTrainingExercise(
            workoutId: workout.id, exerciseId: option.id, sortOrder: Self.nextSortOrder(after: exercises), sets: []
        ) else {
            // Nothing is added to `exercises` on failure (below), so unlike the set/finish
            // errors there is nothing local to say is "kept" here — just ask to retry.
            error = "Couldn't add \(option.name). Try again."
            return
        }
        var exercise = ActiveExercise(
            id: result.block.id, exerciseId: option.id, name: option.name, weightType: option.weightType,
            muscleGroup: option.primaryMuscleName, sortOrder: result.block.sortOrder
        )
        exercise.previousSets = Self.previousSets(for: option.name, in: history)
        exercises.append(exercise)
    }

    /// Builds a set with every value already filled in, from the Add/Edit set sheet — pulled
    /// out as its own pure step so it's testable without the network call `addSet` makes.
    static func makeSetDraft(weightKg: Double, reps: Int, rir: Double?, side: String?, isWarmup: Bool) -> ActiveSetDraft {
        var draft = ActiveSetDraft()
        draft.weightKg = weightKg
        draft.reps = reps
        draft.rir = rir
        draft.side = side
        draft.isWarmup = isWarmup
        return draft
    }

    func addSet(exerciseIndex: Int, weightKg: Double, reps: Int, rir: Double?, side: String?, isWarmup: Bool, model: AppModel) async {
        guard exercises.indices.contains(exerciseIndex) else { return }
        exercises[exerciseIndex].sets.append(Self.makeSetDraft(weightKg: weightKg, reps: reps, rir: rir, side: side, isWarmup: isWarmup))
        await commitSet(exerciseIndex: exerciseIndex, setIndex: exercises[exerciseIndex].sets.count - 1, model: model)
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
        workoutSaveLog.notice("commitSet: saved locally (exercise \(exerciseIndex), set \(setIndex)), starting sync (hasServerId \(draft.serverId != nil))")
        let saved: TrainingSetRecord?
        if let serverId = draft.serverId {
            saved = await model.updateTrainingSet(serverId, set: draft.input)
        } else if let workout {
            saved = await model.addTrainingSet(workoutId: workout.id, exerciseId: exercises[exerciseIndex].exerciseId, exerciseBlockId: exercises[exerciseIndex].id, set: draft.input)
        } else {
            saved = nil
        }
        workoutSaveLog.notice("commitSet: sync \(saved != nil ? "succeeded" : "failed") for exercise \(exerciseIndex), set \(setIndex)")
        guard exercises.indices.contains(exerciseIndex), exercises[exerciseIndex].sets.indices.contains(setIndex) else {
            workoutSaveLog.notice("commitSet: exercise/set no longer present after sync, skipping UI update (exercise \(exerciseIndex), set \(setIndex))")
            return
        }
        exercises[exerciseIndex].sets[setIndex].isSaving = false
        if let saved {
            exercises[exerciseIndex].sets[setIndex].serverId = saved.id
            exercises[exerciseIndex].sets[setIndex].committedAt = Date()
        }
    }

    func startRest(seconds: TimeInterval = 90) {
        restEndDate = Date().addingTimeInterval(seconds)
        persist()
    }

    /// Ends the SAME workout row on the server (end_time), so Progressa stops showing it as
    /// in progress, then clears the local session. On failure the local session is left
    /// exactly as it was — isActive stays true, the snapshot is untouched — so nothing is
    /// lost and the caller can show `error` with a Retry that just calls this again.
    @discardableResult
    func finish(model: AppModel, endTime: Date = .now) async -> Bool {
        guard let workout else { return false }
        workoutSaveLog.notice("finish: starting sync for workout \(workout.id, privacy: .public)")
        error = nil
        let updated: TrainingWorkout?
        do {
            updated = try await model.finishTrainingWorkout(workout.id, endTime: endTime)
        } catch {
            self.error = trainingFriendlyMessage(
                "finish the workout", error: error,
                kept: "Your workout is kept on this device and will sync when it can."
            )
            return false
        }
        // Confirm the response actually carries end_time before showing "Workout complete" —
        // this is the one write that stops Progressa showing it as still running, so a
        // response that silently didn't set it must not be treated as success.
        guard updated?.endTime != nil else {
            self.error = "Couldn't confirm the workout finished. Your workout is kept on this device and will sync when it can."
            workoutSaveLog.error("finish: server confirmed no end_time for workout \(workout.id, privacy: .public)")
            return false
        }
        workoutSaveLog.notice("finish: sync confirmed, clearing local session (exercises count \(self.exercises.count))")
        reset()
        workoutSaveLog.notice("finish: local session cleared, UI should now pop to Today")
        return true
    }

    /// Discards the workout: deletes the row entirely (there's no separate "discarded"
    /// status column — Progressa's own in-progress check is just start_time/end_time — so
    /// deleting it is exactly as effective and reuses the existing delete endpoint). Clears
    /// the local session only once the server confirms, same reasoning as finish() above.
    @discardableResult
    func discard(model: AppModel) async -> Bool {
        guard let workout else { reset(); return true }
        error = nil
        do {
            try await model.discardTrainingWorkout(workout.id)
        } catch {
            self.error = trainingFriendlyMessage(
                "discard the workout", error: error,
                kept: "It's kept on this device; discard again once you're back online."
            )
            return false
        }
        reset()
        return true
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
