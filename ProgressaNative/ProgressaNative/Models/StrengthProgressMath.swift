import Foundation

/// Strength progress: estimated 1RM per session, hard sets per muscle group and volume. Moved here
/// from Quantivita unchanged, so both apps give the same numbers for the same sets.
enum StrengthProgressMath {
    /// Sets above this rep count give unreliable 1RM estimates: drawn hollow, not trended.
    static let maxReliableReps = 10

    struct SessionPoint: Identifiable, Equatable {
        let date: Date
        let weightKg: Double
        let reps: Int
        let e1rm: Double
        let isHighRep: Bool
        var isPersonalBest: Bool
        var id: Date { date }
    }

    struct ExerciseOption: Identifiable, Hashable {
        let key: String
        let name: String
        let sessions: Int
        var id: String { key }
    }

    struct MuscleWeeks: Identifiable, Equatable {
        let name: String
        /// Hard sets per week, oldest first; the last entry is the current week.
        let weeks: [Int]
        let average: Double
        var thisWeek: Int { weeks.last ?? 0 }
        var id: String { name }
    }

    struct VolumeComparison: Equatable {
        let currentKg: Double
        let previousKg: Double
        let currentWorkouts: Int
        let previousWorkouts: Int
        var change: Double? { previousKg > 0 ? currentKg / previousKg - 1 : nil }
    }

    static func epley(weight: Double, reps: Int) -> Double {
        guard reps > 0, weight > 0 else { return weight }
        return weight * (1 + Double(reps) / 30)
    }

    static func weight(of set: StrengthSet) -> Double { set.weightKg ?? set.totalWeightKg ?? 0 }

    /// A working set with real weight and reps; warm-ups don't count.
    static func isHardSet(_ set: StrengthSet) -> Bool {
        set.isWarmup != true && weight(of: set) > 0 && (set.reps ?? 0) > 0
    }

    static func key(for exercise: StrengthExercise) -> String { exercise.name.lowercased().trimmingCharacters(in: .whitespaces) }

    static func exerciseOptions(_ workouts: [AnalysisWorkout]) -> [ExerciseOption] {
        var counts: [String: (name: String, sessions: Int)] = [:]
        for workout in workouts {
            for exercise in workout.details?.exercises ?? [] where exercise.sets.contains(where: isHardSet) {
                let key = key(for: exercise)
                counts[key] = (counts[key]?.name ?? exercise.name, (counts[key]?.sessions ?? 0) + 1)
            }
        }
        return counts.map { ExerciseOption(key: $0.key, name: $0.value.name, sessions: $0.value.sessions) }
            .sorted { $0.sessions != $1.sessions ? $0.sessions > $1.sessions : $0.name < $1.name }
    }

    /// Best set per session (highest Epley e1RM among sets of ≤ 10 reps; a session with only
    /// high-rep sets keeps its best one, flagged). Personal bests are running maxima over
    /// reliable sessions, oldest first.
    static func sessions(for exerciseKey: String, in workouts: [AnalysisWorkout]) -> [SessionPoint] {
        var points: [SessionPoint] = []
        for workout in workouts {
            let sets = (workout.details?.exercises ?? []).filter { key(for: $0) == exerciseKey }.flatMap(\.sets).filter(isHardSet)
            guard !sets.isEmpty else { continue }
            let reliable = sets.filter { ($0.reps ?? 0) <= maxReliableReps }
            let pool = reliable.isEmpty ? sets : reliable
            guard let best = pool.max(by: { epley(weight: weight(of: $0), reps: $0.reps ?? 0) < epley(weight: weight(of: $1), reps: $1.reps ?? 0) }) else { continue }
            let reps = best.reps ?? 0
            points.append(SessionPoint(date: workout.startTime, weightKg: weight(of: best), reps: reps, e1rm: epley(weight: weight(of: best), reps: reps), isHighRep: reliable.isEmpty, isPersonalBest: false))
        }
        points.sort { $0.date < $1.date }
        var best = 0.0
        for index in points.indices where !points[index].isHighRep {
            if points[index].e1rm > best {
                if best > 0 { points[index].isPersonalBest = true }
                best = points[index].e1rm
            }
        }
        return points
    }

    /// Least-squares line through reliable sessions: (start, end) e1RM at the first and last date.
    static func trendLine(_ points: [SessionPoint]) -> (start: SessionPoint, end: SessionPoint)? {
        let reliable = points.filter { !$0.isHighRep }
        guard reliable.count >= 3, let first = reliable.first, let last = reliable.last, last.date > first.date else { return nil }
        let xs = reliable.map { $0.date.timeIntervalSince(first.date) }
        let ys = reliable.map(\.e1rm)
        let meanX = xs.reduce(0, +) / Double(xs.count), meanY = ys.reduce(0, +) / Double(ys.count)
        let denominator = xs.reduce(0) { $0 + ($1 - meanX) * ($1 - meanX) }
        guard denominator > 0 else { return nil }
        let slope = zip(xs, ys).reduce(0) { $0 + ($1.0 - meanX) * ($1.1 - meanY) } / denominator
        let intercept = meanY - slope * meanX
        let span = last.date.timeIntervalSince(first.date)
        return (
            SessionPoint(date: first.date, weightKg: 0, reps: 0, e1rm: intercept, isHighRep: false, isPersonalBest: false),
            SessionPoint(date: last.date, weightKg: 0, reps: 0, e1rm: intercept + slope * span, isHighRep: false, isPersonalBest: false)
        )
    }

    /// Hard sets per muscle group per calendar week for the last `weeks` weeks (current
    /// week last), with the average of the 4 weeks before the current one.
    static func setsPerMuscleGroup(_ workouts: [AnalysisWorkout], weeks: Int = 12, now: Date = .now, calendar: Calendar = .current) -> [MuscleWeeks] {
        guard let currentWeek = calendar.dateInterval(of: .weekOfYear, for: now)?.start else { return [] }
        let weekStarts = (0..<weeks).reversed().compactMap { calendar.date(byAdding: .weekOfYear, value: -$0, to: currentWeek) }
        var counts: [String: [Int]] = [:]
        for workout in workouts {
            guard let start = calendar.dateInterval(of: .weekOfYear, for: workout.startTime)?.start,
                  let index = weekStarts.firstIndex(of: start) else { continue }
            for exercise in workout.details?.exercises ?? [] {
                let name = groupName(exercise)
                let hard = exercise.sets.filter(isHardSet).count
                guard hard > 0 else { continue }
                counts[name, default: Array(repeating: 0, count: weekStarts.count)][index] += hard
            }
        }
        return counts.map { name, weekly in
            let previous = weekly.dropLast().suffix(4)
            let average = previous.isEmpty ? 0 : Double(previous.reduce(0, +)) / Double(previous.count)
            return MuscleWeeks(name: name, weeks: weekly, average: average)
        }
        .sorted { $0.weeks.reduce(0, +) > $1.weeks.reduce(0, +) }
    }

    /// Volume (kg × reps over hard sets) in the last `days` days against the `days` before.
    static func volume(_ workouts: [AnalysisWorkout], days: Int = 28, now: Date = .now, calendar: Calendar = .current) -> VolumeComparison {
        let start = calendar.date(byAdding: .day, value: -days, to: now) ?? now
        let previousStart = calendar.date(byAdding: .day, value: -days, to: start) ?? start
        func total(_ list: [AnalysisWorkout]) -> Double {
            list.flatMap { $0.details?.exercises ?? [] }.flatMap(\.sets).filter(isHardSet)
                .reduce(0) { $0 + weight(of: $1) * Double($1.reps ?? 0) }
        }
        let strength = workouts.filter { $0.details != nil }
        let current = strength.filter { $0.startTime >= start && $0.startTime <= now }
        let previous = strength.filter { $0.startTime >= previousStart && $0.startTime < start }
        return VolumeComparison(currentKg: total(current), previousKg: total(previous), currentWorkouts: current.count, previousWorkouts: previous.count)
    }

    struct MuscleVolume: Identifiable, Equatable {
        let name: String
        let currentKg: Double
        let previousKg: Double
        var change: Double? { previousKg > 0 ? currentKg / previousKg - 1 : nil }
        var id: String { name }
    }

    /// `volume` per muscle group, the most lifted first.
    static func volumePerMuscleGroup(_ workouts: [AnalysisWorkout], days: Int = 28, now: Date = .now, calendar: Calendar = .current) -> [MuscleVolume] {
        var byGroup: [String: [AnalysisWorkout]] = [:]
        for workout in workouts {
            for (name, exercises) in Dictionary(grouping: workout.details?.exercises ?? [], by: groupName) {
                var part = workout
                part.details = .init(exercises: exercises)
                byGroup[name, default: []].append(part)
            }
        }
        return byGroup.map { name, parts in
            let total = volume(parts, days: days, now: now, calendar: calendar)
            return MuscleVolume(name: name, currentKg: total.currentKg, previousKg: total.previousKg)
        }
        .filter { $0.currentKg > 0 || $0.previousKg > 0 }
        .sorted { $0.currentKg != $1.currentKg ? $0.currentKg > $1.currentKg : $0.name < $1.name }
    }

    private static func groupName(_ exercise: StrengthExercise) -> String {
        (exercise.muscleGroup?.isEmpty == false ? exercise.muscleGroup! : "Other").capitalized
    }
}
