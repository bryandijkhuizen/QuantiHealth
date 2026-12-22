import SwiftUI

/// A horizontal bar: how much of a total is used, with an optional second part
/// for what the current portion adds. VoiceOver reads the real values.
struct VPBar: View {
    var value: Double
    var total: Double
    /// Extra on top of `value`, drawn lighter. 'This portion' on the Portion screen.
    var added: Double = 0
    var opacity: Double = 1
    var height: CGFloat = 8
    /// What the bar shows, such as "Protein".
    let label: String
    /// The values in words, such as "86 of 140 grams".
    let valueText: String

    private func fraction(_ amount: Double) -> Double {
        total > 0 ? min(max(amount / total, 0), 1) : 0
    }

    var body: some View {
        GeometryReader { proxy in
            let first = proxy.size.width * fraction(value)
            let both = proxy.size.width * fraction(value + max(0, added))
            ZStack(alignment: .leading) {
                Capsule().fill(VPColor.surfaceRaised)
                if both > first {
                    Capsule().fill(VPColor.honeyData.opacity(0.45)).frame(width: both)
                }
                if first > 0 {
                    Capsule().fill(VPColor.honeyData.opacity(opacity)).frame(width: max(first, height))
                }
            }
        }
        .frame(height: height)
        .accessibilityElement()
        .accessibilityLabel(label)
        .accessibilityValue(valueText)
    }
}
