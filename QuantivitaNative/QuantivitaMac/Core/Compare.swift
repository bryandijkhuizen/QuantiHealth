import Foundation

/// The difference between this period and the one before it.
struct Delta: Equatable {
    enum Direction: String { case up, down, same }

    /// nil when there is nothing to compare: the text then says why.
    var direction: Direction?
    var text: String

    static let notEnough = Delta(direction: nil, text: "Not enough data yet")
}

enum DeltaKind {
    /// Percent more or less.
    case amount
    /// Percent faster or slower.
    case speed
    /// Seconds per km faster or slower; a lower value is faster.
    case pace
    case heartRate
    case count
}

extension TrainingData {
    /// Compares a value between the period and the previous one.
    /// Returns nil when comparing is off or the period has no previous one.
    /// A difference is only shown when the previous period was tracked from its first day and has at least 4 workouts.
    func delta(_ value: ([DashWorkout]) -> Double?, sport: Sport?, period: Period, kind: DeltaKind = .amount,
               compare: Bool, where keep: ((DashWorkout) -> Bool)? = nil) -> Delta? {
        guard compare, period.key != .all else { return nil }
        let now = current(sport, period, where: keep), before = previous(sport, period, where: keep)
        guard before.count >= 4, !now.isEmpty, let x = value(now), let y = value(before) else { return .notEnough }
        switch kind {
        case .pace:
            let v = Fmt.roundInt(y) - Fmt.roundInt(x)
            return v == 0 ? Delta(direction: .same, text: "Same pace")
                : Delta(direction: v > 0 ? .up : .down, text: Fmt.mmss(Double(abs(v))) + (v > 0 ? " faster" : " slower"))
        case .heartRate:
            let v = Fmt.roundInt(x) - Fmt.roundInt(y)
            return v == 0 ? Delta(direction: .same, text: "Same")
                : Delta(direction: v > 0 ? .up : .down, text: "\(abs(v)) bpm \(v > 0 ? "higher" : "lower")")
        case .count:
            let v = Int(x - y)
            return Delta(direction: v > 0 ? .up : v < 0 ? .down : .same,
                         text: v == 0 ? "Same number" : "\(abs(v))\(v > 0 ? " more" : " fewer")")
        case .amount, .speed:
            guard y != 0 else { return .notEnough }
            let v = Fmt.roundInt((x / y - 1) * 100)
            if v == 0 { return Delta(direction: .same, text: "About the same") }
            let word = kind == .speed ? (v > 0 ? "faster" : "slower") : (v > 0 ? "more" : "less")
            return Delta(direction: v > 0 ? .up : .down, text: "\(abs(v))% \(word)")
        }
    }
}
