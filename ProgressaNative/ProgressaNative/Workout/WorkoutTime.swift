import Foundation

enum WorkoutTime {
    /// "42:07", or "1:12:07" from an hour on.
    static func text(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds)), hours = total / 3_600, minutes = total % 3_600 / 60, rest = total % 60
        return hours > 0 ? String(format: "%d:%02d:%02d", hours, minutes, rest) : String(format: "%02d:%02d", minutes, rest)
    }
}
