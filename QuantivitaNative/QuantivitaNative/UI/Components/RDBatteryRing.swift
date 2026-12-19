import SwiftUI

/// Body Battery ring that fills up from 0 to the score when it first appears, with the
/// number counting along. Later score changes animate from the old value to the new one.
/// With Reduce Motion on it shows the score straight away.
struct RDBatteryRing: View {
    /// nil = not enough data: an empty ring with a dash.
    let score: Int?
    var size: CGFloat = 100
    var lineWidth: CGFloat = 12
    var color: Color = RDColor.success

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown: Double = 0

    var body: some View {
        ZStack {
            Circle().stroke(RDColor.separator, lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: shown / 100)
                .stroke(color, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
            // Keeps the number well inside the stroke: the inner diameter minus a margin.
            VStack(spacing: 0) {
                if score != nil {
                    RDCountingNumber(value: shown)
                        .font(.system(size: size * 0.28, weight: .heavy))
                        .foregroundStyle(RDColor.ink)
                    Text("%").font(.system(size: size * 0.14, weight: .semibold)).foregroundStyle(RDColor.muted)
                } else {
                    Text("–").font(.system(size: size * 0.28, weight: .heavy)).foregroundStyle(RDColor.ink)
                }
            }
            .lineLimit(1)
            .minimumScaleFactor(0.6)
            .frame(width: max(size - lineWidth * 2 - 12, 10))
        }
        .padding(lineWidth / 2)
        .frame(width: size + lineWidth, height: size + lineWidth)
        .onAppear { animate(to: score) }
        .onChange(of: score) { _, newValue in animate(to: newValue) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(score.map { "Body Battery \($0) percent" } ?? "Body Battery, not enough data")
    }

    private func animate(to score: Int?) {
        let target = Double(min(max(score ?? 0, 0), 100))
        if reduceMotion {
            shown = target
        } else {
            withAnimation(.easeOut(duration: 1.4)) { shown = target }
        }
    }
}

/// A whole number that counts up or down while its value animates.
struct RDCountingNumber: View, Animatable {
    var value: Double

    var animatableData: Double {
        get { value }
        set { value = newValue }
    }

    var body: some View {
        Text("\(Int(value.rounded()))").monospacedDigit()
    }
}
