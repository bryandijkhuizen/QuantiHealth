import Foundation

/// Backs RDEditWorkoutScreen. Loads the editable shape (real block/set ids —
/// AppModel.fetchTrainingWorkoutDetail) into local, freely-editable state, tracks what
/// changed, and on Save applies each change against the workout's existing id: PATCH/DELETE
/// per changed row, never delete-and-recreate the workout. New exercises/sets get a local
/// temp id (prefixed "new-") until Save creates the real row; ids already on the server never
/// change shape, so a set or block can be told apart from a not-yet-saved one by that prefix
/// alone, with no separate "isNew" flag to keep in sync.
@MainActor
final class WorkoutEditSession: ObservableObject {
    struct EditableSet: Identifiable, Equatable {
        var id: String
        var weightKg: Double?
        var reps: Int?
        var rir: Double?
        var isWarmup: Bool
    }
    struct EditableExercise: Identifiable, Equatable {
        var id: String  // blockId, or "new-<uuid>" before Save
        var exerciseId: String
        var exerciseName: String
        var sets: [EditableSet]
    }

    let workoutId: String
    @Published var title: String
    @Published var startTime: Date
    @Published var endTime: Date
    @Published var exercises: [EditableExercise]
    @Published var isSaving = false
    @Published var error: String?

    private let originalTitle: String
    private let originalStartTime: Date
    private let originalEndTime: Date
    private let originalExercises: [EditableExercise]
    private var removedExerciseIds: Set<String> = []
    private var removedSetIds: Set<String> = []

    var isDirty: Bool {
        title != originalTitle || startTime != originalStartTime || endTime != originalEndTime || exercises != originalExercises || !removedExerciseIds.isEmpty
    }

    /// Internal rather than private so tests can build a session directly, without a live
    /// AppModel/network round trip through `load(workout:model:)`.
    init(workoutId: String, title: String, startTime: Date, endTime: Date, exercises: [EditableExercise]) {
        self.workoutId = workoutId
        self.title = title; self.originalTitle = title
        self.startTime = startTime; self.originalStartTime = startTime
        self.endTime = endTime; self.originalEndTime = endTime
        self.exercises = exercises; self.originalExercises = exercises
    }

    /// `workout.id` is the HealthKit UUID (ProgressaWorkoutLinker never changes a merged
    /// workout's own id); the training-write endpoints key every row by the Progressa
    /// `workouts` table's own id, which only ever travels as `externalWorkoutId`. Using
    /// `workout.id` here 404s every time (the edit screen stuck on its loading spinner,
    /// or dismissing right back out on Cancel) since no Progressa row has that id.
    static func progressaWorkoutId(for workout: Workout) -> String { workout.externalWorkoutId ?? workout.id }

    static func load(workout: Workout, model: AppModel) async -> WorkoutEditSession? {
        let workoutId = progressaWorkoutId(for: workout)
        guard let detail = await model.fetchTrainingWorkoutDetail(workoutId) else { return nil }
        let isoFormatter = ISO8601DateFormatter()
        isoFormatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        func parseDate(_ string: String?) -> Date? {
            guard let string else { return nil }
            return isoFormatter.date(from: string) ?? ISO8601DateFormatter().date(from: string)
        }
        let start = parseDate(detail.workout.startTime) ?? workout.startTime
        let end = parseDate(detail.workout.endTime) ?? start.addingTimeInterval(workout.effectiveDurationMinutes * 60)
        let exercises = detail.exercises.sorted { $0.sortOrder < $1.sortOrder }.map { exercise in
            EditableExercise(
                id: exercise.blockId, exerciseId: exercise.exerciseId, exerciseName: exercise.exerciseName,
                sets: exercise.sets.map { EditableSet(id: $0.id, weightKg: $0.weightKg, reps: $0.reps, rir: $0.rir, isWarmup: $0.isWarmup) }
            )
        }
        return WorkoutEditSession(workoutId: workoutId, title: detail.workout.title, startTime: start, endTime: end, exercises: exercises)
    }

    // MARK: - Local edits (applied to published state only; Save sends the diff)

    func setWeight(_ exerciseId: String, setId: String, value: Double?) { updateSet(exerciseId, setId) { $0.weightKg = value } }
    func setReps(_ exerciseId: String, setId: String, value: Int?) { updateSet(exerciseId, setId) { $0.reps = value } }
    func setRIR(_ exerciseId: String, setId: String, value: Double?) { updateSet(exerciseId, setId) { $0.rir = value } }
    func toggleWarmup(_ exerciseId: String, setId: String) { updateSet(exerciseId, setId) { $0.isWarmup.toggle() } }

    private func updateSet(_ exerciseId: String, _ setId: String, _ change: (inout EditableSet) -> Void) {
        guard let exIndex = exercises.firstIndex(where: { $0.id == exerciseId }),
              let setIndex = exercises[exIndex].sets.firstIndex(where: { $0.id == setId }) else { return }
        change(&exercises[exIndex].sets[setIndex])
    }

    func addSet(to exerciseId: String) {
        guard let exIndex = exercises.firstIndex(where: { $0.id == exerciseId }) else { return }
        let last = exercises[exIndex].sets.last
        exercises[exIndex].sets.append(EditableSet(id: "new-\(UUID().uuidString)", weightKg: last?.weightKg, reps: last?.reps, rir: last?.rir, isWarmup: false))
    }

    func removeSet(_ exerciseId: String, setId: String) {
        guard let exIndex = exercises.firstIndex(where: { $0.id == exerciseId }) else { return }
        exercises[exIndex].sets.removeAll { $0.id == setId }
        if !setId.hasPrefix("new-") { removedSetIds.insert(setId) }
    }

    func addExercise(_ option: TrainingExerciseOption) {
        exercises.append(EditableExercise(id: "new-\(UUID().uuidString)", exerciseId: option.id, exerciseName: option.name, sets: [EditableSet(id: "new-\(UUID().uuidString)", weightKg: nil, reps: nil, rir: nil, isWarmup: false)]))
    }

    func removeExercise(_ exerciseId: String) {
        exercises.removeAll { $0.id == exerciseId }
        if !exerciseId.hasPrefix("new-") { removedExerciseIds.insert(exerciseId) }
    }

    /// Keeps the block's existing sets — only the exercise identity on the block changes.
    func replaceExercise(_ exerciseId: String, with option: TrainingExerciseOption) {
        guard let index = exercises.firstIndex(where: { $0.id == exerciseId }) else { return }
        exercises[index].exerciseId = option.id
        exercises[index].exerciseName = option.name
    }

    func moveExercise(_ exerciseId: String, delta: Int) {
        guard let index = exercises.firstIndex(where: { $0.id == exerciseId }) else { return }
        let target = index + delta
        guard exercises.indices.contains(target) else { return }
        exercises.swapAt(index, target)
    }

    // MARK: - Save: apply the diff against this workout's existing id

    func save(model: AppModel) async -> Bool {
        isSaving = true; defer { isSaving = false }
        error = nil

        if title != originalTitle || startTime != originalStartTime || endTime != originalEndTime {
            let ok = await model.updateTrainingWorkoutMeta(
                workoutId,
                title: title != originalTitle ? title : nil,
                startTime: startTime != originalStartTime ? startTime : nil,
                endTime: endTime != originalEndTime ? endTime : nil
            )
            guard ok else { error = model.message; return false }
        }

        for blockId in removedExerciseIds {
            guard await model.deleteTrainingExerciseBlock(workoutId: workoutId, blockId: blockId) else { error = model.message; return false }
        }

        for setId in removedSetIds where !exercises.contains { $0.sets.contains { $0.id == setId } } {
            await model.deleteTrainingSet(setId)
        }

        for exercise in exercises {
            let original = originalExercises.first { $0.id == exercise.id }
            var blockId = exercise.id
            if blockId.hasPrefix("new-") {
                guard let result = await model.addTrainingExercise(
                    workoutId: workoutId, exerciseId: exercise.exerciseId, sortOrder: exercises.firstIndex { $0.id == exercise.id } ?? 0,
                    sets: exercise.sets.map { TrainingSetInput(weightKg: $0.weightKg, reps: $0.reps, rir: $0.rir, isWarmup: $0.isWarmup) }
                ) else { error = model.message; return false }
                blockId = result.block.id
                continue
            }
            if let original, original.exerciseId != exercise.exerciseId {
                guard await model.replaceTrainingExercise(workoutId: workoutId, blockId: blockId, exerciseId: exercise.exerciseId) != nil else {
                    error = model.message; return false
                }
            }
            for set in exercise.sets {
                let input = TrainingSetInput(weightKg: set.weightKg, reps: set.reps, rir: set.rir, isWarmup: set.isWarmup)
                if set.id.hasPrefix("new-") {
                    guard await model.addTrainingSet(workoutId: workoutId, exerciseId: exercise.exerciseId, exerciseBlockId: blockId, set: input) != nil else {
                        error = model.message; return false
                    }
                } else if let originalSet = original?.sets.first(where: { $0.id == set.id }), originalSet != set {
                    guard await model.updateTrainingSet(set.id, set: input) != nil else { error = model.message; return false }
                }
            }
        }

        let originalOrder = originalExercises.map(\.id)
        let currentOrder = exercises.map(\.id).filter { !$0.hasPrefix("new-") }
        if currentOrder != originalOrder.filter({ !removedExerciseIds.contains($0) }) {
            guard await model.reorderTrainingExerciseBlocks(workoutId: workoutId, blockIds: currentOrder) else { error = model.message; return false }
        }

        await model.refreshTrainingWorkouts()
        return true
    }
}
