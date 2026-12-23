import Foundation

/// Daily-averaged Apple Health history that personal baselines are built from
/// (docs/design/insights/PROMPT.md §1). Every series holds at most one value per day.
struct BaselineHistory: Equatable {
    var hrv: [BiomarkerSample] = []
    var restingHeartRate: [BiomarkerSample] = []
    var respiratoryRate: [BiomarkerSample] = []
    var oxygenSaturation: [BiomarkerSample] = []
    var wristTemperature: [BiomarkerSample] = []
    var sleepMinutes: [BiomarkerSample] = []
    /// Stages of each night's main sleep, for the sleep score of past days.
    var sleepDetail: [SleepDayDetail] = []

    var isEmpty: Bool { hrv.isEmpty && restingHeartRate.isEmpty && sleepMinutes.isEmpty }
}

/// The parts of one night's main sleep that the sleep score uses besides its duration,
/// dated by the morning the night ends.
struct SleepDayDetail: Equatable {
    let date: Date
    let remMinutes: Double
    let deepMinutes: Double
    let awakeMinutes: Double
    let inBedMinutes: Double
}

/// Where one metric stands against its personal normal range.
enum MetricStatus: Equatable {
    case noData
    case calibrating(daysCollected: Int, daysNeeded: Int)
    case withinNormal
    case above
    case below
}

/// One metric's personal normal range as of a given day: the median of the previous
/// `BaselineEngine.windowDays` days ± one robust standard deviation (1.4826 × MAD), the
/// same robust z-score `RecoveryDomainScorer` already scores with, so "outside your normal
/// range" on screen means exactly what moves the recovery score.
struct NormalRange: Equatable {
    let center: Double
    let lower: Double
    let upper: Double
    let sampleCount: Int
    /// The smallest change worth calling out (half a robust standard deviation, in the
    /// spirit of the AIS HRV guidance's "smallest worthwhile change").
    let smallestWorthwhileChange: Double

    func contains(_ value: Double) -> Bool { value >= lower && value <= upper }
}

/// Real personal baselines from history, replacing the old synthetic
/// `BaselineScorer.fromToday` series that was seeded around today's own value (and so
/// made HRV and resting heart rate look normal every single day).
enum BaselineEngine {
    static let windowDays = 60
    /// Matches `ScoringMath.calibration`: insufficient under 14 days, ready from 42.
    static let minimumDays = 14
    static let readyDays = 42

    /// Daily values from the `windowDays` days strictly before `day`'s calendar day.
    static func window(_ daily: [BiomarkerSample], before day: Date, days: Int = windowDays, calendar: Calendar = .current) -> [Double] {
        let end = calendar.startOfDay(for: day)
        guard let start = calendar.date(byAdding: .day, value: -days, to: end) else { return [] }
        return daily.filter { $0.date >= start && $0.date < end && $0.value.isFinite }.map(\.value)
    }

    static func baseline(_ daily: [BiomarkerSample], before day: Date, logScale: Bool = false, allowsNegative: Bool = false, calendar: Calendar = .current) -> MetricBaseline? {
        var values = window(daily, before: day, calendar: calendar)
        if logScale { values = values.filter { $0 > 0 }.map { Foundation.log($0) } }
        guard !values.isEmpty else { return nil }
        if allowsNegative {
            let sorted = values.sorted()
            let median = ScoringMath.percentile(sorted, 0.5)
            let mad = ScoringMath.percentile(sorted.map { abs($0 - median) }.sorted(), 0.5)
            return MetricBaseline(median: median, mad: mad, sampleCount: sorted.count)
        }
        let result = ScoringMath.baseline(values)
        return result.sampleCount > 0 ? result : nil
    }

    /// The baselines `RecoveryDomainScorer` scores today against. Metrics without history
    /// stay nil (robust z = 0), rather than being faked from today's own value.
    static func healthBaselines(_ history: BaselineHistory, before day: Date, calendar: Calendar = .current) -> HealthBaselines {
        HealthBaselines(
            hrvLog: baseline(history.hrv, before: day, logScale: true, calendar: calendar),
            hrvMs: baseline(history.hrv, before: day, calendar: calendar),
            restingHeartRate: baseline(history.restingHeartRate, before: day, calendar: calendar),
            sleepDurationMinutes: baseline(history.sleepMinutes, before: day, calendar: calendar),
            sleepEfficiency: nil,
            strainLoad: nil,
            stress: nil,
            respiratoryRate: baseline(history.respiratoryRate, before: day, calendar: calendar),
            temperatureDeviation: nil
        )
    }

    /// Normal range for display. HRV is ranged in log space (it is skewed), then mapped back.
    static func normalRange(_ daily: [BiomarkerSample], before day: Date, logScale: Bool = false, allowsNegative: Bool = false, calendar: Calendar = .current) -> NormalRange? {
        guard let base = baseline(daily, before: day, logScale: logScale, allowsNegative: allowsNegative, calendar: calendar), base.sampleCount >= 3 else { return nil }
        // A floor keeps a run of identical readings (e.g. integer resting HR) from producing
        // a zero-width band that flags every 1 bpm change.
        let floor = logScale ? 0.02 : max(abs(base.median) * 0.01, allowsNegative ? 0.05 : 0.1)
        let spread = max(1.4826 * base.mad, floor)
        if logScale {
            return NormalRange(center: exp(base.median), lower: exp(base.median - spread), upper: exp(base.median + spread), sampleCount: base.sampleCount, smallestWorthwhileChange: exp(base.median) * spread * 0.5)
        }
        return NormalRange(center: base.median, lower: base.median - spread, upper: base.median + spread, sampleCount: base.sampleCount, smallestWorthwhileChange: spread * 0.5)
    }

    static func status(of value: Double?, range: NormalRange?, daysCollected: Int) -> MetricStatus {
        guard let value, value.isFinite else { return .noData }
        guard daysCollected >= minimumDays, let range else { return .calibrating(daysCollected: daysCollected, daysNeeded: readyDays) }
        if value > range.upper { return .above }
        if value < range.lower { return .below }
        return .withinNormal
    }

    /// Days with data inside the baseline window before `day`.
    static func daysCollected(_ daily: [BiomarkerSample], before day: Date, calendar: Calendar = .current) -> Int {
        window(daily, before: day, calendar: calendar).count
    }

    /// Trailing average over `days` calendar days ending on each sample's day, kept only
    /// where at least `minimumCount` readings fall in that span (AIS: ≥ 3 of 7).
    static func rollingAverage(_ daily: [BiomarkerSample], days: Int = 7, minimumCount: Int = 3, calendar: Calendar = .current) -> [BiomarkerSample] {
        daily.compactMap { sample in
            guard let start = calendar.date(byAdding: .day, value: -(days - 1), to: calendar.startOfDay(for: sample.date)) else { return nil }
            let values = daily.filter { $0.date >= start && $0.date <= sample.date }.map(\.value)
            guard values.count >= minimumCount else { return nil }
            return BiomarkerSample(date: sample.date, value: values.reduce(0, +) / Double(values.count))
        }
    }

    /// Whether the mean of one period differs from the previous one by more than the
    /// metric's smallest worthwhile change. nil when either period has too little data.
    static func significantChange(current: [Double], previous: [Double], range: NormalRange?) -> Double? {
        guard current.count >= 3, previous.count >= 3, let range else { return nil }
        let change = current.reduce(0, +) / Double(current.count) - previous.reduce(0, +) / Double(previous.count)
        return abs(change) > range.smallestWorthwhileChange * 2 ? change : nil
    }
}

/// Recovery and strain recomputed for past days from history, for Recovery's 30-day chart
/// (docs/design/insights/screens/RecoveryDetail.dc.html).
struct DailyScorePoint: Identifiable, Equatable {
    let date: Date
    let recovery: Int?
    let strain: Double
    let workoutCount: Int
    var id: Date { date }
}

enum ScoreHistory {
    /// Version of the per-day score calculation, sent with every uploaded day row.
    /// 2: real baselines, main sleep with stages, wrist temperature against its baseline.
    static let scoreVersion = 2

    /// One day's scores from that day's own values. The app's history charts and the day
    /// rows sent to the server both go through here, so they show the same number.
    /// `recovery` is nil without HRV, resting heart rate or sleep; `sleep` is nil without sleep.
    static func score(_ summary: HealthSummary, workouts: [Workout], history: BaselineHistory, day: Date, calendar: Calendar = .current) -> (recovery: Int?, sleep: Int?, scores: DailyScores) {
        let scores = DailyScoringEngine.calculate(summary: summary, workouts: workouts, history: history, day: day, calendar: calendar)
        let measured = summary.hrvMs > 0 || summary.restingHeartBpm > 0 || summary.sleepMinutes > 0
        return (measured ? scores.recovery.score : nil, summary.sleepMinutes > 0 ? scores.sleep.score : nil, scores)
    }

    static func build(days: Int, endingOn end: Date = .now, history: BaselineHistory, workouts: [Workout], calendar: Calendar = .current) -> [DailyScorePoint] {
        let today = calendar.startOfDay(for: end)
        func value(_ series: [BiomarkerSample], on day: Date) -> Double {
            series.first { calendar.isDate($0.date, inSameDayAs: day) }?.value ?? 0
        }
        return (0..<days).reversed().compactMap { offset -> DailyScorePoint? in
            guard let day = calendar.date(byAdding: .day, value: -offset, to: today) else { return nil }
            var summary = HealthSummary()
            summary.hrvMs = value(history.hrv, on: day)
            summary.restingHeartBpm = value(history.restingHeartRate, on: day)
            summary.sleepMinutes = value(history.sleepMinutes, on: day)
            summary.respiratoryRate = value(history.respiratoryRate, on: day)
            summary.wristTemperatureC = value(history.wristTemperature, on: day)
            if summary.sleepMinutes > 0, let detail = history.sleepDetail.first(where: { calendar.isDate($0.date, inSameDayAs: day) }) {
                summary.sleepREMMinutes = detail.remMinutes
                summary.sleepDeepMinutes = detail.deepMinutes
                summary.sleepAwakeMinutes = detail.awakeMinutes
                summary.sleepInBedMinutes = detail.inBedMinutes
            }
            let dayWorkouts = workouts.filter { calendar.isDate($0.startTime, inSameDayAs: day) }
            let result = score(summary, workouts: dayWorkouts, history: history, day: day, calendar: calendar)
            return DailyScorePoint(date: day, recovery: result.recovery, strain: result.scores.strain.score, workoutCount: dayWorkouts.count)
        }
    }
}

/// One metric ready for display: recent daily values, its 7-day average, today's normal
/// range and where the latest value sits against it.
struct MetricInsight: Equatable {
    let daily: [BiomarkerSample]
    let rolling: [BiomarkerSample]
    let range: NormalRange?
    let daysCollected: Int
    let latest: Double?
    let status: MetricStatus

    static func make(_ series: [BiomarkerSample], days: Int, latest overrideLatest: Double? = nil, logScale: Bool = false, allowsNegative: Bool = false, now: Date = .now, calendar: Calendar = .current) -> MetricInsight {
        let start = calendar.date(byAdding: .day, value: -(days - 1), to: calendar.startOfDay(for: now)) ?? now
        let recent = series.filter { $0.date >= start }
        let range = BaselineEngine.normalRange(series, before: now, logScale: logScale, allowsNegative: allowsNegative, calendar: calendar)
        let collected = BaselineEngine.daysCollected(series, before: now, calendar: calendar)
        let latest = overrideLatest.flatMap { $0 > 0 || allowsNegative ? $0 : nil } ?? recent.last?.value
        let rollingAll = BaselineEngine.rollingAverage(series, calendar: calendar)
        return MetricInsight(
            daily: recent,
            rolling: rollingAll.filter { $0.date >= start },
            range: range,
            daysCollected: collected,
            latest: latest,
            status: BaselineEngine.status(of: latest, range: range, daysCollected: collected)
        )
    }

    /// The same metric over the period before this one, shifted forward onto this
    /// period's dates so it can be drawn as an overlay.
    static func previousPeriod(_ series: [BiomarkerSample], days: Int, now: Date = .now, calendar: Calendar = .current) -> (shifted: [BiomarkerSample], values: [Double]) {
        let start = calendar.date(byAdding: .day, value: -(days - 1), to: calendar.startOfDay(for: now)) ?? now
        let previousStart = calendar.date(byAdding: .day, value: -days, to: start) ?? start
        let previous = series.filter { $0.date >= previousStart && $0.date < start }
        let shifted = previous.compactMap { sample in
            calendar.date(byAdding: .day, value: days, to: sample.date).map { BiomarkerSample(date: $0, value: sample.value) }
        }
        return (shifted, previous.map(\.value))
    }
}
