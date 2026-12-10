import SwiftUI

/// Merge activities (Fase 4 rework): sticks consecutive recordings together (watch died,
/// accidental stop). Calls the existing `concatenate` merge API — "Count as pause" vs "Remove
/// gap" is a display choice between the same preview's `elapsedDurationMinutes` (includes the
/// gap) and `durationMinutes` (excludes it), not two different server strategies.
///
/// Starts with whatever `initial` is handed it, never a wider guess of its own: opened plainly
/// from the Workout log or Sync center it starts empty, opened from a workout's own "Merge with
/// previous or next" it holds only that workout, and opened from the split-run banner/row it
/// holds that detected pair — every one of those is removable here, since nothing is final until
/// "Merge N activities" is tapped.
struct RDMergeScreen: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss

    @State private var initialWorkouts: [Workout]
    @State private var selectedIds: [String]
    @State private var preview: WorkoutMergePreview?
    @State private var showingAddActivity = false
    @State private var countAsPause = true
    @State private var uploadMerged = true
    @State private var busy = false
    @State private var error: String?

    init(initial: [Workout] = []) {
        _initialWorkouts = State(initialValue: initial)
        _selectedIds = State(initialValue: initial.map(\.id))
    }

    private var selectedWorkouts: [Workout] {
        selectedIds.compactMap { id in model.displayWorkouts.first { $0.id == id } ?? initialWorkouts.first { $0.id == id } }
            .sorted { $0.startTime < $1.startTime }
    }
    private var isValidSelection: Bool { MergeValidation.isValidSelection(selectedWorkouts) }

    var body: some View {
        NavigationStack {
            Group {
                if selectedWorkouts.isEmpty {
                    emptyState
                } else {
                    ScrollView {
                        VStack(spacing: RDSpacing.md) {
                            Text("Stick consecutive recordings together, for example when your watch died or you stopped by accident.")
                                .font(RDFont.body()).foregroundStyle(RDColor.mutedAlt)
                                .frame(maxWidth: .infinity, alignment: .leading)

                            partsCard

                            if let preview {
                                resultCard(preview)
                            }

                            RDCard {
                                Toggle(isOn: $uploadMerged) {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text("Upload merged run to Strava").font(RDFont.bodyBold()).foregroundStyle(RDColor.ink)
                                        Text("The parts were never uploaded").font(RDFont.caption()).foregroundStyle(RDColor.muted)
                                    }
                                }
                                .tint(RDColor.primary)
                                .frame(minHeight: 44)
                            }

                            if let error { Text(error).font(RDFont.caption()).foregroundStyle(RDColor.destructive) }
                        }
                        .padding(.horizontal, RDSpacing.lg)
                        .padding(.vertical, RDSpacing.md)
                        .padding(.bottom, 120)
                    }
                }
            }
            .background(RDColor.background)
            .navigationTitle("Merge activities")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .safeAreaInset(edge: .bottom) {
                RDBottomActionBar {
                    RDButton(title: "Merge \(selectedWorkouts.count) activities", systemImage: "arrow.triangle.merge", style: .primary, size: .large, isLoading: busy) {
                        Task { await confirmMerge() }
                    }
                    .disabled(!isValidSelection || busy)
                    Text(isValidSelection
                         ? "The original recordings stay in Apple Health. You can split them again later."
                         : "Add at least 2 activities")
                        .font(RDFont.caption()).foregroundStyle(RDColor.muted).multilineTextAlignment(.center)
                }
            }
            .sheet(isPresented: $showingAddActivity) {
                RDAddActivityToMergeSheet(selected: selectedWorkouts) { workouts in
                    selectedIds.append(contentsOf: workouts.map(\.id))
                }
            }
            .task(id: selectedIds) { await loadPreview() }
        }
    }

    private var emptyState: some View {
        VStack(spacing: RDSpacing.md) {
            Spacer()
            Image(systemName: "arrow.triangle.merge").font(.system(size: 34)).foregroundStyle(RDColor.muted)
            Text("Add the activities you want to join together").font(RDFont.body()).foregroundStyle(RDColor.mutedAlt)
                .multilineTextAlignment(.center).frame(maxWidth: 260)
            RDButton(title: "+ Add activity", style: .primary, size: .medium, fillWidth: false) { showingAddActivity = true }
            Spacer()
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, RDSpacing.lg)
    }

    private var partsCard: some View {
        RDCard {
            ForEach(Array(selectedWorkouts.enumerated()), id: \.element.id) { index, workout in
                RDSwipeToDeleteRow(onDelete: { remove(workout) }) {
                    HStack(spacing: RDSpacing.md) {
                        Text("\(index + 1)")
                            .font(RDFont.captionBold()).foregroundStyle(.white)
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
                        Button { remove(workout) } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 20))
                                .foregroundStyle(RDColor.muted)
                                .frame(width: 44, height: 44)
                        }
                        .accessibilityLabel("Remove \(workout.title)")
                    }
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
                Label("Add another activity", systemImage: "plus").font(RDFont.bodyBold())
            }
        }
    }

    private func remove(_ workout: Workout) {
        selectedIds.removeAll { $0 == workout.id }
    }

    private func resultCard(_ preview: WorkoutMergePreview) -> some View {
        RDCard(background: RDColor.primaryTint) {
            Text("MERGED RESULT").font(RDFont.captionBold()).tracking(0.6).foregroundStyle(RDColor.primaryTintText)
            Text(preview.workout.title).font(RDFont.cardTitle()).foregroundStyle(RDColor.ink)
            if selectedWorkouts.count == 2 {
                RDSegmentedControl(
                    options: [(value: true, title: "Count as pause"), (value: false, title: "Remove gap")],
                    selection: $countAsPause
                )
            }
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

    private func workoutEnd(_ workout: Workout) -> Date {
        workout.startTime.addingTimeInterval((workout.elapsedDurationMinutes ?? workout.durationMinutes) * 60)
    }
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
        guard selectedIds.count >= 2, isValidSelection else { preview = nil; return }
        do { preview = try await model.previewWorkoutMerge(ids: selectedIds, strategy: "concatenate") }
        catch { self.error = error.localizedDescription }
    }

    private func confirmMerge() async {
        busy = true; defer { busy = false }
        error = nil
        do {
            try await model.confirmWorkoutMerge(ids: selectedIds, strategy: "concatenate")
            if uploadMerged, let merged = model.displayWorkouts.first(where: { Set($0.merge?.sourceWorkoutIds ?? []) == Set(selectedIds) }) {
                await model.uploadStravaWorkouts(ids: [merged.id])
            }
            dismiss()
        } catch { self.error = error.localizedDescription }
    }
}

/// A row with both a visible 44×44pt delete button and a swipe-to-delete gesture — the two
/// removal affordances the redesign asks for on every activity already in the merge.
private struct RDSwipeToDeleteRow<Content: View>: View {
    var onDelete: () -> Void
    @ViewBuilder var content: () -> Content

    @State private var offset: CGFloat = 0
    private let revealWidth: CGFloat = 76

    var body: some View {
        ZStack {
            HStack {
                Spacer()
                VStack(spacing: 4) {
                    Image(systemName: "trash.fill").font(.system(size: 16, weight: .semibold))
                    Text("Delete").font(RDFont.caption())
                }
                .foregroundStyle(.white)
                .frame(width: revealWidth)
            }
            content()
                .background(RDColor.surface)
                .offset(x: offset)
                .gesture(
                    DragGesture()
                        .onChanged { value in
                            guard value.translation.width < 0 else { offset = 0; return }
                            offset = max(-revealWidth, value.translation.width)
                        }
                        .onEnded { value in
                            if value.translation.width < -revealWidth / 2 {
                                onDelete()
                            } else {
                                withAnimation(.easeOut(duration: 0.15)) { offset = 0 }
                            }
                        }
                )
        }
        .background(RDColor.destructive)
    }
}

/// "+ Add activity" (scherm 4's new sheet): the last 14 days of real activities, grouped by
/// day, searchable, filterable by type — defaulting to whatever type is already in the merge —
/// with ineligible rows greyed out and explained rather than hidden, so it's clear why.
private struct RDAddActivityToMergeSheet: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let selected: [Workout]
    let onAdd: ([Workout]) -> Void

    @State private var query = ""
    @State private var typeFilter: String?
    @State private var pendingIds: Set<String> = []

    private var windowStart: Date { Calendar.current.date(byAdding: .day, value: -14, to: .now) ?? .distantPast }
    private var selectedIdSet: Set<String> { Set(selected.map(\.id)) }

    private var availableTypes: [String] {
        var ordered: [String] = []
        for workout in model.displayWorkouts where workout.startTime >= windowStart {
            if !ordered.contains(workout.kindLabel) { ordered.append(workout.kindLabel) }
        }
        return ordered
    }

    private var filtered: [Workout] {
        model.displayWorkouts
            .filter { $0.startTime >= windowStart && $0.merge == nil && $0.progressaDetails == nil }
            .filter { typeFilter == nil || $0.kindLabel == typeFilter }
            .filter { query.isEmpty || $0.title.localizedCaseInsensitiveContains(query) }
            .sorted { $0.startTime > $1.startTime }
    }

    private var groupedByDay: [(day: Date, workouts: [Workout])] {
        let groups = Dictionary(grouping: filtered) { Calendar.current.startOfDay(for: $0.startTime) }
        return groups.keys.sorted(by: >).map { ($0, groups[$0]!.sorted { $0.startTime > $1.startTime }) }
    }

    var body: some View {
        NavigationStack {
            List {
                if !availableTypes.isEmpty {
                    Section {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: RDSpacing.sm) {
                                RDFilterChip(title: "All", selected: typeFilter == nil) { typeFilter = nil }
                                ForEach(availableTypes, id: \.self) { type in
                                    RDFilterChip(title: type, selected: typeFilter == type) { typeFilter = type }
                                }
                            }
                        }
                        .listRowInsets(EdgeInsets())
                        .listRowSeparator(.hidden)
                        .padding(.horizontal, RDSpacing.lg)
                        .padding(.vertical, RDSpacing.xs)
                    }
                }
                ForEach(groupedByDay, id: \.day) { group in
                    Section(dayLabel(group.day)) {
                        ForEach(group.workouts) { workout in row(workout) }
                    }
                }
                if filtered.isEmpty {
                    Text("No activities in the last 14 days.").font(RDFont.caption()).foregroundStyle(RDColor.muted)
                        .listRowSeparator(.hidden)
                }
                Button {
                    Task { await model.loadMoreWorkouts() }
                } label: {
                    if model.isLoadingMoreWorkouts {
                        ProgressView().frame(maxWidth: .infinity)
                    } else {
                        Text("Load older").frame(maxWidth: .infinity)
                    }
                }
                .disabled(model.isLoadingMoreWorkouts)
            }
            .listStyle(.insetGrouped)
            .searchable(text: $query, prompt: "Search activities")
            .navigationTitle("Add activity")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add \(pendingIds.count)") {
                        onAdd(filtered.filter { pendingIds.contains($0.id) })
                        dismiss()
                    }
                    .disabled(pendingIds.isEmpty)
                }
            }
            .task {
                if let first = selected.first { typeFilter = first.kindLabel }
            }
        }
    }

    @ViewBuilder private func row(_ workout: Workout) -> some View {
        let alreadyIn = selectedIdSet.contains(workout.id)
        let eligibility = MergeValidation.eligibility(for: workout, alreadySelected: selected, stravaQueue: model.stravaQueue)
        Button {
            if pendingIds.contains(workout.id) { pendingIds.remove(workout.id) } else { pendingIds.insert(workout.id) }
        } label: {
            HStack(spacing: RDSpacing.md) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(workout.title).font(RDFont.bodyBold()).foregroundStyle(alreadyIn || !eligibility.isSelectable ? RDColor.muted : RDColor.ink)
                    Text("\(workout.startTime.formatted(date: .omitted, time: .shortened))–\(workoutEnd(workout).formatted(date: .omitted, time: .shortened)) · \(distanceOrDuration(workout)) · \(workout.sourceName ?? workout.source)")
                        .font(RDFont.caption()).foregroundStyle(RDColor.muted)
                    if alreadyIn {
                        Text("Already in this merge").font(RDFont.caption()).foregroundStyle(RDColor.muted)
                    } else if let reason = eligibility.disabledReason {
                        Text(reason).font(RDFont.caption()).foregroundStyle(RDColor.destructive)
                    } else if let warning = eligibility.warning {
                        Text(warning).font(RDFont.caption()).foregroundStyle(RDColor.warningText)
                    }
                }
                Spacer()
                if alreadyIn || pendingIds.contains(workout.id) {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(RDColor.primary)
                }
            }
        }
        .buttonStyle(.plain)
        .disabled(alreadyIn || !eligibility.isSelectable)
        .opacity(alreadyIn || !eligibility.isSelectable ? 0.5 : 1)
    }

    private func workoutEnd(_ workout: Workout) -> Date {
        workout.startTime.addingTimeInterval((workout.elapsedDurationMinutes ?? workout.durationMinutes) * 60)
    }

    private func distanceOrDuration(_ workout: Workout) -> String {
        if workout.distanceAvailable != false, workout.distanceMeters > 0 {
            return "\((workout.distanceMeters / 1000).formatted(.number.precision(.fractionLength(1)))) km"
        }
        return "\(Int(workout.effectiveDurationMinutes)) min"
    }

    private func dayLabel(_ day: Date) -> String {
        Calendar.current.isDateInToday(day) ? "Today" : day.formatted(.dateTime.weekday(.wide).day().month(.abbreviated))
    }
}
