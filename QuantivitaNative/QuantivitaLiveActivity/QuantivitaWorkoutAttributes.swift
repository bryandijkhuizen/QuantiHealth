import ActivityKit
import Foundation

/// Live Activity for a workout recorded from the iPhone (strength or outdoor). Compiled into
/// both the app (which starts/updates/ends it) and the QuantivitaLiveActivity extension
/// (which draws it on the Lock Screen, in the Dynamic Island and in the Apple Watch Smart
/// Stack). All controls stay in the app; the activity only shows progress.
struct QuantivitaWorkoutAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var title: String
        /// Anchor for the running clock: start time shifted by paused time, so
        /// `Text(timerInterval:)` keeps counting without updates.
        var timerStart: Date
        /// Elapsed seconds frozen at the moment of pausing; nil while running.
        var pausedElapsed: Double?
        var heartRate: Int?
        var distanceMeters: Double?
    }

    var workoutID: String
    /// SF Symbol for the activity kind (dumbbell, run, ride, walk).
    var symbol: String
    var showsDistance: Bool

    var url: URL { URL(string: "quantivita://workout/active")! }
}
