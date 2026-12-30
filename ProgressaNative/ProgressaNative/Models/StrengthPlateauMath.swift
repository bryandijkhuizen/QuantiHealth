import Foundation

/// Exercises that stopped getting stronger.
///
/// An exercise is stalled when, looking at the estimated 1RM of the best set of up to 10 reps per
/// workout (the same points as the strength progress chart):
/// 1. it is still trained: at least 4 of those workouts in the last 6 weeks, the newest at most 3 weeks ago;
/// 2. none of them beat the best of the 12 weeks before by more than 1%;
/// 3. their trend line rises less than 2% over those 6 weeks, so someone on the way back from a
///    break or an injury is not called stalled.
/// Without a workout in the 12 weeks before there is nothing to compare with. Exercises without
/// weight have no estimated 1RM and are never listed.
enum StrengthPlateauMath {
    static let recentDays = 42
    static let referenceDays = 84
    static let minimumSessions = 4
    static let maximumDaysSinceLast = 21
    static let newBestMargin = 0.01
    static let risingTrend = 0.02

    struct Plateau: Identifiable, Equatable {
        let key: String
        let name: String
        /// The best before the last 6 weeks, and the day it was first reached.
        let bestE1rm: Double
        let bestDate: Date
        /// The best of the last 6 weeks.
        let recentE1rm: Double
        let recentSessions: Int
        var id: String { key }
        /// Negative when the last weeks were below the old best.
        var change: Double { recentE1rm / bestE1rm - 1 }

        func weeksSinceBest(now: Date) -> Int { max(0, Int(now.timeIntervalSince(bestDate) / 604_800)) }
    }

    /// The longest stall first.
    static func plateaus(_ workouts: [AnalysisWorkout], now: Date = .now, calendar: Calendar = .current) -> [Plateau] {
        StrengthProgressMath.exerciseOptions(workouts)
            .compactMap { plateau(for: $0, in: workouts, now: now, calendar: calendar) }
            .sorted { $0.bestDate != $1.bestDate ? $0.bestDate < $1.bestDate : $0.name < $1.name }
    }

    private static func plateau(for exercise: StrengthProgressMath.ExerciseOption, in workouts: [AnalysisWorkout], now: Date, calendar: Calendar) -> Plateau? {
        guard let recentStart = calendar.date(byAdding: .day, value: -recentDays, to: now),
              let referenceStart = calendar.date(byAdding: .day, value: -(recentDays + referenceDays), to: now),
              let lastAllowed = calendar.date(byAdding: .day, value: -maximumDaysSinceLast, to: now) else { return nil }
        let points = StrengthProgressMath.sessions(for: exercise.key, in: workouts).filter { !$0.isHighRep && $0.date <= now }
        let recent = points.filter { $0.date >= recentStart }
        let reference = points.filter { $0.date >= referenceStart && $0.date < recentStart }
        guard recent.count >= minimumSessions, let last = recent.last, last.date >= lastAllowed,
              let recentBest = recent.map(\.e1rm).max(), let best = reference.map(\.e1rm).max(),
              let bestDate = reference.first(where: { $0.e1rm == best })?.date,
              recentBest <= best * (1 + newBestMargin) else { return nil }
        if let trend = StrengthProgressMath.trendLine(recent), trend.start.e1rm > 0, trend.end.e1rm / trend.start.e1rm - 1 >= risingTrend { return nil }
        return Plateau(key: exercise.key, name: exercise.name, bestE1rm: best, bestDate: bestDate, recentE1rm: recentBest, recentSessions: recent.count)
    }
}
