import Foundation

/// Garmin-style stress bands on a 0–100 scale (0–25 rest, 26–50 low, 51–75 medium, 76–100 high).
enum StressLevel: String, CaseIterable, Equatable {
    case rest, low, medium, high

    init(score: Int) {
        self = score <= 25 ? .rest : score <= 50 ? .low : score <= 75 ? .medium : .high
    }

    var label: String {
        switch self {
        case .rest: return "Rest"
        case .low: return "Low"
        case .medium: return "Medium"
        case .high: return "High"
        }
    }
}

/// One measured 15-minute window while awake and still.
struct StressBlock: Identifiable, Equatable {
    let start: Date
    let score: Int
    let heartRate: Double?
    let hrvMs: Double?
    var level: StressLevel { StressLevel(score: score) }
    var id: Date { start }
}

struct StressResult: Equatable {
    /// Average of all measured blocks, like Garmin's daily "overall stress".
    let score: Int
    let blocks: [StressBlock]
    let hrvReadings: Int
    var level: StressLevel { StressLevel(score: score) }
    var measuredMinutes: Double { Double(blocks.count) * StressScorer.blockMinutes }
    var peak: StressBlock? { blocks.max { $0.score < $1.score } }

    func minutes(_ level: StressLevel) -> Double {
        Double(blocks.filter { $0.level == level }.count) * StressScorer.blockMinutes
    }

    var summary: String {
        let measured = Int(measuredMinutes.rounded())
        let hours = measured / 60, minutes = measured % 60
        let span = hours > 0 ? "\(hours)h \(minutes)m" : "\(minutes)m"
        return "\(level.label) stress on average, from \(span) of still, awake time."
    }
}

/// Apple Health has no stress value, so Quantivita estimates one the way Garmin/Firstbeat
/// describe theirs: from heart rate and HRV while awake and not moving, against your own
/// baselines. Workouts, walking and sleep are never scored (Garmin's "unmeasurable").
///
/// Per 15-minute block:
/// - Heart rate part: average resting-context bpm above your resting heart rate baseline.
///   0 bpm above = 0, +30 bpm = 100.
/// - HRV part: each awake SDNN reading's robust z-score (log scale) against your recent
///   readings. Your typical reading lands at ~24 (rest/low edge), one robust SD lower at 50,
///   two lower at ~76 (high).
/// - Both present: 60% HRV, 40% heart rate. Otherwise whichever is there.
/// A day needs at least `minimumBlocks` measured blocks (1 hour) to get a score.
enum StressScorer {
    static let blockMinutes = 15.0
    static let minimumBlocks = 4
    static let hrvWeight = 0.6
    static let maxHeartRateElevation = 30.0

    static func calculate(
        heart: [HeartSample], hrv: [BiomarkerSample], restingHeartRate: Double?,
        hrvBaseline: MetricBaseline?, excluded: [DateInterval] = []
    ) -> StressResult? {
        let blockSeconds = blockMinutes * 60
        func blockStart(_ date: Date) -> Date {
            Date(timeIntervalSinceReferenceDate: (date.timeIntervalSinceReferenceDate / blockSeconds).rounded(.down) * blockSeconds)
        }
        var heartByBlock: [Date: [Double]] = [:]
        for sample in heart where sample.context == .resting || sample.context == .mindfulness {
            heartByBlock[blockStart(sample.date), default: []].append(sample.bpm)
        }
        var hrvByBlock: [Date: [Double]] = [:]
        var hrvReadings = 0
        for sample in hrv where sample.value > 0 && !excluded.contains(where: { $0.contains(sample.date) }) {
            hrvByBlock[blockStart(sample.date), default: []].append(sample.value)
            hrvReadings += 1
        }
        let rhr = restingHeartRate.flatMap { $0 > 0 ? $0 : nil }
        let usableHRVBaseline = hrvBaseline.flatMap { $0.sampleCount >= 3 && $0.mad >= 0.0001 ? $0 : nil }

        var blocks: [StressBlock] = []
        for start in Set(heartByBlock.keys).union(hrvByBlock.keys).sorted() {
            let bpm = heartByBlock[start].map { $0.reduce(0, +) / Double($0.count) }
            let sdnn = hrvByBlock[start].map { $0.reduce(0, +) / Double($0.count) }
            let heartPart = bpm.flatMap { value in rhr.map { heartStress(bpm: value, restingHeartRate: $0) } }
            let hrvPart = sdnn.flatMap { value in usableHRVBaseline.map { hrvStress(sdnn: value, baseline: $0) } }
            let score: Double
            switch (heartPart, hrvPart) {
            case let (heart?, hrv?): score = hrv * hrvWeight + heart * (1 - hrvWeight)
            case let (heart?, nil): score = heart
            case let (nil, hrv?): score = hrv
            default: continue
            }
            blocks.append(StressBlock(start: start, score: ScoringMath.score(score), heartRate: bpm, hrvMs: sdnn))
        }
        guard blocks.count >= minimumBlocks else { return nil }
        let average = Double(blocks.map(\.score).reduce(0, +)) / Double(blocks.count)
        return StressResult(score: ScoringMath.score(average), blocks: blocks, hrvReadings: hrvReadings)
    }

    static func heartStress(bpm: Double, restingHeartRate: Double) -> Double {
        ScoringMath.clamp((bpm - restingHeartRate) / maxHeartRateElevation * 100, 0, 100)
    }

    /// `baseline` is in log space (median/MAD of ln SDNN).
    static func hrvStress(sdnn: Double, baseline: MetricBaseline) -> Double {
        let z = ScoringMath.robustZ(log(sdnn), baseline)
        return 100 / (1 + exp(1.15 * (z + 1)))
    }

    /// Log-scale baseline over individual SDNN readings (not daily averages) from the
    /// `BaselineEngine.windowDays` days before `day`. Past readings include overnight ones,
    /// which run higher than daytime readings; the +1 shift in `hrvStress` allows for that.
    static func hrvBaseline(_ readings: [BiomarkerSample], before day: Date, calendar: Calendar = .current) -> MetricBaseline? {
        let values = BaselineEngine.window(readings, before: day, calendar: calendar).filter { $0 > 0 }.map(log).sorted()
        guard values.count >= 3 else { return nil }
        let median = ScoringMath.percentile(values, 0.5)
        let mad = ScoringMath.percentile(values.map { abs($0 - median) }.sorted(), 0.5)
        return MetricBaseline(median: median, mad: mad, sampleCount: values.count)
    }
}
