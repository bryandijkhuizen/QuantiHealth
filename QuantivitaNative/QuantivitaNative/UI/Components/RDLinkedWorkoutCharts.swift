import Charts
import SwiftUI

/// Pace (or speed), heart rate and power stacked on one minute axis with one shared scrubber
/// (Insights phase 2). Dragging on any chart moves the line on all of them, and the readout
/// above shows every value at that moment. `highlight` shades a split's window.
struct RDLinkedWorkoutCharts: View {
    let series: LinkedWorkoutSeries
    let isCycling: Bool
    var highlight: ClosedRange<Double>?

    @State private var selectedMinute: Double?

    private struct Track: Identifiable {
        let id: String
        let title: String
        let points: [WorkoutSeriesPoint]
        let color: Color
        let reversed: Bool
        let format: (Double) -> String
    }

    private var tracks: [Track] {
        var result: [Track] = []
        if !series.pace.isEmpty {
            if isCycling {
                result.append(Track(id: "speed", title: "Speed", points: series.pace, color: RDColor.run, reversed: false, format: { String(format: "%.1f km/h", $0) }))
            } else {
                result.append(Track(id: "pace", title: "Pace", points: series.pace, color: RDColor.run, reversed: true, format: { OutdoorActivityMetrics.formatPace(secondsPerKm: $0) + " /km" }))
            }
        }
        if !series.heartRate.isEmpty {
            result.append(Track(id: "hr", title: "Heart rate", points: series.heartRate, color: RDColor.health, reversed: false, format: { "\(Int($0.rounded())) bpm" }))
        }
        if !series.power.isEmpty {
            result.append(Track(id: "power", title: "Power", points: series.power, color: RDColor.primary, reversed: false, format: { "\(Int($0.rounded())) W" }))
        }
        return result
    }

    private var domain: ClosedRange<Double> { 0...max(series.durationMinutes, 1) }

    var body: some View {
        let tracks = tracks
        VStack(alignment: .leading, spacing: RDSpacing.sm) {
            readout(tracks)
            ForEach(tracks) { track in
                trackChart(track)
            }
            HStack {
                Text("0:00")
                Spacer()
                Text(WorkoutSeriesMath.formatClock(minutes: series.durationMinutes))
            }
            .font(RDFont.caption())
            .foregroundStyle(RDColor.muted)
        }
    }

    @ViewBuilder
    private func readout(_ tracks: [Track]) -> some View {
        if let minute = selectedMinute {
            HStack(spacing: RDSpacing.md) {
                Text(WorkoutSeriesMath.formatClock(minutes: minute)).font(RDFont.captionBold()).foregroundStyle(RDColor.ink)
                ForEach(tracks) { track in
                    if let value = WorkoutSeriesMath.value(at: minute, in: track.points) {
                        Text(track.format(value)).font(RDFont.captionBold()).foregroundStyle(track.color)
                    }
                }
                Spacer(minLength: 0)
            }
            .lineLimit(1)
            .minimumScaleFactor(0.75)
            .frame(minHeight: 20)
        } else {
            Text("Drag across a chart to compare pace, heart rate and power at the same moment.")
                .font(RDFont.caption())
                .foregroundStyle(RDColor.muted)
                .frame(minHeight: 20, alignment: .leading)
        }
    }

    private func trackChart(_ track: Track) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(track.title).font(RDFont.captionBold()).foregroundStyle(RDColor.muted)
            Chart {
                if let highlight, let low = track.points.map(\.value).min(), let high = track.points.map(\.value).max() {
                    RectangleMark(xStart: .value("Start", highlight.lowerBound), xEnd: .value("End", highlight.upperBound), yStart: .value("Low", low), yEnd: .value("High", high))
                        .foregroundStyle(RDColor.primaryText.opacity(0.12))
                }
                ForEach(track.points) { point in
                    LineMark(x: .value("Minute", point.minute), y: .value(track.title, point.value))
                        .foregroundStyle(track.color)
                        .lineStyle(StrokeStyle(lineWidth: 1.8))
                        .interpolationMethod(.monotone)
                }
                if let minute = selectedMinute {
                    RuleMark(x: .value("Selected", minute))
                        .foregroundStyle(RDColor.muted.opacity(0.6))
                        .lineStyle(StrokeStyle(lineWidth: 1))
                }
            }
            .chartXScale(domain: domain)
            .chartYScale(domain: .automatic(includesZero: false, reversed: track.reversed))
            .chartXAxis(.hidden)
            .chartYAxis {
                AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) { value in
                    AxisGridLine().foregroundStyle(RDColor.separator)
                    AxisValueLabel {
                        if let number = value.as(Double.self) {
                            Text(axisLabel(track, number)).font(RDFont.sized(10))
                        }
                    }
                }
            }
            .chartXSelection(value: $selectedMinute)
            .frame(height: 90)
            .accessibilityLabel(track.title)
        }
    }

    private func axisLabel(_ track: Track, _ value: Double) -> String {
        track.id == "pace" ? OutdoorActivityMetrics.formatPace(secondsPerKm: value) : "\(Int(value.rounded()))"
    }
}
