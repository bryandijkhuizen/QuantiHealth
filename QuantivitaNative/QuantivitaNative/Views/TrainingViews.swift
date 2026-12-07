import SwiftUI

/// Training side of the app: Progressa's workouts/routines, unified via the shared
/// database (see docs/progressa-integration.md §2.4/§7). Mirrors MainTabView's structure
/// but scoped to strength-training content and built on the same QH design-system
/// components (QHDomain.training, QHMetricCard, QHWorkoutCard, QHStatGrid, QHEmptyState).
struct TrainingTabView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        TabView {
            NavigationStack { TrainingTodayView() }.tabItem { Label("Today", systemImage: "dumbbell.fill") }
            NavigationStack { TrainingLogView() }.tabItem { Label("Log", systemImage: "list.bullet.clipboard") }
            NavigationStack { if let id = model.indexAccountID { StrengthIndexView(accountID: id).id(id) } }.tabItem { Label("Progress Index", systemImage: "chart.line.uptrend.xyaxis") }
            NavigationStack { SettingsView() }.tabItem { Label("You", systemImage: "person.crop.circle") }
        }
    }
}

/// Training's "Today" screen: a summary of recent strength-training activity, or a
/// prompt to link Progressa if it isn't connected yet (required before unified
/// Training content is shown — see docs/progressa-integration.md §0 identity decision).
private struct TrainingTodayView: View {
    @EnvironmentObject private var model: AppModel
    @State private var showingWorkoutEditor = false

    private var trainingWorkouts: [Workout] {
        model.displayWorkouts.filter { $0.progressaDetails != nil || $0.isProgressa }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if model.progressaConnected {
                    Button { showingWorkoutEditor = true } label: {
                        Label("Log workout", systemImage: "plus.circle.fill").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(QHDomain.training.color)
                }
                if !model.progressaConnected {
                    ProgressaLinkPrompt()
                } else if let latest = trainingWorkouts.first {
                    QHStatGrid {
                        QHMetricCard(domain: .training, label: "This week", value: "\(weekCount)", unit: "workouts")
                        QHMetricCard(domain: .training, icon: "scalemass.fill", label: "Volume", value: volumeLabel(latest), unit: "kg")
                    }
                    NavigationLink(value: latest) {
                        QHWorkoutCard(
                            title: latest.title,
                            dateText: latest.startTime.formatted(date: .abbreviated, time: .shortened),
                            deviceText: latest.sourceName,
                            metrics: trainingMetrics(latest),
                            badge: "PROGRESSA LINKED",
                            badgeColor: QHDomain.training.color
                        )
                    }.buttonStyle(.plain)
                } else {
                    QHEmptyState(
                        systemImage: "dumbbell.fill",
                        title: "No workouts yet",
                        message: "Log a workout in Progressa to see it here."
                    )
                }
            }.padding(.horizontal, 18).padding(.top, 8).padding(.bottom, 18)
        }
        .navigationTitle("Training")
        .navigationDestination(for: Workout.self) { WorkoutDetailView(workout: $0) }
        .refreshable { await model.refreshAll() }
        .background(QHSurface.background.ignoresSafeArea())
        .sheet(isPresented: $showingWorkoutEditor) { TrainingWorkoutEditor() }
    }

    private var weekCount: Int {
        let weekAgo = Calendar.current.date(byAdding: .day, value: -7, to: Date()) ?? .distantPast
        return trainingWorkouts.filter { $0.startTime >= weekAgo }.count
    }

    private func volumeLabel(_ workout: Workout) -> String {
        guard let details = workout.progressaDetails, details.hasVolumeData else { return "No data" }
        return Int(details.totalVolumeKg).formatted(.number.precision(.fractionLength(0)))
    }

    private func trainingMetrics(_ workout: Workout) -> [QHWorkoutMetric] {
        var items: [QHWorkoutMetric] = [QHWorkoutMetric(label: "Duration", value: "\(Int(workout.effectiveDurationMinutes)) min")]
        if let details = workout.progressaDetails {
            items.append(QHWorkoutMetric(label: "Exercises", value: "\(details.exerciseCount)"))
            items.append(QHWorkoutMetric(label: "Sets", value: "\(details.totalSets)"))
        }
        return items
    }
}

/// Training's workout log: the same list/card pattern as WorkoutsView, filtered to
/// Progressa-sourced workouts.
private struct TrainingLogView: View {
    @EnvironmentObject private var model: AppModel
    @State private var showingWorkoutEditor = false

    private var trainingWorkouts: [Workout] {
        model.displayWorkouts.filter { $0.progressaDetails != nil || $0.isProgressa }
    }

    var body: some View {
        List {
            if model.progressaConnected {
                Button { showingWorkoutEditor = true } label: {
                    Label("Log workout", systemImage: "plus.circle.fill")
                }
                Button { Task { await model.syncProgressa() } } label: {
                    if model.isSyncingProgressa {
                        HStack { ProgressView(); Text("Syncing Progressa…") }
                    } else {
                        Label("Sync Progressa", systemImage: "arrow.triangle.2.circlepath")
                    }
                }
                .disabled(model.isSyncingProgressa)
            }
            ForEach(trainingWorkouts) { workout in
                NavigationLink(value: workout) {
                    QHWorkoutCard(
                        title: workout.title,
                        dateText: workout.startTime.formatted(date: .abbreviated, time: .shortened),
                        deviceText: workout.sourceName,
                        metrics: [
                            QHWorkoutMetric(label: "Duration", value: "\(Int(workout.effectiveDurationMinutes)) min"),
                        ] + (workout.progressaDetails.map { [QHWorkoutMetric(label: "Sets", value: "\($0.totalSets)")] } ?? []),
                        badge: "PROGRESSA LINKED",
                        badgeColor: QHDomain.training.color
                    )
                }
                .buttonStyle(.plain)
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
                .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))
            }
        }
        .scrollContentBackground(.hidden)
        .background(QHSurface.background)
        .overlay {
            if !model.progressaConnected {
                ProgressaLinkPrompt()
            } else if trainingWorkouts.isEmpty {
                QHEmptyState(
                    systemImage: "dumbbell.fill",
                    title: "No workouts",
                    message: "Log a workout in Progressa to see it here."
                )
            }
        }
        .navigationTitle("Workout log")
        .navigationDestination(for: Workout.self) { WorkoutDetailView(workout: $0) }
        .refreshable { await model.refreshAll() }
        .sheet(isPresented: $showingWorkoutEditor) { TrainingWorkoutEditor() }
    }
}

/// Shown wherever Training content requires Progressa to be linked first — the
/// unified strength-training experience only applies once linked (identity option (a),
/// docs/progressa-integration.md §0), so there is no shadow data to show before that.
private struct ProgressaLinkPrompt: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        QHCard {
            VStack(alignment: .leading, spacing: QHSpacing.md) {
                QHSectionHeader(title: "Link Progressa", systemImage: "dumbbell.fill", domain: .training)
                Text("Connect your Progressa account to bring your strength-training workouts into Quantivita.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Button { Task { await model.connectProgressa() } } label: {
                    if model.isLoading { ProgressView().frame(maxWidth: .infinity) }
                    else { Text("Connect Progressa").frame(maxWidth: .infinity) }
                }
                .buttonStyle(.borderedProminent)
                .disabled(model.isLoading)
            }
        }
        .padding(.horizontal, 18).padding(.top, 8)
    }
}

// MARK: - Training tab write parity (§2.10)
// Logs a real Progressa workout from Quantivita: every save below goes straight to the
// shared Postgres tables via AppModel's training write methods (APIClient's /training/*
// routes), the same rows ProgressaNative itself would write — not a synced copy. Mirrors
// ProgressaNative's own editor at a high level (title → start, then add exercises, then
// inline per-set rows) but built fresh on the QH design system rather than reusing
// ProgressaNative's SwiftUI, since the two apps are separate targets.

private struct TrainingSetDraft: Identifiable, Equatable {
    let id = UUID()
    var serverId: String?
    var weightText: String = ""
    var repsText: String = ""
    var rirText: String = ""
    var isWarmup = false
    var isSaving = false

    var input: TrainingSetInput {
        TrainingSetInput(
            weightKg: Double(weightText.replacingOccurrences(of: ",", with: ".")),
            reps: Int(repsText),
            rir: rirText.isEmpty ? nil : Double(rirText.replacingOccurrences(of: ",", with: ".")),
            side: nil, isWarmup: isWarmup
        )
    }
}

private struct TrainingExerciseDraft: Identifiable {
    let id: String // workout_exercise_blocks id
    var exerciseId: String
    var name: String
    var sets: [TrainingSetDraft]
}

struct TrainingWorkoutEditor: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss

    @State private var title = "Workout"
    @State private var workout: TrainingWorkout?
    @State private var exercises: [TrainingExerciseDraft] = []
    @State private var showingExercisePicker = false
    @State private var isStarting = false

    var body: some View {
        NavigationStack {
            Form {
                if workout == nil {
                    Section {
                        TextField("Workout title", text: $title)
                        Button {
                            Task { await startWorkout() }
                        } label: {
                            if isStarting { ProgressView().frame(maxWidth: .infinity) }
                            else { Text("Start workout").frame(maxWidth: .infinity) }
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(isStarting || title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    } footer: {
                        Text("Saved directly to your Progressa account — it will also show up in Progressa itself.")
                    }
                } else {
                    ForEach(Array(exercises.enumerated()), id: \.element.id) { index, exercise in
                        Section(exercise.name) {
                            ForEach(exercise.sets.indices, id: \.self) { setIndex in
                                TrainingSetRow(
                                    set: $exercises[index].sets[setIndex],
                                    onCommit: { await commitSet(exerciseIndex: index, setIndex: setIndex) },
                                    onDelete: { await deleteSet(exerciseIndex: index, setIndex: setIndex) }
                                )
                            }
                            Button { exercises[index].sets.append(TrainingSetDraft()) } label: {
                                Label("Add set", systemImage: "plus.circle")
                            }
                        }
                    }
                    Section {
                        Button { showingExercisePicker = true } label: {
                            Label("Add exercise", systemImage: "plus")
                        }
                    }
                }
            }
            .navigationTitle(workout?.title ?? "New workout")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(workout == nil ? "Cancel" : "Done") { Task { await finish() } }
                }
            }
            .sheet(isPresented: $showingExercisePicker) {
                TrainingExercisePicker { option in Task { await addExercise(option) } }
            }
        }
    }

    private func startWorkout() async {
        isStarting = true
        defer { isStarting = false }
        if let created = await model.createTrainingWorkout(title: title.trimmingCharacters(in: .whitespacesAndNewlines)) {
            workout = created
        }
    }

    private func addExercise(_ option: TrainingExerciseOption) async {
        showingExercisePicker = false
        guard let workout else { return }
        if let result = await model.addTrainingExercise(
            workoutId: workout.id, exerciseId: option.id, sortOrder: exercises.count, sets: []
        ) {
            exercises.append(TrainingExerciseDraft(id: result.block.id, exerciseId: option.id, name: option.name, sets: [TrainingSetDraft()]))
        }
    }

    private func commitSet(exerciseIndex: Int, setIndex: Int) async {
        guard exercises.indices.contains(exerciseIndex), exercises[exerciseIndex].sets.indices.contains(setIndex) else { return }
        let draft = exercises[exerciseIndex].sets[setIndex]
        guard draft.input.isValidForEntry else { return }
        exercises[exerciseIndex].sets[setIndex].isSaving = true
        defer {
            if exercises.indices.contains(exerciseIndex), exercises[exerciseIndex].sets.indices.contains(setIndex) {
                exercises[exerciseIndex].sets[setIndex].isSaving = false
            }
        }
        let saved: TrainingSetRecord?
        if let serverId = draft.serverId {
            saved = await model.updateTrainingSet(serverId, set: draft.input)
        } else if let workout {
            saved = await model.addTrainingSet(
                workoutId: workout.id, exerciseId: exercises[exerciseIndex].exerciseId,
                exerciseBlockId: exercises[exerciseIndex].id, set: draft.input
            )
        } else {
            saved = nil
        }
        guard let saved, exercises.indices.contains(exerciseIndex), exercises[exerciseIndex].sets.indices.contains(setIndex) else { return }
        exercises[exerciseIndex].sets[setIndex].serverId = saved.id
        exercises[exerciseIndex].sets[setIndex].isWarmup = saved.isWarmup
    }

    private func deleteSet(exerciseIndex: Int, setIndex: Int) async {
        guard exercises.indices.contains(exerciseIndex), exercises[exerciseIndex].sets.indices.contains(setIndex) else { return }
        let draft = exercises[exerciseIndex].sets[setIndex]
        exercises[exerciseIndex].sets.remove(at: setIndex)
        if let serverId = draft.serverId { await model.deleteTrainingSet(serverId) }
    }

    private func finish() async {
        if workout != nil { await model.syncProgressa() }
        dismiss()
    }
}

private struct TrainingSetRow: View {
    @Binding var set: TrainingSetDraft
    var onCommit: () async -> Void
    var onDelete: () async -> Void

    var body: some View {
        HStack(spacing: 10) {
            TextField("kg", text: $set.weightText).keyboardType(.decimalPad).frame(width: 56)
            Text("×").foregroundStyle(.secondary)
            TextField("reps", text: $set.repsText).keyboardType(.numberPad).frame(width: 46)
            TextField("RIR", text: $set.rirText).keyboardType(.decimalPad).frame(width: 40)
            Spacer()
            Button { set.isWarmup.toggle(); Task { await onCommit() } } label: {
                Image(systemName: set.isWarmup ? "flame.fill" : "flame")
                    .foregroundStyle(set.isWarmup ? .orange : .secondary)
            }.buttonStyle(.plain)
            if set.isSaving {
                ProgressView().controlSize(.small)
            } else {
                Button { Task { await onCommit() } } label: {
                    Image(systemName: set.serverId != nil ? "checkmark.circle.fill" : "checkmark.circle")
                        .foregroundStyle(set.input.isValidForEntry ? QHDomain.training.color : .secondary)
                }.buttonStyle(.plain)
            }
        }
        .swipeActions {
            Button(role: .destructive) { Task { await onDelete() } } label: { Label("Delete", systemImage: "trash") }
        }
    }
}

private struct TrainingExercisePicker: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    var onPick: (TrainingExerciseOption) -> Void

    @State private var query = ""
    @State private var results: [TrainingExerciseOption] = []
    @State private var isCreating = false
    @State private var searchTask: Task<Void, Never>?

    var body: some View {
        NavigationStack {
            List {
                ForEach(results) { option in
                    Button { onPick(option) } label: {
                        HStack {
                            VStack(alignment: .leading) {
                                Text(option.name)
                                if let muscle = option.primaryMuscleName {
                                    Text(muscle).font(.caption).foregroundStyle(.secondary)
                                }
                            }
                            Spacer()
                            if option.isBuiltin { Image(systemName: "checkmark.seal").foregroundStyle(.secondary) }
                        }
                    }
                }
                let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty, !results.contains(where: { $0.name.caseInsensitiveCompare(trimmed) == .orderedSame }) {
                    Button {
                        Task { await createAndPick(trimmed) }
                    } label: {
                        if isCreating { ProgressView() } else { Label("Create “\(trimmed)”", systemImage: "plus") }
                    }.disabled(isCreating)
                }
            }
            .searchable(text: $query)
            .onChange(of: query) { newValue in
                searchTask?.cancel()
                searchTask = Task {
                    try? await Task.sleep(nanoseconds: 300_000_000)
                    guard !Task.isCancelled else { return }
                    results = await model.searchTrainingExercises(newValue)
                }
            }
            .task { results = await model.searchTrainingExercises("") }
            .navigationTitle("Add exercise")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
    }

    private func createAndPick(_ name: String) async {
        isCreating = true
        defer { isCreating = false }
        if let created = await model.createTrainingCustomExercise(name: name, weightType: "standard") {
            onPick(created)
        }
    }
}
