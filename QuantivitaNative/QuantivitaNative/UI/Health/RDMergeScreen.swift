import SwiftUI

/// Merge Center (dec11 handoff part 2, item 3) — the only place Strava still appears outside
/// You > Connections, and the only place activities get merged. Reached empty via the merge
/// icon in Health > Log or You > Connections ("+ Add activity" to build up a merge from
/// scratch), or pre-filled with one workout from a workout detail's "Merge with previous or
/// next activity" (`first` set, `second` optionally set) — same screen either way, just a
/// different starting point, matching the spec's "vanuit een workout-detail staat alleen die
/// workout erin".
///
/// Sticks consecutive recordings together (watch died, accidental stop) via the existing
/// `concatenate` merge API — "Count as pause" vs "Remove gap" is a display choice between
/// the same preview's `elapsedDurationMinutes` (includes the gap) and `durationMinutes`
/// (excludes it), not two different server strategies.
///
/// Sending a merge result to Strava is explicitly out of scope for this pass (asked and
/// deferred) — only the local merge is built here.
struct RDMergeCenterScreen: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    var first: Workout?
    var second: Workout?

    @State private var selectedIds: [String]
    @State private var preview: WorkoutMergePreview?
    @State private var showingAddActivity = false
    @State private var countAsPause = true
    @State private var busy = false
    @State private var error: String?

    init(first: Workout? = nil, second: Workout? = nil) {
        self.first = first
        self.second = second
        _selectedIds = State(initialValue: (first.map { [$0.id] } ?? []) + (second.map { [$0.id] } ?? []))
    }

    private var selectedWorkouts: [Workout] {
        selectedIds.compactMap { id in model.displayWorkouts.first { $0.id == id } ?? (id == first?.id ? first : (id == second?.id ? second : nil)) }
            .sorted { $0.startTime < $1.startTime }
    }

    /// Last 14 days, not already selected or already part of another merge — "+ Add
    /// activity (laatste 14 dagen ... zoeken en filteren op type)".
    private var candidatePool: [Workout] {
        let cutoff = Calendar.current.date(byAdding: .day, value: -14, to: Date()) ?? .distantPast
        return model.displayWorkouts.filter {
            !selectedIds.contains($0.id) && $0.merge == nil && $0.progressaDetails == nil && $0.startTime >= cutoff
        }
    }

    /// "Merge N activities" pas actief vanaf 2 geldige activiteiten (zelfde type, geen
    /// overlap)" — same type and no two selected workouts overlap in time.
    private var selectionIsValid: Bool { MergeValidation.isValidSelection(selectedWorkouts) }

    private var hasLongGap: Bool { MergeValidation.hasLongGap(selectedWorkouts) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: RDSpacing.md) {
                    Text("Stick consecutive recordings together, for example when your watch died or you stopped by accident. Add every activity yourself — nothing is suggested automatically.")
                        .font(RDFont.body()).foregroundStyle(RDColor.mutedAlt)
                        .frame(maxWidth: .infinity, alignment: .leading)

                    stravaStatusCard
                    partsCard

                    if selectedWorkouts.count >= 2 {
                        if Set(selectedWorkouts.map(\.typeCode)).count > 1 {
                            RDUnavailableNotice(text: "These activities are different types and can't be merged.")
                        } else if !selectionIsValid {
                            RDUnavailableNotice(text: "These activities overlap in time and can't be merged.")
                        } else {
                            gapCard
                            if hasLongGap {
                                Text("There's more than a 2-hour gap between two of these — double check they belong together.")
                                    .font(RDFont.caption()).foregroundStyle(RDColor.warningText)
                            }
                        }
                    }

                    if let preview, selectionIsValid { resultCard(preview) }
                    if let error { Text(error).font(RDFont.caption()).foregroundStyle(RDColor.destructive) }
                }
                .padding(.horizontal, RDSpacing.lg)
                .padding(.vertical, RDSpacing.md)
                .padding(.bottom, 120)
            }
            .background(RDColor.background)
            .navigationTitle("Merge Center")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .safeAreaInset(edge: .bottom) {
                RDBottomActionBar {
                    RDButton(title: "Merge \(selectedWorkouts.count) activities", systemImage: "arrow.triangle.merge", style: .primary, size: .large, isLoading: busy) {
                        Task { await confirmMerge() }
                    }
                    .disabled(!selectionIsValid || busy)
                    Text("The original recordings stay in Apple Health. You can split them again later.")
                        .font(RDFont.caption()).foregroundStyle(RDColor.muted).multilineTextAlignment(.center)
                }
            }
            .sheet(isPresented: $showingAddActivity) { addActivitySheet }
            .task(id: selectedIds) { await loadPreview() }
        }
    }

    private var stravaStatusCard: some View {
        RDCard {
            HStack {
                Image(systemName: "figure.run").foregroundStyle(RDColor.strava)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Strava").font(RDFont.bodyBold()).foregroundStyle(RDColor.ink)
                    Text(model.stravaConnected ? "Connected · its activities can be added below" : "Not connected")
                        .font(RDFont.caption()).foregroundStyle(RDColor.muted)
                }
                Spacer()
            }
        }
    }

    private var partsCard: some View {
        RDCard {
            if selectedWorkouts.isEmpty {
                Text("No activities yet. Add the ones you want to merge.")
                    .font(RDFont.body()).foregroundStyle(RDColor.muted)
            }
            ForEach(Array(selectedWorkouts.enumerated()), id: \.element.id) { index, workout in
                HStack(spacing: RDSpacing.md) {
                    Text("\(index + 1)")
                        .font(RDFont.captionBold()).foregroundStyle(RDColor.onPrimary)
                        .frame(width: 28, height: 28)
                        .background(index == 0 ? RDColor.primary : RDColor.primary.opacity(0.6), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(workout.title).font(RDFont.bodyBold()).foregroundStyle(RDColor.ink)
                        Text("\(workout.startTime.formatted(date: .omitted, time: .shortened)) – \(workoutEnd(workout).formatted(date: .omitted, time: .shortened)) · \(workout.sourceName ?? workout.source)")
                            .font(RDFont.caption()).foregroundStyle(RDColor.muted)
                    }
                    Spacer(minLength: 8)
                    VStack(alignment: .trailing, spacing: 2) {
                        if workout.distanceAvailable != false, workout.distanceMeters > 0 {
                            Text("\((workout.distanceMeters / 1000).formatted(.number.precision(.fractionLength(1)))) km").font(RDFont.bodyBold()).foregroundStyle(RDColor.ink)
                        }
                        Text("\(Int(workout.effectiveDurationMinutes)) min").font(RDFont.caption()).foregroundStyle(RDColor.muted)
                    }
                    Button { selectedIds.removeAll { $0 == workout.id } } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(RDColor.muted)
                    }
                }
                .swipeActions {
                    Button(role: .destructive) { selectedIds.removeAll { $0 == workout.id } } label: { Label("Remove", systemImage: "trash") }
                }
                if index < selectedWorkouts.count - 1 {
                    HStack {
                        Text("Gap").font(RDFont.caption()).foregroundStyle(RDColor.muted)
                        Spacer()
                        Text(gapLabel(between: workout, and: selectedWorkouts[index + 1]))
                            .font(RDFont.captionBold()).foregroundStyle(RDColor.primaryTintText)
                    }
                    .padding(.leading, 40)
                }
            }
            Button { showingAddActivity = true } label: {
                Label("Add activity", systemImage: "plus").font(RDFont.bodyBold())
            }
        }
    }

    private var gapCard: some View {
        RDCard {
            Text("What to do with the gap").font(RDFont.headline()).foregroundStyle(RDColor.ink)
            RDSegmentedControl(
                options: [(value: true, title: "Count as pause"), (value: false, title: "Remove gap")],
                selection: $countAsPause
            )
            Text(countAsPause
                 ? "Elapsed time \(elapsedLabel) min, moving time \(movingLabel) min. Strava shows it as one activity with a pause."
                 : "The next part starts right where the previous ended. Total time \(movingLabel) min.")
                .font(RDFont.caption()).foregroundStyle(RDColor.muted)
        }
    }

    private func resultCard(_ preview: WorkoutMergePreview) -> some View {
        RDCard(background: RDColor.primaryTint) {
            Text("MERGED RESULT").font(RDFont.captionBold()).tracking(0.6).foregroundStyle(RDColor.primaryTintText)
            Text(preview.workout.title).font(RDFont.cardTitle()).foregroundStyle(RDColor.ink)
            RDStatGrid(tiles: resultTiles(preview), columns: 3)
            ForEach(preview.warnings, id: \.self) { warning in
                Text(warning).font(RDFont.caption()).foregroundStyle(RDColor.warningText)
            }
            Text("Heart rate, route and splits are joined in order.").font(RDFont.caption()).foregroundStyle(RDColor.mutedAlt)
        }
    }

    private func resultTiles(_ preview: WorkoutMergePreview) -> [RDStatTile] {
        var tiles: [RDStatTile] = []
        if preview.workout.distanceAvailable != false, preview.workout.distanceMeters > 0 {
            tiles.append(RDStatTile(value: (preview.workout.distanceMeters / 1000).formatted(.number.precision(.fractionLength(1))), label: "Distance", valueSuffix: "km"))
        }
        tiles.append(RDStatTile(value: "\(countAsPause ? elapsedLabel : movingLabel) min", label: countAsPause ? "Moving · \(elapsedLabel) elapsed" : "Total time"))
        if let pace = paceLabel(preview.workout) { tiles.append(RDStatTile(value: pace, label: "Avg /km")) }
        return tiles
    }

    private var addActivitySheet: some View {
        RDAddMergeActivitySheet(candidates: candidatePool) { workout in
            selectedIds.append(workout.id)
            showingAddActivity = false
        }
    }

    private func workoutEnd(_ workout: Workout) -> Date { MergeValidation.end(workout) }
    private func gapLabel(between a: Workout, and b: Workout) -> String {
        let minutes = max(0, Int(b.startTime.timeIntervalSince(workoutEnd(a)) / 60))
        return "\(minutes) min"
    }
    private var elapsedLabel: String {
        guard let preview else { return "0" }
        return "\(Int(preview.workout.elapsedDurationMinutes ?? preview.workout.durationMinutes))"
    }
    private var movingLabel: String { preview.map { "\(Int($0.workout.durationMinutes))" } ?? "0" }

    private func paceLabel(_ workout: Workout) -> String? {
        guard workout.distanceAvailable != false, workout.distanceMeters > 0, workout.durationMinutes > 0 else { return nil }
        let secondsPerKm = (workout.durationMinutes * 60) / (workout.distanceMeters / 1000)
        guard secondsPerKm.isFinite, secondsPerKm > 0 else { return nil }
        let minutes = Int(secondsPerKm) / 60
        let seconds = Int(secondsPerKm) % 60
        return String(format: "%d:%02d", minutes, seconds)
    }

    private func loadPreview() async {
        guard selectionIsValid else { preview = nil; return }
        do { preview = try await model.previewWorkoutMerge(ids: selectedIds, strategy: "concatenate") }
        catch { self.error = error.localizedDescription }
    }

    private func confirmMerge() async {
        busy = true; defer { busy = false }
        error = nil
        do {
            try await model.confirmWorkoutMerge(ids: selectedIds, strategy: "concatenate")
            dismiss()
        } catch { self.error = error.localizedDescription }
    }
}

/// "+ Add activity": last 14 days, grouped per day, search + type filter — the richer
/// browsing the plain triggered-merge flow never needed, but the empty-start Merge Center
/// does.
private struct RDAddMergeActivitySheet: View {
    @Environment(\.dismiss) private var dismiss
    let candidates: [Workout]
    let onPick: (Workout) -> Void

    @State private var query = ""
    @State private var filter: LogFilter = .all

    private var filtered: [Workout] {
        candidates.filter { filter.matches($0) }.filter {
            query.isEmpty || $0.title.localizedCaseInsensitiveContains(query) || ($0.progressaWorkoutTitle ?? "").localizedCaseInsensitiveContains(query)
        }
    }
    private var days: [(day: Date, workouts: [Workout])] {
        let grouped = Dictionary(grouping: filtered) { Calendar.current.startOfDay(for: $0.startTime) }
        return grouped.map { ($0.key, $0.value.sorted { $0.startTime > $1.startTime }) }.sorted { $0.0 > $1.0 }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: RDSpacing.sm) {
                            ForEach(LogFilter.allCases) { option in
                                Button { filter = option } label: {
                                    Text(option.title).font(RDFont.captionBold())
                                        .foregroundStyle(filter == option ? RDColor.onPrimary : RDColor.ink)
                                        .padding(.horizontal, 12).padding(.vertical, 6)
                                        .background(filter == option ? RDColor.primary : RDColor.surface, in: Capsule())
                                }
                            }
                        }
                    }
                }
                .listRowSeparator(.hidden)
                ForEach(days, id: \.day) { day in
                    Section(dayLabel(day.day)) {
                        ForEach(day.workouts) { workout in
                            Button { onPick(workout) } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(workout.title).font(RDFont.bodyBold()).foregroundStyle(RDColor.ink)
                                    Text("\(workout.startTime.formatted(date: .omitted, time: .shortened)) · \(workout.sourceName ?? workout.source)")
                                        .font(RDFont.caption()).foregroundStyle(RDColor.muted)
                                }
                            }
                        }
                    }
                }
                if filtered.isEmpty {
                    Text("Nothing in the last 14 days matches.").font(RDFont.caption()).foregroundStyle(RDColor.muted)
                }
            }
            .searchable(text: $query, prompt: "Search activities")
            .navigationTitle("Add activity")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
    }

    private func dayLabel(_ day: Date) -> String {
        Calendar.current.isDateInToday(day) ? "Today" : day.formatted(.dateTime.weekday(.wide).day().month(.abbreviated))
    }
}
