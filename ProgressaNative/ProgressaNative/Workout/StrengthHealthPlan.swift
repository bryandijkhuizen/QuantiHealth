import Foundation
import HealthKit

/// What to do with a finished strength workout in Apple Health, so it is there exactly once.
enum StrengthHealthPlan: Equatable {
    /// Another recording (such as the Workout app on Apple Watch) covers it: link that one, write nothing.
    case link(UUID)
    /// Progressa's own entry is there with the right times.
    case keep(UUID)
    case write

    struct Candidate: Equatable {
        let uuid: UUID
        let start: Date
        let end: Date
        let isStrength: Bool
        /// Written for this Progressa workout.
        let isOwn: Bool
        /// Recorded by Progressa on the Apple Watch for this workout.
        var isWatchRecording = false
    }

    static let strengthTypes: Set<HKWorkoutActivityType> = [
        .traditionalStrengthTraining, .functionalStrengthTraining, .coreTraining, .crossTraining, .highIntensityIntervalTraining,
    ]

    /// Strava puts what was shared there in Apple Health too. That copy is not a recording.
    static func isFromStrava(_ bundleIdentifier: String) -> Bool { bundleIdentifier.hasPrefix("com.strava.") }

    static func decide(start: Date, end: Date, candidates: [Candidate]) -> StrengthHealthPlan {
        // Progressa's own watch app was asked to record exactly this workout.
        if let watch = candidates.first(where: \.isWatchRecording) { return .link(watch.uuid) }
        let duration = end.timeIntervalSince(start)
        func overlap(_ other: Candidate) -> TimeInterval { min(end, other.end).timeIntervalSince(max(start, other.start)) }
        // Half of the workout or more: a watch started a bit late still counts, a five-minute test does not.
        let other = candidates.filter { !$0.isOwn && $0.isStrength && overlap($0) > 0 && overlap($0) >= duration / 2 }
            .max { overlap($0) < overlap($1) }
        if let other { return .link(other.uuid) }
        let own = candidates.first { $0.isOwn && abs($0.start.timeIntervalSince(start)) < 2 && abs($0.end.timeIntervalSince(end)) < 2 }
        return own.map { .keep($0.uuid) } ?? .write
    }
}

extension StrengthHealthPlan.Candidate {
    init(_ workout: HKWorkout, for workoutId: String) {
        let isForThis = workout.metadata?[HKMetadataKeyExternalUUID] as? String == workoutId
        let isFromWatch = WatchHealthKeys.isWatchRecording(workout.metadata)
        self.init(uuid: workout.uuid, start: workout.startDate, end: workout.endDate,
                  isStrength: StrengthHealthPlan.strengthTypes.contains(workout.workoutActivityType) && !StrengthHealthPlan.isFromStrava(workout.sourceRevision.source.bundleIdentifier),
                  isOwn: isForThis && !isFromWatch && workout.sourceRevision.source == .default(),
                  isWatchRecording: isForThis && isFromWatch)
    }
}
