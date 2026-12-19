import Charts
import SwiftUI

/// Health > Today > Sleep (Insights phase 3). Last night's stages as a hypnogram, duration
/// against the personal normal range, bed and wake times for consistency, and stage averages.
struct RDSleepScreen: View {
    @EnvironmentObject private var model: AppModel
    @State private var days = 30
    @State private var nights: [SleepNight] = []
    @State private var isLoading = true

    private var visibleNights: [SleepNight] {
        let start = Calendar.current.date(byAdding: .day, value: -(days - 1), to: Calendar.current.startOfDay(for: .now)) ?? .distantPast
        return nights.filter { $0.date >= start }
    }
    private var duration: MetricInsight { MetricInsight.make(model.baselineHistory.sleepMinutes, days: days) }

    var body: some View {
        let visible = visibleNights
        ScrollView {
            VStack(alignment: .leading, spacing: RDSpacing.md) {
                if let last = nights.last {
                    lastNightCard(last)
                } else if isLoading {
                    RDCard { ProgressView().frame(maxWidth: .infinity) }
                } else {
                    RDCard {
                        Text("No sleep data yet. Wear your Apple Watch to bed or add sleep in the Health app.")
                            .font(RDFont.caption()).foregroundStyle(RDColor.muted)
                    }
                }
                RDSegmentedControl(options: [(value: 7, title: "7D"), (value: 30, title: "30D"), (value: 90, title: "90D")], selection: $days)
                durationCard
                if visible.count > 1 { scheduleCard(visible) }
                if visible.contains(where: \.hasStages) { stagesCard(visible) }
            }
            .padding(.horizontal, RDSpacing.lg)
            .padding(.vertical, RDSpacing.md)
            .padding(.bottom, 40)
        }
        .background(RDColor.background)
        .navigationTitle("Sleep")
        .navigationBarTitleDisplayMode(.large)
        .task {
            isLoading = true
            nights = await model.sleepNights(days: 90)
            isLoading = false
            if model.baselineHistory.isEmpty { await model.loadTrendsHistory() }
        }
    }

    // MARK: - Last night

    private func lastNightCard(_ night: SleepNight) -> some View {
        let need = model.dailyScores.sleepNeed.needMinutes
        return RDCard {
            Text(Calendar.current.isDateInToday(night.date) ? "LAST NIGHT" : night.date.formatted(date: .abbreviated, time: .omitted).uppercased())
                .font(RDFont.captionBold()).foregroundStyle(RDColor.muted)
            HStack(alignment: .firstTextBaseline) {
                Text(SleepMath.formatDuration(minutes: night.asleepMinutes)).font(.system(size: 28, weight: .heavy)).foregroundStyle(RDColor.ink)
                Spacer()
                Text("\(night.bedtime.formatted(date: .omitted, time: .shortened)) – \(night.wake.formatted(date: .omitted, time: .shortened))")
                    .font(RDFont.captionBold()).foregroundStyle(RDColor.muted)
            }
            if need > 0, Calendar.current.isDateInToday(night.date) {
                Text("Your need tonight is about \(SleepMath.formatDuration(minutes: need)). \(model.dailyScores.sleepNeed.summary)")
                    .font(RDFont.caption()).foregroundStyle(RDColor.muted).fixedSize(horizontal: false, vertical: true)
            }
            if night.hasStages {
                hypnogram(night)
                HStack(spacing: RDSpacing.md) {
                    stageTotal("Awake", night.awakeMinutes, Self.color(.awake))
                    stageTotal("REM", night.remMinutes, Self.color(.rem))
                    stageTotal("Core", night.coreMinutes, Self.color(.core))
                    stageTotal("Deep", night.deepMinutes, Self.color(.deep))
                }
            } else {
                Text("No sleep stages for this night. Stages need an Apple Watch worn during sleep.")
                    .font(RDFont.caption()).foregroundStyle(RDColor.muted)
            }
        }
    }

    private func hypnogram(_ night: SleepNight) -> some View {
        Chart(night.segments) { segment in
            BarMark(
                xStart: .value("Start", segment.start),
                xEnd: .value("End", segment.end),
                y: .value("Stage", Self.rowName(segment.stage))
            )
            .foregroundStyle(Self.color(segment.stage))
            .cornerRadius(2)
        }
        .chartYScale(domain: ["Awake", "REM", "Core", "Deep"])
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: 4)) { _ in
                AxisValueLabel(format: .dateTime.hour().minute())
            }
        }
        .frame(height: 130)
        .accessibilityLabel("Sleep stages from \(night.bedtime.formatted(date: .omitted, time: .shortened)) to \(night.wake.formatted(date: .omitted, time: .shortened))")
    }

    private func stageTotal(_ name: String, _ minutes: Double, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 4) {
                Circle().fill(color).frame(width: 8, height: 8)
                Text(name).font(RDFont.caption()).foregroundStyle(RDColor.muted)
            }
            Text(SleepMath.formatDuration(minutes: minutes)).font(RDFont.captionBold()).foregroundStyle(RDColor.ink)
        }
    }

    // MARK: - Duration

    private var durationCard: some View {
        let insight = duration
        return RDCard {
            Text("Time asleep").font(RDFont.headline()).foregroundStyle(RDColor.ink)
            if let range = insight.range {
                Text("Your normal is \(SleepMath.formatDuration(minutes: range.lower)) to \(SleepMath.formatDuration(minutes: range.upper)), based on the 60 nights before today.")
                    .font(RDFont.caption()).foregroundStyle(RDColor.muted).fixedSize(horizontal: false, vertical: true)
            } else {
                Text("Learning your normal: \(insight.daysCollected) of \(BaselineEngine.minimumDays) nights so far.")
                    .font(RDFont.caption()).foregroundStyle(RDColor.muted)
            }
            if insight.daily.count > 1 {
                RDBaselineBandChart(title: "Sleep", unit: "min", daily: insight.daily, rolling: insight.rolling, range: insight.range, color: RDColor.primary)
            } else {
                Text("No sleep in this period yet.").font(RDFont.caption()).foregroundStyle(RDColor.muted)
            }
        }
    }

    // MARK: - Schedule

    private func scheduleCard(_ nights: [SleepNight]) -> some View {
        let spread = SleepMath.bedtimeSpreadMinutes(nights)
        let bedtime = SleepMath.average(nights.map { $0.clockHours($0.bedtime) })
        let wake = SleepMath.average(nights.map { $0.clockHours($0.wake) })
        return RDCard {
            Text("Bed and wake times").font(RDFont.headline()).foregroundStyle(RDColor.ink)
            if let bedtime, let wake {
                Text(Self.scheduleSentence(bedtime: bedtime, wake: wake, spread: spread))
                    .font(RDFont.caption()).foregroundStyle(RDColor.muted).fixedSize(horizontal: false, vertical: true)
            }
            Chart(nights) { night in
                BarMark(
                    x: .value("Night", night.date, unit: .day),
                    yStart: .value("Bedtime", night.clockHours(night.bedtime)),
                    yEnd: .value("Wake", night.clockHours(night.wake)),
                    width: .ratio(0.6)
                )
                .foregroundStyle(RDColor.primary.opacity(0.7))
                .cornerRadius(3)
            }
            .chartYScale(domain: .automatic(includesZero: false, reversed: true))
            .chartYAxis {
                AxisMarks(position: .trailing, values: .automatic(desiredCount: 4)) { value in
                    AxisGridLine().foregroundStyle(RDColor.separator)
                    AxisValueLabel {
                        if let hours = value.as(Double.self) {
                            Text(SleepMath.formatClock(hours: hours)).font(.system(size: 10))
                        }
                    }
                }
            }
            .frame(height: 160)
        }
    }

    // MARK: - Stages

    private func stagesCard(_ nights: [SleepNight]) -> some View {
        let staged = nights.filter(\.hasStages)
        let last = self.nights.last
        let rows: [StageRow] = [
            StageRow(name: "REM", average: SleepMath.average(staged.map(\.remMinutes)), last: last?.remMinutes, color: Self.color(.rem)),
            StageRow(name: "Core", average: SleepMath.average(staged.map(\.coreMinutes)), last: last?.coreMinutes, color: Self.color(.core)),
            StageRow(name: "Deep", average: SleepMath.average(staged.map(\.deepMinutes)), last: last?.deepMinutes, color: Self.color(.deep)),
            StageRow(name: "Awake", average: SleepMath.average(staged.map(\.awakeMinutes)), last: last?.awakeMinutes, color: Self.color(.awake))
        ]
        return RDCard {
            Text("Stages").font(RDFont.headline()).foregroundStyle(RDColor.ink)
            Text("Average per night in this period, with last night next to it.")
                .font(RDFont.caption()).foregroundStyle(RDColor.muted)
            ForEach(rows) { row in
                HStack {
                    Circle().fill(row.color).frame(width: 8, height: 8)
                    Text(row.name).font(RDFont.body()).foregroundStyle(RDColor.ink)
                    Spacer()
                    Text(row.averageText).font(RDFont.bodyBold()).foregroundStyle(RDColor.ink)
                    Text(row.lastText).font(RDFont.caption()).foregroundStyle(RDColor.muted)
                        .frame(width: 92, alignment: .trailing)
                }
                .frame(minHeight: 32)
            }
        }
    }

    private struct StageRow: Identifiable {
        let name: String
        let average: Double?
        let last: Double?
        let color: Color
        var id: String { name }
        var averageText: String { average.map { SleepMath.formatDuration(minutes: $0) } ?? "—" }
        var lastText: String { last.map { "last " + SleepMath.formatDuration(minutes: $0) } ?? "" }
    }

    static func scheduleSentence(bedtime: Double, wake: Double, spread: Double?) -> String {
        var text = "On average asleep at \(SleepMath.formatClock(hours: bedtime)), awake at \(SleepMath.formatClock(hours: wake))."
        if let spread {
            text += " Bedtime varies by about \(Int(spread.rounded())) min"
            text += spread > 45 ? "; a steadier bedtime usually helps sleep quality." : "."
        }
        return text
    }

    static func rowName(_ stage: SleepStage) -> String {
        switch stage {
        case .awake, .inBed: return "Awake"
        case .rem: return "REM"
        case .core, .unspecified: return "Core"
        case .deep: return "Deep"
        }
    }

    static func color(_ stage: SleepStage) -> Color {
        switch stage {
        case .awake, .inBed: return Color.orange.opacity(0.8)
        case .rem: return Color(red: 0.36, green: 0.62, blue: 0.98)
        case .core, .unspecified: return Color(red: 0.25, green: 0.36, blue: 0.85)
        case .deep: return Color(red: 0.2, green: 0.17, blue: 0.55)
        }
    }
}
