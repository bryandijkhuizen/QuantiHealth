import Foundation

// The rules for entering a set. No SwiftUI and no network here, so a Watch app can use the same ones.

/// What the user enters for one set. The weight is what they add; the equipment base stays with the set.
struct SetValues: Codable, Equatable {
    var weightKg: Double?
    var reps: Int?
    var rir: Double?
    var side: String?
    var isWarmup = false

    init(weightKg: Double? = nil, reps: Int? = nil, rir: Double? = nil, side: String? = nil, isWarmup: Bool = false) {
        self.weightKg = weightKg
        self.reps = reps
        self.rir = rir
        self.side = side
        self.isWarmup = isWarmup
    }

    init(_ set: ProgressaWorkoutSet) {
        self.init(weightKg: set.addedWeightKg, reps: set.reps, rir: set.rir, side: set.side, isWarmup: set.isWarmup)
    }

    /// A new set is sent without its base (the server adds it); a saved one as its total.
    func input(baseKg: Double) -> ProgressaSetInput {
        ProgressaSetInput(weightKg: baseKg > 0 ? (weightKg ?? 0) + baseKg : weightKg, reps: reps, rir: rir, side: side, isWarmup: isWarmup)
    }

    var canBeLogged: Bool { input(baseKg: 0).isValidForEntry }
}

enum SetFieldKind: String, CaseIterable { case weight, reps, rir }

enum SetFieldResult: Equatable {
    case value(Double?)
    case invalid(String)
}

/// Limits, steps and notation of the three fields: weight 0–500 kg, reps 0–100 whole, RIR 0–10 in
/// halves. Wrong input is reported, never silently changed. Comma and point are both accepted.
struct SetFieldRules {
    var usesPounds = false
    var locale = Locale.current

    private static let poundsPerKilogram = 2.204_622_621_8

    var weightUnit: String { usesPounds ? "lb" : "kg" }
    private var maximumWeight: Double { usesPounds ? 1_100 : 500 }

    func display(kg: Double) -> Double { usesPounds ? kg * Self.poundsPerKilogram : kg }
    func kilograms(_ displayed: Double) -> Double { usesPounds ? displayed / Self.poundsPerKilogram : displayed }

    func parse(_ text: String) -> Double? {
        guard let value = Double(text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")), value.isFinite else { return nil }
        return value
    }

    func format(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(0...2)).grouping(.never).locale(locale))
    }

    func validate(_ text: String, _ kind: SetFieldKind) -> SetFieldResult {
        if text.trimmingCharacters(in: .whitespaces).isEmpty { return kind == .reps ? .invalid("Enter reps") : .value(nil) }
        guard let value = parse(text) else { return .invalid("Enter a number") }
        switch kind {
        case .weight:
            return (0...maximumWeight).contains(value) ? .value(value) : .invalid("0–\(Int(maximumWeight)) \(weightUnit)")
        case .reps:
            guard value == value.rounded() else { return .invalid("Whole reps only") }
            return (0...100).contains(value) ? .value(value) : .invalid("0–100 reps")
        case .rir:
            guard (0...10).contains(value) else { return .invalid("0–10 RIR") }
            return (value * 2).rounded() == value * 2 ? .value(value) : .invalid("RIR in steps of 0.5")
        }
    }

    /// The − and + of the keyboard bar.
    func stepped(_ text: String, _ kind: SetFieldKind, by direction: Double) -> String {
        let step: Double, limit: Double
        switch kind {
        case .weight: (step, limit) = (usesPounds ? 5 : 2.5, maximumWeight)
        case .reps: (step, limit) = (1, 100)
        case .rir: (step, limit) = (0.5, 10)
        }
        return format(max(0, min(limit, (parse(text) ?? 0) + direction * step)))
    }

    func text(_ kind: SetFieldKind, of values: SetValues) -> String {
        switch kind {
        case .weight: return values.weightKg.map { format(display(kg: $0)) } ?? ""
        case .reps: return values.reps.map(String.init) ?? ""
        case .rir: return values.rir.map(format) ?? ""
        }
    }

    /// `values` with one field replaced by what was typed.
    func applying(_ value: Double?, to kind: SetFieldKind, in values: SetValues) -> SetValues {
        var result = values
        switch kind {
        case .weight: result.weightKg = value.map(kilograms)
        case .reps: result.reps = value.map { Int($0) }
        case .rir: result.rir = value
        }
        return result
    }

    /// "72.5 × 10", or "× 10" without a weight.
    func previousText(_ set: ProgressaSetInput) -> String? {
        guard let reps = set.reps else { return nil }
        guard let weight = set.weightKg, weight > 0 else { return "× \(reps)" }
        return "\(format(display(kg: weight))) × \(reps)"
    }
}
