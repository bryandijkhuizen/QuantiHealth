import Foundation

/// Backs RDEditWorkoutScreen: a strength workout's name and times. Save sends only what changed,
/// to the workout's existing id. Exercises and sets are edited in Progressa.
@MainActor
final class WorkoutEditSession: ObservableObject {
    let workoutId: String
    @Published var title: String
    @Published var startTime: Date
    @Published var endTime: Date
    @Published var isSaving = false
    @Published var error: String?

    private let originalTitle: String
    private let originalStartTime: Date
    private let originalEndTime: Date

    var isDirty: Bool { title != originalTitle || startTime != originalStartTime || endTime != originalEndTime }

    init(workoutId: String, title: String, startTime: Date, endTime: Date) {
        self.workoutId = workoutId
        self.title = title; self.originalTitle = title
        self.startTime = startTime; self.originalStartTime = startTime
        self.endTime = endTime; self.originalEndTime = endTime
    }

    /// `workout.id` is the HealthKit UUID (ProgressaWorkoutLinker never changes a merged
    /// workout's own id); the server knows the row by its own id, which only ever travels as
    /// `externalWorkoutId`. Using `workout.id` here would 404 every time.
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
        return WorkoutEditSession(workoutId: workoutId, title: detail.workout.title, startTime: start, endTime: end)
    }

    func save(model: AppModel) async -> Bool {
        guard isDirty else { return true }
        isSaving = true; defer { isSaving = false }
        error = nil
        let ok = await model.updateTrainingWorkoutMeta(
            workoutId,
            title: title != originalTitle ? title : nil,
            startTime: startTime != originalStartTime ? startTime : nil,
            endTime: endTime != originalEndTime ? endTime : nil
        )
        guard ok else { error = model.message; return false }
        await model.refreshTrainingWorkouts()
        return true
    }
}
