import SwiftUI

/// The ring on Today: a quick look at how much of the maximum is eaten.
/// Above the maximum it simply stays full. VoiceOver reads the real values.
struct VPRing: View {
    /// Eaten ÷ maximum. May be above 1.
    var progress: Double
    var lineWidth: CGFloat = 14
    let label: String
    let valueText: String

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var clamped: Double { min(max(progress, 0), 1) }

    var body: some View {
        ZStack {
            Circle().stroke(VPColor.surfaceRaised, lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: clamped)
                .stroke(VPColor.honeyData, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(reduceMotion ? nil : .easeOut(duration: 0.3), value: clamped)
            Text(max(progress, 0), format: .percent.precision(.fractionLength(0)))
                .vpText(.metric)
                .minimumScaleFactor(0.6)
                .lineLimit(1)
                .padding(lineWidth + 4)
        }
        .padding(lineWidth / 2)
        .aspectRatio(1, contentMode: .fit)
        .accessibilityElement()
        .accessibilityLabel(label)
        .accessibilityValue(valueText)
    }
}
