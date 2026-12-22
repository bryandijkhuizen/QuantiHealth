import SwiftUI

/// The card at the top of Today: what is left of the maximum, the ring and the three macros.
struct DaySummaryCard: View {
    let summary: DaySummary
    @Environment(VPChrome.self) private var chrome: VPChrome?

    var body: some View {
        VPCard {
            VStack(alignment: .leading, spacing: VPSpacing.l) {
                if let maximum = summary.maximum, let left = summary.left {
                    withPlan(maximum: maximum, left: left)
                } else {
                    withoutPlan
                }
                VPLine()
                HStack(alignment: .top, spacing: VPSpacing.m) {
                    macro(.protein, eaten: summary.eaten.protein, target: summary.targets?.protein)
                    macro(.carbs, eaten: summary.eaten.carbs, target: summary.targets?.carbs)
                    macro(.fat, eaten: summary.eaten.fat, target: summary.targets?.fat)
                }
            }
        }
    }

    private func withPlan(maximum: Double, left: Double) -> some View {
        HStack(alignment: .center, spacing: VPSpacing.m) {
            VStack(alignment: .leading, spacing: VPSpacing.xxs) {
                // Above the maximum is not an error: same calm look, only the words change.
                Text(left >= 0 ? String(localized: "Left today") : String(localized: "Over your maximum"))
                    .vpText(.label, color: VPColor.inkMuted)
                Text(DisplayFormat.whole(abs(left)))
                    .vpText(.metricXL)
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                Group {
                    Text(summary.isTrainingDay
                        ? String(localized: "of \(DisplayFormat.whole(maximum)) kcal, training day")
                        : String(localized: "of \(DisplayFormat.whole(maximum)) kcal, rest day"))
                    Text(String(localized: "\(DisplayFormat.whole(summary.eaten.kcal)) eaten so far"))
                }
                .vpText(.small, color: VPColor.inkMuted)
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 0)
            VPRing(
                progress: summary.progress ?? 0,
                label: String(localized: "Eaten today"),
                valueText: String(localized: "\(DisplayFormat.whole(summary.eaten.kcal)) of \(DisplayFormat.whole(maximum)) kilocalories")
            )
            .frame(width: 116)
        }
    }

    private var withoutPlan: some View {
        VStack(alignment: .leading, spacing: VPSpacing.xxs) {
            Text(String(localized: "Eaten today")).vpText(.label, color: VPColor.inkMuted)
            HStack(alignment: .firstTextBaseline, spacing: VPSpacing.xs) {
                Text(DisplayFormat.whole(summary.eaten.kcal)).vpText(.metricXL).lineLimit(1).minimumScaleFactor(0.5)
                Text("kcal").vpText(.cardTitle, color: VPColor.inkMuted)
            }
            Text(String(localized: "No plan yet, so there is no maximum.")).vpText(.small, color: VPColor.inkMuted)
            if let chrome {
                Button(String(localized: "Set up my plan")) { chrome.asksPlanSetup = true }
                    .buttonStyle(.vpSecondaryCompact)
                    .padding(.top, VPSpacing.xs)
            }
        }
    }

    private func macro(_ macro: VPMacro, eaten: Double, target: Double?) -> some View {
        VStack(alignment: .leading, spacing: VPSpacing.xs) {
            Text(macro.title).vpText(.small)
            if let target {
                VPBar(
                    value: eaten, total: target, label: macro.title,
                    valueText: String(localized: "\(DisplayFormat.whole(eaten)) of \(DisplayFormat.whole(target)) grams")
                )
                (Text(DisplayFormat.whole(eaten)).font(VPTextStyle.bodyStrong.font).foregroundStyle(VPColor.ink)
                    + Text(" / \(DisplayFormat.whole(target)) g").font(VPTextStyle.small.font).foregroundStyle(VPColor.inkMuted))
                    .monospacedDigit()
                    .accessibilityHidden(true)
            } else {
                Text("\(DisplayFormat.whole(eaten)) g").vpText(.bodyStrong)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
