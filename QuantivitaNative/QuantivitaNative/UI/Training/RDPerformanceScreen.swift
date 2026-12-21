import Charts
import SwiftUI

/// Training > Index > Performance (Insights phase 3). Runs: fastest times over 1, 5, 10 and
/// 21 km from GPS splits. Rides: best power from 5 seconds to an hour (Strava power data).
/// Both: aerobic efficiency per steady workout, so fitness shows up even without a race.
struct RDPerformanceScreen: View {
    @EnvironmentObject private var model: AppModel
    @State private var rides = false
    @State private var days = 90

    private var periodWorkouts: [Workout] {
        let since = Calendar.current.date(byAdding: .day, value: -days, to: .now) ?? .distantPast
        return model.displayWorkouts.filter { $0.startTime >= since }
    }

    var body: some View {
        let workouts = periodWorkouts
        ScrollView {
            VStack(alignment: .leading, spacing: RDSpacing.md) {
                RDSegmentedControl(options: [(value: false, title: "Running"), (value: true, title: "Cycling")], selection: $rides)
                RDSegmentedControl(options: [(value: 30, title: "30D"), (value: 90, title: "3M"), (value: 180, title: "6M")], selection: $days)
                if model.isLoadingMoreWorkouts {
                    HStack(spacing: RDSpacing.sm) {
                        ProgressView()
                        Text("Loading older workouts…").font(RDFont.caption()).foregroundStyle(RDColor.muted)
                    }
                }
                if rides { powerCard(workouts) } else { paceCard(workouts) }
                efficiencyCard(workouts)
            }
            .padding(.horizontal, RDSpacing.lg)
            .padding(.vertical, RDSpacing.md)
            .padding(.bottom, 40)
        }
        .background(RDColor.background)
        .navigationTitle("Performance")
        .navigationBarTitleDisplayMode(.large)
        .task(id: days) { await model.ensureWorkoutsLoaded(days: days) }
    }

    // MARK: - Pace

    private func paceCard(_ workouts: [Workout]) -> some View {
        let bests = PerformanceMath.paceBests(workouts)
        return RDCard {
            Text("Fastest times").font(RDFont.headline()).foregroundStyle(RDColor.ink)
            if bests.isEmpty {
                Text("No runs with GPS in this period yet.").font(RDFont.caption()).foregroundStyle(RDColor.muted)
            } else {
                Chart(bests) { best in
                    LineMark(x: .value("Distance", "\(best.kilometers) km"), y: .value("Pace", best.paceSecondsPerKm))
                        .foregroundStyle(RDColor.run)
                    PointMark(x: .value("Distance", "\(best.kilometers) km"), y: .value("Pace", best.paceSecondsPerKm))
                        .foregroundStyle(RDColor.run)
                }
                .chartYScale(domain: .automatic(includesZero: false, reversed: true))
                .chartYAxis {
                    AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) { value in
                        AxisGridLine().foregroundStyle(RDColor.separator)
                        AxisValueLabel {
                            if let pace = value.as(Double.self) {
                                Text(OutdoorActivityMetrics.formatPace(secondsPerKm: pace)).font(RDFont.sized(10))
                            }
                        }
                    }
                }
                .frame(height: 140)
                ForEach(bests) { best in
                    HStack {
                        Text("\(best.kilometers) km").font(RDFont.body()).foregroundStyle(RDColor.ink).frame(width: 56, alignment: .leading)
                        Text(PerformanceMath.formatTime(best.seconds)).font(RDFont.bodyBold()).foregroundStyle(RDColor.ink)
                        Text(OutdoorActivityMetrics.formatPace(secondsPerKm: best.paceSecondsPerKm) + " /km").font(RDFont.caption()).foregroundStyle(RDColor.muted)
                        Spacer()
                        Text((best.isEstimate ? "whole run · " : "") + best.date.formatted(date: .abbreviated, time: .omitted))
                            .font(RDFont.caption()).foregroundStyle(RDColor.muted)
                    }
                    .frame(minHeight: 32)
                }
                Text("From your fastest consecutive kilometres inside any run, so a fast 5 km inside a 10 km run counts.")
                    .font(RDFont.caption()).foregroundStyle(RDColor.muted).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: - Power

    private func powerCard(_ workouts: [Workout]) -> some View {
        let curve = PerformanceMath.powerCurve(workouts)
        let ftp = model.stravaFTPWatts
        return RDCard {
            Text("Power curve").font(RDFont.headline()).foregroundStyle(RDColor.ink)
            if curve.isEmpty {
                Text(model.stravaConnected ? "No rides with power in this period yet." : "Connect Strava to see power from your rides.")
                    .font(RDFont.caption()).foregroundStyle(RDColor.muted)
            } else {
                Chart {
                    ForEach(curve) { best in
                        LineMark(x: .value("Duration", best.label), y: .value("Watts", best.watts))
                            .foregroundStyle(RDColor.primaryText)
                        PointMark(x: .value("Duration", best.label), y: .value("Watts", best.watts))
                            .foregroundStyle(RDColor.primaryText)
                    }
                    if let ftp, ftp > 0 {
                        RuleMark(y: .value("FTP", ftp))
                            .foregroundStyle(RDColor.muted)
                            .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
                            .annotation(position: .top, alignment: .leading, overflowResolution: .init(x: .fit(to: .chart), y: .fit(to: .chart))) {
                                Text("FTP \(Int(ftp.rounded())) W").font(RDFont.sized(10)).foregroundStyle(RDColor.muted)
                            }
                    }
                }
                .frame(height: 160)
                ForEach(curve) { best in
                    HStack {
                        Text(best.label).font(RDFont.body()).foregroundStyle(RDColor.ink).frame(width: 56, alignment: .leading)
                        Text("\(Int(best.watts.rounded())) W").font(RDFont.bodyBold()).foregroundStyle(RDColor.ink)
                        Spacer()
                        Text(best.date.formatted(date: .abbreviated, time: .omitted)).font(RDFont.caption()).foregroundStyle(RDColor.muted)
                    }
                    .frame(minHeight: 32)
                }
            }
        }
    }

    // MARK: - Efficiency

    private func efficiencyCard(_ workouts: [Workout]) -> some View {
        let points = PerformanceMath.efficiency(workouts, rides: rides)
        let trend = PerformanceMath.trendPercent(points)
        return RDCard {
            Text("Efficiency").font(RDFont.headline()).foregroundStyle(RDColor.ink)
            Text(Self.efficiencySentence(trend: trend, rides: rides, count: points.count))
                .font(RDFont.caption()).foregroundStyle(RDColor.muted).fixedSize(horizontal: false, vertical: true)
            if points.count > 1 {
                Chart(points) { point in
                    PointMark(x: .value("Date", point.date), y: .value("Efficiency", point.value))
                        .foregroundStyle(rides ? RDColor.primaryText : RDColor.run)
                }
                .chartYScale(domain: .automatic(includesZero: false))
                .frame(height: 140)
            }
        }
    }

    static func efficiencySentence(trend: Double?, rides: Bool, count: Int) -> String {
        let measure = rides ? "power per heartbeat" : "speed per heartbeat"
        guard let trend else {
            return count == 0
                ? "Shows \(measure) for steady workouts of 20 minutes or more with heart rate."
                : "Shows \(measure). A trend appears after 4 steady workouts."
        }
        let direction = trend >= 0 ? "up" : "down"
        let meaning = trend >= 0 ? "your aerobic fitness is improving." : "fatigue, heat or less training can cause this."
        return "Your \(measure) is \(direction) \(String(format: "%.0f", abs(trend)))% in this period: \(meaning)"
    }
}
