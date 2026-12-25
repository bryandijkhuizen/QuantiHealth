import SwiftUI

struct RunningPage: View {
    @Environment(AppState.self) private var state
    @Environment(\.pageWidth) private var width
    var sample: Dashboard

    var body: some View {
        let data = sample.data, p = Period.make(state.periodKey, data: data), fmt = data.fmt
        let runs = data.current(.running, p)
        Page(title: "Running", sport: .running) {
            PageNote(text: state.compareOn && p.previousLabel != nil
                ? "\(fmt.span(p.start, p.end)), compared with the \(p.previousLabel!)" : fmt.span(p.start, p.end))
            if runs.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Nothing recorded in this period").font(QVFont.head(20)).foregroundStyle(QV.ink)
                    Text("Choose a longer period.").font(QVFont.text()).foregroundStyle(QV.muted)
                }
                .card()
            } else {
                kpis(data, p, runs)
                InsightsCard(insights: Insights.forSport(.running, data, p))
                volume(data, p, runs)
                pace(data, p, runs)
                if width >= 1000 {
                    HStack(alignment: .top, spacing: QV.gap) {
                        zones(runs).frame(maxHeight: .infinity)
                        best(data, runs).frame(maxHeight: .infinity)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                } else {
                    zones(runs)
                    best(data, runs)
                }
                table(data, runs)
            }
        }
    }

    private func kpis(_ data: TrainingData, _ p: Period, _ runs: [DashWorkout]) -> some View {
        func delta(_ f: @escaping ([DashWorkout]) -> Double?, _ kind: DeltaKind = .amount) -> Delta? {
            data.delta(f, sport: .running, period: p, kind: kind, compare: state.compareOn)
        }
        let hr = Stats.heartRate(runs)
        return KPIRow(items: [
            .init(label: "Distance", value: Fmt.km(Stats.distance(runs)), unit: "km", delta: delta { Stats.distance($0) }),
            .init(label: "Sessions", value: String(runs.count), delta: delta({ Double($0.count) }, .count)),
            .init(label: "Time", value: Fmt.hm(Stats.seconds(runs)), delta: delta { Stats.seconds($0) }),
            .init(label: "Avg pace", value: Stats.pace(runs).map(Fmt.mmss) ?? "No data", unit: "/km", delta: delta(Stats.pace, .pace)),
            .init(label: "Avg heart rate", value: hr.map { String(Fmt.roundInt($0)) } ?? "No data", unit: hr == nil ? "" : "bpm", delta: delta(Stats.heartRate, .heartRate)),
        ])
    }

    private func volume(_ data: TrainingData, _ p: Period, _ runs: [DashWorkout]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            CardHeader(title: "Distance per \(p.unit.rawValue)") { LegendText(text: "km. Dashed: \(p.unit.rawValue) not complete") }
            BarsChart(buckets: data.buckets(runs, p, unit: p.unit),
                      series: [BarSeries(name: "Running", color: Sport.running.color) { Stats.distance($0.workouts) }],
                      unit: p.unit, maxBarWidth: 44,
                      title: { Fmt.num($0, 1) + " km" }, detail: { Fmt.num($0, 1) + " km" }, topLabel: { Fmt.num($0, 1) }, word: "run")
        }
        .card()
        .id("volume")
    }

    private func pace(_ data: TrainingData, _ p: Period, _ runs: [DashWorkout]) -> some View {
        let fmt = data.fmt
        let kinds = RunKind.allCases.filter { k in runs.contains { $0.runKind == k } }
        let easy = runs.filter { $0.runKind == .easy }.sorted { $0.day < $1.day }
        let mark: (DashWorkout) -> MarkKind = { $0.runKind?.mark ?? .dot }
        return VStack(alignment: .leading, spacing: 0) {
            CardHeader(title: "Pace and heart rate per run") {
                HStack(spacing: 16) {
                    ForEach(kinds, id: \.self) { kind in
                        HStack(spacing: 6) {
                            MarkShape(kind: kind.mark).fill(QV.muted).frame(width: 11, height: 11)
                            LegendText(text: kind.label)
                        }
                    }
                    HStack(spacing: 6) {
                        Rectangle().fill(.clear).frame(width: 22, height: 2)
                            .overlay(Line().stroke(QV.ink, style: StrokeStyle(lineWidth: 2, dash: [6, 3])))
                        LegendText(text: p.isLong ? "Easy runs, monthly average" : "Trend of easy runs")
                    }
                    if runs.contains(where: { $0.heartRate == nil }) {
                        HStack(spacing: 6) {
                            MarkShape(kind: .cross).stroke(QV.muted, lineWidth: 1.8).frame(width: 10, height: 10)
                            LegendText(text: "No heart rate recorded")
                        }
                    }
                }
            }
            WorkoutPanels(workouts: runs, period: p, panels: [
                WorkoutPanel(title: "Pace, min/km (faster is higher)", color: Sport.running.color, height: 230,
                             value: { $0.paceSecondsPerKm }, format: { Fmt.mmss($0) }, steps: [5, 10, 15, 30, 60], inverted: true, mark: mark,
                             trend: Trend.line(easy, value: { $0.paceSecondsPerKm }, period: p, data: data)),
                WorkoutPanel(title: "Average heart rate, bpm", color: QV.heart, height: 150,
                             value: { $0.heartRate }, format: { Fmt.num($0) }, marksMissing: true, mark: mark),
            ]) { w in
                ["\(w.paceSecondsPerKm.map(Fmt.mmss) ?? "No pace") /km · \(w.heartRate.map { "\(Fmt.roundInt($0)) bpm" } ?? "No heart rate")",
                 "\(w.title), \(Fmt.num(w.distanceKm ?? 0, 2)) km",
                 "\(Fmt.weekday(w.day)) \(fmt.date(w.day))"]
            }
        }
        .card()
        .id("pace")
    }

    private func zones(_ runs: [DashWorkout]) -> some View {
        let z = Stats.zoneSeconds(runs), total = max(z.reduce(0, +), 1), top = max(z.max() ?? 0, 1)
        let without = runs.filter { $0.heartRate == nil }.count
        return VStack(alignment: .leading, spacing: 0) {
            CardHeader(title: "Time in heart rate zones")
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 12) {
                ForEach(Array(sample.zones.enumerated()), id: \.offset) { i, zone in
                    GridRow {
                        Text(zone.name).font(QVFont.head(14)).foregroundStyle(QV.ink)
                        Text(zone.range).font(QVFont.text(13)).foregroundStyle(QV.muted)
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Capsule().fill(QV.raised)
                                Capsule().fill(QV.heart).frame(width: max(z[i] > 0 ? 3 : 0, geo.size.width * CGFloat(z[i] / top)))
                            }
                        }
                        .frame(height: 10).frame(maxWidth: .infinity)
                        Text(z[i] > 0 ? Fmt.hm(z[i]) : "0 min").font(QVFont.text()).foregroundStyle(QV.ink).gridColumnAlignment(.trailing)
                        Text("\(Fmt.roundInt(z[i] / total * 100))%").font(QVFont.text()).foregroundStyle(QV.muted).gridColumnAlignment(.trailing)
                    }
                }
            }
            Text("Ranges in bpm." + (without > 0 ? " \(Fmt.plural(without, "run")) without heart rate \(without > 1 ? "are" : "is") not included." : ""))
                .font(QVFont.text()).foregroundStyle(QV.muted).padding(.top, 14)
            Spacer(minLength: 0)
        }
        .card()
        .id("zones")
    }

    private func best(_ data: TrainingData, _ runs: [DashWorkout]) -> some View {
        let fmt = data.fmt
        let all = data.log.filter { $0.sport == .running }
        let rows: [(String, Double, BestEfforts.Best?, BestEfforts.Best?)] = [
            ("1 km", 1, BestEfforts.best(runs, km: 1), BestEfforts.best(all, km: 1)),
            ("5 km", 5, BestEfforts.best(runs, km: 5), BestEfforts.best(all, km: 5)),
            ("10 km", 10, BestEfforts.best(runs, km: 10), BestEfforts.best(all, km: 10)),
            ("Half marathon", BestEfforts.halfMarathonKm, BestEfforts.bestHalfMarathon(runs), BestEfforts.bestHalfMarathon(all)),
        ]
        return VStack(alignment: .leading, spacing: 0) {
            CardHeader(title: "Best times")
            Grid(alignment: .leading, horizontalSpacing: 20, verticalSpacing: 0) {
                GridRow {
                    Text("Distance")
                    Text("Time").gridColumnAlignment(.trailing)
                    Text("Pace").gridColumnAlignment(.trailing)
                    Text("Date")
                    Text("")
                }
                .font(QVFont.text(12, .medium)).tracking(0.5).textCase(.uppercase).foregroundStyle(QV.muted).padding(.bottom, 9)
                ForEach(rows, id: \.0) { label, km, best, ever in
                    Rectangle().fill(QV.line).frame(height: 1).gridCellColumns(5)
                    GridRow {
                        Text(label).font(QVFont.text()).foregroundStyle(QV.ink).frame(maxWidth: .infinity, alignment: .leading)
                        if let best {
                            Text(Fmt.clock(best.seconds)).font(QVFont.head(15)).foregroundStyle(QV.ink)
                            Text(Fmt.mmss(best.seconds / km) + " /km").font(QVFont.text()).foregroundStyle(QV.muted)
                            Text(fmt.date(best.workout.day)).font(QVFont.text()).foregroundStyle(QV.muted)
                            if ever?.seconds == best.seconds {
                                HStack(spacing: 4) {
                                    Image(systemName: "trophy").font(.system(size: 11)).accessibilityHidden(true)
                                    Text("Record").font(QVFont.text(12, .medium))
                                }
                                .foregroundStyle(QV.ok)
                            } else {
                                Text("")
                            }
                        } else {
                            Text("No run this long in this period").font(QVFont.text()).foregroundStyle(QV.muted).gridCellColumns(4)
                        }
                    }
                    .padding(.vertical, 10)
                }
            }
            Text("Fastest consecutive full kilometres within one run.").font(QVFont.text()).foregroundStyle(QV.muted).padding(.top, 12)
            Spacer(minLength: 0)
        }
        .card()
        .id("best")
    }

    private func table(_ data: TrainingData, _ runs: [DashWorkout]) -> some View {
        let columns: [WorkoutColumn] = [
            .date(data.fmt),
            WorkoutColumn(id: "title", title: "Run", wide: true, sort: { .text($0.title) }, text: { $0.title }),
            .distance, .time,
            WorkoutColumn(id: "pace", title: "Pace", trailing: true, sort: { $0.paceSecondsPerKm.map { .number($0) } },
                          text: { $0.paceSecondsPerKm.map { Fmt.mmss($0) + " /km" } }),
            .heartRate,
            WorkoutColumn(id: "elev", title: "Climb", trailing: true, sort: { $0.climbMeters.map { .number($0) } },
                          text: { $0.climbMeters.map { "\(Fmt.roundInt($0)) m" } }),
        ]
        return VStack(alignment: .leading, spacing: 0) {
            CardHeader(title: "All runs") { Text(Fmt.plural(runs.count, "run")).font(QVFont.text()).foregroundStyle(QV.muted) }
            WorkoutTable(columns: columns, workouts: runs) { state.open($0) }
        }
        .card()
        .id("runs")
    }
}

/// A horizontal line through the middle, for the dashed legend sample.
private struct Line: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: rect.minX, y: rect.midY))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
        return p
    }
}
