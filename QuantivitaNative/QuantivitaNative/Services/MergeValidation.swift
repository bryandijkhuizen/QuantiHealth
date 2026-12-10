import Foundation

/// Plain, view-free rules for the Merge screen's "+ Add activity" sheet and its "Merge N
/// activities" button — kept separate from RDMergeScreen so the validation itself (min 2,
/// same type, no overlap, gap warning) is unit-testable without standing up any SwiftUI.
enum MergeValidation {
    struct Eligibility {
        /// Non-nil: the row is greyed out and shows this as the reason why.
        let disabledReason: String?
        /// Non-nil: still selectable, but the row shows this as a warning.
        let warning: String?
        var isSelectable: Bool { disabledReason == nil }
    }

    /// Whether a candidate in the "+ Add activity" sheet can join the activities already
    /// chosen for this merge.
    static func eligibility(for candidate: Workout, alreadySelected selected: [Workout], stravaQueue: [StravaQueueItem]) -> Eligibility {
        guard let reference = selected.first else { return Eligibility(disabledReason: nil, warning: nil) }
        if candidate.typeCode != reference.typeCode {
            return Eligibility(disabledReason: "Different sport than \(reference.kindLabel)", warning: nil)
        }
        for workout in selected where overlaps(candidate, workout) {
            return Eligibility(disabledReason: "Overlaps with \(timeLabel(workout)) \(workout.kindLabel)", warning: nil)
        }
        if isLockedOnStrava(candidate, stravaQueue: stravaQueue) {
            return Eligibility(disabledReason: "Already uploaded to Strava — can't be replaced", warning: nil)
        }
        if let hours = largestGapHours(candidate, selected), hours > 2 {
            return Eligibility(disabledReason: nil, warning: "These are \(formattedHours(hours)) apart. Still merge?")
        }
        return Eligibility(disabledReason: nil, warning: nil)
    }

    /// "Merge N activities" only turns on once there are at least 2 mutually-compatible
    /// activities — same guards as `eligibility`, applied pairwise across the whole selection.
    static func isValidSelection(_ workouts: [Workout]) -> Bool {
        guard workouts.count >= 2, let type = workouts.first?.typeCode, workouts.allSatisfy({ $0.typeCode == type }) else { return false }
        let sorted = workouts.sorted { $0.startTime < $1.startTime }
        for index in 0..<(sorted.count - 1) where overlaps(sorted[index], sorted[index + 1]) { return false }
        return true
    }

    static func overlaps(_ a: Workout, _ b: Workout) -> Bool {
        guard a.id != b.id else { return false }
        return a.startTime < end(of: b) && b.startTime < end(of: a)
    }

    private static func isLockedOnStrava(_ workout: Workout, stravaQueue: [StravaQueueItem]) -> Bool {
        guard let item = stravaQueue.first(where: { $0.id == workout.id }) else { return false }
        return !item.isPending
    }

    /// The largest gap between `candidate` and any already-selected activity — the "3 h apart"
    /// warning looks at the farthest neighbor, since a loose chain of same-day activities can
    /// otherwise sneak a huge gap in through a close-by pair.
    private static func largestGapHours(_ candidate: Workout, _ selected: [Workout]) -> Double? {
        let gaps = selected.map { gapSeconds(candidate, $0) }
        guard let maxGap = gaps.max(), maxGap > 0 else { return nil }
        return maxGap / 3600
    }

    private static func gapSeconds(_ a: Workout, _ b: Workout) -> TimeInterval {
        if a.startTime <= b.startTime { return b.startTime.timeIntervalSince(end(of: a)) }
        return a.startTime.timeIntervalSince(end(of: b))
    }

    private static func end(of workout: Workout) -> Date {
        workout.startTime.addingTimeInterval((workout.elapsedDurationMinutes ?? workout.durationMinutes) * 60)
    }

    private static func timeLabel(_ workout: Workout) -> String {
        workout.startTime.formatted(date: .omitted, time: .shortened)
    }

    private static func formattedHours(_ hours: Double) -> String {
        hours.rounded() == 1 ? "1 h" : "\(Int(hours.rounded())) h"
    }
}
