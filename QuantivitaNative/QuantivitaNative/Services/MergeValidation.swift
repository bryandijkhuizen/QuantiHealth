import Foundation

/// Pure validation for the Merge Center's selection (dec11 handoff part 2, item 3): "Merge N
/// activities" needs at least two activities, all the same type, with no two overlapping in
/// time; a gap of more than two hours between consecutive activities is a warning, not a
/// block. Pulled out of RDMergeCenterScreen so it's unit-testable without SwiftUI.
enum MergeValidation {
    static func end(_ workout: Workout) -> Date {
        workout.startTime.addingTimeInterval((workout.elapsedDurationMinutes ?? workout.durationMinutes) * 60)
    }

    static func isValidSelection(_ workouts: [Workout]) -> Bool {
        guard workouts.count >= 2 else { return false }
        guard Set(workouts.map(\.typeCode)).count == 1 else { return false }
        let sorted = workouts.sorted { $0.startTime < $1.startTime }
        for (a, b) in zip(sorted, sorted.dropFirst()) {
            if end(a) > b.startTime { return false }
        }
        return true
    }

    static func hasLongGap(_ workouts: [Workout], threshold: TimeInterval = 2 * 3600) -> Bool {
        let sorted = workouts.sorted { $0.startTime < $1.startTime }
        return zip(sorted, sorted.dropFirst()).contains { a, b in b.startTime.timeIntervalSince(end(a)) > threshold }
    }
}
