import SwiftUI

/// Merge activities (Fase 4): sticks consecutive recordings together (watch died, accidental
/// stop). Calls the existing `concatenate` merge API — "Count as pause" vs "Remove gap" is a
/// display choice between the same preview's `elapsedDurationMinutes` (includes the gap) and
/// `durationMinutes` (excludes it), not two different server strategies.
struct RDMergeScreen: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let first: Workout
    var second: Workout?

    @State private var selectedIds: [String]
    @State private var preview: WorkoutMergePreview?
    @State private var showingAddActivity = false
    @State private var countAsPause = true
    @State private var uploadMerged = true
    @State private var busy = false
    @State private var error: String?

    init(first: Workout, second: Workout? = nil) {
        self.first = first
        self.second = second
        _selectedIds = State(initialValue: [first.id] + (second.map { [$0.id] } ?? []))
    }

    private var selectedWorkouts: [Workout] {
        selectedIds.compactMap { id in model.displayWorkouts.first { $0.id == id } ?? (id == first.id ? first : (id == second?.id ? second : nil)) }
            .sorted { $0.startTime < $1.startTime }
    }
    private var candidates: [Workout] {
        model.displayWorkouts.filter { !selectedIds.contains($0.id) && $0.merge == nil && $0.progressaDetails == nil }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: RDSpacing.md) {
                    Text("Stick consecutive recordings together, for example when your watch died or you stopped by accident.")
                        .font(RDFont.body()).foregroundStyle(RDColor.mutedAlt)
                        .frame(maxWidth: .infinity, alignment: .leading)

                    partsCard

                    if selectedWorkouts.count == 2 {
                        gapCard
                    }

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
            .background(RDColor.background)
            .navigationTitle("Merge activities")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .safeAreaInset(edge: .bottom) {
                RDBottomActionBar {
                    RDButton(title: "Merge \(selectedWorkouts.count) activities", systemImage: "arrow.triangle.merge", style: .primary, size: .large, isLoading: busy) {
                        Task { await confirmMerge() }
                    }
                    .disabled(selectedWorkouts.count < 2 || busy)
                    Text("The original recordings stay in Apple Health. You can split them again later.")
                        .font(RDFont.caption()).foregroundStyle(RDColor.muted).multilineTextAlignment(.center)
                }
            }
            .sheet(isPresented: $showingAddActivity) { addActivitySheet }
            .task(id: selectedIds) { await loadPreview() }
        }
    }

    private var partsCard: some View {
        RDCard {
            ForEach(Array(selectedWorkouts.enumerated()), id: \.element.id) { index, workout in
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

    private var gapCard: some View {
        RDCard {
            Text("What to do with the gap").font(RDFont.headline()).foregroundStyle(RDColor.ink)
            RDSegmentedControl(
                options: [(value: true, title: "Count as pause"), (value: false, title: "Remove gap")],
                selection: $countAsPause
            )
            Text(countAsPause
                 ? "Elapsed time \(elapsedLabel) min, moving time \(movingLabel) min. Strava shows it as one run with a pause."
                 : "The second part starts right where the first ended. Total time \(movingLabel) min.")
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
        NavigationStack {
            List(candidates) { workout in
                Button { selectedIds.append(workout.id); showingAddActivity = false } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(workout.title).font(RDFont.bodyBold()).foregroundStyle(RDColor.ink)
                        Text(workout.startTime.formatted(date: .abbreviated, time: .shortened)).font(RDFont.caption()).foregroundStyle(RDColor.muted)
                    }
                }
            }
            .navigationTitle("Add activity")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { showingAddActivity = false } } }
        }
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
        guard selectedIds.count >= 2 else { preview = nil; return }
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
