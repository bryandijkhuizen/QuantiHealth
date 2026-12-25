import Foundation

/// One day of Apple Health heart values. A value that was not measured is nil.
struct HeartDay: Equatable {
    var day: Day
    var restingBpm: Double?
    var hrvMs: Double?
}

enum HeartStats {
    struct Point: Equatable {
        var day: Day
        var value: Double
        /// Days measured in a row share a run; a gap starts a new one, so the line stays open there.
        var run: Int
    }

    struct Series: Identifiable, Equatable {
        var id: String
        var title: String
        var unit: String
        var isHeartRate: Bool
        var points: [Point]
        /// The newest value, also when it is older than the period.
        var latest: (day: Day, value: Double)?
        var average: Double?
        var previousAverage: Double?
        /// Where most days fell before the newest one; nil until there are enough days.
        var normal: ClosedRange<Double>?

        static func == (a: Series, b: Series) -> Bool {
            a.id == b.id && a.points == b.points && a.average == b.average && a.previousAverage == b.previousAverage
                && a.normal == b.normal && a.latest?.day == b.latest?.day && a.latest?.value == b.latest?.value
        }
    }

    /// A gap of more than this many days breaks the line.
    static let longestBridge = 2

    static func series(_ days: [HeartDay], period p: Period) -> [Series] {
        let sorted = days.sorted { $0.day < $1.day }
        func one(_ id: String, _ title: String, _ unit: String, heart: Bool, _ value: (HeartDay) -> Double?) -> Series? {
            let all = sorted.compactMap { d in value(d).map { (d.day, $0) } }
            guard let newest = all.last else { return nil }
            var points: [Point] = [], run = 0
            for (day, v) in all where day >= p.start && day <= p.end {
                if let last = points.last, day - last.day > longestBridge + 1 { run += 1 }
                points.append(Point(day: day, value: v, run: run))
            }
            func mean(_ from: Day?, _ to: Day?) -> Double? {
                guard let from, let to else { return nil }
                let values = all.filter { $0.0 >= from && $0.0 <= to }.map(\.1)
                return values.isEmpty ? nil : values.reduce(0, +) / Double(values.count)
            }
            return Series(id: id, title: title, unit: unit, isHeartRate: heart, points: points, latest: (newest.0, newest.1),
                          average: mean(p.start, p.end), previousAverage: mean(p.previousStart, p.previousEnd),
                          normal: NormalRange.of(all.dropLast().suffix(60).map(\.1)))
        }
        return [
            one("resting", "Resting heart rate", "bpm", heart: true) { $0.restingBpm },
            one("hrv", "Heart rate variability", "ms", heart: false) { $0.hrvMs },
        ].compactMap { $0 }
    }

    /// "2 bpm lower than previous 90 days". For resting heart rate lower is better, for HRV higher.
    static func change(_ s: Series, previousLabel: String?) -> Delta {
        guard let now = s.average, let before = s.previousAverage, let previousLabel else { return .notEnough }
        let diff = (now - before).rounded()
        if diff == 0 { return Delta(direction: .same, text: "Same as \(previousLabel)") }
        return Delta(direction: diff > 0 ? .up : .down, text: "\(Fmt.roundInt(abs(diff))) \(s.unit) \(diff > 0 ? "higher" : "lower") than \(previousLabel)")
    }

    /// A year of made-up days for the sample data: the same every time, with a few days missing.
    static func sample(today: Day) -> [HeartDay] {
        (0..<365).compactMap { back in
            let day = today - back, x = Double(day)
            // A week without the watch, and a missed night now and then.
            if (40...46).contains(back) || day % 23 == 0 { return nil }
            let trend = Double(back) / 365 * 3
            let resting = 50 + trend + sin(x / 5) * 1.6 + sin(x * 1.7) * 0.9
            let hrv = 58 - trend * 2 + sin(x / 6 + 1) * 5 + sin(x * 2.3) * 3
            return HeartDay(day: day, restingBpm: resting.rounded(), hrvMs: hrv.rounded())
        }.reversed()
    }
}
