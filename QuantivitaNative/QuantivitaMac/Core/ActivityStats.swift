import Foundation

/// Steps and energy on one day, from Apple Health. A value that was not measured is nil.
struct ActivityDay: Equatable, Identifiable {
    var day: Day
    var steps: Double?
    /// Energy from moving, on top of resting.
    var activeKcal: Double?
    /// Energy the body uses at rest.
    var restingKcal: Double?

    var id: Day { day }
    /// Active plus resting; nil when either is missing, so a half day never looks like a whole one.
    var totalKcal: Double? { activeKcal.flatMap { a in restingKcal.map { a + $0 } } }
}

enum ActivityStats {
    struct Summary: Equatable {
        var days: [ActivityDay]
        var active: Double?
        var resting: Double?
        var total: Double?
        var steps: Double?
        var previousActive: Double?
        var previousSteps: Double?
        /// Active energy of the workouts in the period, and the share of all active energy that is.
        var workoutKcal: Double
        var workoutShare: Double?
    }

    static func mean(_ values: [Double]) -> Double? { values.isEmpty ? nil : values.reduce(0, +) / Double(values.count) }

    /// Averages per day, over the days that have the value.
    static func summary(_ all: [ActivityDay], workouts: [DashWorkout], period p: Period) -> Summary {
        let days = all.filter { $0.day >= p.start && $0.day <= p.end }.sorted { $0.day < $1.day }
        var previous: [ActivityDay] = []
        if let a = p.previousStart, let b = p.previousEnd { previous = all.filter { $0.day >= a && $0.day <= b } }
        let workoutKcal = workouts.filter { $0.day >= p.start && $0.day <= p.end }.reduce(0) { $0 + ($1.energyKcal ?? 0) }
        let activeSum = days.compactMap(\.activeKcal).reduce(0, +)
        return Summary(
            days: days, active: mean(days.compactMap(\.activeKcal)), resting: mean(days.compactMap(\.restingKcal)),
            total: mean(days.compactMap(\.totalKcal)), steps: mean(days.compactMap(\.steps)),
            previousActive: mean(previous.compactMap(\.activeKcal)), previousSteps: mean(previous.compactMap(\.steps)),
            workoutKcal: workoutKcal, workoutShare: activeSum > 0 && workoutKcal > 0 ? min(1, workoutKcal / activeSum) : nil)
    }

    static func change(_ now: Double?, _ before: Double?, unit: String, previousLabel: String?) -> Delta {
        guard let now, let before, previousLabel != nil else { return .notEnough }
        let diff = (now - before).rounded()
        if diff == 0 { return Delta(direction: .same, text: "Same") }
        return Delta(direction: diff > 0 ? .up : .down, text: "\(Fmt.num(abs(diff))) \(unit) \(diff > 0 ? "more" : "less")")
    }

    struct SportEnergy: Equatable, Identifiable {
        var sport: Sport
        var sessions: Int
        var kcal: Double
        var seconds: Double
        var id: Sport { sport }
        var kcalPerHour: Double? { seconds > 0 ? kcal / seconds * 3600 : nil }
    }

    /// Energy per sport in a period, most first. Only workouts that recorded energy count.
    static func bySport(_ workouts: [DashWorkout], period p: Period) -> [SportEnergy] {
        Sport.allCases.compactMap { sport in
            let ws = workouts.filter { $0.sport == sport && $0.day >= p.start && $0.day <= p.end && ($0.energyKcal ?? 0) > 0 }
            guard !ws.isEmpty else { return nil }
            return SportEnergy(sport: sport, sessions: ws.count, kcal: ws.reduce(0) { $0 + ($1.energyKcal ?? 0) }, seconds: ws.reduce(0) { $0 + $1.seconds })
        }
        .sorted { $0.kcal > $1.kcal }
    }

    /// Made-up days for the sample data: the same every time, more active on a day with a workout.
    static func sample(today: Day, log: [DashWorkout]) -> [ActivityDay] {
        (0..<365).compactMap { back in
            let day = today - back, x = Double(day)
            if day % 29 == 0 { return nil }
            let part = back == 0 ? 0.6 : 1.0
            let trained = log.filter { $0.day == day }.reduce(0) { $0 + $1.seconds } / 60
            let active = ((330 + sin(x * 0.9) * 90 + trained * 8) * part).rounded()
            return ActivityDay(day: day, steps: ((6200 + sin(x * 1.7) * 2400 + trained * 60) * part).rounded(), activeKcal: active,
                               restingKcal: ((1790 + sin(x / 9) * 25) * part).rounded())
        }
        .reversed()
    }
}
