import Foundation

/// One day of training load with its fitness (42-day), fatigue (7-day) and form (fitness
/// minus fatigue) — Insights phase 3. Load is the same daily strain load that scores the day
/// (StrainScorer.totalLoad), so runs, rides and strength sessions share one scale.
struct TrainingLoadPoint: Identifiable, Equatable {
    let date: Date
    let load: Double
    let fitness: Double
    let fatigue: Double
    var form: Double { fitness - fatigue }
    var id: Date { date }
}

/// Last 7 days against the 42-day fitness, in the five plain labels from the research
/// (Apple Training Load style). Context only, never an injury-risk claim.
enum TrainingLoadStatus: String, Equatable {
    case wellBelow = "Well below"
    case below = "Below"
    case steady = "Steady"
    case above = "Above"
    case wellAbove = "Well above"

    static func from(ratio: Double) -> TrainingLoadStatus {
        if ratio < 0.6 { return .wellBelow }
        if ratio < 0.8 { return .below }
        if ratio <= 1.2 { return .steady }
        if ratio <= 1.5 { return .above }
        return .wellAbove
    }

    var explanation: String {
        switch self {
        case .wellBelow: return "You trained a lot less than usual this week. Fine for a rest week; fitness slowly drops if it lasts."
        case .below: return "A bit lighter than your usual weeks. Good for recovering or tapering."
        case .steady: return "In line with your usual training. This keeps fitness stable or slowly rising."
        case .above: return "Heavier than usual. This builds fitness if you sleep and recover well."
        case .wellAbove: return "Much heavier than your recent weeks. Watch recovery and plan easier days."
        }
    }
}

enum FormZone: String, Equatable {
    case fresh = "Fresh"
    case neutral = "Neutral"
    case building = "Building"
    case strained = "Very fatigued"

    static func from(form: Double) -> FormZone {
        if form > 5 { return .fresh }
        if form >= -10 { return .neutral }
        if form >= -30 { return .building }
        return .strained
    }
}

struct WeeklyLoad: Identifiable, Equatable {
    let weekStart: Date
    let load: Double
    let workoutCount: Int
    var id: Date { weekStart }
}

enum TrainingLoadMath {
    static let fitnessDays = 42.0
    static let fatigueDays = 7.0
    /// Days of history before the visible period, so fitness has settled when the chart starts.
    static let warmupDays = 42

    /// Load per day for `days` days ending on `end`, oldest first, zero on rest days.
    static func dailyLoads(workouts: [Workout], days: Int, endingOn end: Date = .now, restingHeartRate: Double = 0, calendar: Calendar = .current) -> [(date: Date, load: Double)] {
        let today = calendar.startOfDay(for: end)
        guard let first = calendar.date(byAdding: .day, value: -(days - 1), to: today) else { return [] }
        let byDay = Dictionary(grouping: workouts.filter { $0.startTime >= first }) { calendar.startOfDay(for: $0.startTime) }
        return (0..<days).compactMap { offset in
            guard let day = calendar.date(byAdding: .day, value: offset, to: first) else { return nil }
            let dayWorkouts = byDay[day] ?? []
            let load = dayWorkouts.isEmpty ? 0 : StrainScorer.calculate(workouts: dayWorkouts, restingHeartRate: restingHeartRate).totalLoad
            return (day, load)
        }
    }

    /// Exponentially weighted fitness and fatigue (the classic CTL/ATL recurrence).
    static func series(_ loads: [(date: Date, load: Double)]) -> [TrainingLoadPoint] {
        var fitness = 0.0, fatigue = 0.0
        return loads.map { day in
            fitness += (day.load - fitness) / fitnessDays
            fatigue += (day.load - fatigue) / fatigueDays
            return TrainingLoadPoint(date: day.date, load: day.load, fitness: fitness, fatigue: fatigue)
        }
    }

    /// The visible `days` with `warmupDays` of extra history folded into fitness first.
    static func history(workouts: [Workout], days: Int, endingOn end: Date = .now, restingHeartRate: Double = 0, calendar: Calendar = .current) -> [TrainingLoadPoint] {
        let loads = dailyLoads(workouts: workouts, days: days + warmupDays, endingOn: end, restingHeartRate: restingHeartRate, calendar: calendar)
        return Array(series(loads).suffix(days))
    }

    /// Last 7 days' average daily load over the 42-day fitness; nil until there is a base.
    static func acuteChronicRatio(_ points: [TrainingLoadPoint]) -> Double? {
        guard let last = points.last, last.fitness >= 1 else { return nil }
        let week = points.suffix(7).map(\.load)
        guard !week.isEmpty else { return nil }
        return (week.reduce(0, +) / Double(week.count)) / last.fitness
    }

    static func weekly(_ points: [TrainingLoadPoint], workouts: [Workout], calendar: Calendar = .current) -> [WeeklyLoad] {
        let grouped = Dictionary(grouping: points) { weekStart(of: $0.date, calendar: calendar) }
        return grouped.map { start, days in
            let end = calendar.date(byAdding: .day, value: 7, to: start) ?? start
            let count = workouts.filter { $0.startTime >= start && $0.startTime < end }.count
            return WeeklyLoad(weekStart: start, load: days.map(\.load).reduce(0, +), workoutCount: count)
        }
        .sorted { $0.weekStart < $1.weekStart }
    }

    static func weekStart(of date: Date, calendar: Calendar = .current) -> Date {
        calendar.dateInterval(of: .weekOfYear, for: date)?.start ?? calendar.startOfDay(for: date)
    }
}
