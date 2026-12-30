import Foundation

enum ProgressaWorkoutLinker {
    /// Puts each strength workout's details on the Health activity it belongs to. One without a
    /// matching activity is left out: the log adds it as a row of its own (AppModel.logWorkouts).
    static func attach(_ linked: [Workout], to healthActivities: [Workout]) -> [Workout] {
        var result = healthActivities.filter { !$0.isProgressa }.map(clearingLink)
        var claimedHealthIds = Set<String>()

        for progressa in linked
            .filter({ $0.isProgressa })
            .sorted(by: { ($0.externalWorkoutId ?? $0.id) < ($1.externalWorkoutId ?? $1.id) }) {
            // An empty log never labels a Health activity.
            guard progressa.progressaDetails?.hasRealSets != false,
                  let match = match(progressa, in: result, excluding: claimedHealthIds) else { continue }
            let index = match.index
            claimedHealthIds.insert(result[index].id)
            result[index].externalWorkoutId = progressa.externalWorkoutId
            result[index].progressaWorkoutTitle = progressa.title
            result[index].healthActivityLink = match.link
            result[index].progressaDetails = progressa.progressaDetails
        }
        return result.sorted { $0.startTime > $1.startTime }
    }

    /// Health activity types a training log without a stored link may be matched to.
    static let strengthTypeCodes: Set<Int> = [5, 6, 18]
    /// How far start and end may differ when matching a log by its own times: the Watch and
    /// the log are started and stopped by hand, seconds apart.
    static let inferredMatchTolerance: TimeInterval = 120

    /// The Health activity a training log belongs to. A stored link (workout_health_metadata)
    /// matches on its own times; a log without one matches a strength activity by the log's
    /// own start and end, and gets a link built from that activity.
    static func match(_ training: Workout, in workouts: [Workout], excluding claimed: Set<String> = []) -> (index: Int, link: HealthActivityLink)? {
        let window: (start: Date, end: Date, startTolerance: TimeInterval, endTolerance: TimeInterval)
        let stored = training.healthActivityLink
        if let stored, let start = date(stored.healthStart), let end = date(stored.healthEnd) {
            window = (start, end, 5, 90)
        } else if stored == nil, training.effectiveDurationMinutes > 0 {
            let end = training.startTime.addingTimeInterval(training.effectiveDurationMinutes * 60)
            window = (training.startTime, end, inferredMatchTolerance, inferredMatchTolerance)
        } else {
            return nil
        }
        let best = workouts.enumerated().compactMap { index, health -> (Int, TimeInterval)? in
            guard !health.isProgressa, !claimed.contains(health.id) else { return nil }
            if stored == nil {
                guard strengthTypeCodes.contains(health.typeCode), health.progressaDetails == nil || health.externalWorkoutId == training.externalWorkoutId else { return nil }
            }
            let startDelta = abs(health.startTime.timeIntervalSince(window.start))
            let healthEnd = health.startTime.addingTimeInterval(health.effectiveDurationMinutes * 60)
            let endDelta = abs(healthEnd.timeIntervalSince(window.end))
            guard startDelta <= window.startTolerance, endDelta <= window.endTolerance else { return nil }
            return (index, startDelta + endDelta)
        }.min { $0.1 < $1.1 }
        guard let index = best?.0 else { return nil }
        if let stored { return (index, stored) }
        let health = workouts[index]
        let healthEnd = health.startTime.addingTimeInterval(health.effectiveDurationMinutes * 60)
        return (index, HealthActivityLink(
            healthStart: health.startTime.ISO8601Format(), healthEnd: healthEnd.ISO8601Format(),
            activityType: String(health.typeCode), durationSeconds: health.effectiveDurationMinutes * 60
        ))
    }

    static func preserveLinks(from cached: [Workout], on fresh: [Workout]) -> [Workout] {
        let byId = Dictionary(uniqueKeysWithValues: cached.filter {
            !$0.isProgressa && $0.progressaDetails?.hasRealSets == true
        }.map { ($0.id, $0) })
        return fresh.map { activity in
            guard let old = byId[activity.id] else { return activity }
            var value = activity
            value.externalWorkoutId = old.externalWorkoutId
            value.progressaWorkoutTitle = old.progressaWorkoutTitle
            value.healthActivityLink = old.healthActivityLink
            value.progressaDetails = old.progressaDetails
            return value
        }
    }

    private static func clearingLink(_ activity: Workout) -> Workout {
        var value = activity
        value.externalWorkoutId = nil
        value.progressaWorkoutTitle = nil
        value.healthActivityLink = nil
        value.progressaDetails = nil
        return value
    }

    private static func date(_ value: String) -> Date? {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return fractional.date(from: value) ?? ISO8601DateFormatter().date(from: value)
    }
}
