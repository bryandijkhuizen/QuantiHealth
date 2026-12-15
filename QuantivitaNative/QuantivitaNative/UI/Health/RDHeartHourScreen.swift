import Charts
import SwiftUI

/// Heart rate, minute by minute (docs/design/heart/screens/HeartHour.dc.html, screen 44).
/// Also accepts a span longer than one hour (§8 of the brief: HeartDay's "Time span"
/// selection opens here too), in which case the block list below the chart widens its
/// blocks (`HeartAggregation.blockDuration`) instead of showing 5-minute rows for a multi-day
/// range.
struct RDHeartHourScreen: View {
    @EnvironmentObject private var model: AppModel
    @State var interval: DateInterval
    @State private var selection: Date?
    @State private var samples: [HeartSample] = []

    private let calendar = Calendar.current

    var body: some View {
        ScrollView {
            VStack(spacing: RDSpacing.md) {
                periodStrip
                navRow
                chartCard
                statTiles
                blocksCard
            }
            .padding(.horizontal, RDSpacing.lg)
            .padding(.vertical, RDSpacing.md)
            .padding(.bottom, 40)
        }
        .background(RDColor.background)
        .navigationTitle(titleText)
        .navigationBarTitleDisplayMode(.inline)
        .task(id: interval) { await load() }
    }

    private var titleText: String {
        interval.start.formatted(date: .omitted, time: .shortened) + "–" + interval.end.formatted(date: .omitted, time: .shortened)
    }

    private var periodStrip: some View {
        HStack(spacing: 3) {
            pill(title: "H", isCurrent: true)
            NavigationLink(value: RDHealthRoute.heart(.day(interval.start))) { pill(title: "D", isCurrent: false) }
            ForEach([HeartPeriod.week, .month, .sixMonth, .year], id: \.self) { period in
                NavigationLink(value: RDHealthRoute.heart(.trend(metric: .heartRate, period: period, selected: interval.start))) {
                    pill(title: period.rawValue, isCurrent: false)
                }
            }
        }
        .padding(3)
        .background(RDColor.background)
        .clipShape(RoundedRectangle(cornerRadius: RDRadius.control, style: .continuous))
    }

    private func pill(title: String, isCurrent: Bool) -> some View {
        Text(title)
            .font(RDFont.bodyBold())
            .frame(maxWidth: .infinity)
            .frame(height: 34)
            .foregroundStyle(isCurrent ? RDColor.ink : RDColor.muted)
            .background(isCurrent ? RDColor.surface : .clear)
            .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
            .shadow(color: .black.opacity(isCurrent ? 0.12 : 0), radius: 3, y: 1)
    }

    private var navRow: some View {
        HStack {
            Button { shift(by: -interval.duration) } label: {
                Text("‹ " + interval.start.addingTimeInterval(-interval.duration).formatted(date: .omitted, time: .shortened))
            }
            .buttonStyle(RDHourNavButtonStyle())
            Spacer()
            Text(interval.start.formatted(date: .abbreviated, time: .omitted)).font(RDFont.bodyBold()).foregroundStyle(RDColor.muted)
            Spacer()
            Button { shift(by: interval.duration) } label: {
                Text(interval.end.formatted(date: .omitted, time: .shortened) + " ›")
            }
            .buttonStyle(RDHourNavButtonStyle())
            .disabled(interval.end > .now)
        }
    }

    private func shift(by seconds: TimeInterval) {
        interval = DateInterval(start: interval.start.addingTimeInterval(seconds), duration: interval.duration)
    }

    // MARK: - Chart

    private var chartCard: some View {
        RDCard {
            headerBlock
            Chart {
                ForEach(samples, id: \.date) { sample in
                    AreaMark(x: .value("Time", sample.date), y: .value("bpm", sample.bpm))
                        .foregroundStyle(RDColor.healthTint.opacity(0.5))
                    LineMark(x: .value("Time", sample.date), y: .value("bpm", sample.bpm))
                        .foregroundStyle(RDColor.health)
                        .lineStyle(StrokeStyle(lineWidth: 2.5, lineJoin: .round))
                        .interpolationMethod(.catmullRom)
                }
                walkingBands
                if let selectedSample {
                    RuleMark(x: .value("Time", selectedSample.date))
                        .foregroundStyle(RDColor.ink.opacity(0.7))
                    PointMark(x: .value("Time", selectedSample.date), y: .value("bpm", selectedSample.bpm))
                        .symbolSize(90)
                        .foregroundStyle(RDColor.health)
                }
            }
            .chartYScale(domain: yDomain)
            .chartXAxis {
                AxisMarks(values: .stride(by: .minute, count: max(1, Int(interval.duration / 4 / 60)))) { AxisValueLabel(format: .dateTime.hour().minute()) }
            }
            .frame(height: 200)
            .chartXSelection(value: $selection)
            .sensoryFeedback(.selection, trigger: selection)
            if let band = walkingLegendLabel {
                HStack(spacing: 6) {
                    RoundedRectangle(cornerRadius: 3).fill(RDColor.healthTint).frame(width: 10, height: 10)
                    Text(band)
                }
                .font(RDFont.caption()).foregroundStyle(RDColor.mutedAlt)
            }
        }
    }

    @ChartContentBuilder
    private var walkingBands: some ChartContent {
        ForEach(walkingRanges, id: \.start) { range in
            RectangleMark(xStart: .value("", range.start), xEnd: .value("", range.end), yStart: .value("", yDomain.lowerBound), yEnd: .value("", yDomain.upperBound))
                .foregroundStyle(RDColor.healthTint.opacity(0.5))
        }
    }

    private var yDomain: ClosedRange<Double> {
        let values = samples.map(\.bpm)
        guard let lo = values.min(), let hi = values.max(), lo < hi else { return 50...130 }
        let pad = max(4, (hi - lo) * 0.15)
        return (lo - pad)...(hi + pad)
    }

    private var walkingRanges: [DateInterval] {
        let walking = samples.filter { $0.context == .walking }.sorted { $0.date < $1.date }
        guard !walking.isEmpty else { return [] }
        var ranges: [DateInterval] = []
        var start = walking[0].date, prev = walking[0].date
        for sample in walking.dropFirst() {
            if sample.date.timeIntervalSince(prev) > 600 {
                ranges.append(DateInterval(start: start, end: prev))
                start = sample.date
            }
            prev = sample.date
        }
        ranges.append(DateInterval(start: start, end: prev))
        return ranges
    }

    private var walkingLegendLabel: String? {
        guard let first = walkingRanges.first else { return nil }
        return "Walking " + first.start.formatted(date: .omitted, time: .shortened) + "–" + first.end.formatted(date: .omitted, time: .shortened)
    }

    private var selectedSample: HeartSample? {
        guard let selection else { return samples.last }
        return samples.min { abs($0.date.timeIntervalSince(selection)) < abs($1.date.timeIntervalSince(selection)) }
    }

    private var headerBlock: some View {
        VStack(alignment: .leading, spacing: 2) {
            if let sample = selectedSample, let stats = HeartAggregation.stats(of: samples) {
                Text(sample.date.formatted(date: .omitted, time: .shortened) + " · " + sample.context.label).font(RDFont.captionBold()).foregroundStyle(RDColor.mutedAlt)
                HStack(alignment: .firstTextBaseline, spacing: 3) {
                    Text("\(Int(sample.bpm))").font(.system(size: 30, weight: .heavy))
                    Text("bpm").font(RDFont.captionBold()).foregroundStyle(RDColor.muted)
                }
                Text("Hour: \(Int(stats.min))–\(Int(stats.max)) bpm · average \(Int(stats.average))").font(RDFont.caption()).foregroundStyle(RDColor.mutedAlt)
            } else {
                Text("No data").font(RDFont.captionBold()).foregroundStyle(RDColor.mutedAlt)
            }
        }
        .frame(minHeight: 60, alignment: .topLeading)
    }

    private var statTiles: some View {
        let stats = HeartAggregation.stats(of: samples)
        return RDStatGrid(tiles: [
            RDStatTile(value: stats.map { "\(Int($0.min))" } ?? "–", label: "Min"),
            RDStatTile(value: stats.map { "\(Int($0.max))" } ?? "–", label: "Max"),
            RDStatTile(value: stats.map { "\(Int($0.average))" } ?? "–", label: "Average"),
            RDStatTile(value: stats.map { "\($0.count)" } ?? "0", label: "Readings"),
        ], columns: 4)
    }

    private var blockDuration: TimeInterval { HeartAggregation.blockDuration(for: interval) }
    private var blockUnitLabel: String { blockDuration <= 300 ? "EVERY 5 MINUTES" : (blockDuration < 3600 ? "EVERY \(Int(blockDuration / 60)) MINUTES" : "EVERY HOUR") }

    private var blocksCard: some View {
        let blocks = HeartAggregation.blocks(samples: samples, interval: interval, blockDuration: blockDuration, calendar: calendar)
        return RDListCard {
            RDSectionHeader(title: blockUnitLabel).padding(.top, RDSpacing.sm)
            ForEach(blocks, id: \.start) { block in
                HStack(spacing: 12) {
                    Text(block.start.formatted(date: .omitted, time: .shortened)).font(RDFont.body()).foregroundStyle(RDColor.mutedAlt).frame(width: 92, alignment: .leading)
                    GeometryReader { geo in
                        let domain = yDomain
                        let span = domain.upperBound - domain.lowerBound
                        ZStack(alignment: .leading) {
                            Capsule().fill(RDColor.background)
                            if let min = block.min, let max = block.max, span > 0 {
                                let fromFrac = CGFloat((min - domain.lowerBound) / span)
                                let widthFrac = max > min ? CGFloat((max - min) / span) : 0.03
                                Capsule().fill(block.hasData ? RDColor.health : RDColor.separator)
                                    .frame(width: geo.size.width * widthFrac)
                                    .offset(x: geo.size.width * fromFrac)
                            }
                        }
                    }
                    .frame(height: 8)
                    Text(block.hasData ? (block.min == block.max ? "\(Int(block.min!))" : "\(Int(block.min!))–\(Int(block.max!))") : "–")
                        .font(RDFont.bodyBold()).frame(width: 64, alignment: .trailing)
                }
                .frame(minHeight: 40)
                RDRowDivider()
            }
            Text("Source: \(sourceLabel) · readings every few seconds during walking and workouts, every few minutes at rest.")
                .font(RDFont.caption()).foregroundStyle(RDColor.muted)
                .padding(.vertical, RDSpacing.sm)
        }
    }

    private var sourceLabel: String {
        let sources = Set(samples.map(\.source))
        return sources.first ?? "Apple Watch"
    }

    private func load() async {
        samples = await HeartMetricsService.shared.classifiedSamples(in: interval, workouts: model.displayWorkouts, calendar: calendar)
    }
}

private struct RDHourNavButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(RDFont.bodyBold())
            .padding(.horizontal, 12)
            .frame(height: 36)
            .foregroundStyle(RDColor.ink)
            .background(RDColor.surface, in: Capsule())
            .opacity(configuration.isPressed ? 0.6 : 1)
    }
}
