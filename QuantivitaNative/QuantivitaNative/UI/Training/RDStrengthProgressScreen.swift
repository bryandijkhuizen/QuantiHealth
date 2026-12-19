import Charts
import SwiftUI

/// Training > Index > Strength progress (docs/design/insights/screens/StrengthProgress.dc.html,
/// screen 50): estimated 1RM per exercise (best set per session), hard sets per muscle
/// group per week, and volume against the 4 weeks before.
struct RDStrengthProgressScreen: View {
    @EnvironmentObject private var model: AppModel
    @State private var weeks = 12
    @State private var workouts: [Workout] = []
    @State private var exerciseKey: String?
    @State private var loading = true
    @State private var selection: Date?

    private var since: Date { Calendar.current.date(byAdding: .weekOfYear, value: -weeks, to: .now) ?? .distantPast }
    private var visible: [Workout] { workouts.filter { $0.startTime >= since } }
    private var options: [StrengthProgressMath.ExerciseOption] { StrengthProgressMath.exerciseOptions(visible) }
    private var selectedOption: StrengthProgressMath.ExerciseOption? {
        options.first { $0.key == exerciseKey } ?? options.first
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: RDSpacing.md) {
                RDSegmentedControl(options: [(value: 4, title: "4W"), (value: 12, title: "12W"), (value: 26, title: "6M"), (value: 52, title: "1Y")], selection: $weeks)
                if loading {
                    ProgressView().frame(maxWidth: .infinity).padding(.top, RDSpacing.xl)
                } else if options.isEmpty {
                    RDCard { Text("No weighted working sets in this period.").foregroundStyle(RDColor.muted) }
                } else {
                    e1rmCard
                    muscleCard
                    volumeCard
                }
            }
            .padding(.horizontal, RDSpacing.lg)
            .padding(.vertical, RDSpacing.md)
            .padding(.bottom, 40)
        }
        .background(RDColor.background)
        .navigationTitle("Strength progress")
        .navigationBarTitleDisplayMode(.large)
        .task {
            // Always a year back, so switching period doesn't refetch.
            let yearAgo = Calendar.current.date(byAdding: .weekOfYear, value: -52, to: .now) ?? .distantPast
            workouts = await model.strengthHistory(since: yearAgo)
            loading = false
        }
    }

    // MARK: - e1RM

    private var e1rmCard: some View {
        let option = selectedOption
        let points = option.map { StrengthProgressMath.sessions(for: $0.key, in: visible) } ?? []
        let reliable = points.filter { !$0.isHighRep }
        let trend = StrengthProgressMath.trendLine(points)
        let selected = selection.flatMap { date in points.min { abs($0.date.timeIntervalSince(date)) < abs($1.date.timeIntervalSince(date)) } }
        return RDCard {
            Menu {
                ForEach(options) { option in
                    Button("\(option.name) · \(option.sessions)×") { exerciseKey = option.key; selection = nil }
                }
            } label: {
                HStack(spacing: 6) {
                    Text(option?.name ?? "Exercise").font(RDFont.bodyBold())
                    Image(systemName: "chevron.down").font(.system(size: 12, weight: .bold))
                }
                .foregroundStyle(RDColor.ink)
                .padding(.horizontal, 12).frame(height: 36)
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(RDColor.separatorStrong))
            }
            HStack(alignment: .lastTextBaseline, spacing: RDSpacing.lg) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Estimated 1RM").font(RDFont.captionBold()).foregroundStyle(RDColor.muted)
                    HStack(alignment: .firstTextBaseline, spacing: 3) {
                        Text(reliable.map(\.e1rm).max().map(Self.kg) ?? "–").font(.system(size: 30, weight: .heavy)).foregroundStyle(RDColor.ink)
                        Text("kg").font(RDFont.bodyBold()).foregroundStyle(RDColor.muted)
                    }
                }
                if let first = reliable.first, let last = reliable.last, reliable.count > 1 {
                    let change = last.e1rm - first.e1rm
                    Text("\(change >= 0 ? "↑" : "↓") \(Self.kg(abs(change))) kg in \(weeks) weeks")
                        .font(RDFont.captionBold())
                        .foregroundStyle(change >= 0 ? RDColor.mind : RDColor.warningText)
                }
            }
            if let selected {
                HStack(spacing: RDSpacing.md) {
                    Text(selected.date.formatted(.dateTime.day().month(.abbreviated))).font(RDFont.captionBold())
                    Text("\(Self.kg(selected.weightKg)) kg × \(selected.reps)").font(RDFont.caption())
                    Text("e1RM \(Self.kg(selected.e1rm))\(selected.isPersonalBest ? " · new best" : selected.isHighRep ? " · over 10 reps" : "")")
                        .font(RDFont.captionBold())
                        .foregroundStyle(selected.isPersonalBest ? RDColor.warningText : RDColor.ink)
                }
                .padding(.horizontal, RDSpacing.md).padding(.vertical, RDSpacing.sm)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RDColor.background, in: RoundedRectangle(cornerRadius: 12))
            }
            Chart {
                if let trend {
                    ForEach([trend.start, trend.end]) { point in
                        LineMark(x: .value("Date", point.date), y: .value("Trend", point.e1rm), series: .value("Series", "Trend"))
                            .foregroundStyle(RDColor.primary.opacity(0.5))
                            .lineStyle(StrokeStyle(lineWidth: 2, dash: [6, 4]))
                    }
                }
                ForEach(reliable) { point in
                    LineMark(x: .value("Date", point.date), y: .value("e1RM", point.e1rm), series: .value("Series", "Sessions"))
                        .foregroundStyle(RDColor.primary.opacity(0.3))
                }
                ForEach(points) { point in
                    PointMark(x: .value("Date", point.date), y: .value("e1RM", point.e1rm))
                        .symbol(point.isPersonalBest ? AnyChartSymbolShape(BasicChartSymbolShape.diamond) : AnyChartSymbolShape(BasicChartSymbolShape.circle))
                        .symbolSize(point.isPersonalBest ? 90 : 45)
                        .foregroundStyle(point.isHighRep ? RDColor.inactiveBorder : point.isPersonalBest ? RDColor.warningText : RDColor.primary)
                        .opacity(point.isHighRep ? 0.7 : 1)
                }
                if let selected {
                    RuleMark(x: .value("Selected", selected.date)).foregroundStyle(RDColor.ink.opacity(0.4)).lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                }
            }
            .chartLegend(.hidden)
            .chartYScale(domain: Self.domain(points))
            .chartXSelection(value: $selection)
            .chartXAxis { AxisMarks(values: .automatic(desiredCount: 4)) { _ in AxisGridLine(); AxisValueLabel(format: .dateTime.day().month(.abbreviated)) } }
            .chartYAxis { AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) }
            .frame(height: 170)
            .accessibilityLabel("\(option?.name ?? "Exercise") estimated one rep max per session, best \(reliable.map(\.e1rm).max().map(Self.kg) ?? "unknown") kilograms")
            HStack(spacing: RDSpacing.md) {
                legend(Circle().fill(RDColor.primary).frame(width: 8, height: 8), "Best set")
                legend(Image(systemName: "diamond.fill").font(.system(size: 9)).foregroundStyle(RDColor.warningText), "New best")
                legend(Circle().fill(RDColor.inactiveBorder).frame(width: 8, height: 8), "Over 10 reps")
            }
        }
    }

    // MARK: - Sets per muscle group

    private var muscleCard: some View {
        let groups = StrengthProgressMath.setsPerMuscleGroup(visible, weeks: min(weeks, 12))
        let behind = groups.filter { $0.average >= 3 && Double($0.thisWeek) <= $0.average - 2 }.max { ($0.average - Double($0.thisWeek)) < ($1.average - Double($1.thisWeek)) }
        return RDCard {
            Text("Hard sets per muscle group").font(RDFont.headline()).foregroundStyle(RDColor.ink)
            Text(behind.map { "This week vs your 4-week average. \($0.name) got \(Int(($0.average - Double($0.thisWeek)).rounded())) fewer sets than usual." } ?? "This week vs your 4-week average.")
                .font(RDFont.caption()).foregroundStyle(RDColor.muted).fixedSize(horizontal: false, vertical: true)
            if groups.isEmpty {
                Text("No hard sets in this period.").font(RDFont.caption()).foregroundStyle(RDColor.muted)
            }
            ForEach(groups.prefix(8)) { group in
                HStack(spacing: RDSpacing.sm) {
                    Text(group.name).font(RDFont.captionBold()).foregroundStyle(RDColor.ink).lineLimit(1).frame(width: 84, alignment: .leading)
                    Chart {
                        ForEach(Array(group.weeks.enumerated()), id: \.offset) { index, sets in
                            BarMark(x: .value("Week", Double(index)), y: .value("Sets", sets), width: .fixed(6))
                                .foregroundStyle(index == group.weeks.count - 1 ? (Double(sets) <= group.average - 2 ? RDColor.warningText : RDColor.primary) : RDColor.primary.opacity(0.25))
                        }
                        if group.average > 0 {
                            RuleMark(y: .value("Average", group.average)).foregroundStyle(RDColor.ink.opacity(0.5)).lineStyle(StrokeStyle(lineWidth: 1, dash: [2, 3]))
                        }
                    }
                    .chartXAxis(.hidden).chartYAxis(.hidden)
                    .chartXScale(domain: -0.5...(Double(group.weeks.count) - 0.5))
                    .frame(width: 120, height: 28)
                    Spacer(minLength: 0)
                    Text(statusText(group)).font(RDFont.captionBold()).foregroundStyle(RDColor.ink).multilineTextAlignment(.trailing)
                }
                .frame(minHeight: 36)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(group.name), \(group.thisWeek) hard sets this week, average \(Int(group.average.rounded()))")
            }
            HStack(spacing: RDSpacing.md) {
                legend(RoundedRectangle(cornerRadius: 2).fill(RDColor.primary).frame(width: 7, height: 12), "This week")
                legend(Capsule().stroke(RDColor.ink.opacity(0.6), style: StrokeStyle(lineWidth: 1, dash: [2, 2])).frame(width: 16, height: 1), "4-week average")
            }
        }
    }

    private func statusText(_ group: StrengthProgressMath.MuscleWeeks) -> String {
        let delta = Double(group.thisWeek) - group.average
        let note = group.average < 1 ? "" : abs(delta) >= 2 ? " · \(delta > 0 ? "+" : "−")\(Int(abs(delta).rounded())) vs avg" : " · on track"
        return "\(group.thisWeek) sets\(note)"
    }

    // MARK: - Volume

    private var volumeCard: some View {
        let volume = StrengthProgressMath.volume(workouts)
        return RDCard {
            HStack(alignment: .firstTextBaseline) {
                Text("Volume").font(RDFont.headline()).foregroundStyle(RDColor.ink)
                Spacer()
                Text("last 4 weeks vs 4 before").font(RDFont.caption()).foregroundStyle(RDColor.muted)
            }
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Total lifted").font(RDFont.captionBold()).foregroundStyle(RDColor.muted)
                    Text("\(Int(volume.currentKg.rounded()).formatted()) kg").font(RDFont.cardTitle()).foregroundStyle(RDColor.ink)
                    if let change = volume.change {
                        Text("\(change >= 0 ? "+" : "−")\(Int((abs(change) * 100).rounded()))% vs \(Int(volume.previousKg.rounded()).formatted())")
                            .font(RDFont.captionBold()).foregroundStyle(change >= 0 ? RDColor.mind : RDColor.warningText)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Workouts").font(RDFont.captionBold()).foregroundStyle(RDColor.muted)
                    Text("\(volume.currentWorkouts)").font(RDFont.cardTitle()).foregroundStyle(RDColor.ink)
                    Text(volume.currentWorkouts == volume.previousWorkouts ? "same as before" : "\(volume.previousWorkouts) before").font(RDFont.caption()).foregroundStyle(RDColor.muted)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    // MARK: - Helpers

    private func legend(_ swatch: some View, _ text: String) -> some View {
        HStack(spacing: 6) { swatch; Text(text).font(.system(size: 12)).foregroundStyle(RDColor.muted) }
    }

    static func kg(_ value: Double) -> String { value.formatted(.number.precision(.fractionLength(0...1))) }

    static func domain(_ points: [StrengthProgressMath.SessionPoint]) -> ClosedRange<Double> {
        let values = points.map(\.e1rm)
        guard let low = values.min(), let high = values.max() else { return 0...1 }
        let pad = max((high - low) * 0.15, 2)
        return (low - pad)...(high + pad)
    }
}
