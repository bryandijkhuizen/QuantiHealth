import Foundation

enum PeriodKey: String, CaseIterable, Identifiable {
    case today, week, days30 = "30", days90 = "90", year, all

    /// The four periods of the prototype, which the sample figures were checked against.
    static let long: [PeriodKey] = [.days30, .days90, .year, .all]

    var id: String { rawValue }

    var label: String {
        switch self {
        case .today: "Today"
        case .week: "This week"
        case .days30: "30 days"
        case .days90: "90 days"
        case .year: "This year"
        case .all: "All time"
        }
    }
}

enum BucketUnit: String {
    case week, month
}

/// The chosen period, and the period it is compared with.
struct Period: Equatable {
    var key: PeriodKey
    var start: Day
    var end: Day
    var previousStart: Day?
    var previousEnd: Day?
    /// "previous 90 days", "same days in 2025"
    var previousLabel: String?
    var unit: BucketUnit

    /// Long periods get monthly averages instead of a straight trend line.
    var isLong: Bool { end - start >= 100 }

    static func make(_ key: PeriodKey, data: TrainingData) -> Period {
        let today = data.today
        switch key {
        case .year:
            let c = DayMath.ymd(today)
            return Period(key: key, start: DayMath.day(c.year, 1, 1), end: today,
                          previousStart: DayMath.day(c.year - 1, 1, 1), previousEnd: DayMath.day(c.year - 1, c.month, c.day),
                          previousLabel: "same days in \(c.year - 1)", unit: .month)
        case .all:
            return Period(key: key, start: data.trackingStart, end: today, unit: .month)
        case .today:
            return Period(key: key, start: today, end: today, previousStart: today - 1, previousEnd: today - 1, previousLabel: "yesterday", unit: .week)
        case .week:
            // From Monday up to today, against the same days of last week.
            let monday = DayMath.weekStart(today)
            return Period(key: key, start: monday, end: today, previousStart: monday - 7, previousEnd: today - 7,
                          previousLabel: "the same days last week", unit: .week)
        case .days30, .days90:
            let n = key == .days30 ? 30 : 90
            return Period(key: key, start: today - n + 1, end: today,
                          previousStart: today - 2 * n + 1, previousEnd: today - n,
                          previousLabel: "previous \(n) days", unit: .week)
        }
    }
}

/// One week or month of a chart.
struct Bucket: Identifiable, Equatable {
    var start: Day
    var end: Day
    var workouts: [DashWorkout]
    /// Not a full week or month: it starts before the period or ends after the last data.
    var partial: Bool
    var label: String
    var longLabel: String

    var id: Day { start }
}

extension TrainingData {
    func current(_ sport: Sport?, _ period: Period, where keep: ((DashWorkout) -> Bool)? = nil) -> [DashWorkout] {
        workouts(sport, from: period.start, to: period.end, where: keep)
    }

    /// The comparison period. Empty when it was not tracked from its first day.
    func previous(_ sport: Sport?, _ period: Period, where keep: ((DashWorkout) -> Bool)? = nil) -> [DashWorkout] {
        guard let a = period.previousStart, let b = period.previousEnd, a >= trackingStart else { return [] }
        return workouts(sport, from: a, to: b, where: keep)
    }

    /// Splits a period into whole weeks (from Monday) or whole months.
    func buckets(_ workouts: [DashWorkout], _ period: Period, unit: BucketUnit) -> [Bucket] {
        var out: [Bucket] = []
        var a = unit == .week ? DayMath.weekStart(period.start) : DayMath.monthStart(period.start)
        while a <= period.end {
            let b = unit == .week ? a + 6 : DayMath.monthEnd(a)
            let c = DayMath.ymd(a)
            let label: String
            let long: String
            if unit == .week {
                label = Fmt.dayMonth(a)
                long = "Week of \(fmt.date(a))"
            } else {
                let short = String(String(c.year).suffix(2))
                label = DayMath.months[c.month - 1] + (c.month == 1 || out.isEmpty ? " ’\(short)" : "")
                long = "\(DayMath.months[c.month - 1]) \(c.year)"
            }
            out.append(Bucket(start: a, end: b, workouts: workouts.filter { $0.day >= a && $0.day <= b },
                              partial: a < period.start || b > asOf, label: label, longLabel: long))
            a = b + 1
        }
        return out
    }
}
