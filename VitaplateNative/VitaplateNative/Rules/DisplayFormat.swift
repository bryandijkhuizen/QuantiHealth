import Foundation

/// Rounding happens here and only here: whole numbers for kcal and macros,
/// one decimal for saturated fat and salt, two for pace. Follows the device region.
enum DisplayFormat {
    static func whole(_ value: Double, locale: Locale = .current) -> String {
        number(value, decimals: 0, locale: locale)
    }

    static func oneDecimal(_ value: Double, locale: Locale = .current) -> String {
        number(value, decimals: 1, locale: locale)
    }

    static func pace(_ value: Double, locale: Locale = .current) -> String {
        number(value, decimals: 2, locale: locale)
    }

    /// An amount as typed: 150, or 87.5 when it has a fraction.
    static func amount(_ value: Double, maxDecimals: Int = 1, locale: Locale = .current) -> String {
        value.formatted(
            .number.precision(.fractionLength(0...maxDecimals)).rounded(rule: .toNearestOrAwayFromZero).locale(locale)
        )
    }

    static func number(_ value: Double, decimals: Int, grouping: Bool = true, locale: Locale = .current) -> String {
        // A small negative value would otherwise round to "-0".
        let factor = pow(10, Double(decimals))
        let rounded = (value * factor).rounded(.toNearestOrAwayFromZero) / factor
        let safe = rounded == 0 ? 0 : value
        return safe.formatted(
            .number
                .precision(.fractionLength(decimals))
                .rounded(rule: .toNearestOrAwayFromZero)
                .grouping(grouping ? .automatic : .never)
                .locale(locale)
        )
    }
}
