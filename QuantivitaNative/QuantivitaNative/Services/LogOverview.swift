import Foundation

/// Health > Log's filter chips (dec11 handoff part 2, item 4): "All, Strength, Run, Walk,
/// Ride, Other".
enum LogFilter: String, CaseIterable, Identifiable {
    case all, strength, run, walk, ride, other
    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: return "All"
        case .strength: return "Strength"
        case .run: return "Run"
        case .walk: return "Walk"
        case .ride: return "Ride"
        case .other: return "Other"
        }
    }

    func matches(_ workout: Workout) -> Bool {
        switch self {
        case .all: return true
        case .strength: return workout.isProgressa || workout.progressaDetails != nil || workout.typeCode == 5
        case .run: return [1, 8].contains(workout.typeCode) // running, hiking
        case .walk: return workout.typeCode == 2
        case .ride: return workout.typeCode == 3
        case .other:
            return !LogFilter.strength.matches(workout) && !LogFilter.run.matches(workout)
                && !LogFilter.walk.matches(workout) && !LogFilter.ride.matches(workout)
        }
    }
}

/// Pure helpers behind Health > Log's "one chronological overview of all activities":
/// collapsing likely duplicate recordings, grouping into weeks with totals, and filtering.
/// Kept out of the view so they're unit-testable without HealthKit (same pattern as
/// WorkoutFidelity/OutdoorActivityMetrics).
enum LogOverview {
    struct WeekGroup: Identifiable {
        let id: String
        let weekStart: Date
        let workouts: [Workout]

        /// A log that is still open has no duration yet, so its estimate stays out of the total.
        var totalDurationMinutes: Double {
            workouts.reduce(0) { $0 + ($1.isStillBeingLogged() ? 0 : $1.effectiveDurationMinutes) }
        }
        var totalEnergyKcal: Double { workouts.reduce(0) { $0 + $1.effectiveEnergyKcal } }
        var totalDistanceMeters: Double { workouts.reduce(0) { $0 + $1.distanceMeters } }
    }

    /// Progressa-app workouts are already deduped against their matching HealthKit entry by
    /// ProgressaWorkoutLinker (time-window match) before this ever runs. What's left here is
    /// a different case: two separate HealthKit workouts for the same real activity, written
    /// by two different source apps (e.g. a native Watch recording and a Strava-via-Health
    /// copy of it) — same type, same start, same rough duration. Those get collapsed into
    /// one card, keeping the richer entry (route/telemetry) and listing every source that
    /// wrote one, via `duplicateSources` — not a Strength workout matcher. (We can't verify
    /// this against real duplicate data from here; see the Part 2 report.)
    static func dedupeLikelyDuplicates(_ workouts: [Workout]) -> [Workout] {
        var remaining = workouts.sorted { $0.startTime < $1.startTime }
        var result: [Workout] = []
        while !remaining.isEmpty {
            let anchor = remaining.removeFirst()
            guard !anchor.isProgressa, anchor.progressaDetails == nil else {
                result.append(anchor)
                continue
            }
            var group = [anchor]
            remaining.removeAll { candidate in
                guard isLikelyDuplicate(candidate, of: anchor) else { return false }
                group.append(candidate)
                return true
            }
            result.append(collapsed(group))
        }
        return result.sorted { $0.startTime > $1.startTime }
    }

    private static func isLikelyDuplicate(_ candidate: Workout, of anchor: Workout) -> Bool {
        guard !candidate.isProgressa, candidate.progressaDetails == nil else { return false }
        guard candidate.typeCode == anchor.typeCode else { return false }
        guard abs(candidate.startTime.timeIntervalSince(anchor.startTime)) <= 90 else { return false }
        let durationTolerance = max(2, anchor.effectiveDurationMinutes * 0.1)
        return abs(candidate.effectiveDurationMinutes - anchor.effectiveDurationMinutes) <= durationTolerance
    }

    private static func richness(_ workout: Workout) -> Int {
        (workout.hasRoute ? 2 : 0) + (workout.telemetry != nil ? 1 : 0)
    }

    private static func collapsed(_ group: [Workout]) -> Workout {
        guard group.count > 1 else { return group[0] }
        var kept = group.max { richness($0) < richness($1) } ?? group[0]
        kept.duplicateSources = group.map {
            WorkoutSource(
                id: $0.id, title: $0.title, startTime: nil, endTime: nil, durationMinutes: nil,
                sourceName: $0.sourceName, provider: $0.provider, importedVia: $0.importedVia,
                externalWorkoutId: $0.externalWorkoutId
            )
        }
        return kept
    }

    /// Monday-start calendar weeks, most recent week first, newest workout first within a
    /// week — "gegroepeerd per week met weektotalen".
    static func groupByWeek(_ workouts: [Workout], calendar: Calendar = .current) -> [WeekGroup] {
        var calendar = calendar
        calendar.firstWeekday = 2
        let grouped = Dictionary(grouping: workouts) { workout in
            calendar.dateInterval(of: .weekOfYear, for: workout.startTime)?.start ?? workout.startTime
        }
        return grouped.map { weekStart, items in
            WeekGroup(id: ISO8601DateFormatter().string(from: weekStart), weekStart: weekStart, workouts: items.sorted { $0.startTime > $1.startTime })
        }.sorted { $0.weekStart > $1.weekStart }
    }
}
