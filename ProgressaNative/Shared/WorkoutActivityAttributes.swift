import ActivityKit
import Foundation

@available(iOS 16.2, *)
struct WorkoutActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var title: String
        /// The timer counts from here.
        var startedAt: Date
        var loggedSets: Int
        var exerciseName: String?
        var endedAt: Date?
        // Optional, so an activity started by an older version can still be read after an update.
        var restEndsAt: Date?
        var heartRate: Int?
        /// After this the heart rate is too old to show.
        var heartRateUntil: Date?
    }

    var workoutID: String
    var url: URL { URL(string: "progressa://workout/\(workoutID)")! }
}
