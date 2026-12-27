import SwiftUI

/// Full workout editing (dec11 handoff part 2, item 5): name, start/end time, per-set
/// kg/reps/RIR, add/remove/reorder sets and exercises, swap an exercise keeping its sets.
/// Loads the editable shape (real block/set ids — AppModel.fetchTrainingWorkoutDetail,
/// server GET .../detail) separately from the aggregated shape every other screen reads, since
/// that aggregated shape has no ids to act on. Save applies each change against the same
/// workout id (PATCH/DELETE, never recreate) and then refreshes, so volume/PR/1RM recompute
/// from the saved data — RDWorkoutDetailScreen.liveWorkout picks that up without a separate
/// recompute step.
struct RDEditWorkoutScreen: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let workout: Workout

    @State private var session: WorkoutEditSession?
    @State private var confirmDiscard = false
    @State private var confirmDeleteExercise: String?
    @State private var showSwapFor: String?

    var body: some View {
        NavigationStack {
            Group {
                if let session {
                    EditBody(session: session, confirmDeleteExercise: $confirmDeleteExercise, showSwapFor: $showSwapFor)
                } else {
                    ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .background(RDColor.background)
            .navigationTitle("Edit workout")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { if session?.isDirty == true { confirmDiscard = true } else { dismiss() } }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { Task { await save() } }
                        .font(RDFont.bodyBold())
                        .disabled(session == nil || session?.isSaving == true)
                }
            }
            .confirmationDialog("Discard changes?", isPresented: $confirmDiscard, titleVisibility: .visible) {
                Button("Discard", role: .destructive) { dismiss() }
                Button("Keep editing", role: .cancel) {}
            }
            .confirmationDialog("Remove this exercise?", isPresented: Binding(get: { confirmDeleteExercise != nil }, set: { if !$0 { confirmDeleteExercise = nil } }), titleVisibility: .visible) {
                Button("Remove", role: .destructive) {
                    if let id = confirmDeleteExercise { session?.removeExercise(id) }
                    confirmDeleteExercise = nil
                }
                Button("Cancel", role: .cancel) { confirmDeleteExercise = nil }
            } message: { Text("Its sets are removed too. This takes effect once you Save.") }
            .sheet(isPresented: Binding(get: { showSwapFor != nil }, set: { if !$0 { showSwapFor = nil } })) {
                if let blockId = showSwapFor {
                    RDExercisePickerSheet(title: "Swap exercise") { option in
                        session?.replaceExercise(blockId, with: option)
                        showSwapFor = nil
                    }
                }
            }
            .task {
                guard session == nil else { return }
                session = await WorkoutEditSession.load(workout: workout, model: model)
            }
        }
    }

    private func save() async {
        guard let session else { return }
        let ok = await session.save(model: model)
        if ok { dismiss() }
    }
}

private struct EditBody: View {
    @ObservedObject var session: WorkoutEditSession
    @Binding var confirmDeleteExercise: String?
    @Binding var showSwapFor: String?
    @State private var showAddExercise = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: RDSpacing.md) {
                detailsCard
                if let error = session.error { Text(error).font(RDFont.caption()).foregroundStyle(RDColor.destructive) }
                ForEach(session.exercises) { exercise in
                    exerciseCard(exercise)
                }
                Button { showAddExercise = true } label: {
                    Label("Add exercise", systemImage: "plus").font(RDFont.bodyBold())
                        .foregroundStyle(RDColor.primaryTintText)
                        .frame(maxWidth: .infinity).frame(height: RDMetrics.primaryButtonHeight)
                        .overlay {
                            RoundedRectangle(cornerRadius: RDRadius.card, style: .continuous)
                                .strokeBorder(RDColor.dashedBorder, style: StrokeStyle(lineWidth: 2, dash: [6, 5]))
                        }
                }
            }
            .padding(.horizontal, RDSpacing.lg)
            .padding(.vertical, RDSpacing.md)
            .padding(.bottom, 40)
        }
        .sheet(isPresented: $showAddExercise) {
            RDExercisePickerSheet(title: "Add exercise") { option in session.addExercise(option) }
        }
    }

    private var detailsCard: some View {
        RDCard {
            TextField("Workout name", text: $session.title).font(RDFont.cardTitle()).foregroundStyle(RDColor.ink)
            RDRowDivider()
            DatePicker("Start", selection: $session.startTime, displayedComponents: [.date, .hourAndMinute]).font(RDFont.body())
            DatePicker("End", selection: $session.endTime, in: session.startTime..., displayedComponents: [.date, .hourAndMinute]).font(RDFont.body())
        }
    }

    private func exerciseCard(_ exercise: WorkoutEditSession.EditableExercise) -> some View {
        RDCard {
            HStack {
                Text(exercise.exerciseName).font(RDFont.headline()).foregroundStyle(RDColor.ink)
                Spacer()
                Menu {
                    Button("Swap exercise") { showSwapFor = exercise.id }
                    Button("Remove exercise", role: .destructive) { confirmDeleteExercise = exercise.id }
                } label: { Image(systemName: "ellipsis.circle").foregroundStyle(RDColor.muted) }
                if session.exercises.count > 1 {
                    reorderButtons(for: exercise)
                }
            }
            HStack {
                Text("Set").font(RDFont.caption()).foregroundStyle(RDColor.muted).frame(width: 28, alignment: .leading)
                Text("kg").font(RDFont.caption()).foregroundStyle(RDColor.muted).frame(maxWidth: .infinity)
                Text("Reps").font(RDFont.caption()).foregroundStyle(RDColor.muted).frame(maxWidth: .infinity)
                Text("RIR").font(RDFont.caption()).foregroundStyle(RDColor.muted).frame(maxWidth: .infinity)
                Color.clear.frame(width: 28)
            }
            ForEach(Array(exercise.sets.enumerated()), id: \.element.id) { index, set in
                setRow(exercise: exercise, set: set, index: index)
            }
            Button { session.addSet(to: exercise.id) } label: {
                Label("Add set", systemImage: "plus").font(RDFont.captionBold()).foregroundStyle(RDColor.primaryTintText)
            }
        }
    }

    private func reorderButtons(for exercise: WorkoutEditSession.EditableExercise) -> some View {
        let index = session.exercises.firstIndex { $0.id == exercise.id } ?? 0
        return HStack(spacing: 4) {
            Button { session.moveExercise(exercise.id, delta: -1) } label: { Image(systemName: "chevron.up") }
                .disabled(index == 0)
            Button { session.moveExercise(exercise.id, delta: 1) } label: { Image(systemName: "chevron.down") }
                .disabled(index == session.exercises.count - 1)
        }
        .font(.caption).foregroundStyle(RDColor.muted)
    }

    private func setRow(exercise: WorkoutEditSession.EditableExercise, set: WorkoutEditSession.EditableSet, index: Int) -> some View {
        HStack {
            Button { session.toggleWarmup(exercise.id, setId: set.id) } label: {
                Text(set.isWarmup ? "W" : "\(index + 1)")
                    .font(RDFont.captionBold())
                    .foregroundStyle(set.isWarmup ? RDColor.warningText : RDColor.ink)
                    .frame(width: 28, height: 28)
                    .background(set.isWarmup ? RDColor.warningText.opacity(0.15) : RDColor.surface, in: Circle())
            }
            numberField(
                value: Binding(
                    get: { set.weightKg },
                    set: { session.setWeight(exercise.id, setId: set.id, value: $0) }
                ),
                placeholder: "0", keyboard: .decimalPad
            )
            .frame(maxWidth: .infinity)
            numberField(
                value: Binding(
                    get: { set.reps.map(Double.init) },
                    set: { session.setReps(exercise.id, setId: set.id, value: $0.flatMap(ActiveSetFieldValidation.wholeNumber)) }
                ),
                placeholder: "0", keyboard: .numberPad
            )
            .frame(maxWidth: .infinity)
            numberField(
                value: Binding(
                    get: { set.rir },
                    set: { session.setRIR(exercise.id, setId: set.id, value: $0) }
                ),
                placeholder: "—", keyboard: .decimalPad
            )
            .frame(maxWidth: .infinity)
            Button { session.removeSet(exercise.id, setId: set.id) } label: {
                Image(systemName: "minus.circle.fill").foregroundStyle(RDColor.muted)
            }
            .frame(width: 28)
        }
    }

    /// Minimal stand-in for the numeric-keypad+accessory-bar field `RDActiveWorkoutScreen`
    /// uses for live entry: same decimalPad/numberPad keyboards (which already honor the
    /// locale's own comma-or-dot separator), just without that screen's custom −/+ accessory
    /// bar, since this edits already-finished sets rather than sets being typed live.
    private func numberField(value: Binding<Double?>, placeholder: String, keyboard: UIKeyboardType) -> some View {
        TextField(placeholder, value: value, format: .number)
            .keyboardType(keyboard)
            .multilineTextAlignment(.center)
            .font(RDFont.bodyBold())
            .padding(.vertical, 6)
            .background(RDColor.surface, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

/// Single-select exercise search, used for both "Add exercise" and "Swap exercise" — unlike
/// RDAddExerciseScreen (multi-select, tied to ActiveWorkoutSession's live-logging flow), this
/// just needs to hand back one TrainingExerciseOption.
private struct RDExercisePickerSheet: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let title: String
    let onPick: (TrainingExerciseOption) -> Void

    @State private var query = ""
    @State private var catalog: [TrainingExerciseOption] = []
    private var filtered: [TrainingExerciseOption] {
        catalog.filter { query.isEmpty || $0.name.localizedCaseInsensitiveContains(query) }.sorted { $0.name < $1.name }
    }

    var body: some View {
        NavigationStack {
            List(filtered) { option in
                Button { onPick(option); dismiss() } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(option.name).font(RDFont.bodyBold()).foregroundStyle(RDColor.ink)
                        if let muscle = option.primaryMuscleName { Text(muscle).font(RDFont.caption()).foregroundStyle(RDColor.muted) }
                    }
                }
            }
            .searchable(text: $query, prompt: "Search exercises")
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .task { catalog = await model.searchTrainingExercises("") }
        }
    }
}
