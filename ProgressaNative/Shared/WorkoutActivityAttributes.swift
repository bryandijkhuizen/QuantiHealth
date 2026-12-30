import ActivityKit
import Foundation

@available(iOS 16.2, *)
struct WorkoutActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var title: String
        /// The timer counts from here. For an outdoor workout this moves on with every pause.
        var startedAt: Date
        var loggedSets: Int
        var exerciseName: String?
        var endedAt: Date?
        // Optional, so an activity started by an older version can still be read after an update.
        /// Set while paused: the time stands still at this value.
        var pausedElapsed: TimeInterval?
        var restEndsAt: Date?
        var distanceMeters: Double?
        var heartRate: Int?
        /// After this the heart rate is too old to show.
        var heartRateUntil: Date?
    }

    var workoutID: String
    var isOutdoor: Bool?
    var symbol: String?
    var url: URL { URL(string: isOutdoor == true ? "progressa://record" : "progressa://workout/\(workoutID)")! }
}
