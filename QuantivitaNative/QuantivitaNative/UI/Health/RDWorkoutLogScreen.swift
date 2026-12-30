import SwiftUI

/// Health > Log (dec11 handoff part 2, item 4): one chronological overview of every
/// activity — Quantivita/Progressa and every other Apple Health source — grouped by week
/// with totals, filterable by type. No more merge-suggestion banner here (item 2); merging
/// now only happens in the standalone Merge Center, reached via the toolbar icon.
struct RDWorkoutLogScreen: View {
    @EnvironmentObject private var model: AppModel
    @State private var filter: LogFilter = .all
    @State private var showMergeCenter = false

    private var overview: [Workout] { LogOverview.dedupeLikelyDuplicates(model.logWorkouts) }
    private var filtered: [Workout] { overview.filter { filter.matches($0) } }
    private var weeks: [LogOverview.WeekGroup] { LogOverview.groupByWeek(filtered) }

    var body: some View {
        ScrollView {
            VStack(spacing: RDSpacing.md) {
                filterChips
                lastSyncLabel
                if weeks.isEmpty {
                    if model.isLoading {
                        // First load after signing in: nothing cached yet, Health is still being read.
                        HStack(spacing: RDSpacing.sm) {
                            ProgressView()
                            Text("Loading activities…").font(RDFont.caption()).foregroundStyle(RDColor.muted)
                        }
                        .frame(maxWidth: .infinity).padding(.vertical, RDSpacing.lg)
                    } else {
                        RDUnavailableNotice(text: "No activities yet.")
                    }
                }
                ForEach(weeks) { week in
                    weekSection(week)
                }
            }
            .padding(.horizontal, RDSpacing.lg)
            .padding(.vertical, RDSpacing.md)
            .padding(.bottom, 130)
            .rdReportScrollOffset()
        }
        .coordinateSpace(name: "rdScroll")
        .background(RDColor.background)
        .refreshable { await model.refreshHealth(showErrors: false) }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { showMergeCenter = true } label: {
                    Image(systemName: "arrow.triangle.merge")
                }
            }
        }
        .sheet(isPresented: $showMergeCenter) { RDMergeCenterScreen() }
    }

    private var lastSyncLabel: some View {
        HStack {
            Text(model.lastHealthSyncAt.map { "Last sync \(lastSyncText($0))" } ?? "Not synced yet")
            if !model.pendingHealthUploadIds.isEmpty {
                Text("· \(model.pendingHealthUploadIds.count) waiting to upload")
            }
            Spacer()
        }
        .font(RDFont.caption())
        .foregroundStyle(RDColor.muted)
    }

    private func lastSyncText(_ date: Date) -> String {
        let time = date.formatted(date: .omitted, time: .shortened)
        return Calendar.current.isDateInToday(date) ? "today \(time)" : "\(date.formatted(.dateTime.day().month(.abbreviated))) \(time)"
    }

    private var filterChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: RDSpacing.sm) {
                ForEach(LogFilter.allCases) { option in
                    Button { filter = option } label: {
                        Text(option.title)
                            .font(RDFont.captionBold())
                            .foregroundStyle(filter == option ? RDColor.onPrimary : RDColor.ink)
                            .padding(.horizontal, 14).padding(.vertical, 8)
                            .background(filter == option ? RDColor.primary : RDColor.surface, in: Capsule())
                    }
                }
            }
        }
    }

    private func weekSection(_ week: LogOverview.WeekGroup) -> some View {
        VStack(alignment: .leading, spacing: RDSpacing.sm) {
            HStack {
                RDSectionHeader(title: weekLabel(week.weekStart))
                Spacer()
                Text(weekTotalsLabel(week)).font(RDFont.caption()).foregroundStyle(RDColor.muted)
            }
            ForEach(week.workouts) { workout in
                NavigationLink(value: RDHealthRoute.workoutDetail(workout)) { workoutCard(workout) }
                    .buttonStyle(.plain)
            }
        }
    }

    private func weekLabel(_ weekStart: Date) -> String {
        Calendar.current.isDate(weekStart, equalTo: Date(), toGranularity: .weekOfYear)
            ? "This week" : weekStart.formatted(.dateTime.day().month(.abbreviated))
    }

    private func weekTotalsLabel(_ week: LogOverview.WeekGroup) -> String {
        var parts = ["\(week.workouts.count) activities", "\(Int(week.totalDurationMinutes)) min"]
        if week.totalDistanceMeters > 0 {
            parts.insert((week.totalDistanceMeters / 1000).formatted(.number.precision(.fractionLength(1))) + " km", at: 1)
        }
        return parts.joined(separator: " · ")
    }

    private func workoutCard(_ workout: Workout) -> some View {
        RDCard {
            VStack(alignment: .leading, spacing: RDSpacing.sm) {
                if workout.isOutdoorActivityType, workout.hasRoute {
                    RDRouteThumbnail(workout: workout)
                }
                HStack {
                    Text(dateLabel(workout)).font(RDFont.caption()).foregroundStyle(RDColor.muted)
                    Spacer()
                    if workout.isMobilitySession {
                        tag("MOBILITY", color: RDColor.success, tint: RDColor.successTint)
                    }
                    if workout.progressaDetails != nil {
                        tag("PROGRESSA", color: RDColor.progressa, tint: RDColor.progressaTint)
                    }
                }
                Text(workout.progressaWorkoutTitle ?? workout.title).font(RDFont.cardTitle()).foregroundStyle(RDColor.ink)
                RDStatRow(tiles: statTiles(workout))
            }
            RDRowDivider()
            statusFooter(workout)
        }
    }

    private func tag(_ text: String, color: Color, tint: Color) -> some View {
        Text(text)
            .font(RDFont.micro()).tracking(0.3)
            .foregroundStyle(color)
            .padding(.horizontal, 8).padding(.vertical, 4)
            .background(tint)
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
    }

    private func statTiles(_ workout: Workout) -> [RDStatTile] {
        if let details = workout.progressaDetails {
            return [
                RDStatTile(value: "\(workout.shownDurationMinutes()) min", label: "Time"),
                RDStatTile(value: "\(details.exerciseCount) · \(details.totalSets)", label: "Exercises · sets"),
                RDStatTile(value: "\(Int(details.totalVolumeKg))", label: "Volume", valueSuffix: "kg"),
            ]
        }
        if workout.distanceMeters > 0 {
            let km = workout.distanceMeters / 1000
            return [
                RDStatTile(value: km.formatted(.number.precision(.fractionLength(1))), label: "Distance", valueSuffix: "km"),
                RDStatTile(value: "\(Int(workout.durationMinutes)) min", label: "Time"),
                RDStatTile(value: "\(Int(workout.energyKcal))", label: "kcal"),
            ]
        }
        return [
            RDStatTile(value: "\(Int(workout.durationMinutes)) min", label: "Time"),
            RDStatTile(value: "\(Int(workout.energyKcal))", label: "kcal"),
        ]
    }

    private func dateLabel(_ workout: Workout) -> String {
        let day = Calendar.current.isDateInToday(workout.startTime) ? "Today" : workout.startTime.formatted(.dateTime.day().month(.abbreviated))
        let time = workout.startTime.formatted(date: .omitted, time: .shortened)
        return "\(day) \(time) · \(sourceLabel(workout))"
    }

    /// Shows every source that wrote this activity when LogOverview collapsed more than one
    /// matching HealthKit entry into this card (item 4: "beide bronnen als label").
    private func sourceLabel(_ workout: Workout) -> String {
        guard let duplicates = workout.duplicateSources, duplicates.count > 1 else {
            return workout.sourceLabel
        }
        let names = duplicates.compactMap(\.sourceName)
        return Array(Set(names)).sorted().joined(separator: " + ")
    }

    private func statusFooter(_ workout: Workout) -> some View {
        let ids = [workout.id] + (workout.duplicateSources ?? []).map(\.id)
        let state = ids.lazy.compactMap { model.healthSyncStates[$0] }.first
        let pending = ids.contains { model.pendingHealthUploadIds.contains($0) }
        let chip = WorkoutSyncLabel.text(state: state, pendingUpload: pending).map {
            RDInlineStatusChip(text: $0, tone: WorkoutSyncLabel.isComplete(state: state, pendingUpload: pending) ? .success : .neutral, showMarker: false)
        } ?? (workout.isProgressa
            ? RDInlineStatusChip(text: "Logged in Progressa", tone: .neutral, showMarker: false)
            : RDInlineStatusChip(text: "Saved to Apple Health", tone: .success))
        return RDWorkoutStatusFooter(chips: [chip])
    }
}
