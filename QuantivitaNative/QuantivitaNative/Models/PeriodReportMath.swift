import Foundation

enum ReportPeriod: String, CaseIterable, Hashable {
    case week = "Week"
    case month = "Month"

    var component: Calendar.Component { self == .week ? .weekOfYear : .month }
}

/// Totals and averages for one week or month (Insights phase 4: shareable report).
struct PeriodSummary: Equatable {
    let interval: DateInterval
    var workoutCount = 0
    var activeMinutes = 0.0
    var distanceKm = 0.0
    var trainingLoad = 0.0
    var averageRecovery: Double?
    var averageHRV: Double?
    var averageRestingHeartRate: Double?
    var averageSleepMinutes: Double?
    var weightChangeKg: Double?
}

/// One line of the report: this period, the one before, and whether up is good.
struct ReportRow: Identifiable, Equatable {
    let title: String
    let value: String
    let change: String?
    /// nil when the change is neutral (no good or bad direction).
    let isImprovement: Bool?
    var id: String { title }
}

enum PeriodReportMath {
    static func interval(_ period: ReportPeriod, offset: Int, now: Date = .now, calendar: Calendar = .current) -> DateInterval {
        let anchor = calendar.date(byAdding: period.component, value: offset, to: now) ?? now
        return calendar.dateInterval(of: period.component, for: anchor) ?? DateInterval(start: anchor, duration: 7 * 86_400)
    }

    static func summary(
        _ interval: DateInterval, workouts: [Workout], scores: [DailyScorePoint], history: BaselineHistory,
        weights: [WeightSample], restingHeartRate: Double = 0, calendar: Calendar = .current
    ) -> PeriodSummary {
        func inside(_ date: Date) -> Bool { date >= interval.start && date < interval.end }
        func mean(_ values: [Double]) -> Double? { values.isEmpty ? nil : values.reduce(0, +) / Double(values.count) }
        let periodWorkouts = workouts.filter { inside($0.startTime) }
        var summary = PeriodSummary(interval: interval)
        summary.workoutCount = periodWorkouts.count
        summary.activeMinutes = periodWorkouts.map(\.effectiveDurationMinutes).reduce(0, +)
        summary.distanceKm = periodWorkouts.map(\.distanceMeters).reduce(0, +) / 1000
        let byDay = Dictionary(grouping: periodWorkouts) { calendar.startOfDay(for: $0.startTime) }
        summary.trainingLoad = byDay.values.map { StrainScorer.calculate(workouts: $0, restingHeartRate: restingHeartRate).totalLoad }.reduce(0, +)
        summary.averageRecovery = mean(scores.filter { inside($0.date) }.compactMap { $0.recovery.map(Double.init) })
        summary.averageHRV = mean(history.hrv.filter { inside($0.date) }.map(\.value))
        summary.averageRestingHeartRate = mean(history.restingHeartRate.filter { inside($0.date) }.map(\.value))
        summary.averageSleepMinutes = mean(history.sleepMinutes.filter { inside($0.date) }.map(\.value))
        let periodWeights = weights.filter { inside($0.date) }.sorted { $0.date < $1.date }
        if periodWeights.count > 1, let first = periodWeights.first, let last = periodWeights.last {
            summary.weightChangeKg = last.kg - first.kg
        }
        return summary
    }

    static func rows(_ current: PeriodSummary, previous: PeriodSummary) -> [ReportRow] {
        var rows: [ReportRow] = []
        rows.append(row("Workouts", Double(current.workoutCount), Double(previous.workoutCount), format: { "\(Int($0))" }, higherIsBetter: true))
        rows.append(row("Active time", current.activeMinutes, previous.activeMinutes, format: formatMinutes, higherIsBetter: true))
        if current.distanceKm > 0 || previous.distanceKm > 0 {
            rows.append(row("Distance", current.distanceKm, previous.distanceKm, format: { String(format: "%.1f km", $0) }, higherIsBetter: true))
        }
        rows.append(row("Training load", current.trainingLoad, previous.trainingLoad, format: { "\(Int($0.rounded()))" }, higherIsBetter: nil))
        if let value = current.averageRecovery {
            rows.append(row("Avg recovery", value, previous.averageRecovery, format: { "\(Int($0.rounded()))%" }, higherIsBetter: true))
        }
        if let value = current.averageHRV {
            rows.append(row("Avg HRV", value, previous.averageHRV, format: { "\(Int($0.rounded())) ms" }, higherIsBetter: true))
        }
        if let value = current.averageRestingHeartRate {
            rows.append(row("Avg resting HR", value, previous.averageRestingHeartRate, format: { "\(Int($0.rounded())) bpm" }, higherIsBetter: false))
        }
        if let value = current.averageSleepMinutes {
            rows.append(row("Avg sleep", value, previous.averageSleepMinutes, format: formatMinutes, higherIsBetter: true))
        }
        if let change = current.weightChangeKg {
            rows.append(ReportRow(title: "Weight", value: String(format: "%+.1f kg", change), change: nil, isImprovement: nil))
        }
        return rows
    }

    static func row(_ title: String, _ value: Double, _ previous: Double?, format: (Double) -> String, higherIsBetter: Bool?) -> ReportRow {
        guard let previous, previous > 0 || value > 0 else {
            return ReportRow(title: title, value: format(value), change: nil, isImprovement: nil)
        }
        let difference = value - previous
        let change = (difference >= 0 ? "+" : "−") + format(abs(difference))
        let improvement = higherIsBetter.map { abs(difference) < 0.0001 ? true : (difference > 0) == $0 }
        return ReportRow(title: title, value: format(value), change: change, isImprovement: improvement)
    }

    /// Two or three plain sentences about the biggest changes.
    static func highlights(_ current: PeriodSummary, previous: PeriodSummary, period: ReportPeriod) -> [String] {
        let name = period == .week ? "week" : "month"
        var lines: [String] = []
        if current.workoutCount == 0 {
            lines.append("No workouts this \(name).")
        } else {
            lines.append("\(current.workoutCount) workout\(current.workoutCount == 1 ? "" : "s") and \(formatMinutes(current.activeMinutes)) of training this \(name).")
        }
        if previous.trainingLoad > 0 {
            let ratio = current.trainingLoad / previous.trainingLoad
            if ratio > 1.2 { lines.append("Training load was \(Int(((ratio - 1) * 100).rounded()))% higher than the \(name) before.") }
            else if ratio < 0.8 { lines.append("Training load was \(Int(((1 - ratio) * 100).rounded()))% lower than the \(name) before.") }
            else { lines.append("Training load was about the same as the \(name) before.") }
        }
        if let hrv = current.averageHRV, let before = previous.averageHRV, before > 0 {
            let change = (hrv - before) / before * 100
            if abs(change) >= 5 { lines.append("HRV averaged \(Int(hrv.rounded())) ms, \(change > 0 ? "up" : "down") \(Int(abs(change).rounded()))%.") }
        }
        return lines
    }

    static func formatMinutes(_ minutes: Double) -> String {
        let total = Int(minutes.rounded())
        return total >= 60 ? "\(total / 60)h \(String(format: "%02d", total % 60))m" : "\(total)m"
    }

    static func title(_ interval: DateInterval, period: ReportPeriod, calendar: Calendar = .current) -> String {
        if period == .month { return interval.start.formatted(.dateTime.month(.wide).year()) }
        let last = calendar.date(byAdding: .day, value: -1, to: interval.end) ?? interval.end
        return "\(interval.start.formatted(.dateTime.day().month(.abbreviated))) – \(last.formatted(.dateTime.day().month(.abbreviated).year()))"
    }
}
