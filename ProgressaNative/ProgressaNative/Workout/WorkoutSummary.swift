import Foundation

/// What the finish screen shows about a workout.
struct WorkoutSummary: Equatable {
    struct Record: Equatable, Identifiable {
        let name: String
        let weightKg: Double
        let reps: Int
        var id: String { name }
    }

    let seconds: TimeInterval
    let volumeKg: Double
    let exerciseCount: Int
    let setCount: Int
    /// Exercises lifted heavier than ever before; empty for exercises without history.
    let records: [Record]

    init(workout: ProgressaWorkout, endedAt: Date, history: [ProgressaSetStat]) {
        seconds = max(0, endedAt.timeIntervalSince(workout.startedAt ?? endedAt))
        volumeKg = Self.volumeKg(of: workout)
        exerciseCount = workout.exercises.count
        setCount = workout.totalSets
        var before: [String: Double] = [:]
        for row in history where row.workoutId != workout.id && row.effectiveDate < workout.createdAt {
            if let weight = row.weightKg { before[row.exerciseId] = max(before[row.exerciseId] ?? 0, weight) }
        }
        var records: [String: Record] = [:]
        for exercise in workout.exercises where exercise.weightType == .standard {
            guard let old = before[exercise.exerciseId], old > 0 else { continue }
            for set in exercise.sets where !set.isWarmup {
                guard let weight = set.weightKg, let reps = set.reps, reps > 0, weight > old, weight > records[exercise.exerciseId]?.weightKg ?? 0 else { continue }
                records[exercise.exerciseId] = Record(name: exercise.name, weightKg: weight, reps: reps)
            }
        }
        self.records = records.values.sorted { $0.name < $1.name }
    }

    /// Same rule as the statistics: bodyweight exercises do not count.
    static func volumeKg(of workout: ProgressaWorkout) -> Double {
        workout.exercises.filter { $0.weightType != .bodyweight }.flatMap(\.sets)
            .reduce(0) { $0 + ($1.weightKg ?? 0) * Double($1.reps ?? 0) }
    }
}
