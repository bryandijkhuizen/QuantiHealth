import Foundation

enum ProgressaWorkoutLinker {
    /// `keepUnmatched` is false by default, matching every caller that merges the user's own
    /// Progressa *app* history into the Health log (syncProgressa/disconnectProgressa): a
    /// Progressa-app workout that can't be corroborated against an actual Apple Health
    /// activity (no link, or a link that matches nothing here) is still just noise there, so
    /// it's dropped exactly as before. refreshTrainingWorkouts() passes true instead — a
    /// Training-tab workout is a row written directly by this app (createTrainingWorkout),
    /// never a synced copy, so it's a real workout whether or not Apple Health ever recorded
    /// a matching activity for it, and dropping it would be the original "workout never
    /// appears in Log" bug.
    static func attach(_ linked: [Workout], to healthActivities: [Workout], keepUnmatched: Bool = false) -> [Workout] {
        var result = healthActivities.filter { !$0.isProgressa }.map(clearingLink)
        var claimedHealthIds = Set<String>()
        var unmatched: [Workout] = []

        for progressa in linked
            .filter({ $0.isProgressa })
            .sorted(by: { ($0.externalWorkoutId ?? $0.id) < ($1.externalWorkoutId ?? $1.id) }) {
            // An empty log never labels a Health activity, but a Training-tab workout is
            // still the user's own workout: with keepUnmatched it stays in the list as is.
            if progressa.progressaDetails?.hasRealSets == false {
                unmatched.append(progressa)
                continue
            }
            guard let match = match(progressa, in: result, excluding: claimedHealthIds) else {
                unmatched.append(progressa)
                continue
            }
            let index = match.index
            claimedHealthIds.insert(result[index].id)
            result[index].externalWorkoutId = progressa.externalWorkoutId
            result[index].progressaWorkoutTitle = progressa.title
            result[index].healthActivityLink = match.link
            result[index].progressaDetails = progressa.progressaDetails
        }
        if keepUnmatched { result.append(contentsOf: unmatched) }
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

    /// Health workouts a training workout can be linked to by hand: not already carrying a
    /// training log, and starting within `window` of the training's start — closest first.
    static func healthLinkCandidates(for training: Workout, in workouts: [Workout], window: TimeInterval = 6 * 3600) -> [Workout] {
        workouts
            .filter { !$0.isProgressa && $0.progressaDetails == nil && $0.healthActivityLink == nil }
            .filter { abs($0.startTime.timeIntervalSince(training.startTime)) <= window }
            .sorted { abs($0.startTime.timeIntervalSince(training.startTime)) < abs($1.startTime.timeIntervalSince(training.startTime)) }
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
