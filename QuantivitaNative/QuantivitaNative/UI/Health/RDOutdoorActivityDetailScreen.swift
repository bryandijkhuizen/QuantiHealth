import Charts
import CoreLocation
import MapKit
import SwiftUI

/// Detail for an outdoor run/ride/walk/hike (dec11 handoff part 4, screens 35/36): map with
/// route + km markers, stats grid, pace-or-speed chart, heart-rate chart, splits, HR zones.
/// Routed to instead of RDWorkoutDetailScreen whenever `workout.isOutdoorActivityType` —
/// that screen's exercise/set breakdown has nothing to show for a GPS activity.
///
/// Known scope cuts, not built in this pass (see the Part 4 report): the title is read-only
/// (no HKWorkout rename API exists, and persisting a local override is its own small feature
/// worth doing separately); "fullscreen" just grows the map's height, no distinct full-screen
/// presentation; max heart rate for the HR-zone bar is a 220-minus-age estimate (no editable
/// setting in You yet — the spec calls for one).
struct RDOutdoorActivityDetailScreen: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let workout: Workout

    @State private var route: [CLLocationCoordinate2D]?
    @State private var cameraPosition: MapCameraPosition = .automatic
    @State private var isMapExpanded = false
    @State private var showAllSplits = false
    @State private var showMerge = false
    @State private var selectedSplit: Int?

    private var isCycling: Bool { workout.typeCode == 3 }
    private var isWalking: Bool { workout.typeCode == 2 }
    private var splitGroupSize: Int { isCycling ? 5 : 1 }
    private var splits: [WorkoutTelemetry.Split] {
        OutdoorActivityMetrics.groupSplits(workout.telemetry?.kilometerSplits ?? [], every: splitGroupSize)
    }
    private var fastestSplitSeconds: Double? { splits.map(\.durationSeconds).min() }
    private var visibleSplits: [WorkoutTelemetry.Split] { showAllSplits ? splits : Array(splits.prefix(5)) }
    private var linkedSeries: LinkedWorkoutSeries { WorkoutSeriesMath.build(workout: workout, isCycling: isCycling) }
    private var splitRanges: [ClosedRange<Double>] { WorkoutSeriesMath.splitRanges(splits) }
    private var selectedSplitRange: ClosedRange<Double>? {
        guard let selectedSplit, splitRanges.indices.contains(selectedSplit) else { return nil }
        return splitRanges[selectedSplit]
    }

    /// 220-minus-age, the standard estimate used when there's no measured max — see the
    /// scope note above. Floored so a garbage/missing birth year can't produce nonsense.
    private var estimatedMaxHeartRate: Double {
        OutdoorActivityMetrics.estimatedMaxHeartRate(birthYear: model.summary.birthYear)
    }
    private var heartRateZoneMinutes: [Int: Double] {
        OutdoorActivityMetrics.heartRateZoneMinutes(samples: workout.telemetry?.heartRateSamples ?? [], maxHeartRate: estimatedMaxHeartRate)
    }
    private var estimatedSteps: Int? {
        guard let rate = workout.telemetry?.cadenceStepsPerMinute, rate > 0 else { return nil }
        return Int((rate * workout.effectiveDurationMinutes).rounded())
    }
    private var splitRunPartner: Workout? {
        let candidate = SplitRunCandidate.detect(in: model.displayWorkouts).first { $0.first.id == workout.id || $0.second.id == workout.id }
        return candidate.map { $0.first.id == workout.id ? $0.second : $0.first }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                mapSection
                VStack(alignment: .leading, spacing: RDSpacing.md) {
                    headerRow
                    RDCard { statTileGrid }
                    timelineCard
                    if !splits.isEmpty { chartsCard }
                    if !splits.isEmpty { splitsCard }
                    if !heartRateZoneMinutes.isEmpty || !powerZoneMinutes.isEmpty { zonesCard }
                    stravaMetricsCard
                }
                .padding(.horizontal, RDSpacing.lg)
                .padding(.top, RDSpacing.lg)
                .padding(.bottom, 140)
            }
        }
        .background(RDColor.background)
        .toolbar(.hidden, for: .navigationBar)
        .safeAreaInset(edge: .bottom) {
            RDBottomActionBar {
                RDButton(title: "Merge with previous or next activity", systemImage: "arrow.triangle.merge", style: .tint, size: .medium) {
                    showMerge = true
                }
            }
        }
        .sheet(isPresented: $showMerge) { RDMergeCenterScreen(first: workout, second: splitRunPartner) }
        // Keyed on fetchedAt so a route that depends on Strava enrichment (any virtual/
        // trainer activity) is retried once that enrichment arrives in the background,
        // possibly after this screen is already open — see `stravaEnrichment` below.
        // Fetch enrichment that an earlier background pass missed, instead of waiting for
        // the next full refresh.
        .task { await model.retryMissingStravaEnrichment(for: effectiveWorkout) }
        .task(id: stravaEnrichment?.fetchedAt) {
            guard route == nil else { return }
            let fetched = await model.outdoorRoute(for: effectiveWorkout)
            route = fetched
            if let fetched, let region = Self.region(for: fetched) { cameraPosition = .region(region) }
        }
    }

    // MARK: - Map

    private var isLoopRoute: Bool {
        guard let first = route?.first, let last = route?.last else { return false }
        return CLLocation(latitude: first.latitude, longitude: first.longitude)
            .distance(from: CLLocation(latitude: last.latitude, longitude: last.longitude)) < 50
    }

    @ViewBuilder private var mapSection: some View {
        if let route, route.count > 1 {
            ZStack(alignment: .top) {
                Map(position: $cameraPosition, interactionModes: [.pan, .zoom]) {
                    MapPolyline(coordinates: route).stroke(.white, lineWidth: 6)
                    MapPolyline(coordinates: route).stroke(Self.routeColor, lineWidth: 4)
                    ForEach(Self.kilometerMarkers(for: route, everyMeters: splitGroupSize == 5 ? 5000 : 1000), id: \.index) { marker in
                        Annotation("", coordinate: marker.coordinate) {
                            // Grows into a pill for 2–3 digit markers instead of spilling out of the dot.
                            Text("\(marker.index)")
                                .font(RDFont.sized(10, .bold))
                                .monospacedDigit()
                                .foregroundStyle(RDColor.ink)
                                .lineLimit(1)
                                .fixedSize()
                                .padding(.horizontal, 5)
                                .frame(minWidth: 20, minHeight: 20)
                                .background(RDColor.surface, in: Capsule())
                                .shadow(radius: 1)
                        }
                    }
                    if let start = route.first {
                        Annotation("", coordinate: start) {
                            Circle().fill(RDColor.success).frame(width: 14, height: 14).overlay(Circle().stroke(.white, lineWidth: 2))
                        }
                    }
                    if let end = route.last, !isLoopRoute {
                        Annotation("", coordinate: end) {
                            Circle().fill(RDColor.ink).frame(width: 14, height: 14).overlay(Circle().stroke(.white, lineWidth: 2))
                        }
                    }
                }
                .mapStyle(.standard(emphasis: .muted, pointsOfInterest: .excludingAll))
                .frame(height: isMapExpanded ? 600 : 330)
                .overlay(alignment: .bottomLeading) {
                    if stravaEnrichment?.computed?.isVirtual == true {
                        virtualMapBadge.padding(RDSpacing.sm)
                    }
                }

                HStack {
                    mapRoundButton(systemImage: "chevron.left") { dismiss() }
                    Spacer()
                    mapRoundButton(systemImage: isMapExpanded ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right") {
                        isMapExpanded.toggle()
                    }
                }
                .padding(.horizontal, RDSpacing.lg)
                .padding(.top, RDSpacing.sm)
            }
        } else {
            // No route: never show an empty map — start straight at the stats, and still
            // need a way back since the navigation bar is hidden.
            HStack {
                mapRoundButton(systemImage: "chevron.left") { dismiss() }
                Spacer()
            }
            .padding(.horizontal, RDSpacing.lg)
            .padding(.top, RDSpacing.sm)
        }
    }

    private func mapRoundButton(systemImage: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemImage).font(RDFont.sized(16, .semibold)).foregroundStyle(RDColor.ink)
                .frame(width: 44, height: 44)
                .background(RDColor.surface, in: Circle())
                .shadow(color: .black.opacity(0.15), radius: 4, y: 2)
        }
    }

    static let routeColor = RDColor.primary

    static func region(for route: [CLLocationCoordinate2D]) -> MKCoordinateRegion? {
        guard !route.isEmpty else { return nil }
        let lats = route.map(\.latitude), lons = route.map(\.longitude)
        guard let minLat = lats.min(), let maxLat = lats.max(), let minLon = lons.min(), let maxLon = lons.max() else { return nil }
        return MKCoordinateRegion(
            center: CLLocationCoordinate2D(latitude: (minLat + maxLat) / 2, longitude: (minLon + maxLon) / 2),
            span: MKCoordinateSpan(latitudeDelta: max(0.004, (maxLat - minLat) * 1.4), longitudeDelta: max(0.004, (maxLon - minLon) * 1.4))
        )
    }

    /// Visual markers only (km 1, 2, 3, ...) — placed at the route point where cumulative
    /// distance first crosses each threshold. The precise per-km numbers shown in stats and
    /// splits come from HealthKitService.routeSplits (telemetry.kilometerSplits), not this.
    static func kilometerMarkers(for route: [CLLocationCoordinate2D], everyMeters: Double) -> [(index: Int, coordinate: CLLocationCoordinate2D)] {
        guard route.count > 1, everyMeters > 0 else { return [] }
        var result: [(Int, CLLocationCoordinate2D)] = []
        var distanceSinceMarker = 0.0
        var nextIndex = 1
        for i in 1..<route.count {
            let a = CLLocation(latitude: route[i - 1].latitude, longitude: route[i - 1].longitude)
            let b = CLLocation(latitude: route[i].latitude, longitude: route[i].longitude)
            distanceSinceMarker += a.distance(from: b)
            while distanceSinceMarker >= everyMeters {
                result.append((nextIndex, route[i]))
                nextIndex += 1
                distanceSinceMarker -= everyMeters
            }
        }
        return result
    }

    // MARK: - Header / stats

    private var dateLabel: String {
        let date = workout.startTime.formatted(.dateTime.weekday(.wide).day().month(.wide))
        let time = workout.startTime.formatted(date: .omitted, time: .shortened)
        let source = workout.sourceName.map { " · \($0)" } ?? ""
        return "\(date) · \(time)\(source)"
    }

    private var headerRow: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(dateLabel).font(RDFont.caption()).foregroundStyle(RDColor.muted)
            HStack(spacing: RDSpacing.xs) {
                Text(workout.title).font(RDFont.title()).foregroundStyle(RDColor.ink)
                if stravaEnrichment?.computed?.isVirtual == true { virtualBadge }
            }
        }
    }

    // MARK: - Strava enrichment (power/zones/NP-IF-TSS, Virtual badge)

    /// Re-read live from the model rather than the `workout` captured at navigation time:
    /// enrichment arrives in the background (AppModel.performStravaEnrichment), possibly
    /// after this screen is already open.
    private var effectiveWorkout: Workout {
        model.displayWorkouts.first { $0.id == workout.id } ?? workout
    }
    private var stravaEnrichment: StravaEnrichment? { effectiveWorkout.stravaEnrichment }

    private var virtualBadge: some View {
        HStack(spacing: 4) {
            Image(systemName: "bolt.horizontal.fill").font(RDFont.sized(10, .bold))
            Text(stravaEnrichment?.detail?.deviceName ?? "Virtual")
        }
        .font(RDFont.captionBold())
        .foregroundStyle(RDColor.muted)
        .padding(.horizontal, RDSpacing.sm).padding(.vertical, 3)
        .background(RDColor.separator, in: Capsule())
    }

    /// Same badge, styled for contrast over the map (frosted white, like `mapRoundButton`)
    /// instead of the muted capsule used next to the title.
    private var virtualMapBadge: some View {
        HStack(spacing: 4) {
            Image(systemName: "bolt.horizontal.fill").font(RDFont.sized(10, .bold))
            Text(stravaEnrichment?.detail?.deviceName ?? "Virtual")
        }
        .font(RDFont.captionBold())
        .foregroundStyle(RDColor.ink)
        .padding(.horizontal, RDSpacing.sm).padding(.vertical, 5)
        .background(RDColor.surface, in: Capsule())
        .shadow(color: .black.opacity(0.15), radius: 4, y: 2)
    }

    private var effectiveFTPWatts: Double? {
        StravaMetricsCalculator.effectiveFTPWatts(quantivitaFTPWatts: TrainingSettingsStore.shared.ftpWatts, stravaFTPWatts: model.stravaFTPWatts)
    }
    private var normalizedPowerWatts: Double? { stravaEnrichment?.computed?.normalizedPowerWatts }
    private var intensityFactor: Double? {
        StravaMetricsCalculator.intensityFactor(normalizedPowerWatts: normalizedPowerWatts, ftpWatts: effectiveFTPWatts)
    }
    private var trainingStressScore: Double? {
        StravaMetricsCalculator.trainingStressScore(
            normalizedPowerWatts: normalizedPowerWatts, ftpWatts: effectiveFTPWatts,
            durationSeconds: stravaEnrichment?.detail?.movingTimeSeconds
        )
    }

    /// Strava's own zone distribution when it has one; otherwise computed from the cached
    /// watts stream against the effective FTP — the spec's fallback for an empty `/zones`.
    private var powerZoneMinutes: [Int: Double] {
        if let fromStrava = stravaEnrichment?.computed?.powerZoneMinutes, !fromStrava.isEmpty {
            return Dictionary(uniqueKeysWithValues: fromStrava.compactMap { key, value in Int(key).map { ($0, value) } })
        }
        guard let watts = stravaEnrichment?.streams?.watts?.data,
              let time = stravaEnrichment?.streams?.time?.data,
              let ftp = effectiveFTPWatts else { return [:] }
        return StravaMetricsCalculator.powerZoneMinutes(watts: watts, timeSeconds: time, ftpWatts: ftp)
    }

    /// Pace, heart rate and power on one scrubbable time axis (Insights phase 2). Not gated
    /// on GPS splits, so a virtual/trainer ride with only Strava power still gets its chart.
    @ViewBuilder private var timelineCard: some View {
        let series = linkedSeries
        if !series.isEmpty {
            RDCard {
                HStack(alignment: .firstTextBaseline) {
                    RDSectionHeader(title: "Timeline")
                    Spacer()
                    if series.heartRate.isEmpty == false {
                        NavigationLink(value: heartRateHourRoute) {
                            Text("Heart details").font(RDFont.captionBold()).foregroundStyle(RDColor.primaryText)
                        }
                    }
                }
                RDLinkedWorkoutCharts(series: series, isCycling: isCycling, highlight: selectedSplitRange)
            }
        }
    }

    private var stravaMetricsTiles: [RDStatTile] {
        var tiles: [RDStatTile] = []
        if let np = normalizedPowerWatts {
            tiles.append(RDStatTile(value: "\(Int(np.rounded()))", label: "Normalized Power", valueSuffix: "W", valueSize: 22))
        }
        if let intensityFactor {
            tiles.append(RDStatTile(value: String(format: "%.2f", intensityFactor), label: "Intensity Factor", valueSize: 22))
        }
        if let trainingStressScore {
            tiles.append(RDStatTile(value: "\(Int(trainingStressScore.rounded()))", label: "TSS", valueSize: 22))
        }
        return tiles
    }

    @ViewBuilder private var stravaMetricsCard: some View {
        if !stravaMetricsTiles.isEmpty {
            RDCard {
                RDSectionHeader(title: "Power analysis")
                RDStatGrid(tiles: stravaMetricsTiles, columns: 3)
                if let decoupling = stravaEnrichment?.computed?.decouplingPercent {
                    Text("Aerobic decoupling \(String(format: "%+.1f", decoupling))%")
                        .font(RDFont.caption()).foregroundStyle(RDColor.muted)
                        .padding(.top, RDSpacing.xs)
                }
            }
        }
    }

    private var effectiveAverageHeartRate: Double? {
        workout.averageHeartRate > 0 ? workout.averageHeartRate : stravaEnrichment?.detail?.averageHeartrate
    }

    /// The workout's own time window, used by the heart-rate tile/chart to deep-link into
    /// `RDHeartHourScreen` (screen 44) anchored exactly on this workout's heart-rate samples.
    private var heartRateHourRoute: RDHealthRoute {
        .heart(.hour(DateInterval(start: workout.startTime, duration: max(workout.effectiveDurationMinutes * 60, 60))))
    }

    @ViewBuilder
    private var heartRateTile: some View {
        let tile = RDStatTile(value: effectiveAverageHeartRate.map { "\(Int($0.rounded()))" } ?? "—", label: "Avg heart rate", valueSuffix: "bpm", valueSize: 24)
        if effectiveAverageHeartRate != nil {
            NavigationLink(value: heartRateHourRoute) { tile }.buttonStyle(.plain)
        } else {
            tile
        }
    }

    // RDStatGrid takes a fixed [RDStatTile] array, so it can't host a NavigationLink in just
    // one cell; the grid is inlined here (same 3-column/RDSpacing.lg layout) so the heart-rate
    // tile alone can link to Heart's hour screen.
    @ViewBuilder
    private var statTileGrid: some View {
        let distance = RDStatTile(value: String(format: "%.2f", workout.distanceMeters / 1000), label: "Distance", valueSuffix: "km", valueSize: 24)
        let time = RDStatTile(value: "\(Int(workout.effectiveDurationMinutes))", label: "Time", valueSuffix: "min", valueSize: 24)
        let elevation = RDStatTile(value: "\(Int(effectiveWorkout.effectiveElevationGainMeters.rounded()))", label: "Elevation", valueSuffix: "m", valueSize: 24)
        let calories = RDStatTile(value: "\(Int(workout.effectiveEnergyKcal.rounded()))", label: "Calories", valueSuffix: "kcal", valueSize: 24)
        let pace = OutdoorActivityMetrics.paceSecondsPerKm(distanceMeters: workout.distanceMeters, durationSeconds: workout.effectiveDurationMinutes * 60)
        let paceTile = RDStatTile(value: pace.map { OutdoorActivityMetrics.formatPace(secondsPerKm: $0) } ?? "—", label: "Avg pace", valueSize: 24)
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: RDSpacing.lg), count: 3), alignment: .leading, spacing: RDSpacing.lg) {
            distance
            time
            if isCycling {
                let speed = OutdoorActivityMetrics.speedKmh(distanceMeters: workout.distanceMeters, durationSeconds: workout.effectiveDurationMinutes * 60)
                RDStatTile(value: speed.map { String(format: "%.1f", $0) } ?? "—", label: "Avg speed", valueSuffix: "km/h", valueSize: 24)
                heartRateTile
                elevation
                calories
            } else if isWalking {
                paceTile
                RDStatTile(value: estimatedSteps.map { "\($0)" } ?? "—", label: "Steps", valueSize: 24)
                calories
                elevation
            } else {
                paceTile
                heartRateTile
                elevation
                calories
            }
        }
    }

    // MARK: - Charts

    private struct SplitPoint: Identifiable { let id: Int; let label: String; let value: Double }

    private var splitChartPoints: [SplitPoint] {
        splits.enumerated().map { index, split in
            let value = isCycling
                ? (OutdoorActivityMetrics.speedKmh(distanceMeters: split.distanceMeters, durationSeconds: split.durationSeconds) ?? 0)
                : (OutdoorActivityMetrics.paceSecondsPerKm(distanceMeters: split.distanceMeters, durationSeconds: split.durationSeconds) ?? 0)
            return SplitPoint(id: index, label: isCycling ? "\((index + 1) * 5) km" : "\(index + 1) km", value: value)
        }
    }

    private var chartsCard: some View {
        let points = splitChartPoints
        return RDCard {
            RDSectionHeader(title: isCycling ? "Speed per split" : "Pace per km")
            Chart(points) { point in
                BarMark(x: .value("Split", point.label), y: .value("Value", point.value))
                    .foregroundStyle(selectedSplit == nil || selectedSplit == point.id ? Self.routeColor : Self.routeColor.opacity(0.3))
            }
            .chartXSelection(value: splitSelectionBinding)
            .frame(height: 100)
            Text(selectedSplit == nil ? "Tap a bar or a split to see it on the timeline." : "Tap the same split again to clear.")
                .font(RDFont.caption()).foregroundStyle(RDColor.muted)
        }
    }

    /// The split bar chart selects by label; this maps it to and from the split index.
    private var splitSelectionBinding: Binding<String?> {
        Binding(
            get: { selectedSplit.flatMap { index in splitChartPoints.first { $0.id == index }?.label } },
            set: { label in
                guard let label, let point = splitChartPoints.first(where: { $0.label == label }) else { return }
                selectedSplit = point.id
            }
        )
    }

    // MARK: - Splits list

    private var splitsCard: some View {
        RDCard {
            RDSectionHeader(title: isCycling ? "Splits (5 km)" : "Splits (1 km)")
            RDListCard {
                ForEach(Array(visibleSplits.enumerated()), id: \.offset) { index, split in
                    if index > 0 { RDRowDivider() }
                    Button {
                        selectedSplit = selectedSplit == index ? nil : index
                    } label: {
                        splitRow(index: index, split: split)
                    }
                    .buttonStyle(.plain)
                }
            }
            if splits.count > 5, !showAllSplits {
                Button("Show all") { showAllSplits = true }
                    .font(RDFont.bodyBold()).foregroundStyle(RDColor.primaryText)
                    .padding(.top, RDSpacing.xs)
            }
        }
    }

    private func splitRow(index: Int, split: WorkoutTelemetry.Split) -> some View {
        let isFastest = fastestSplitSeconds.map { split.durationSeconds <= $0 } ?? false
        let valueLabel = isCycling
            ? OutdoorActivityMetrics.formatSpeedKmh(OutdoorActivityMetrics.speedKmh(distanceMeters: split.distanceMeters, durationSeconds: split.durationSeconds) ?? 0)
            : OutdoorActivityMetrics.formatPace(secondsPerKm: OutdoorActivityMetrics.paceSecondsPerKm(distanceMeters: split.distanceMeters, durationSeconds: split.durationSeconds) ?? 0)
        let labelText = isCycling ? "\((index + 1) * 5) km" : "\(index + 1) km"
        let heartRate = splitRanges.indices.contains(index) ? WorkoutSeriesMath.average(linkedSeries.heartRate, in: splitRanges[index]) : nil
        return HStack {
            Text(labelText).font(RDFont.body()).foregroundStyle(RDColor.ink).frame(width: 56, alignment: .leading)
            Text(valueLabel).font(RDFont.bodyBold()).foregroundStyle(isFastest ? RDColor.success : RDColor.ink)
            if isFastest {
                Image(systemName: "bolt.fill").font(RDFont.sized(11)).foregroundStyle(RDColor.success)
            }
            Spacer()
            if let heartRate {
                Text("\(Int(heartRate.rounded())) bpm").font(RDFont.caption()).foregroundStyle(RDColor.health)
            }
        }
        .padding(.horizontal, RDSpacing.lg)
        .padding(.vertical, RDSpacing.sm)
        .background(selectedSplit == index ? RDColor.primaryTint : Color.clear)
        .contentShape(Rectangle())
    }

    // MARK: - HR zones

    private var zonesCard: some View {
        let total = max(heartRateZoneMinutes.values.reduce(0, +), 0.001)
        return RDCard {
            if !heartRateZoneMinutes.isEmpty {
                RDSectionHeader(title: "Heart rate zones")
                zoneBar(minutesByZone: heartRateZoneMinutes, total: total, color: RDColor.health)
            }
            if !powerZoneMinutes.isEmpty {
                RDSectionHeader(title: "Power zones").padding(.top, heartRateZoneMinutes.isEmpty ? 0 : RDSpacing.sm)
                zoneBar(minutesByZone: powerZoneMinutes, total: max(powerZoneMinutes.values.reduce(0, +), 0.001), color: RDColor.primary)
            }
        }
    }

    @ViewBuilder
    private func zoneBar(minutesByZone: [Int: Double], total: Double, color: Color) -> some View {
        GeometryReader { geometry in
            HStack(spacing: 1) {
                ForEach(1...5, id: \.self) { zone in
                    let minutes = minutesByZone[zone] ?? 0
                    if minutes > 0 {
                        Rectangle().fill(color.opacity(0.3 + 0.17 * Double(zone)))
                            .frame(width: geometry.size.width * (minutes / total))
                    }
                }
            }
        }
        .frame(height: 20)
        .clipShape(RoundedRectangle(cornerRadius: RDRadius.chip, style: .continuous))
        HStack(spacing: RDSpacing.md) {
            ForEach(1...5, id: \.self) { zone in
                let minutes = minutesByZone[zone] ?? 0
                VStack(spacing: 2) {
                    Text("Z\(zone)").font(RDFont.captionBold()).foregroundStyle(RDColor.muted)
                    Text("\(Int(minutes.rounded())) min").font(RDFont.caption()).foregroundStyle(RDColor.ink)
                }
            }
        }
    }
}
