import Charts
import SwiftUI

/// Runs: fastest times over 1, 5, 10 and 21 km from GPS splits. Rides: best power from 5 seconds to
/// an hour. Both: aerobic efficiency per steady workout.
struct PerformanceView: View {
    @EnvironmentObject private var analysis: AnalysisModel
    @Environment(\.pgAccent) private var accent
    @State private var rides = false
    @State private var days = 90

    var body: some View {
        let since = Calendar.current.date(byAdding: .day, value: -days, to: .now) ?? .distantPast
        let workouts = analysis.performanceWorkouts.filter { $0.startTime >= since }
        AnalysisPage(title: "Performance") {
            Picker("Sport", selection: $rides) { Text("Running").tag(false); Text("Cycling").tag(true) }.pickerStyle(.segmented)
            Picker("Period", selection: $days) { Text("30D").tag(30); Text("3M").tag(90); Text("6M").tag(180) }.pickerStyle(.segmented)
            if analysis.needsHealthPermission { permissionCard }
            if analysis.isReadingHealth || analysis.performanceState == .loading {
                HStack(spacing: PGSpacing.sm) {
                    ProgressView()
                    Text("Loading your runs and rides…").font(PGFont.caption()).foregroundStyle(PGColor.muted)
                }
            }
            if case let .failed(text) = analysis.performanceState {
                // The rest still comes from Apple Health.
                AnalysisNotice(kind: .failed("Power from Strava and combined workouts are missing. \(text)") { Task { await analysis.loadPerformance(days: days) } })
            }
            if !workouts.isEmpty || !analysis.needsHealthPermission {
                if rides { powerCard(workouts) } else { paceCard(workouts) }
                efficiencyCard(workouts)
            }
            if workouts.isEmpty, !analysis.needsHealthPermission, !analysis.isReadingHealth {
                Text("Missing runs or rides? Check in the Health app, under your profile and Apps, that Progressa may read your workouts.")
                    .font(PGFont.caption()).foregroundStyle(PGColor.muted).padding(.horizontal, PGSpacing.xs)
            }
        }
        .refreshable { await analysis.loadPerformance(days: days) }
        .task(id: days) { await analysis.loadPerformance(days: days) }
    }

    private var permissionCard: some View {
        PGCard {
            Text("Use your runs and rides").font(PGFont.cardTitle()).foregroundStyle(PGColor.ink)
            Text("Progressa reads runs and rides from Apple Health: distance, route, heart rate and power. Your routes and heart rate stay on this phone.")
                .font(PGFont.body()).foregroundStyle(PGColor.muted)
            Button("Connect Apple Health") { Task { await analysis.allowHealth(days: days) } }.buttonStyle(.pgPrimary)
        }
    }

    // MARK: Fastest times

    private func paceCard(_ workouts: [AnalysisWorkout]) -> some View {
        let bests = PerformanceMath.paceBests(workouts)
        return PGCard {
            Text("Fastest times").font(PGFont.cardTitle()).foregroundStyle(PGColor.ink)
            if bests.isEmpty {
                Text("No runs with GPS in this period yet.").font(PGFont.caption()).foregroundStyle(PGColor.muted)
            } else {
                if bests.count > 1 { paceChart(bests) }
                ForEach(bests) { best in
                    row("\(best.kilometers) km", PerformanceMath.formatTime(best.seconds), PerformanceMath.formatPace(secondsPerKm: best.paceSecondsPerKm),
                        (best.isEstimate ? "whole run · " : "") + best.date.formatted(date: .abbreviated, time: .omitted))
                }
                Text("From your fastest consecutive kilometres inside any run, so a fast 5 km inside a 10 km run counts.")
                    .font(PGFont.caption()).foregroundStyle(PGColor.muted)
            }
        }
    }

    private func paceChart(_ bests: [PaceBest]) -> some View {
        Chart(bests) { best in
            LineMark(x: .value("Distance", "\(best.kilometers) km"), y: .value("Pace", best.paceSecondsPerKm)).foregroundStyle(accent.text)
            PointMark(x: .value("Distance", "\(best.kilometers) km"), y: .value("Pace", best.paceSecondsPerKm)).foregroundStyle(accent.text)
        }
        .chartYScale(domain: .automatic(includesZero: false, reversed: true))
        .chartYAxis {
            AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) { value in
                AxisGridLine().foregroundStyle(PGColor.line)
                AxisValueLabel { if let pace = value.as(Double.self) { Text(PerformanceMath.formatPace(secondsPerKm: pace)) } }
            }
        }
        .frame(height: 140)
        .accessibilityHidden(true)
    }

    // MARK: Power

    private func powerCard(_ workouts: [AnalysisWorkout]) -> some View {
        let curve = PerformanceMath.powerCurve(workouts)
        let ftp = analysis.performance.ftpWatts.flatMap { $0 > 0 ? $0 : nil }
        return PGCard {
            HStack(alignment: .firstTextBaseline) {
                Text("Power curve").font(PGFont.cardTitle()).foregroundStyle(PGColor.ink)
                Spacer()
                if let ftp { PGTag("FTP \(Int(ftp.rounded())) W") }
            }
            if curve.isEmpty {
                Text(analysis.performanceState != .loaded || analysis.performance.stravaConnected
                    ? "No rides with power in this period yet." : "Connect Strava in Quantivita to see power from your rides.")
                    .font(PGFont.caption()).foregroundStyle(PGColor.muted)
            } else {
                Chart {
                    ForEach(curve) { best in
                        LineMark(x: .value("Duration", best.label), y: .value("Watts", best.watts)).foregroundStyle(accent.text)
                        PointMark(x: .value("Duration", best.label), y: .value("Watts", best.watts)).foregroundStyle(accent.text)
                    }
                    if let ftp { RuleMark(y: .value("FTP", ftp)).foregroundStyle(PGColor.muted).lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3])) }
                }
                .chartYAxis { AxisMarks(position: .trailing, values: .automatic(desiredCount: 4)) { _ in AxisGridLine().foregroundStyle(PGColor.line); AxisValueLabel() } }
                .frame(height: 160)
                .accessibilityHidden(true)
                ForEach(curve) { best in
                    row(best.label, "\(Int(best.watts.rounded())) W", nil, best.date.formatted(date: .abbreviated, time: .omitted))
                }
                if ftp != nil { AnalysisLegend(text: "Your FTP") { Rectangle().fill(PGColor.muted).frame(width: 16, height: 1) } }
            }
        }
    }

    // MARK: Efficiency

    private func efficiencyCard(_ workouts: [AnalysisWorkout]) -> some View {
        let points = PerformanceMath.efficiency(workouts, rides: rides)
        return PGCard {
            Text("Efficiency").font(PGFont.cardTitle()).foregroundStyle(PGColor.ink)
            Text(Self.efficiencySentence(trend: PerformanceMath.trendPercent(points), rides: rides, count: points.count))
                .font(PGFont.caption()).foregroundStyle(PGColor.muted)
            if points.count > 1 {
                Chart(points) { point in
                    PointMark(x: .value("Date", point.date), y: .value("Efficiency", point.value)).foregroundStyle(accent.text)
                }
                .chartYScale(domain: .automatic(includesZero: false))
                .chartXAxis { AxisMarks(values: .automatic(desiredCount: 4)) { _ in AxisGridLine().foregroundStyle(PGColor.line); AxisValueLabel(format: .dateTime.day().month(.abbreviated)) } }
                .chartYAxis { AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) { _ in AxisGridLine().foregroundStyle(PGColor.line); AxisValueLabel() } }
                .frame(height: 140)
                .accessibilityHidden(true)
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
        let meaning = trend >= 0 ? "your aerobic fitness is improving." : "fatigue, heat or less training can cause this."
        return "Your \(measure) is \(trend >= 0 ? "up" : "down") \(String(format: "%.0f", abs(trend)))% in this period: \(meaning)"
    }

    private func row(_ label: String, _ value: String, _ detail: String?, _ trailing: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: PGSpacing.sm) {
            Text(label).font(PGFont.body()).foregroundStyle(PGColor.ink).frame(width: 56, alignment: .leading)
            Text(value).font(PGFont.headline()).foregroundStyle(PGColor.ink)
            if let detail { Text(detail).font(PGFont.caption()).foregroundStyle(PGColor.muted) }
            Spacer(minLength: 0)
            Text(trailing).font(PGFont.caption()).foregroundStyle(PGColor.muted).multilineTextAlignment(.trailing)
        }
        .frame(minHeight: 32)
        .accessibilityElement(children: .combine)
    }
}
