import Foundation

/// Weekly minutes, streak and per-day bars (docs/design/mind/PROMPT.md §2) — pure functions
/// over an already-fetched `[MindMoment]`, so the midnight-crossing and multi-source rules
/// are unit-testable without HealthKit.
enum MindStatsCalculator {
    /// A session counts toward the calendar day it *started* on, even if it ran past
    /// midnight — picking the end date instead would let one late-night session count
    /// toward two different streaks/day-totals depending only on how long it ran.
    static func dayKey(for date: Date, calendar: Calendar = .current) -> Date {
        calendar.startOfDay(for: date)
    }

    /// Mindful minutes per calendar day, across every source (Quantivita, Apple Mindfulness,
    /// any other app) — "Mindful minutes this week" on screen 38 isn't restricted to
    /// Quantivita's own sessions, matching how Apple's own Health app totals the metric.
    static func minutesPerDay(moments: [MindMoment], calendar: Calendar = .current) -> [Date: Double] {
        var totals: [Date: Double] = [:]
        for moment in moments {
            guard case .session(let minutes) = moment.kind else { continue }
            let key = dayKey(for: moment.date, calendar: calendar)
            totals[key, default: 0] += minutes
        }
        return totals
    }

    /// Consecutive days up to and including `today` with at least one session. If `today`
    /// itself has no session yet, that alone doesn't break a streak built on prior days —
    /// the day just hasn't extended it yet (it still can, later today).
    static func streak(minutesPerDay: [Date: Double], asOf today: Date, calendar: Calendar = .current) -> Int {
        var cursor = dayKey(for: today, calendar: calendar)
        if (minutesPerDay[cursor] ?? 0) <= 0 {
            guard let yesterday = calendar.date(byAdding: .day, value: -1, to: cursor) else { return 0 }
            cursor = yesterday
        }
        var streak = 0
        while (minutesPerDay[cursor] ?? 0) > 0 {
            streak += 1
            guard let previous = calendar.date(byAdding: .day, value: -1, to: cursor) else { break }
            cursor = previous
        }
        return streak
    }

    /// Sum of `minutesPerDay` within the calendar week (Monday–Sunday, matching the M T W T F
    /// S S bars on screen 38) containing `today`.
    static func totalMinutesThisWeek(minutesPerDay: [Date: Double], asOf today: Date, calendar: Calendar = .current) -> Double {
        var mondayFirst = calendar
        mondayFirst.firstWeekday = 2
        guard let week = mondayFirst.dateInterval(of: .weekOfYear, for: today) else { return 0 }
        return minutesPerDay
            .filter { $0.key >= week.start && $0.key < week.end }
            .values
            .reduce(0, +)
    }

    static func weeklyStats(moments: [MindMoment], asOf today: Date = Date(), calendar: Calendar = .current) -> MindWeeklyStats {
        let perDay = minutesPerDay(moments: moments, calendar: calendar)
        return MindWeeklyStats(
            totalMinutesThisWeek: totalMinutesThisWeek(minutesPerDay: perDay, asOf: today, calendar: calendar),
            streakDays: streak(minutesPerDay: perDay, asOf: today, calendar: calendar),
            minutesPerDay: perDay
        )
    }

    /// The 7 calendar days (Monday first) containing `today`, oldest first — for rendering
    /// screen 38's bar row regardless of which days actually have data in `minutesPerDay`.
    static func weekDays(containing today: Date, calendar: Calendar = .current) -> [Date] {
        var mondayFirst = calendar
        mondayFirst.firstWeekday = 2
        guard let week = mondayFirst.dateInterval(of: .weekOfYear, for: today) else { return [] }
        return (0..<7).compactMap { calendar.date(byAdding: .day, value: $0, to: week.start) }
    }
}
