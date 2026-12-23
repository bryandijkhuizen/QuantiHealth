import SwiftUI
import WidgetKit

/// iPhone Home Screen and Lock Screen widgets for today's Body Battery, recovery, stress and
/// energy. All of them draw the VitalsWidgetState the app last wrote; none of them compute a
/// score or read Apple Health themselves. Colors, type and spacing come from RDTheme.

// MARK: - Timeline

struct VitalsEntry: TimelineEntry {
    let date: Date
    /// nil = the app has not written today's values (yet): every card shows its empty state.
    let state: VitalsWidgetState?
}

struct VitalsProvider: TimelineProvider {
    static let sample = VitalsWidgetState(
        updatedAt: .now, bodyBattery: 72, bodyBatteryTitle: "Steady energy reserve",
        recovery: 68, recoveryLabel: "Good",
        stress: .init(score: 31, level: "low", label: "Low"),
        activeEnergyKcal: 540, restingEnergyKcal: 1720
    )

    func placeholder(in context: Context) -> VitalsEntry {
        VitalsEntry(date: .now, state: Self.sample)
    }

    func getSnapshot(in context: Context, completion: @escaping (VitalsEntry) -> Void) {
        // The widget gallery shows example values; a placed widget never does.
        completion(context.isPreview ? placeholder(in: context) : Self.entry(at: .now))
    }

    /// The app reloads the timelines itself whenever it writes new values, so there is nothing
    /// to poll for. The one change that happens without the app is midnight: from then on the
    /// stored values are yesterday's, and the second entry shows the empty state.
    func getTimeline(in context: Context, completion: @escaping (Timeline<VitalsEntry>) -> Void) {
        let now = Date()
        var entries = [Self.entry(at: now)]
        if entries[0].state != nil, let midnight = Calendar.current.nextDate(
            after: now, matching: DateComponents(hour: 0, minute: 0), matchingPolicy: .nextTime
        ) {
            entries.append(VitalsEntry(date: midnight, state: nil))
        }
        completion(Timeline(entries: entries, policy: .never))
    }

    static func entry(at date: Date) -> VitalsEntry {
        let state = VitalsWidgetState.load()
        return VitalsEntry(date: date, state: state?.isCurrent(at: date) == true ? state : nil)
    }
}

// MARK: - Shared pieces

private func kcal(_ value: Double?) -> String {
    value.map { Int($0.rounded()).formatted() } ?? "–"
}

private func stressColor(_ level: String?) -> Color {
    switch level {
    case "rest": RDColor.mind
    case "low": RDColor.mind.opacity(0.55)
    case "medium": RDColor.strava.opacity(0.7)
    case "high": RDColor.strava
    default: RDColor.muted
    }
}

private struct CardLabel: View {
    let text: String

    var body: some View {
        Text(text.uppercased()).font(RDFont.micro()).tracking(0.5)
            .foregroundStyle(RDColor.primaryText).lineLimit(1).minimumScaleFactor(0.8)
    }
}

/// A 0–100 score in a ring; nil draws an empty ring with a dash.
private struct ScoreRing: View {
    let score: Int?
    var unit: String?
    var color: Color = RDColor.success
    var size: CGFloat = 72
    var lineWidth: CGFloat = 8

    @Environment(\.widgetRenderingMode) private var renderingMode

    var body: some View {
        ZStack {
            // Tinted and clear Home Screens draw every color as one tint: only opacity is left
            // to tell the track from the progress.
            Circle().stroke(RDColor.surfaceRaised, lineWidth: lineWidth)
                .opacity(renderingMode == .fullColor ? 1 : 0.25)
            Circle()
                .trim(from: 0, to: CGFloat(min(max(score ?? 0, 0), 100)) / 100)
                .stroke(color, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .widgetAccentable()
            HStack(alignment: .firstTextBaseline, spacing: 1) {
                Text(score.map(String.init) ?? "–").font(RDFont.display(size * 0.34)).foregroundStyle(RDColor.ink)
                if score != nil, let unit {
                    Text(unit).font(RDFont.text(size * 0.16, .semibold)).foregroundStyle(RDColor.muted)
                }
            }
            .lineLimit(1).minimumScaleFactor(0.6)
            .frame(width: size - lineWidth * 2 - 6)
        }
        .padding(lineWidth / 2)
        .frame(width: size, height: size)
    }
}

private enum Vital: CaseIterable {
    case bodyBattery, recovery, stress

    var title: String {
        switch self {
        case .bodyBattery: "Body Battery"
        case .recovery: "Recovery"
        case .stress: "Stress"
        }
    }

    var shortTitle: String { self == .bodyBattery ? "Battery" : title }

    func score(_ state: VitalsWidgetState?) -> Int? {
        switch self {
        case .bodyBattery: state?.bodyBattery
        case .recovery: state?.recovery
        case .stress: state?.stress?.score
        }
    }

    var unit: String? { self == .stress ? nil : "%" }

    func color(_ state: VitalsWidgetState?) -> Color {
        switch self {
        case .bodyBattery: RDColor.success
        case .recovery: RDColor.sky
        case .stress: stressColor(state?.stress?.level)
        }
    }

    /// The line under the score, or why there is no score.
    func status(_ state: VitalsWidgetState?) -> String {
        guard let state else { return "Open Quantivita to update" }
        switch self {
        case .bodyBattery: return state.bodyBatteryTitle ?? "Not enough data yet"
        case .recovery: return state.recoveryLabel ?? (state.recovery == nil ? "Not enough data yet" : "Recovery today")
        case .stress: return state.stress.map { "\($0.label) on average" } ?? "Not measured yet"
        }
    }

    func accessibilityText(_ state: VitalsWidgetState?) -> String {
        guard let score = score(state) else { return "\(title), \(status(state))" }
        return "\(title) \(score)\(unit == nil ? "" : " percent"), \(status(state))"
    }
}

// MARK: - Score cards (Body Battery, Recovery, Stress)

private struct ScoreCard: View {
    let vital: Vital
    let state: VitalsWidgetState?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            CardLabel(text: vital.title)
            Spacer(minLength: RDSpacing.xs)
            ScoreRing(score: vital.score(state), unit: vital.unit, color: vital.color(state))
                .frame(maxWidth: .infinity)
            Spacer(minLength: RDSpacing.xs)
            Text(vital.status(state)).font(RDFont.micro()).foregroundStyle(RDColor.muted)
                .lineLimit(2).minimumScaleFactor(0.85).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(vital.accessibilityText(state))
    }
}

private struct ScoreColumn: View {
    let vital: Vital
    let state: VitalsWidgetState?
    var ringSize: CGFloat = 64

    var body: some View {
        VStack(spacing: RDSpacing.sm) {
            ScoreRing(score: vital.score(state), unit: vital.unit, color: vital.color(state), size: ringSize, lineWidth: 7)
            Text(vital.shortTitle).font(RDFont.micro()).foregroundStyle(RDColor.muted).lineLimit(1)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(vital.accessibilityText(state))
    }
}

private struct ScoreCircular: View {
    let vital: Vital
    let state: VitalsWidgetState?
    let symbol: String

    var body: some View {
        Gauge(value: Double(vital.score(state) ?? 0), in: 0...100) {
            Image(systemName: symbol)
        } currentValueLabel: {
            Text(vital.score(state).map(String.init) ?? "–")
        }
        .gaugeStyle(.accessoryCircular)
        .accessibilityLabel(vital.accessibilityText(state))
    }
}

private struct BodyBatteryRectangular: View {
    let state: VitalsWidgetState?

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("Body Battery").font(.caption2.weight(.semibold)).widgetAccentable()
            Text(state?.bodyBattery.map { "\($0)%" } ?? "–").font(.title2.weight(.semibold)).monospacedDigit()
            Text(Vital.bodyBattery.status(state)).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Vital.bodyBattery.accessibilityText(state))
    }
}

// MARK: - Energy cards

/// Active and resting energy as two parts of one bar; an empty track without values.
private struct EnergySplitBar: View {
    let state: VitalsWidgetState?
    var height: CGFloat = 8

    @Environment(\.widgetRenderingMode) private var renderingMode

    var body: some View {
        GeometryReader { proxy in
            let active = state?.activeEnergyKcal ?? 0, resting = state?.restingEnergyKcal ?? 0
            let total = active + resting
            HStack(spacing: total > 0 && active > 0 && resting > 0 ? 2 : 0) {
                if total > 0 {
                    if active > 0 {
                        Capsule().fill(RDColor.primary)
                            .frame(width: resting > 0 ? max(proxy.size.width * active / total - 1, 0) : nil)
                            .widgetAccentable()
                    }
                    if resting > 0 { Capsule().fill(RDColor.sky).opacity(renderingMode == .fullColor ? 1 : 0.4) }
                } else {
                    Capsule().fill(RDColor.surfaceRaised).opacity(renderingMode == .fullColor ? 1 : 0.25)
                }
            }
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }
}

private struct EnergyRow: View {
    let title: String
    let value: Double?
    let color: Color

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: RDSpacing.sm) {
            Circle().fill(color).frame(width: 8, height: 8).alignmentGuide(.firstTextBaseline) { $0[.bottom] - 1 }
            Text(title).font(RDFont.micro()).foregroundStyle(RDColor.muted).lineLimit(1)
            Spacer(minLength: RDSpacing.xs)
            Text(kcal(value)).font(RDFont.captionBold()).foregroundStyle(RDColor.ink).lineLimit(1)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(value == nil ? "\(title) energy, no data" : "\(title) energy \(kcal(value)) kilocalories")
    }
}

private struct EnergyNumber: View {
    let value: Double?
    var size: CGFloat = 32

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Text(kcal(value)).font(RDFont.display(size)).foregroundStyle(RDColor.ink)
            if value != nil { Text("kcal").font(RDFont.micro()).foregroundStyle(RDColor.muted) }
        }
        .lineLimit(1).minimumScaleFactor(0.6)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(value == nil ? "No data" : "\(kcal(value)) kilocalories")
    }
}

private func energyStatus(_ state: VitalsWidgetState?) -> String {
    state == nil ? "Open Quantivita to update" : "No energy data today"
}

private struct TotalEnergyCard: View {
    let state: VitalsWidgetState?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            CardLabel(text: "Total energy")
            Spacer(minLength: RDSpacing.xs)
            EnergyNumber(value: state?.totalEnergyKcal)
            Spacer(minLength: RDSpacing.xs)
            EnergySplitBar(state: state)
            Spacer(minLength: RDSpacing.sm)
            if state?.totalEnergyKcal != nil {
                Text("\(kcal(state?.activeEnergyKcal)) active · \(kcal(state?.restingEnergyKcal)) resting")
                    .font(RDFont.micro()).foregroundStyle(RDColor.muted).lineLimit(1).minimumScaleFactor(0.7)
            } else {
                Text(energyStatus(state)).font(RDFont.micro()).foregroundStyle(RDColor.muted).lineLimit(1).minimumScaleFactor(0.7)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

/// Small: active and resting as two numbers. Medium: the total next to both.
private struct ActiveRestingCard: View {
    @Environment(\.widgetFamily) private var family
    let state: VitalsWidgetState?

    var body: some View {
        if family == .systemMedium {
            HStack(spacing: RDSpacing.lg) {
                VStack(alignment: .leading, spacing: 0) {
                    CardLabel(text: "Energy today")
                    Spacer(minLength: RDSpacing.xs)
                    EnergyNumber(value: state?.totalEnergyKcal, size: 36)
                    Text(state?.totalEnergyKcal == nil ? energyStatus(state) : "Total burned")
                        .font(RDFont.micro()).foregroundStyle(RDColor.muted).lineLimit(1).minimumScaleFactor(0.7)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                VStack(alignment: .leading, spacing: RDSpacing.md) {
                    EnergyRow(title: "Active", value: state?.activeEnergyKcal, color: RDColor.primary)
                    EnergyRow(title: "Resting", value: state?.restingEnergyKcal, color: RDColor.sky)
                    EnergySplitBar(state: state)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
            }
        } else {
            VStack(alignment: .leading, spacing: 0) {
                CardLabel(text: "Active · Resting")
                Spacer(minLength: RDSpacing.xs)
                part(title: "Active", value: state?.activeEnergyKcal, color: RDColor.primary)
                Spacer(minLength: RDSpacing.xs)
                part(title: "Resting", value: state?.restingEnergyKcal, color: RDColor.sky)
                Spacer(minLength: RDSpacing.sm)
                EnergySplitBar(state: state, height: 6)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    private func part(title: String, value: Double?, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Circle().fill(color).frame(width: 8, height: 8)
                Text(title).font(RDFont.micro()).foregroundStyle(RDColor.muted)
            }
            EnergyNumber(value: value, size: 24)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(value == nil ? "\(title) energy, no data" : "\(title) energy \(kcal(value)) kilocalories")
    }
}

// MARK: - Combined cards

/// Medium: the three scores side by side. Large: the scores above today's energy.
private struct OverviewCard: View {
    @Environment(\.widgetFamily) private var family
    let state: VitalsWidgetState?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                CardLabel(text: "Today")
                Spacer()
                if state == nil {
                    Text("Open Quantivita to update").font(RDFont.micro()).foregroundStyle(RDColor.muted).lineLimit(1)
                }
            }
            Spacer(minLength: RDSpacing.sm)
            HStack(alignment: .top, spacing: RDSpacing.sm) {
                ForEach(Vital.allCases, id: \.self) { vital in
                    ScoreColumn(vital: vital, state: state, ringSize: family == .systemLarge ? 76 : 64)
                }
            }
            if family == .systemLarge {
                Spacer(minLength: RDSpacing.md)
                Rectangle().fill(RDColor.line).frame(height: 1)
                Spacer(minLength: RDSpacing.md)
                CardLabel(text: "Energy")
                Spacer(minLength: RDSpacing.xs)
                EnergyNumber(value: state?.totalEnergyKcal, size: 36)
                Spacer(minLength: RDSpacing.sm)
                EnergySplitBar(state: state)
                Spacer(minLength: RDSpacing.md)
                HStack(spacing: RDSpacing.xl) {
                    EnergyRow(title: "Active", value: state?.activeEnergyKcal, color: RDColor.primary)
                    EnergyRow(title: "Resting", value: state?.restingEnergyKcal, color: RDColor.sky)
                }
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

// MARK: - Widgets

private extension View {
    func vitalsCardBackground() -> some View {
        containerBackground(for: .widget) { RDColor.surface }
    }
}

private struct ScoreWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let vital: Vital
    let symbol: String
    let state: VitalsWidgetState?

    var body: some View {
        switch family {
        case .accessoryCircular: ScoreCircular(vital: vital, state: state, symbol: symbol)
        case .accessoryRectangular: BodyBatteryRectangular(state: state)
        default: ScoreCard(vital: vital, state: state)
        }
    }
}

struct BodyBatteryHomeWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "QuantivitaBodyBattery", provider: VitalsProvider()) { entry in
            ScoreWidgetView(vital: .bodyBattery, symbol: "bolt.fill", state: entry.state).vitalsCardBackground()
        }
        .configurationDisplayName("Body Battery")
        .description("Your energy reserve right now.")
        .supportedFamilies([.systemSmall, .accessoryCircular, .accessoryRectangular])
    }
}

struct RecoveryWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "QuantivitaRecovery", provider: VitalsProvider()) { entry in
            ScoreWidgetView(vital: .recovery, symbol: "arrow.counterclockwise", state: entry.state).vitalsCardBackground()
        }
        .configurationDisplayName("Recovery")
        .description("How recovered you are today.")
        .supportedFamilies([.systemSmall, .accessoryCircular])
    }
}

struct StressWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "QuantivitaStress", provider: VitalsProvider()) { entry in
            ScoreWidgetView(vital: .stress, symbol: "waveform.path.ecg", state: entry.state).vitalsCardBackground()
        }
        .configurationDisplayName("Stress")
        .description("Your average stress today.")
        .supportedFamilies([.systemSmall, .accessoryCircular])
    }
}

struct TotalEnergyWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "QuantivitaTotalEnergy", provider: VitalsProvider()) { entry in
            TotalEnergyCard(state: entry.state).vitalsCardBackground()
        }
        .configurationDisplayName("Total Energy")
        .description("Everything you burned today.")
        .supportedFamilies([.systemSmall])
    }
}

struct ActiveRestingEnergyWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "QuantivitaActiveRestingEnergy", provider: VitalsProvider()) { entry in
            ActiveRestingCard(state: entry.state).vitalsCardBackground()
        }
        .configurationDisplayName("Active & Resting Energy")
        .description("Today's energy, split into active and resting.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

struct VitalsOverviewWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "QuantivitaVitalsOverview", provider: VitalsProvider()) { entry in
            OverviewCard(state: entry.state).vitalsCardBackground()
        }
        .configurationDisplayName("Today")
        .description("Body Battery, recovery and stress together; the large one adds energy.")
        .supportedFamilies([.systemMedium, .systemLarge])
    }
}

#Preview("Body Battery", as: .systemSmall) { BodyBatteryHomeWidget() } timeline: {
    VitalsEntry(date: .now, state: VitalsProvider.sample)
    VitalsEntry(date: .now, state: nil)
}

#Preview("Today", as: .systemLarge) { VitalsOverviewWidget() } timeline: {
    VitalsEntry(date: .now, state: VitalsProvider.sample)
    VitalsEntry(date: .now, state: nil)
}
