import Foundation

/// Two consecutive, unmerged recordings of the same activity type with a short gap between
/// them — the "your run was split in two" case from the redesign handoff (watch died,
/// accidental stop). Detected from real timestamps, not a stored flag. Shared by both the
/// current UI and the redesign so split-run matching never drifts between them.
struct SplitRunCandidate: Identifiable, Hashable {
    let first: Workout
    let second: Workout
    var id: String { first.id }

    /// Gap between the end of `first` and the start of `second`.
    var gapMinutes: Int {
        let end = first.startTime.addingTimeInterval((first.elapsedDurationMinutes ?? first.durationMinutes) * 60)
        return max(0, Int(second.startTime.timeIntervalSince(end) / 60))
    }

    static func == (lhs: SplitRunCandidate, rhs: SplitRunCandidate) -> Bool { lhs.id == rhs.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }

    /// Same device or app, so two unrelated activities that merely happen to be close in time
    /// (two watches, a phone and a bike computer) are not offered as one split recording.
    private static func sameSource(_ a: Workout, _ b: Workout) -> Bool {
        if let aId = a.sourceBundleIdentifier, let bId = b.sourceBundleIdentifier { return aId == bId }
        if let aName = a.sourceName, let bName = b.sourceName { return aName == bName }
        return a.source == b.source
    }

    /// Scans time-sorted workouts for adjacent, same-type, same-source, unmerged pairs within
    /// a short gap.
    static func detect(in workouts: [Workout]) -> [SplitRunCandidate] {
        let sorted = workouts.sorted { $0.startTime < $1.startTime }
        var result: [SplitRunCandidate] = []
        for index in 0..<max(0, sorted.count - 1) {
            let a = sorted[index], b = sorted[index + 1]
            guard a.merge == nil, b.merge == nil, a.progressaDetails == nil, b.progressaDetails == nil,
                  a.typeCode == b.typeCode, sameSource(a, b) else { continue }
            let end = a.startTime.addingTimeInterval((a.elapsedDurationMinutes ?? a.durationMinutes) * 60)
            let gap = b.startTime.timeIntervalSince(end)
            if gap > 0, gap <= 15 * 60 { result.append(SplitRunCandidate(first: a, second: b)) }
        }
        return result
    }
}
