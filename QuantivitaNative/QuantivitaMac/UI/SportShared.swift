import SwiftUI

/// The line under a sport page's title: the dates, and a filter where the sport has one.
struct PeriodLine: View {
    @Environment(AppState.self) private var state
    var data: TrainingData
    var period: Period
    var sport: Sport?

    var body: some View {
        let fmt = data.fmt
        let text = state.compareOn && period.previousLabel != nil
            ? "\(fmt.span(period.start, period.end)), compared with the \(period.previousLabel!)" : fmt.span(period.start, period.end)
        HStack(alignment: .center) {
            Text(text).font(QVFont.text()).foregroundStyle(QV.muted)
            Spacer(minLength: 16)
            if let sport, !SportFilter.options(sport).isEmpty {
                Segmented(label: "Show", options: [(value: "", title: "All")] + SportFilter.options(sport).map { (value: $0.key, title: $0.title) },
                          selection: Binding(get: { state.filters[sport] ?? "" }, set: { state.filters[sport] = $0.isEmpty ? nil : $0 }))
            }
        }
        .padding(.top, -6).padding(.bottom, -8)
    }
}

struct EmptyPeriodCard: View {
    var filtered = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Nothing recorded in this period").font(QVFont.head(20)).foregroundStyle(QV.ink)
            Text("Choose a longer period\(filtered ? " or show all sessions" : "").").font(QVFont.text()).foregroundStyle(QV.muted)
        }
        .card()
    }
}

/// Two cards next to each other, or under each other in a narrow window.
struct TwoCards<A: View, B: View>: View {
    @Environment(\.pageWidth) private var width
    @ViewBuilder var first: A
    @ViewBuilder var second: B

    var body: some View {
        if width >= 1000 {
            HStack(alignment: .top, spacing: QV.gap) {
                first.frame(maxHeight: .infinity)
                second.frame(maxHeight: .infinity)
            }
            .fixedSize(horizontal: false, vertical: true)
        } else {
            first
            second
        }
    }
}

struct RecordTag: View {
    var text = "Record"

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: "trophy").font(.system(size: 11)).accessibilityHidden(true)
            Text(text).font(QVFont.text(12, .medium))
        }
        .foregroundStyle(QV.ok)
    }
}

struct ShapeLegend: View {
    var kind: MarkKind
    var text: String
    var color: Color = QV.muted

    var body: some View {
        HStack(spacing: 6) {
            MarkShape(kind: kind).fill(color).frame(width: 11, height: 11).accessibilityHidden(true)
            LegendText(text: text)
        }
    }
}

struct DashLegend: View {
    var text: String

    var body: some View {
        HStack(spacing: 6) {
            Canvas { context, size in
                var path = Path()
                path.move(to: CGPoint(x: 0, y: size.height / 2))
                path.addLine(to: CGPoint(x: size.width, y: size.height / 2))
                context.stroke(path, with: .color(QV.ink), style: StrokeStyle(lineWidth: 2, dash: [6, 3]))
            }
            .frame(width: 22, height: 4).accessibilityHidden(true)
            LegendText(text: text)
        }
    }
}

/// Time per heart rate zone, summed over the workouts that have heart rate.
struct ZonesCard: View {
    var workouts: [DashWorkout]
    var zones: [HeartZone]
    /// "run", "ride"
    var word: String

    var body: some View {
        let z = Stats.zoneSeconds(workouts), total = max(z.reduce(0, +), 1), top = max(z.max() ?? 0, 1)
        let without = workouts.filter { $0.heartRate == nil }.count
        VStack(alignment: .leading, spacing: 0) {
            CardHeader(title: "Time in heart rate zones")
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 12) {
                ForEach(Array(zones.prefix(5).enumerated()), id: \.offset) { i, zone in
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
            Text("Ranges in bpm." + (without > 0 ? " \(Fmt.plural(without, word)) without heart rate \(without > 1 ? "are" : "is") not included." : ""))
                .font(QVFont.text()).foregroundStyle(QV.muted).padding(.top, 14)
            Spacer(minLength: 0)
        }
        .card()
        .id("zones")
    }
}

/// Distance per week or month, split in two kinds: solid and patterned.
struct SplitVolumeCard: View {
    var data: TrainingData
    var period: Period
    var workouts: [DashWorkout]
    var sport: Sport
    var solid: (name: String, keep: (DashWorkout) -> Bool)
    var patterned: (name: String, keep: (DashWorkout) -> Bool)
    var word: String

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            CardHeader(title: "Distance per \(period.unit.rawValue)") {
                HStack(spacing: 16) {
                    HStack(spacing: 6) { LegendSwatch(color: sport.color); LegendText(text: solid.name) }
                    HStack(spacing: 6) { LegendSwatch(color: sport.color, pattern: sport.pattern); LegendText(text: patterned.name) }
                    LegendText(text: "km. Dashed: \(period.unit.rawValue) not complete")
                }
            }
            BarsChart(buckets: data.buckets(workouts, period, unit: period.unit),
                      series: [
                          BarSeries(name: solid.name, color: sport.color) { b in Stats.distance(b.workouts.filter(solid.keep)) },
                          BarSeries(name: patterned.name, color: sport.color, pattern: sport.pattern) { b in Stats.distance(b.workouts.filter(patterned.keep)) },
                      ],
                      unit: period.unit, maxBarWidth: 44,
                      title: { Fmt.num($0, 1) + " km" }, detail: { Fmt.num($0, 1) + " km" }, topLabel: { Fmt.num($0, 1) }, word: word)
        }
        .card()
        .id("volume")
    }
}

/// Header row of a hand-made table.
struct TableHead: View {
    var titles: [(String, Bool)]

    var body: some View {
        GridRow {
            ForEach(Array(titles.enumerated()), id: \.offset) { _, title in
                Text(title.0).gridColumnAlignment(title.1 ? .trailing : .leading)
            }
        }
        .font(QVFont.text(12, .medium)).tracking(0.5).textCase(.uppercase).foregroundStyle(QV.muted).padding(.bottom, 9)
    }
}
