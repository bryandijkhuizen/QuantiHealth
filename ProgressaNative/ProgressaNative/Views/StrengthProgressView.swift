import Charts
import SwiftUI

/// Estimated 1RM per exercise (best set per workout), hard sets per muscle group per week, and
/// volume against the 4 weeks before. The last 3 months of the first are free, the rest is Pro.
struct StrengthProgressView: View {
    @EnvironmentObject private var model: ProgressaModel
    @EnvironmentObject private var analysis: AnalysisModel
    @Environment(\.pgAccent) private var accent
    @EnvironmentObject private var pro: SubscriptionModel
    /// 0 is everything.
    @State private var weeks = ProFeature.freeWeeks
    @State private var exerciseKey: String?
    @State private var selection: Date?
    @StateObject private var ad = AdSlot(.strengthProgress)

    private var visible: [AnalysisWorkout] {
        guard weeks > 0 else { return analysis.strength }
        let since = Calendar.current.date(byAdding: .weekOfYear, value: -weeks, to: .now) ?? .distantPast
        return analysis.strength.filter { $0.startTime >= since }
    }

    private var isLocked: Bool { !pro.isPro && (weeks == 0 || weeks > ProFeature.freeWeeks) }

    var body: some View {
        let workouts = visible
        let options = StrengthProgressMath.exerciseOptions(workouts)
        AnalysisPage(title: "Strength progress") {
            Picker("Period", selection: $weeks) {
                Text("4W").tag(4); Text("3M").tag(ProFeature.freeWeeks); Text("6M").tag(26); Text("1Y").tag(52); Text("All").tag(0)
            }
            .pickerStyle(.segmented)
            if isLocked {
                ProGate(feature: .fullHistory) { EmptyView() }
            } else if case let .failed(text) = analysis.strengthState, analysis.strength.isEmpty {
                AnalysisNotice(kind: .failed(text) { Task { await load() } })
            } else if analysis.strengthState != .loaded, analysis.strength.isEmpty {
                AnalysisNotice(kind: .loading("Loading your workouts…"))
            } else if let option = options.first(where: { $0.key == exerciseKey }) ?? options.first {
                strengthCard(option, options, workouts)
                AdCard(slot: ad)
            } else {
                AnalysisNotice(kind: .empty("No weighted working sets in this period."))
            }
            if !pro.isPro || !analysis.strength.isEmpty {
                ProGate(feature: .plateaus) { PlateauCard(workouts: analysis.strength) }
                ProGate(feature: .muscleGroups) { muscleCard(workouts); volumeCard }
            }
        }
        .onChange(of: weeks) { _ in selection = nil }
        .loadsAd(ad)
        .refreshable { await load() }
        .task(id: pro.isPro) { await load() }
    }

    private func load() async { await analysis.loadStrength(everything: pro.isPro) }

    // MARK: Estimated 1RM

    private func strengthCard(_ option: StrengthProgressMath.ExerciseOption, _ options: [StrengthProgressMath.ExerciseOption], _ workouts: [AnalysisWorkout]) -> some View {
        let points = StrengthProgressMath.sessions(for: option.key, in: workouts)
        let reliable = points.filter { !$0.isHighRep }
        let best = reliable.map(\.e1rm).max().map(number)
        return PGCard {
            Menu {
                ForEach(options) { option in
                    Button("\(option.name) · \(option.sessions)×") { exerciseKey = option.key; selection = nil }
                }
            } label: {
                HStack(spacing: 6) {
                    Text(option.name).font(PGFont.headline()).lineLimit(1)
                    Image(systemName: "chevron.down").font(.system(size: 12, weight: .bold))
                }
                .foregroundStyle(PGColor.ink)
                .padding(.horizontal, PGSpacing.md).frame(minHeight: PGMetrics.minTouchTarget)
                .background(PGColor.surfaceRaised, in: RoundedRectangle(cornerRadius: PGRadius.control, style: .continuous))
            }
            .accessibilityLabel("Exercise, \(option.name)")
            HStack(alignment: .lastTextBaseline) {
                PGStat(label: "Estimated 1RM", value: best ?? "–", unit: unit, size: 32)
                if let first = reliable.first, let last = reliable.last, reliable.count > 1 {
                    let change = last.e1rm - first.e1rm
                    Text("\(change >= 0 ? "↑" : "↓") \(number(abs(change))) \(unit) \(period)")
                        .font(PGFont.captionBold()).foregroundStyle(change >= 0 ? PGColor.success : PGColor.warning)
                }
            }
            chart(points, reliable)
                .accessibilityLabel("\(option.name), estimated one rep max per workout, best \(best ?? "unknown") \(unit)")
            if let selected = selected(points) {
                HStack(spacing: PGSpacing.md) {
                    Text(selected.date.formatted(.dateTime.day().month(.abbreviated))).font(PGFont.captionBold())
                    Text("\(number(selected.weightKg)) \(unit) × \(selected.reps)").font(PGFont.caption())
                    Text("1RM \(number(selected.e1rm))\(selected.isPersonalBest ? " · new best" : selected.isHighRep ? " · over 10 reps" : "")")
                        .font(PGFont.captionBold()).foregroundStyle(selected.isPersonalBest ? PGColor.warning : PGColor.ink)
                }
                .foregroundStyle(PGColor.ink)
                .padding(.horizontal, PGSpacing.md).padding(.vertical, PGSpacing.sm)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(PGColor.surfaceRaised, in: RoundedRectangle(cornerRadius: PGRadius.control, style: .continuous))
            }
            HStack(spacing: PGSpacing.md) {
                AnalysisLegend(text: "Best set") { Circle().fill(accent.text).frame(width: 8, height: 8) }
                AnalysisLegend(text: "New best") { Image(systemName: "diamond.fill").font(.system(size: 9)).foregroundStyle(PGColor.warning) }
                AnalysisLegend(text: "Over 10 reps") { Circle().strokeBorder(PGColor.muted, lineWidth: 1.5).frame(width: 9, height: 9) }
            }
            if selection == nil, !points.isEmpty {
                Text("Tap a point to see the set behind it.").font(PGFont.text(12)).foregroundStyle(PGColor.muted)
            }
        }
    }

    private func chart(_ points: [StrengthProgressMath.SessionPoint], _ reliable: [StrengthProgressMath.SessionPoint]) -> some View {
        Chart {
            if let trend = StrengthProgressMath.trendLine(points) {
                ForEach([trend.start, trend.end]) { point in
                    LineMark(x: .value("Date", point.date), y: .value("Trend", shown(point.e1rm)), series: .value("Series", "Trend"))
                        .foregroundStyle(accent.text.opacity(0.6)).lineStyle(StrokeStyle(lineWidth: 2, dash: [6, 4]))
                }
            }
            ForEach(reliable) { point in
                LineMark(x: .value("Date", point.date), y: .value("1RM", shown(point.e1rm)), series: .value("Series", "Workouts"))
                    .foregroundStyle(accent.text.opacity(0.3))
            }
            ForEach(points) { point in
                PointMark(x: .value("Date", point.date), y: .value("1RM", shown(point.e1rm)))
                    .symbol {
                        if point.isPersonalBest { Image(systemName: "diamond.fill").font(.system(size: 11)).foregroundStyle(PGColor.warning) }
                        else if point.isHighRep { Circle().strokeBorder(PGColor.muted, lineWidth: 1.5).frame(width: 9, height: 9) }
                        else { Circle().fill(accent.text).frame(width: 8, height: 8) }
                    }
            }
            if let selected = selected(points) {
                RuleMark(x: .value("Selected", selected.date)).foregroundStyle(PGColor.muted).lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
            }
        }
        .chartYScale(domain: domain(points))
        .chartXAxis { AxisMarks(values: .automatic(desiredCount: 4)) { _ in AxisGridLine().foregroundStyle(PGColor.line); AxisValueLabel(format: isLong(points) ? .dateTime.month(.abbreviated).year(.twoDigits) : .dateTime.day().month(.abbreviated)) } }
        .chartYAxis { AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) { _ in AxisGridLine().foregroundStyle(PGColor.line); AxisValueLabel() } }
        // chartXSelection needs iOS 17; a tap also leaves scrolling alone.
        .chartOverlay { proxy in
            GeometryReader { geometry in
                Rectangle().fill(.clear).contentShape(Rectangle())
                    .gesture(SpatialTapGesture().onEnded { tap in
                        guard let date: Date = proxy.value(atX: tap.location.x - geometry[proxy.plotAreaFrame].origin.x) else { return }
                        let next = nearest(points, to: date)?.date
                        selection = next == selection ? nil : next
                    })
            }
        }
        .frame(height: 180)
    }

    private func isLong(_ points: [StrengthProgressMath.SessionPoint]) -> Bool {
        guard let first = points.first, let last = points.last else { return false }
        return last.date.timeIntervalSince(first.date) > 300 * 86_400
    }

    private func nearest(_ points: [StrengthProgressMath.SessionPoint], to date: Date) -> StrengthProgressMath.SessionPoint? {
        points.min { abs($0.date.timeIntervalSince(date)) < abs($1.date.timeIntervalSince(date)) }
    }

    private func selected(_ points: [StrengthProgressMath.SessionPoint]) -> StrengthProgressMath.SessionPoint? {
        selection.flatMap { date in points.first { $0.date == date } }
    }

    private func domain(_ points: [StrengthProgressMath.SessionPoint]) -> ClosedRange<Double> {
        let values = points.map { shown($0.e1rm) }
        guard let low = values.min(), let high = values.max() else { return 0...1 }
        let pad = max((high - low) * 0.15, 2)
        return (low - pad)...(high + pad)
    }

    // MARK: Sets per muscle group

    private func muscleCard(_ workouts: [AnalysisWorkout]) -> some View {
        let groups = StrengthProgressMath.setsPerMuscleGroup(workouts, weeks: weeks == 0 ? 12 : min(weeks, 12))
        let behind = groups.filter { $0.average >= 3 && Double($0.thisWeek) <= $0.average - 2 }
            .max { $0.average - Double($0.thisWeek) < $1.average - Double($1.thisWeek) }
        return PGCard {
            Text("Hard sets per muscle group").font(PGFont.cardTitle()).foregroundStyle(PGColor.ink)
            Text("This week vs your 4-week average." + (behind.map { " \($0.name) got \(Int(($0.average - Double($0.thisWeek)).rounded())) fewer sets than usual." } ?? ""))
                .font(PGFont.caption()).foregroundStyle(PGColor.muted)
            if groups.isEmpty { Text("No hard sets in this period.").font(PGFont.caption()).foregroundStyle(PGColor.muted) }
            ForEach(groups.prefix(8)) { group in
                HStack(spacing: PGSpacing.sm) {
                    Text(group.name).font(PGFont.captionBold()).foregroundStyle(PGColor.ink).lineLimit(1).minimumScaleFactor(0.8).frame(width: 84, alignment: .leading)
                    bars(group).frame(maxWidth: 120).frame(height: 28)
                    Spacer(minLength: 0)
                    Text(status(group)).font(PGFont.captionBold()).foregroundStyle(PGColor.ink).multilineTextAlignment(.trailing)
                }
                .frame(minHeight: 36)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(group.name), \(group.thisWeek) hard sets this week, average \(Int(group.average.rounded()))")
            }
            HStack(spacing: PGSpacing.md) {
                AnalysisLegend(text: "This week") { RoundedRectangle(cornerRadius: 2).fill(accent.text).frame(width: 7, height: 12) }
                AnalysisLegend(text: "4-week average") { Rectangle().fill(PGColor.muted).frame(width: 16, height: 1) }
            }
        }
    }

    private func bars(_ group: StrengthProgressMath.MuscleWeeks) -> some View {
        Chart {
            ForEach(Array(group.weeks.enumerated()), id: \.offset) { index, sets in
                let isCurrent = index == group.weeks.count - 1
                BarMark(x: .value("Week", Double(index)), y: .value("Sets", sets), width: .fixed(6))
                    .foregroundStyle(!isCurrent ? accent.text.opacity(0.3) : Double(sets) <= group.average - 2 ? PGColor.warning : accent.text)
            }
            if group.average > 0 {
                RuleMark(y: .value("Average", group.average)).foregroundStyle(PGColor.muted).lineStyle(StrokeStyle(lineWidth: 1, dash: [2, 3]))
            }
        }
        .chartXAxis(.hidden).chartYAxis(.hidden)
        .chartXScale(domain: -0.5...(Double(group.weeks.count) - 0.5))
    }

    private func status(_ group: StrengthProgressMath.MuscleWeeks) -> String {
        let delta = Double(group.thisWeek) - group.average
        let note = group.average < 1 ? "" : abs(delta) >= 2 ? " · \(delta > 0 ? "+" : "−")\(Int(abs(delta).rounded())) vs avg" : " · on track"
        return "\(group.thisWeek) set\(group.thisWeek == 1 ? "" : "s")\(note)"
    }

    // MARK: Volume

    private var volumeCard: some View {
        let volume = StrengthProgressMath.volume(analysis.strength)
        return PGCard {
            Text("Volume").font(PGFont.cardTitle()).foregroundStyle(PGColor.ink)
            Text("Last 4 weeks vs the 4 before.").font(PGFont.caption()).foregroundStyle(PGColor.muted)
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: PGSpacing.xs) {
                    PGStat(label: "Total lifted", value: whole(volume.currentKg), unit: unit)
                    if let change = volume.change {
                        Text("\(change >= 0 ? "+" : "−")\(Int((abs(change) * 100).rounded()))% vs \(whole(volume.previousKg))")
                            .font(PGFont.captionBold()).foregroundStyle(change >= 0 ? PGColor.success : PGColor.warning)
                    }
                }
                VStack(alignment: .leading, spacing: PGSpacing.xs) {
                    PGStat(label: "Workouts", value: "\(volume.currentWorkouts)")
                    Text(volume.currentWorkouts == volume.previousWorkouts ? "same as before" : "\(volume.previousWorkouts) before")
                        .font(PGFont.caption()).foregroundStyle(PGColor.muted)
                }
            }
            ForEach(StrengthProgressMath.volumePerMuscleGroup(analysis.strength).prefix(8)) { group in
                HStack(spacing: PGSpacing.sm) {
                    Text(group.name).font(PGFont.captionBold()).foregroundStyle(PGColor.ink).lineLimit(1)
                    Spacer(minLength: 0)
                    Text("\(whole(group.currentKg)) \(unit)").font(PGFont.captionBold()).foregroundStyle(PGColor.ink)
                    Text(group.change.map { "\($0 >= 0 ? "+" : "−")\(Int((abs($0) * 100).rounded()))%" } ?? "new")
                        .font(PGFont.caption()).foregroundStyle(PGColor.muted).frame(width: 56, alignment: .trailing)
                }
                .frame(minHeight: 28)
                .accessibilityElement(children: .combine)
            }
        }
    }

    private var period: String {
        switch weeks {
        case 0: "since your first workout"
        case 52: "in 1 year"
        case 26: "in 6 months"
        case ProFeature.freeWeeks: "in 3 months"
        default: "in \(weeks) weeks"
        }
    }
    private var unit: String { model.workoutWeightUnit }
    private func shown(_ kg: Double) -> Double { model.workoutWeightForDisplay(kg) }
    private func number(_ kg: Double) -> String { shown(kg).formatted(.number.precision(.fractionLength(0...1))) }
    private func whole(_ kg: Double) -> String { Int(shown(kg).rounded()).formatted() }
}
