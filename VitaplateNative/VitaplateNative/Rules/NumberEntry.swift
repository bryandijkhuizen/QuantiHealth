import Foundation

/// Rules for every number the user can type: portions, plan, goal and recipes.
enum NumberEntry {
    /// Reads typed text. Comma and point both work as the decimal mark, whatever the region.
    /// Returns `nil` for empty or invalid text.
    static func parse(_ text: String) -> Double? {
        let trimmed = text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
        guard !trimmed.isEmpty, trimmed != "." else { return nil }
        guard trimmed.allSatisfy({ $0.isASCII && ($0.isNumber || $0 == ".") }) else { return nil }
        guard trimmed.filter({ $0 == "." }).count <= 1 else { return nil }
        guard let value = Double(trimmed), value.isFinite else { return nil }
        return value
    }

    /// Value to keep when the keyboard closes: the previous value when the text is empty or invalid,
    /// otherwise the typed value moved to the nearest limit.
    static func commit(_ text: String, previous: Double, range: ClosedRange<Double>) -> Double {
        guard let value = parse(text) else { return previous }
        return clamp(value, to: range)
    }

    static func clamp(_ value: Double, to range: ClosedRange<Double>) -> Double {
        min(max(value, range.lowerBound), range.upperBound)
    }

    /// One press of − or +. From a typed in-between value it first lands on the step grid,
    /// so 87.5 with step 5 goes to 90 or 85.
    static func step(_ value: Double, by step: Double, up: Bool, range: ClosedRange<Double>) -> Double {
        guard step > 0 else { return clamp(value, to: range) }
        let position = value / step
        let nearest = position.rounded()
        let onGrid = abs(position - nearest) < 1e-9
        let next: Double
        if onGrid {
            next = (nearest + (up ? 1 : -1)) * step
        } else {
            next = (up ? position.rounded(.up) : position.rounded(.down)) * step
        }
        // Remove floating point dust such as 0.15000000000000002.
        let cleaned = (next * 1_000_000).rounded() / 1_000_000
        return clamp(cleaned, to: range)
    }
}
