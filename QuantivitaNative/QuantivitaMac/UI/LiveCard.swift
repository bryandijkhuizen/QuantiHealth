import Charts
import MapKit
import SwiftUI

/// The workout in progress on Overview: its values as they come in, the heart rate of the last
/// minutes and the route so far. When the iPhone goes quiet it keeps the last values and says so.
struct LiveCard: View {
    var live: LiveWorkout
    /// The sample log has no real place: its route is drawn without a map.
    var isSample = false

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { timeline in
            let now = timeline.date, lost = live.isLost(now: now)
            let title = live.sport?.title ?? "Workout"
            VStack(alignment: .leading, spacing: 18) {
                HStack(spacing: 12) {
                    if let sport = live.sport { SportIcon(sport: sport, size: 26, tinted: !lost) }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title).font(QVFont.head(20)).foregroundStyle(QV.ink).accessibilityAddTraits(.isHeader)
                        HStack(spacing: 6) {
                            if lost {
                                Image(systemName: "wifi.slash").font(.system(size: 11, weight: .semibold)).accessibilityHidden(true)
                                Text("Connection lost")
                            } else {
                                Circle().fill(QV.ok).frame(width: 8, height: 8).accessibilityHidden(true)
                                Text(live.state == .paused ? "Paused" : "Live")
                            }
                        }
                        .font(QVFont.text(13, .medium)).foregroundStyle(lost ? QV.warn : QV.ok)
                    }
                    Spacer(minLength: 0)
                }
                HStack(alignment: .top, spacing: QV.gap) {
                    VStack(alignment: .leading, spacing: 18) {
                        values(now: now, lost: lost)
                        heartRates(lost: lost)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    if live.trail.count > 1 { route.frame(width: 360, height: 210) }
                }
                if lost {
                    Text("These are the last values received, at \(SyncLine.clock(live.receivedAt, now: now)). New ones appear here by themselves when the connection returns.")
                        .font(QVFont.text()).foregroundStyle(QV.muted)
                }
            }
            .card()
            .overlay(RoundedRectangle(cornerRadius: QV.cardRadius).strokeBorder(lost ? QV.warn.opacity(0.5) : QV.ok.opacity(0.5), lineWidth: 1))
            .accessibilityElement(children: .contain)
            .accessibilityLabel("\(title), \(lost ? "connection lost" : "in progress")")
        }
    }

    private func values(now: Date, lost: Bool) -> some View {
        var items: [(String, String?, String)] = [
            ("Elapsed", Fmt.clock(live.elapsed(now: now)), ""),
            ("Heart rate", live.heartRate.map { String(Fmt.roundInt($0)) }, "bpm"),
        ]
        if live.sport != .strength {
            items.append(("Distance", live.distanceKm.map { Fmt.num($0, 2) }, "km"))
            if live.sport == .cycling || live.sport == .skating {
                items.append((lost ? "Last speed" : "Speed now", live.speedKmh.map { Fmt.num($0, 1) }, "km/h"))
            } else {
                items.append((lost ? "Last pace" : "Pace now", live.paceSecondsPerKm.map(Fmt.mmss), "/km"))
            }
        }
        if let power = live.powerWatts { items.append(("Power", String(Fmt.roundInt(power)), "W")) }
        if let cadence = live.cadence { items.append(("Cadence", String(Fmt.roundInt(cadence)), "rpm")) }
        return HStack(alignment: .top, spacing: 36) {
            ForEach(items, id: \.0) { label, value, unit in
                VStack(alignment: .leading, spacing: 4) {
                    Text(label).labelStyle()
                    if let value {
                        BigValue(value: value, unit: unit, size: 30).contentTransition(.numericText())
                    } else {
                        // Not measured (yet) is not zero.
                        Text("No data").font(QVFont.head(22)).foregroundStyle(QV.muted)
                    }
                }
                .accessibilityElement(children: .combine)
            }
        }
    }

    @ViewBuilder private func heartRates(lost: Bool) -> some View {
        let rates = live.heartRates
        if rates.count > 1 {
            VStack(alignment: .leading, spacing: 6) {
                Text(lost ? "Heart rate until the connection was lost" : "Heart rate, last minutes").labelStyle()
                Chart(Array(rates.enumerated()), id: \.offset) { i, bpm in
                    LineMark(x: .value("Sample", i), y: .value("Heart rate", bpm))
                        .interpolationMethod(.linear).lineStyle(StrokeStyle(lineWidth: 2, lineJoin: .round))
                        .foregroundStyle(QV.heart.opacity(lost ? 0.5 : 1))
                }
                .chartXAxis(.hidden)
                .chartYScale(domain: ((rates.min() ?? 0) - 4)...((rates.max() ?? 1) + 4))
                .chartYAxis {
                    AxisMarks(position: .leading, values: .automatic(desiredCount: 3)) { value in
                        AxisGridLine(stroke: StrokeStyle(lineWidth: 1)).foregroundStyle(QV.grid)
                        AxisValueLabel {
                            if let v = value.as(Double.self) { Text(String(Fmt.roundInt(v))).font(QVFont.text(12)).foregroundStyle(QV.muted) }
                        }
                    }
                }
                .frame(height: 72)
                .accessibilityLabel("Heart rate over the last minutes, now \(live.heartRate.map { "\(Fmt.roundInt($0)) beats per minute" } ?? "unknown")")
            }
        }
    }

    @ViewBuilder private var route: some View {
        let points = live.trail.map { WorkoutDetail.RoutePoint(latitude: $0[0], longitude: $0[1], altitude: nil) }
        let color = live.sport?.color ?? QV.mint
        if isSample {
            VStack(spacing: 4) {
                TrailShape(points: points, color: color)
                Text("Sample route, not a real place").font(QVFont.text(12)).foregroundStyle(QV.muted)
            }
            .accessibilityElement(children: .ignore).accessibilityLabel("Route so far, a sample without a map")
        } else {
            // The map follows the route as it grows.
            Map(position: .constant(.rect(RoutePlace.rect(points))), interactionModes: []) {
                MapPolyline(coordinates: points.map(RoutePlace.coordinate)).stroke(color, lineWidth: 4)
                if let last = points.last {
                    Annotation("", coordinate: RoutePlace.coordinate(last)) {
                        Circle().fill(color).stroke(QV.ink, lineWidth: 3).frame(width: 14, height: 14)
                    }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .accessibilityLabel("Route so far on a map")
        }
    }
}

/// A route as a bare line, with a dot where it is now.
struct TrailShape: View {
    var points: [WorkoutDetail.RoutePoint]
    var color: Color

    var body: some View {
        Canvas { context, size in
            let lats = points.map(\.latitude), lons = points.map(\.longitude)
            guard let minLat = lats.min(), let maxLat = lats.max(), let minLon = lons.min(), let maxLon = lons.max() else { return }
            let pad: CGFloat = 16, w = max(maxLon - minLon, 1e-9), h = max(maxLat - minLat, 1e-9)
            let k = min((size.width - 2 * pad) / w, (size.height - 2 * pad) / h)
            let ox = (size.width - w * k) / 2, oy = (size.height - h * k) / 2
            let placed = points.map { CGPoint(x: ox + ($0.longitude - minLon) * k, y: oy + (maxLat - $0.latitude) * k) }
            var path = Path()
            path.addLines(placed)
            context.stroke(path, with: .color(QV.control), style: StrokeStyle(lineWidth: 9, lineCap: .round, lineJoin: .round))
            context.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: 3.5, lineCap: .round, lineJoin: .round))
            if let at = placed.last {
                context.fill(Path(ellipseIn: CGRect(x: at.x - 8, y: at.y - 8, width: 16, height: 16)), with: .color(QV.ink))
                context.fill(Path(ellipseIn: CGRect(x: at.x - 5, y: at.y - 5, width: 10, height: 10)), with: .color(color))
            }
        }
    }
}

/// In the sidebar on every page while a workout is in progress. A click shows it on Overview.
struct LivePill: View {
    @Environment(AppState.self) private var state

    var body: some View {
        if let live = state.live {
            TimelineView(.periodic(from: .now, by: 1)) { timeline in
                let lost = live.isLost(now: timeline.date)
                Button { state.go(.overview, target: "live") } label: {
                    HStack(spacing: 8) {
                        Circle().fill(lost ? QV.warn : QV.ok).frame(width: 8, height: 8)
                        VStack(alignment: .leading, spacing: 1) {
                            Text("\(live.sport?.title ?? "Workout")\(lost ? "" : " live")").font(QVFont.text(13, .medium)).foregroundStyle(QV.ink)
                            Text(lost ? "No signal since \(SyncLine.clock(live.receivedAt, now: timeline.date))" : Fmt.clock(live.elapsed(now: timeline.date)))
                                .font(QVFont.text(12)).monospacedDigit().foregroundStyle(QV.muted)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 10).padding(.vertical, 8)
                    .background(QV.raised, in: RoundedRectangle(cornerRadius: 10))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.bottom, 8)
                .accessibilityLabel("\(live.sport?.title ?? "Workout") \(lost ? "connection lost" : "in progress")")
                .accessibilityHint("Shows the workout on Overview")
            }
        }
    }
}
