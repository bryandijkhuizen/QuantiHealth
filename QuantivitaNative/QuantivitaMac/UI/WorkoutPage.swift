import Charts
import MapKit
import SwiftUI

/// One run: totals, pace per kilometre, the route, what was measured along the way,
/// and how it compares with similar runs.
struct WorkoutPage: View {
    @Environment(AppState.self) private var state
    @Environment(\.pageWidth) private var width
    var sample: Dashboard
    var id: String
    /// Where the cursor is along the run, in km. Shared by the chart, the table and the map.
    @State private var cursorKm: Double?

    var body: some View {
        let data = sample.data
        if let run = data.log.first(where: { $0.id == id }) {
            let detail = state.detail(id), segments = RunDetail.segments(run, detail)
            Page(title: run.title, sport: run.sport, controls: false) {
                HStack {
                    Text("\(Fmt.longDate(run.day)), \(Fmt.hhmm(minutes: run.startMinute))").font(QVFont.text()).foregroundStyle(QV.muted)
                    if run.isNew { Text("New").font(QVFont.text(12, .medium)).foregroundStyle(QV.mint) }
                    Spacer()
                    LinkButton(title: "Back to Running") { state.go(.sport(.running)) }
                }
                if width >= 1000 {
                    HStack(alignment: .top, spacing: QV.gap) {
                        summary(run, segments).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                        map(run, detail).frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                } else {
                    summary(run, segments)
                    map(run, detail).frame(height: 380)
                }
                along(run, detail, segments)
                comparison(run, data)
            }
            .task(id: id) {
                cursorKm = state.debugCursorKm
                await state.loadDetail(run)
            }
        } else {
            Page(title: "Workout", controls: false) {
                VStack(alignment: .leading, spacing: 10) {
                    Text("This workout is no longer in your log").font(QVFont.head(20)).foregroundStyle(QV.ink)
                    LinkButton(title: "Back to Running") { state.go(.sport(.running)) }
                }
                .card()
            }
        }
    }

    // MARK: Totals and kilometres

    private func summary(_ run: DashWorkout, _ segments: [KmSegment]) -> some View {
        let fastest = run.kmSplits?.min()
        let values: [(String, String?, String)] = [
            ("Distance", run.distanceKm.map { Fmt.num($0, 2) }, "km"), ("Time", Fmt.clock(run.seconds), ""),
            ("Avg pace", run.paceSecondsPerKm.map(Fmt.mmss), "/km"), ("Avg heart rate", run.heartRate.map { String(Fmt.roundInt($0)) }, "bpm"),
            ("Climb", run.climbMeters.map { String(Fmt.roundInt($0)) }, "m"), ("Fastest km", fastest.map(Fmt.mmss), ""),
        ]
        let paces = segments.map(\.paceSecondsPerKm), lo = paces.min() ?? 0, hi = paces.max() ?? 1
        return VStack(alignment: .leading, spacing: 18) {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), alignment: .leading), count: 3), alignment: .leading, spacing: 16) {
                ForEach(values, id: \.0) { label, value, unit in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(label).labelStyle()
                        if let value { BigValue(value: value, unit: unit, size: 24) }
                        else { Text("No data").font(QVFont.head(20)).foregroundStyle(QV.muted) }
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            if segments.isEmpty {
                Text("No pace per kilometre for this run.").font(QVFont.text()).foregroundStyle(QV.muted)
            } else {
                Grid(alignment: .leading, horizontalSpacing: 20, verticalSpacing: 0) {
                    GridRow {
                        Text("Km").labelStyle()
                        Text("Pace").labelStyle()
                        Text("Heart rate").labelStyle().gridColumnAlignment(.trailing)
                        Text("Height").labelStyle().gridColumnAlignment(.trailing)
                    }
                    .padding(.bottom, 8)
                    ForEach(segments) { s in
                        let on = cursorKm.map { $0 >= s.startKm && $0 <= s.endKm } ?? false
                        Rectangle().fill(QV.line).frame(height: 1).gridCellColumns(4)
                        GridRow {
                            Text(s.label).foregroundStyle(on ? QV.ink : QV.muted)
                            HStack(spacing: 10) {
                                // A longer bar is a faster kilometre.
                                RoundedRectangle(cornerRadius: 3).fill(Sport.running.color.opacity(on ? 1 : 0.7))
                                    .frame(width: 30 + (hi > lo ? (hi - s.paceSecondsPerKm) / (hi - lo) : 1) * 70, height: 8)
                                Text(Fmt.mmss(s.paceSecondsPerKm)).foregroundStyle(QV.ink)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            text(s.heartRate.map { "\(Fmt.roundInt($0)) bpm" })
                            text(s.heightChange.map { ($0 >= 0.5 ? "+" : $0 <= -0.5 ? "−" : "") + "\(abs(Fmt.roundInt($0))) m" })
                        }
                        .font(QVFont.text()).monospacedDigit().padding(.vertical, 7)
                        .onHover { inside in if inside { cursorKm = (s.startKm + s.endKm) / 2 } }
                    }
                }
            }
        }
        .card()
    }

    private func text(_ value: String?) -> some View {
        Text(value ?? "No data").foregroundStyle(value == nil ? QV.muted : QV.ink)
    }

    // MARK: Route

    @ViewBuilder private func map(_ run: DashWorkout, _ detail: WorkoutDetail?) -> some View {
        let route = detail?.route ?? []
        if route.count > 1, let detail {
            let at = cursorKm.flatMap { km in run.distanceKm.map { RoutePlace.point(route, fraction: km / $0) } } ?? nil
            if detail.isSample {
                VStack(spacing: 8) {
                    SampleRoute(route: route, cursor: at).frame(minHeight: 300)
                    Text("Sample route, not a real place").font(QVFont.text(13)).foregroundStyle(QV.muted)
                }
                .card()
                .accessibilityElement(children: .ignore).accessibilityLabel("Route of this run, a sample without a map")
            } else {
                Map(initialPosition: .rect(RoutePlace.rect(route)), interactionModes: [.pan, .zoom]) {
                    MapPolyline(coordinates: route.map(RoutePlace.coordinate)).stroke(Sport.running.color, lineWidth: 4)
                    Annotation("Start", coordinate: RoutePlace.coordinate(route[0])) {
                        Circle().fill(QV.ink).stroke(QV.card, lineWidth: 2).frame(width: 14, height: 14)
                    }
                    if let at {
                        Annotation("", coordinate: RoutePlace.coordinate(at)) {
                            Circle().fill(Sport.running.color).stroke(QV.ink, lineWidth: 3).frame(width: 16, height: 16)
                        }
                    }
                }
                .frame(minHeight: 340)
                .clipShape(RoundedRectangle(cornerRadius: QV.cardRadius))
                .accessibilityLabel("Route of this run on a map")
            }
        } else {
            VStack(spacing: 6) {
                Image(systemName: "map").font(.system(size: 26)).foregroundStyle(QV.muted).accessibilityHidden(true)
                Text(detail == nil ? "Loading the route" : "No route recorded").font(QVFont.text(14, .medium)).foregroundStyle(QV.ink)
                if detail != nil {
                    Text("Runs recorded indoors, and runs synced before the route was sent along, have none.")
                        .font(QVFont.text(13)).foregroundStyle(QV.muted).multilineTextAlignment(.center).frame(maxWidth: 300)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 300)
            .card()
        }
    }

    // MARK: Along the run

    private struct Line {
        var title: String
        var color: Color
        var height: CGFloat
        var points: [(km: Double, value: Double)]
        var format: (Double) -> String
        var steps: [Double]
        var inverted = false
        var area = false
        var empty = ""
    }

    private func along(_ run: DashWorkout, _ detail: WorkoutDetail?, _ segments: [KmSegment]) -> some View {
        let total = max(run.distanceKm ?? 0, segments.last?.endKm ?? 0), marks = RunDetail.marks(run)
        // The pace is known per kilometre, so it is drawn as one level per kilometre.
        let pace = segments.flatMap { [($0.startKm, $0.paceSecondsPerKm), ($0.endKm, $0.paceSecondsPerKm)] }
        let beats = (detail?.heartRate ?? []).map { (RunDetail.km(atSecond: $0.second, marks: marks), $0.bpm) }
        let heights = detail.map { RunDetail.heights(run, $0).map { ($0.km, $0.meters) } } ?? []
        let lines = [
            Line(title: "Pace per kilometre, min/km (faster is higher)", color: Sport.running.color, height: 130, points: pace, format: Fmt.mmss,
                 steps: [5, 10, 15, 30, 60, 120], inverted: true, empty: "No pace per kilometre for this run"),
            Line(title: "Heart rate, bpm", color: QV.heart, height: 110, points: beats, format: { String(Fmt.roundInt($0)) },
                 steps: [5, 10, 20, 50], empty: detail == nil ? "Loading" : "No heart rate recorded during this run"),
            Line(title: "Height, m", color: QV.muted, height: 70, points: heights, format: { String(Fmt.roundInt($0)) },
                 steps: [1, 2, 5, 10, 20, 50, 100, 200], area: true, empty: detail == nil ? "Loading" : "No height recorded during this run"),
        ]
        return VStack(alignment: .leading, spacing: 0) {
            CardHeader(title: "Pace, heart rate and height") {
                Text(readout(lines)).font(QVFont.text()).monospacedDigit().foregroundStyle(QV.muted)
            }
            VStack(alignment: .leading, spacing: 18) {
                ForEach(Array(lines.enumerated()), id: \.offset) { i, line in
                    VStack(alignment: .leading, spacing: 10) {
                        Text(line.title).font(QVFont.text(12, .medium)).foregroundStyle(QV.ink)
                        if line.points.count > 1 {
                            chart(line, total: total, showsKm: i == lines.count - 1).frame(height: line.height + (i == lines.count - 1 ? 22 : 0))
                        } else {
                            Text(line.empty).font(QVFont.text()).foregroundStyle(QV.muted).padding(.leading, 46).padding(.vertical, 8)
                        }
                    }
                }
            }
        }
        .card()
        .id("track")
        .focusable()
        .onKeyPress(.leftArrow) { move(-0.1, total); return .handled }
        .onKeyPress(.rightArrow) { move(0.1, total); return .handled }
        .accessibilityLabel("Pace, heart rate and height along the run. Use the left and right arrow keys to move the cursor.")
    }

    private func move(_ step: Double, _ total: Double) {
        cursorKm = min(max((cursorKm ?? total / 2) + step, 0), total)
    }

    private func value(_ points: [(km: Double, value: Double)], at km: Double) -> Double? {
        guard let first = points.first, let last = points.last, km >= first.km, km <= last.km else { return nil }
        guard let i = points.firstIndex(where: { $0.km >= km }), i > 0 else { return first.value }
        let a = points[i - 1], b = points[i]
        return b.km > a.km ? a.value + (b.value - a.value) * (km - a.km) / (b.km - a.km) : b.value
    }

    private func readout(_ lines: [Line]) -> String {
        guard let km = cursorKm else { return "Move over the chart to read a point" }
        var parts = ["\(Fmt.num(km, 2)) km"]
        if let v = value(lines[0].points, at: km) { parts.append("\(Fmt.mmss(v)) /km") }
        if let v = value(lines[1].points, at: km) { parts.append("\(Fmt.roundInt(v)) bpm") }
        if let v = value(lines[2].points, at: km) { parts.append("\(Fmt.roundInt(v)) m") }
        return parts.joined(separator: " · ")
    }

    private func chart(_ line: Line, total: Double, showsKm: Bool) -> some View {
        let values = line.points.map(\.value), a = values.min() ?? 0, b = values.max() ?? 1
        let step = line.steps.first { (b - a) / $0 <= 4 } ?? line.steps.last ?? 100
        var lo = (a / step).rounded(.down) * step, hi = (b / step).rounded(.up) * step
        if hi <= lo { lo -= step; hi += step }
        // An inverted line plots the negated value, so a faster pace sits higher on a normal axis.
        let sign: Double = line.inverted ? -1 : 1
        let domain = line.inverted ? (-hi)...(-lo) : lo...hi
        let every: Double = total > 12 ? 2 : 1
        return Chart {
            if line.area {
                ForEach(Array(line.points.enumerated()), id: \.offset) { _, p in
                    AreaMark(x: .value("Km", p.km), yStart: .value("Base", lo), yEnd: .value(line.title, p.value))
                        .interpolationMethod(.linear).foregroundStyle(line.color.opacity(0.14))
                }
            }
            ForEach(Array(line.points.enumerated()), id: \.offset) { _, p in
                LineMark(x: .value("Km", p.km), y: .value(line.title, p.value * sign))
                    .interpolationMethod(.linear).lineStyle(StrokeStyle(lineWidth: 2, lineJoin: .round)).foregroundStyle(line.color)
            }
            if let km = cursorKm {
                RuleMark(x: .value("Km", km)).lineStyle(StrokeStyle(lineWidth: 1)).foregroundStyle(QV.ink.opacity(0.5))
                if let v = value(line.points, at: km) {
                    PointMark(x: .value("Km", km), y: .value(line.title, v * sign)).symbolSize(70).foregroundStyle(QV.ink)
                }
            }
        }
        .chartXScale(domain: 0...max(total, 0.1))
        .chartYScale(domain: domain)
        .chartXAxis {
            AxisMarks(values: Array(stride(from: 0, through: total, by: every))) { value in
                if showsKm, let km = value.as(Double.self) {
                    AxisValueLabel { Text(km == 0 ? "0 km" : Fmt.plain(km)).font(QVFont.text(12)).foregroundStyle(QV.muted) }
                }
            }
        }
        .chartYAxis {
            AxisMarks(position: .leading, values: Array(stride(from: lo, through: hi + 1e-9, by: step)).map { $0 * sign }) { value in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 1)).foregroundStyle(QV.grid)
                AxisValueLabel {
                    if let v = value.as(Double.self) { Text(line.format(v * sign)).font(QVFont.text(12)).foregroundStyle(QV.muted).frame(width: 36, alignment: .trailing) }
                }
            }
        }
        .chartOverlay { proxy in
            GeometryReader { geo in
                Rectangle().fill(.clear).contentShape(Rectangle())
                    .onContinuousHover { phase in
                        guard case .active(let location) = phase, let frame = proxy.plotFrame else { return }
                        if let km: Double = proxy.value(atX: location.x - geo[frame].origin.x) { cursorKm = min(max(km, 0), total) }
                    }
            }
        }
        .accessibilityHidden(true)
    }

    // MARK: Similar runs

    private func comparison(_ run: DashWorkout, _ data: TrainingData) -> some View {
        let similar = RunDetail.similar(run, in: data.log), all = [run] + similar
        let paces = all.compactMap(\.paceSecondsPerKm), fast = (paces.min() ?? 0) - 8, slow = paces.max() ?? 1
        return VStack(alignment: .leading, spacing: 0) {
            CardHeader(title: "Compared with similar runs")
            if let sentence = RunDetail.comparison(run, similar: similar) {
                Text(sentence).font(QVFont.text(16)).foregroundStyle(QV.ink).frame(maxWidth: 640, alignment: .leading).padding(.bottom, 14)
                Grid(alignment: .leading, horizontalSpacing: 20, verticalSpacing: 0) {
                    GridRow {
                        Text("Run").labelStyle()
                        Text("Date").labelStyle()
                        Text("Distance").labelStyle().gridColumnAlignment(.trailing)
                        Text("Pace").labelStyle()
                        Text("Avg heart rate").labelStyle().gridColumnAlignment(.trailing)
                    }
                    .padding(.bottom, 8)
                    ForEach(all) { w in
                        let this = w.id == run.id
                        Rectangle().fill(QV.line).frame(height: 1).gridCellColumns(5)
                        GridRow {
                            Button { state.open(w) } label: {
                                HStack(spacing: 6) {
                                    Text(w.title).font(QVFont.text(14, this ? .semibold : .regular)).foregroundStyle(QV.ink)
                                    if this { Text("(this run)").foregroundStyle(QV.muted) }
                                }
                                .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                            }
                            .buttonStyle(.plain).disabled(this)
                            .accessibilityHint(this ? "" : "Opens this run")
                            Text("\(Fmt.weekday(w.day)) \(data.fmt.date(w.day))").foregroundStyle(QV.ink)
                            Text(w.distanceKm.map { "\(Fmt.num($0, 2)) km" } ?? "No data").foregroundStyle(QV.ink)
                            HStack(spacing: 10) {
                                if let pace = w.paceSecondsPerKm {
                                    RoundedRectangle(cornerRadius: 3).fill(Sport.running.color.opacity(this ? 1 : 0.5))
                                        .frame(width: max(4, (slow - pace + 8) / (slow - fast + 8) * 120), height: 8)
                                    Text("\(Fmt.mmss(pace)) /km").foregroundStyle(QV.ink)
                                }
                            }
                            .frame(width: 210, alignment: .leading)
                            text(w.heartRate.map { "\(Fmt.roundInt($0)) bpm" })
                        }
                        .font(QVFont.text()).monospacedDigit().lineLimit(1).padding(.vertical, 9)
                        .contentShape(Rectangle())
                        .onTapGesture { if !this { state.open(w) } }
                    }
                }
                Text("A longer bar is a faster pace.").font(QVFont.text()).foregroundStyle(QV.muted).padding(.top, 10)
            } else {
                Text(run.runKind == nil || run.distanceKm == nil ? "This run has no distance or type to compare with."
                     : "No earlier runs of this type within 15% of this distance.").font(QVFont.text()).foregroundStyle(QV.muted)
            }
        }
        .card()
        .id("cmp")
    }
}

/// Where a route lies on the map.
enum RoutePlace {
    static func coordinate(_ p: WorkoutDetail.RoutePoint) -> CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: p.latitude, longitude: p.longitude)
    }

    /// The area that holds the whole route, with some room around it.
    static func rect(_ route: [WorkoutDetail.RoutePoint]) -> MKMapRect {
        let rect = route.reduce(MKMapRect.null) { $0.union(MKMapRect(origin: MKMapPoint(coordinate($1)), size: MKMapSize(width: 0, height: 0))) }
        return rect.insetBy(dx: -max(rect.size.width, 400) * 0.12, dy: -max(rect.size.height, 400) * 0.12)
    }

    /// The point at a share of the route's length (0 is the start, 1 the finish).
    static func point(_ route: [WorkoutDetail.RoutePoint], fraction: Double) -> WorkoutDetail.RoutePoint? {
        guard route.count > 1 else { return route.first }
        var along = [0.0]
        for i in 1..<route.count { along.append(along[i - 1] + RunDetail.distance(route[i - 1], route[i])) }
        let target = min(max(fraction, 0), 1) * (along.last ?? 0)
        guard let i = along.firstIndex(where: { $0 >= target }), i > 0 else { return route.first }
        let a = route[i - 1], b = route[i], span = along[i] - along[i - 1], t = span > 0 ? (target - along[i - 1]) / span : 0
        return WorkoutDetail.RoutePoint(latitude: a.latitude + (b.latitude - a.latitude) * t, longitude: a.longitude + (b.longitude - a.longitude) * t, altitude: nil)
    }
}

/// The invented route of a sample run: only its shape, since it lies nowhere.
private struct SampleRoute: View {
    var route: [WorkoutDetail.RoutePoint]
    var cursor: WorkoutDetail.RoutePoint?

    var body: some View {
        Canvas { context, size in
            let lats = route.map(\.latitude), lons = route.map(\.longitude)
            guard let minLat = lats.min(), let maxLat = lats.max(), let minLon = lons.min(), let maxLon = lons.max() else { return }
            let pad: CGFloat = 28, w = max(maxLon - minLon, 1e-9), h = max(maxLat - minLat, 1e-9)
            let k = min((size.width - 2 * pad) / w, (size.height - 2 * pad) / h)
            let ox = (size.width - w * k) / 2, oy = (size.height - h * k) / 2
            func place(_ p: WorkoutDetail.RoutePoint) -> CGPoint {
                CGPoint(x: ox + (p.longitude - minLon) * k, y: oy + (maxLat - p.latitude) * k)
            }
            var path = Path()
            path.addLines(route.map(place))
            context.stroke(path, with: .color(QV.control), style: StrokeStyle(lineWidth: 11, lineJoin: .round))
            context.stroke(path, with: .color(Sport.running.color), style: StrokeStyle(lineWidth: 4, lineJoin: .round))
            let start = place(route[0])
            context.fill(Path(ellipseIn: CGRect(x: start.x - 8, y: start.y - 8, width: 16, height: 16)), with: .color(QV.card))
            context.fill(Path(ellipseIn: CGRect(x: start.x - 6, y: start.y - 6, width: 12, height: 12)), with: .color(QV.ink))
            if let cursor {
                let at = place(cursor)
                context.fill(Path(ellipseIn: CGRect(x: at.x - 9, y: at.y - 9, width: 18, height: 18)), with: .color(QV.ink))
                context.fill(Path(ellipseIn: CGRect(x: at.x - 6, y: at.y - 6, width: 12, height: 12)), with: .color(Sport.running.color))
            }
        }
    }
}
