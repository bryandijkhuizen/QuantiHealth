import Foundation

/// Progressa is for strength training. A workout that was imported as something else stays out.
enum StrengthOnly {
    /// `type` is what Apple Health called the workout, `title` what it is called in Progressa.
    static func isOtherSport(type: String?, title: String) -> Bool {
        if let type = type?.lowercased(), !type.isEmpty {
            return !strength.contains { type.contains($0) } && !unclear.contains(type)
        }
        return otherTitles.contains(title.lowercased())
    }

    private static let strength = ["strength", "weight", "core", "functional", "cross training", "crosstraining", "crossfit", "hiit", "interval", "circuit"]
    private static let unclear = ["workout", "training", "activity", "other", "unknown"]
    private static let otherTitles: Set = ["running", "run", "indoor run", "walking", "walk", "cycling", "cycle", "ride", "indoor ride", "swimming", "rowing", "yoga", "hiking", "hike"]
}

struct ProgressaHealthSession: Identifiable, Hashable {
    let workoutUUID: UUID
    let start: Date
    let end: Date
    let activityType: String
    let calories: Double?
    /// Without pauses; nil when that is not known.
    var activeSeconds: Int? = nil
    /// Known when the watch reported them; otherwise they are read from Apple Health.
    var averageHeartRate: Double? = nil
    var maxHeartRate: Double? = nil
    var id: String { workoutUUID.uuidString }
    var durationSeconds: Int { activeSeconds ?? max(0, Int(end.timeIntervalSince(start))) }
}

struct ProgressaHealthMetadata: Equatable {
    let workoutId: String
    let activityType: String
    let start: Date
    let end: Date
    let durationSeconds: Int
    let calories: Double?
    let averageHeartRate: Double?
    let maxHeartRate: Double?
    let location: String?
}
