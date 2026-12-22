#if DEBUG
import SwiftUI

/// Every building block on one screen, with the sample numbers from the design,
/// to lay next to the PNGs. Open with the launch argument `-VPGallery`. Debug builds only.
struct ComponentGallery: View {
    @State private var tab: VPTab = .today
    @State private var amount: Double = 150
    @State private var preset: Double? = 150
    @State private var pace: Double = 0.15
    @State private var maximum: Double = 2600
    @State private var extra: Double = 200
    @State private var protein: Double = 140
    @State private var meal = MealKind.dinner

    private let salmon = Nutrients(kcal: 208, protein: 20, carbs: 0, fat: 13.5, saturatedFat: 3, fibre: 0, salt: 0.12)
    private var portion: Nutrients { PortionRule.nutrients(per100: salmon, amount: amount) }

    var body: some View {
        NavigationStack {
            VPScreen(title: "Today", caption: "Tuesday 22 December") {
                summaryCard
                portionCard
                afterThisCard
                planCard
                VPSegment("Meal", options: [MealKind.breakfast, .lunch, .afterLunch, .dinner].map { .init(value: $0, title: $0.title) }, selection: $meal)
                VPNotice(title: "Choose a slower pace.", message: "Gaining faster than 0.5 kg a week is mostly fat.")
                Button("Add to dinner · \(DisplayFormat.whole(portion.kcal)) kcal") {}.buttonStyle(.vpPrimary)
                HStack(spacing: VPSpacing.xs) {
                    Button("New food") {}.buttonStyle(.vpSecondary)
                    Button("Only calories") {}.buttonStyle(.vpSecondary)
                }
                Button("Log without a plan") {}.buttonStyle(.vpQuiet)
            }
            .toolbar(.hidden, for: .navigationBar)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VPTabBar(selection: $tab) {}
        }
        .ignoresSafeArea(.keyboard, edges: .bottom)
    }

    private var summaryCard: some View {
        VPCard {
            VStack(alignment: .leading, spacing: VPSpacing.l) {
                HStack(alignment: .center) {
                    VStack(alignment: .leading, spacing: VPSpacing.xxs) {
                        Text("Left today").vpText(.label, color: VPColor.inkMuted)
                        Text(DisplayFormat.whole(1575)).vpText(.metricXL)
                        Text("of \(DisplayFormat.whole(2800)) kcal, training day\n\(DisplayFormat.whole(1225)) eaten so far")
                            .vpText(.small, color: VPColor.inkMuted)
                    }
                    Spacer()
                    VPRing(progress: 1225.0 / 2800, label: "Eaten today", valueText: "1225 of 2800 kilocalories")
                        .frame(width: 116)
                }
                VPLine()
                HStack(spacing: VPSpacing.m) {
                    macro(.protein, eaten: 86, target: 140)
                    macro(.carbs, eaten: 143, target: 380)
                    macro(.fat, eaten: 32, target: 80)
                }
            }
        }
    }

    private func macro(_ macro: VPMacro, eaten: Double, target: Double) -> some View {
        VStack(alignment: .leading, spacing: VPSpacing.xs) {
            Text(macro.title).vpText(.small)
            VPBar(value: eaten, total: target, label: macro.title, valueText: "\(Int(eaten)) of \(Int(target)) grams")
            (Text(DisplayFormat.whole(eaten)).font(VPTextStyle.bodyStrong.font).foregroundStyle(VPColor.ink)
                + Text(" / \(DisplayFormat.whole(target)) g").font(VPTextStyle.small.font).foregroundStyle(VPColor.inkMuted))
                .monospacedDigit()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var portionCard: some View {
        VPCard {
            VStack(spacing: VPSpacing.m) {
                VPNumberInput(label: "Amount", value: $amount, range: 1...5000, step: 5, decimals: 1, unit: "g")
                    .onChange(of: amount) { _, new in preset = [100, 125, 150].contains(new) ? new : nil }
                Text("Tap the number to type an amount").vpText(.small, color: VPColor.inkMuted)
                VPSegment("Portion", options: [
                    .init(value: 100.0, title: "100 g"), .init(value: 125.0, title: "1 fillet · 125 g"), .init(value: 150.0, title: "150 g"),
                ], selection: Binding(get: { preset }, set: { preset = $0; if let value = $0 { amount = value } }))
                VPLine()
                HStack {
                    value("Energy", DisplayFormat.whole(portion.kcal), unit: nil)
                    value("Protein", DisplayFormat.whole(portion.protein), unit: "g")
                    value("Carbs", DisplayFormat.whole(portion.carbs), unit: "g")
                    value("Fat", DisplayFormat.whole(portion.fat), unit: "g")
                }
            }
        }
    }

    private func value(_ title: String, _ number: String, unit: String?) -> some View {
        VStack(alignment: .leading, spacing: VPSpacing.xxs) {
            Text(title).vpText(.small, color: VPColor.inkMuted)
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text(number).vpText(.metric)
                if let unit { Text(unit).vpText(.small, color: VPColor.inkMuted) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var afterThisCard: some View {
        VPCard {
            VStack(alignment: .leading, spacing: VPSpacing.s) {
                HStack(alignment: .firstTextBaseline) {
                    Text("Your day after this").vpText(.bodyStrong)
                    Spacer()
                    Text(DisplayFormat.whole(2800 - 1225 - portion.kcal)).vpText(.cardTitle)
                    Text("kcal left").vpText(.small, color: VPColor.inkMuted)
                }
                VPBar(value: 1225, total: 2800, added: portion.kcal, label: "Your day after this", valueText: "1225 eaten, this portion \(Int(portion.kcal))")
            }
        }
    }

    private var planCard: some View {
        VPCard {
            VStack(spacing: VPSpacing.m) {
                Text("Maximum on rest days").vpText(.label, color: VPColor.inkMuted)
                VPNumberInput(label: "Maximum on rest days", value: $maximum, range: 1850...5000, step: 50, unit: "kcal")
                VPLine()
                VPNumberInput(label: "Extra on training days", value: $extra, range: 0...1000, step: 50, unit: "kcal", size: .medium)
                VPLine()
                VPNumberInput(label: "Pace", value: $pace, range: 0.05...1.5, step: 0.05, decimals: 2, alwaysShowsDecimals: true, unit: "kg")
                VPLine()
                HStack {
                    Text("Protein").vpText(.bodyStrong)
                    Spacer()
                    VPNumberInput(label: "Protein", value: $protein, range: 60...260, step: 5, unit: "g", size: .compact, spreads: false)
                }
            }
        }
    }
}

#Preview("Dark") { ComponentGallery().preferredColorScheme(.dark) }
#Preview("Light") { ComponentGallery().preferredColorScheme(.light) }
#endif
