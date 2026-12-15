import Charts
import SwiftUI

/// Heart rate, hour by hour (docs/design/heart/screens/HeartDay.dc.html, screen 43).
/// Scrubbing/pinning uses Swift Charts' native `chartXSelection` rather than a hand-rolled
/// DragGesture: dragging already previews the nearest hour live, and releasing simply leaves
/// that value selected — which is exactly the mockup's "drag previews, release pins" (and a
/// second tap toggles it off) behavior, with none of the gesture math written by hand.
struct RDHeartDayScreen: View {
    @EnvironmentObject private var model: AppModel
    @State var day: Date

    private enum SelectionMode: String { case hour, span }
    @State private var selectionMode: SelectionMode = .hour
    @State private var selection: Date?
    @State private var selectedRange: ClosedRange<Date>?
    @State private var contextFilter: HeartContext?
    @State private var hourly: [HeartAggregate] = []
    @State private var daySamples: [HeartSample] = []
    @State private var isLoading = false

    private let calendar = Calendar.current

    var body: some View {
        ScrollView {
            VStack(spacing: RDSpacing.md) {
                periodStrip
                contextChips
                chartCard
                openSelectionRow
                statTiles
                byContextCard
            }
            .padding(.horizontal, RDSpacing.lg)
            .padding(.vertical, RDSpacing.md)
            .padding(.bottom, 40)
        }
        .background(RDColor.background)
        .navigationTitle("Heart rate")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: day) { await load() }
    }

    // MARK: - Period strip (D is this screen; W/M/6M/Y hand off to Trend)

    private var periodStrip: some View {
        HStack(spacing: 3) {
            periodPill(title: "D", isCurrent: true)
            ForEach([HeartPeriod.week, .month, .sixMonth, .year], id: \.self) { period in
                NavigationLink(value: RDHealthRoute.heart(.trend(metric: .heartRate, period: period, selected: day))) {
                    periodPill(title: period.rawValue, isCurrent: false)
                }
            }
        }
        .padding(3)
        .background(RDColor.background)
        .clipShape(RoundedRectangle(cornerRadius: RDRadius.control, style: .continuous))
    }

    private func periodPill(title: String, isCurrent: Bool) -> some View {
        Text(title)
            .font(RDFont.bodyBold())
            .frame(maxWidth: .infinity)
            .frame(height: 34)
            .foregroundStyle(isCurrent ? RDColor.ink : RDColor.muted)
            .background(isCurrent ? RDColor.surface : .clear)
            .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
            .shadow(color: .black.opacity(isCurrent ? 0.12 : 0), radius: 3, y: 1)
    }

    // MARK: - Context chips

    private var contextChips: some View {
        HStack {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    chip(title: "All", isOn: contextFilter == nil) { contextFilter = nil }
                    ForEach(HeartContext.allCases, id: \.self) { ctx in
                        chip(title: ctx.label, isOn: contextFilter == ctx) { contextFilter = ctx }
                    }
                }
            }
            Button {
                showFilterSheet = true
            } label: {
                Image(systemName: "line.3.horizontal.decrease")
                    .frame(width: 34, height: 34)
                    .background(RDColor.surface, in: Circle())
                    .foregroundStyle(RDColor.ink)
            }
        }
        .sheet(isPresented: $showFilterSheet) { RDHeartFilterScreen() }
    }

    @State private var showFilterSheet = false

    private func chip(title: String, isOn: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(RDFont.captionBold())
                .padding(.horizontal, 10)
                .frame(height: 34)
                .foregroundStyle(isOn ? .white : RDColor.ink)
                .background(isOn ? RDColor.ink : RDColor.surface)
                .clipShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    // MARK: - Chart

    private var filteredSamples: [HeartSample] {
        guard let contextFilter else { return daySamples }
        return daySamples.filter { $0.context == contextFilter }
    }

    private var displayedHourly: [HeartAggregate] {
        guard contextFilter != nil else { return hourly }
        return (0..<24).map { h in
            let start = calendar.date(byAdding: .hour, value: h, to: calendar.startOfDay(for: day))!
            let end = calendar.date(byAdding: .hour, value: 1, to: start)!
            return HeartAggregation.aggregate(of: filteredSamples.filter { $0.date >= start && $0.date < end }, start: start, end: end)
        }
    }

    private var restingBpm: Double { model.restingHeartHistory.last?.value ?? model.summary.restingHeartBpm }

    @ChartContentBuilder
    private var barsAndBands: some ChartContent {
        ForEach(displayedHourly, id: \.start) { bucket in
            if let min = bucket.min, let max = bucket.max {
                BarMark(x: .value("Hour", bucket.start), yStart: .value("Min", min), yEnd: .value("Max", max), width: .fixed(7))
                    .foregroundStyle(barColor(for: bucket))
                    .cornerRadius(4)
                    .accessibilityLabel(hourAccessibilityLabel(bucket))
            } else {
                PointMark(x: .value("Hour", bucket.start), y: .value("bpm", 40))
                    .symbolSize(10)
                    .foregroundStyle(RDColor.separator)
                    .accessibilityLabel(hourAccessibilityLabel(bucket))
            }
        }
        if restingBpm > 0 {
            RuleMark(y: .value("Resting", restingBpm))
                .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
                .foregroundStyle(RDColor.health.opacity(0.55))
        }
        sleepAndWorkoutBands
    }

    private var chartCard: some View {
        RDCard {
            headerBlock
            Group {
                if selectionMode == .hour {
                    Chart { barsAndBands }
                        .chartXSelection(value: $selection)
                } else {
                    Chart { barsAndBands }
                        .chartXSelection(range: $selectedRange)
                }
            }
            .chartYScale(domain: 40...180)
            .chartXAxis {
                AxisMarks(values: .stride(by: .hour, count: 6)) { AxisValueLabel(format: .dateTime.hour()) }
            }
            .frame(height: 190)
            .sensoryFeedback(.selection, trigger: selection)
            legendRow
            selectModeRow
            Text(hintText).font(RDFont.caption()).foregroundStyle(RDColor.muted)
        }
    }

    private func barColor(for bucket: HeartAggregate) -> Color {
        guard bucket.hasData else { return RDColor.separator }
        if let selected = effectiveSelection(for: bucket) { return selected ? RDColor.healthDark : RDColor.health.opacity(0.4) }
        return RDColor.health
    }

    private func effectiveSelection(for bucket: HeartAggregate) -> Bool? {
        if let selection {
            guard hasAnySelection else { return nil }
            return calendar.isDate(selection, equalTo: bucket.start, toGranularity: .hour)
        }
        if let selectedRange {
            return selectedRange.contains(bucket.start)
        }
        return nil
    }

    private var hasAnySelection: Bool { selection != nil || selectedRange != nil }

    @ChartContentBuilder
    private var sleepAndWorkoutBands: some ChartContent {
        ForEach(sleepBandHours, id: \.self) { hour in
            RectangleMark(xStart: .value("", hour), xEnd: .value("", calendar.date(byAdding: .hour, value: 1, to: hour)!), yStart: .value("", 40), yEnd: .value("", 180))
                .foregroundStyle(RDColor.sleepTint.opacity(0.6))
        }
        ForEach(workoutBandHours, id: \.self) { hour in
            RectangleMark(xStart: .value("", hour), xEnd: .value("", calendar.date(byAdding: .hour, value: 1, to: hour)!), yStart: .value("", 40), yEnd: .value("", 180))
                .foregroundStyle(RDColor.healthTint.opacity(0.7))
        }
    }

    private var sleepBandHours: [Date] { hourBuckets(context: .asleep) }
    private var workoutBandHours: [Date] { hourBuckets(context: .workout) }

    private func hourBuckets(context: HeartContext) -> [Date] {
        let hours = Set(daySamples.filter { $0.context == context }.map { calendar.dateInterval(of: .hour, for: $0.date)?.start ?? $0.date })
        return Array(hours)
    }

    private func hourAccessibilityLabel(_ bucket: HeartAggregate) -> String {
        let hourText = bucket.start.formatted(date: .omitted, time: .shortened)
        guard let min = bucket.min, let max = bucket.max, let avg = bucket.average else { return "\(hourText), no data" }
        return "\(hourText), \(Int(min)) to \(Int(max)) beats per minute, average \(Int(avg))"
    }

    private var legendRow: some View {
        HStack(spacing: 14) {
            legendDot(color: RDColor.sleepTint, label: "Asleep")
            legendDot(color: RDColor.healthTint, label: "Workout")
            if restingBpm > 0 {
                HStack(spacing: 6) {
                    Rectangle().fill(RDColor.health.opacity(0.55)).frame(width: 14, height: 1.5)
                    Text("Resting \(Int(restingBpm))")
                }
            }
        }
        .font(RDFont.caption()).foregroundStyle(RDColor.mutedAlt)
    }

    private func legendDot(color: Color, label: String) -> some View {
        HStack(spacing: 6) {
            RoundedRectangle(cornerRadius: 3).fill(color).frame(width: 10, height: 10)
            Text(label)
        }
    }

    private var selectModeRow: some View {
        HStack(spacing: 8) {
            Text("Select").font(RDFont.captionBold()).foregroundStyle(RDColor.mutedAlt)
            HStack(spacing: 2) {
                modePill(title: "One hour", mode: .hour)
                modePill(title: "Time span", mode: .span)
            }
            .padding(2)
            .background(RDColor.background)
            .clipShape(RoundedRectangle(cornerRadius: RDRadius.control, style: .continuous))
            if hasAnySelection {
                Spacer()
                Button("Clear") { selection = nil; selectedRange = nil }
                    .font(RDFont.bodyBold())
            }
        }
    }

    private func modePill(title: String, mode: SelectionMode) -> some View {
        Button {
            selectionMode = mode
            selection = nil; selectedRange = nil
        } label: {
            Text(title)
                .font(RDFont.captionBold())
                .padding(.horizontal, 12).frame(height: 32)
                .foregroundStyle(RDColor.ink)
                .background(selectionMode == mode ? RDColor.surface : .clear)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .shadow(color: .black.opacity(selectionMode == mode ? 0.12 : 0), radius: 3, y: 1)
        }
        .buttonStyle(.plain)
    }

    private var hintText: String {
        if selectionMode == .span { return selectedRange == nil ? "Drag across the chart to read a whole span." : "Tap \"Open\" below to see it minute by minute." }
        return contextFilter == nil ? "Drag across the chart to read each hour. Release to pin it." : "Showing only \(contextFilter!.label.lowercased()) hours."
    }

    // MARK: - Header + stats

    private var selectedStats: (min: Double, max: Double, average: Double, count: Int)? {
        if let selection {
            let start = calendar.dateInterval(of: .hour, for: selection)?.start ?? selection
            let end = calendar.date(byAdding: .hour, value: 1, to: start)!
            return HeartAggregation.stats(of: filteredSamples.filter { $0.date >= start && $0.date < end })
        }
        if let selectedRange {
            return HeartAggregation.stats(of: filteredSamples.filter { selectedRange.contains($0.date) })
        }
        return nil
    }

    private var headerBlock: some View {
        VStack(alignment: .leading, spacing: 2) {
            if let stats = selectedStats {
                Text(selectionLabel).font(RDFont.captionBold()).foregroundStyle(RDColor.mutedAlt)
                HStack(alignment: .firstTextBaseline, spacing: 3) {
                    Text("\(Int(stats.min))–\(Int(stats.max))").font(.system(size: 30, weight: .heavy))
                    Text("bpm").font(RDFont.captionBold()).foregroundStyle(RDColor.muted)
                }
                Text("Average \(Int(stats.average)) bpm · \(stats.count) readings").font(RDFont.caption()).foregroundStyle(RDColor.mutedAlt)
            } else if let overall = HeartAggregation.stats(of: filteredSamples) {
                Text((contextFilter?.label ?? "Range") + " · " + day.formatted(date: .abbreviated, time: .omitted)).font(RDFont.captionBold()).foregroundStyle(RDColor.mutedAlt)
                HStack(alignment: .firstTextBaseline, spacing: 3) {
                    Text("\(Int(overall.min))–\(Int(overall.max))").font(.system(size: 30, weight: .heavy))
                    Text("bpm").font(RDFont.captionBold()).foregroundStyle(RDColor.muted)
                }
                Text("Average \(Int(overall.average)) bpm · \(overall.count) readings").font(RDFont.caption()).foregroundStyle(RDColor.mutedAlt)
            } else {
                Text("No data").font(RDFont.captionBold()).foregroundStyle(RDColor.mutedAlt)
            }
        }
        .frame(minHeight: 60, alignment: .topLeading)
    }

    private var selectionLabel: String {
        if let selection { return selection.formatted(date: .omitted, time: .shortened) + " · " + day.formatted(date: .abbreviated, time: .omitted) }
        if let selectedRange {
            return selectedRange.lowerBound.formatted(date: .omitted, time: .shortened) + "–" + selectedRange.upperBound.formatted(date: .omitted, time: .shortened)
        }
        return ""
    }

    private var openSelectionRange: DateInterval? {
        if let selection {
            let start = calendar.dateInterval(of: .hour, for: selection)?.start ?? selection
            return DateInterval(start: start, duration: 3600)
        }
        if let selectedRange {
            return DateInterval(start: selectedRange.lowerBound, end: selectedRange.upperBound.addingTimeInterval(1))
        }
        return nil
    }

    @ViewBuilder private var openSelectionRow: some View {
        if let range = openSelectionRange {
            NavigationLink(value: RDHealthRoute.heart(.hour(range))) {
                RDCard {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Open " + rangeLabel(range)).font(RDFont.bodyBold()).foregroundStyle(RDColor.ink)
                            Text("Minute by minute").font(RDFont.caption()).foregroundStyle(RDColor.muted)
                        }
                        Spacer()
                        Image(systemName: "chevron.right").foregroundStyle(RDColor.muted)
                    }
                }
            }
            .buttonStyle(.plain)
        }
    }

    private func rangeLabel(_ range: DateInterval) -> String {
        range.start.formatted(date: .omitted, time: .shortened) + "–" + range.end.formatted(date: .omitted, time: .shortened)
    }

    private var statTiles: some View {
        let overall = HeartAggregation.stats(of: filteredSamples)
        return RDStatGrid(tiles: [
            RDStatTile(value: overall.map { "\(Int($0.min))–\(Int($0.max))" } ?? "–", label: "Range"),
            RDStatTile(value: overall.map { "\(Int($0.average))" } ?? "–", label: "Average"),
            RDStatTile(value: restingBpm > 0 ? "\(Int(restingBpm))" : "–", label: "Resting"),
            RDStatTile(value: model.summary.hrvMs > 0 ? "\(Int(model.summary.hrvMs))" : "–", label: "HRV", valueSuffix: model.summary.hrvMs > 0 ? "ms" : nil),
        ], columns: 4)
    }

    // MARK: - By context

    private struct ContextRow: Identifiable {
        let id: HeartContext
        let timeframe: String
        let average: Int
    }

    private var contextRows: [ContextRow] {
        HeartContext.allCases.compactMap { ctx -> ContextRow? in
            guard ctx != .mindfulness else { return nil }
            let group = daySamples.filter { $0.context == ctx }
            guard let stats = HeartAggregation.stats(of: group) else { return nil }
            let sorted = group.sorted { $0.date < $1.date }
            let timeframe = sorted.first.map { $0.date.formatted(date: .omitted, time: .shortened) + "–" + (sorted.last?.date.formatted(date: .omitted, time: .shortened) ?? "") } ?? ""
            return ContextRow(id: ctx, timeframe: timeframe, average: Int(stats.average))
        }
    }

    private var dayWorkouts: [Workout] {
        let interval = DateInterval(start: calendar.startOfDay(for: day), duration: 86400)
        return model.displayWorkouts.filter { interval.contains($0.startTime) }
    }

    private var byContextCard: some View {
        RDListCard {
            RDSectionHeader(title: "By context").padding(.top, RDSpacing.sm)
            ForEach(contextRows) { row in
                HStack(spacing: 12) {
                    Circle().fill(dotColor(row.id)).frame(width: 10, height: 10)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(row.id.label).font(RDFont.bodyBold())
                        Text(row.timeframe).font(RDFont.caption()).foregroundStyle(RDColor.muted)
                    }
                    Spacer()
                    Text("\(row.average) avg").font(RDFont.bodyBold())
                }
                .frame(minHeight: 56)
                .padding(.horizontal, RDSpacing.lg)
                RDRowDivider()
            }
            ForEach(dayWorkouts) { workout in
                NavigationLink(value: RDHealthRoute.workoutDetail(workout)) {
                    HStack(spacing: 12) {
                        Circle().fill(RDColor.healthDark).frame(width: 10, height: 10)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Workout · \(workout.title)").font(RDFont.bodyBold()).foregroundStyle(RDColor.ink)
                            Text(workout.startTime.formatted(date: .omitted, time: .shortened)).font(RDFont.caption()).foregroundStyle(RDColor.muted)
                        }
                        Spacer()
                        if workout.averageHeartRate > 0 { Text("\(Int(workout.averageHeartRate)) avg").font(RDFont.bodyBold()).foregroundStyle(RDColor.ink) }
                    }
                }
                .buttonStyle(.plain)
                .frame(minHeight: 56)
                .padding(.horizontal, RDSpacing.lg)
            }
        }
    }

    private func dotColor(_ ctx: HeartContext) -> Color {
        switch ctx {
        case .asleep: return Color(red: 0.4, green: 0.45, blue: 0.85)
        case .resting: return RDColor.health.opacity(0.6)
        case .walking: return RDColor.health
        case .workout: return RDColor.healthDark
        case .mindfulness: return RDColor.mind
        }
    }

    // MARK: - Load

    private func load() async {
        isLoading = true
        defer { isLoading = false }
        let interval = DateInterval(start: calendar.startOfDay(for: day), duration: 86400)
        daySamples = await HeartMetricsService.shared.classifiedSamples(in: interval, workouts: model.displayWorkouts, calendar: calendar)
        hourly = HeartAggregation.hourlyAggregates(samples: daySamples, day: day, calendar: calendar)
    }
}
