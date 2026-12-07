import SwiftUI

/// One exercise block within the in-progress workout, and the sets logged against it so
/// far — mirrors the server rows (TrainingExerciseBlock/TrainingSetRecord) but keeps
/// unsaved draft state (weight/reps typed, not yet committed) alongside them.
struct ActiveExercise: Identifiable {
    let id: String // workout_exercise_blocks id
    var exerciseId: String
    var name: String
    var weightType: String
    var muscleGroup: String?
    var sets: [ActiveSetDraft] = []
    /// Best-effort "last time" sets for this exercise name, read from training history —
    /// nil when the exercise has never been logged before.
    var previousSets: [String] = []
}

struct ActiveSetDraft: Identifiable, Equatable {
    let id = UUID()
    var serverId: String?
    var weightKg: Double = 0
    var reps: Int = 0
    var rir: Double?
    var side: String?
    var isWarmup = false
    var isSaving = false

    var input: TrainingSetInput { TrainingSetInput(weightKg: weightKg, reps: reps, rir: rir, side: side, isWarmup: isWarmup) }
    var isValid: Bool { reps > 0 && weightKg >= 0 }
}

/// The single in-progress workout, shared across TrainingToday → ActiveWorkout →
/// AddExercise → SetEntry → FinishWorkout via @EnvironmentObject so the state survives
/// pushing between those screens. Owns both the local draft state and the calls into
/// AppModel's /training/* write endpoints that persist it as a real Progressa workout.
@MainActor
final class ActiveWorkoutSession: ObservableObject {
    @Published var isActive = false
    @Published var workout: TrainingWorkout?
    @Published var startedAt = Date()
    @Published var exercises: [ActiveExercise] = []
    @Published var restEndDate: Date?
    @Published var error: String?

    var totalSetsLogged: Int { exercises.reduce(0) { $0 + $1.sets.filter { $0.serverId != nil }.count } }
    var totalVolumeKg: Double {
        exercises.reduce(0.0) { total, exercise in
            total + exercise.sets.filter { $0.serverId != nil }.reduce(0.0) { $0 + $1.weightKg * Double($1.reps) }
        }
    }

    func start(title: String, model: AppModel) async {
        error = nil
        guard let created = await model.createTrainingWorkout(title: title) else {
            error = "Couldn't start the workout. Try again."
            return
        }
        workout = created
        startedAt = Date()
        exercises = []
        restEndDate = nil
        isActive = true
    }

    /// "Repeat last": starts a new workout with the same exercises as `previous` (sets
    /// start empty — only the exercise list repeats, not the numbers).
    func startRepeatingLast(from previous: Workout, model: AppModel) async {
        await start(title: previous.title, model: model)
        guard isActive, let details = previous.progressaDetails else { return }
        for exercise in details.exercises {
            let matches = await model.searchTrainingExercises(exercise.name)
            if let match = matches.first(where: { $0.name.caseInsensitiveCompare(exercise.name) == .orderedSame }) ?? matches.first {
                await addExercise(match, model: model, history: model.displayWorkouts)
            }
        }
    }

    func addExercise(_ option: TrainingExerciseOption, model: AppModel, history: [Workout]) async {
        guard let workout else { return }
        guard let result = await model.addTrainingExercise(
            workoutId: workout.id, exerciseId: option.id, sortOrder: exercises.count, sets: []
        ) else {
            error = "Couldn't add \(option.name)."
            return
        }
        var exercise = ActiveExercise(id: result.block.id, exerciseId: option.id, name: option.name, weightType: option.weightType, muscleGroup: option.primaryMuscleName)
        exercise.previousSets = Self.previousSets(for: option.name, in: history)
        exercises.append(exercise)
    }

    func addSet(exerciseIndex: Int) {
        guard exercises.indices.contains(exerciseIndex) else { return }
        let last = exercises[exerciseIndex].sets.last
        var draft = ActiveSetDraft()
        draft.weightKg = last?.weightKg ?? 0
        draft.reps = last?.reps ?? 0
        exercises[exerciseIndex].sets.append(draft)
    }

    func removeSet(exerciseIndex: Int, setIndex: Int, model: AppModel) async {
        guard exercises.indices.contains(exerciseIndex), exercises[exerciseIndex].sets.indices.contains(setIndex) else { return }
        let draft = exercises[exerciseIndex].sets[setIndex]
        exercises[exerciseIndex].sets.remove(at: setIndex)
        if let serverId = draft.serverId { await model.deleteTrainingSet(serverId) }
    }

    func commitSet(exerciseIndex: Int, setIndex: Int, model: AppModel) async {
        guard exercises.indices.contains(exerciseIndex), exercises[exerciseIndex].sets.indices.contains(setIndex) else { return }
        var draft = exercises[exerciseIndex].sets[setIndex]
        guard draft.isValid else { return }
        draft.isSaving = true
        exercises[exerciseIndex].sets[setIndex] = draft
        let saved: TrainingSetRecord?
        if let serverId = draft.serverId {
            saved = await model.updateTrainingSet(serverId, set: draft.input)
        } else if let workout {
            saved = await model.addTrainingSet(workoutId: workout.id, exerciseId: exercises[exerciseIndex].exerciseId, exerciseBlockId: exercises[exerciseIndex].id, set: draft.input)
        } else {
            saved = nil
        }
        guard exercises.indices.contains(exerciseIndex), exercises[exerciseIndex].sets.indices.contains(setIndex) else { return }
        exercises[exerciseIndex].sets[setIndex].isSaving = false
        if let saved { exercises[exerciseIndex].sets[setIndex].serverId = saved.id }
    }

    func startRest(seconds: TimeInterval = 90) { restEndDate = Date().addingTimeInterval(seconds) }

    func reset() {
        isActive = false
        workout = nil
        exercises = []
        restEndDate = nil
        error = nil
    }

    /// Reads "last time" set values for an exercise name out of cached training history —
    /// no dedicated API, so this is a best-effort scan of already-loaded workouts.
    static func previousSets(for name: String, in history: [Workout], excluding workoutId: String? = nil) -> [String] {
        let match = history
            .filter { $0.id != workoutId }
            .sorted { $0.startTime > $1.startTime }
            .compactMap { $0.progressaDetails?.exercises.first { $0.name.caseInsensitiveCompare(name) == .orderedSame } }
            .first
        guard let match else { return [] }
        return match.sets.map { set in
            let weight = set.totalWeightKg ?? set.weightKg ?? 0
            let reps = set.reps ?? 0
            return "\(Int(weight)) × \(reps)"
        }
    }
}

// MARK: - ActiveWorkout

struct ActiveWorkoutView: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject var session: ActiveWorkoutSession
    @Binding var path: NavigationPath
    @State private var showingAddExercise = false
    @State private var now = Date()

    private let timer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                appleWatchNotice
                ForEach(Array(session.exercises.enumerated()), id: \.element.id) { index, exercise in
                    if index == 0 {
                        ActiveExerciseCard(session: session, exerciseIndex: index)
                    } else {
                        upcomingRow(exercise)
                    }
                }
                Button { showingAddExercise = true } label: {
                    Label("Add exercise", systemImage: "plus")
                        .font(.system(size: 15, weight: .semibold))
                        .frame(maxWidth: .infinity).frame(height: 52)
                }
                .foregroundStyle(QHAccent.primaryTextOnTint)
                .overlay {
                    RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(QHAccent.primaryTint.opacity(1.6), style: StrokeStyle(lineWidth: 2, dash: [6, 5]))
                }
            }
            .padding(16)
            .padding(.bottom, 110)
        }
        .background(QHSurface.background)
        .navigationBarBackButtonHidden(true)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button { path.removeLast(path.count) } label: { Image(systemName: "chevron.left") }
                    .accessibilityLabel("Back to Today")
            }
            ToolbarItem(placement: .primaryAction) {
                Button { showingAddExercise = true } label: { Image(systemName: "plus") }
                    .accessibilityLabel("Add exercise")
            }
        }
        .safeAreaInset(edge: .top) {
            HStack(alignment: .lastTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Started \(session.startedAt.formatted(date: .omitted, time: .shortened))").font(.system(size: 13, weight: .semibold)).foregroundStyle(.secondary)
                    Text(session.workout?.title ?? "Workout").font(.system(size: 30, weight: .heavy))
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    Text(elapsedLabel).font(.qhValue(28, weight: .heavy)).foregroundStyle(QHAccent.primary)
                    Text("\(session.totalSetsLogged) sets logged").font(.system(size: 12)).foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 20).padding(.top, 8).padding(.bottom, 4)
            .background(QHSurface.background)
        }
        .safeAreaInset(edge: .bottom) {
            QHStickyBar {
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("REST").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                        Text(restLabel).font(.qhValue(18, weight: .heavy))
                    }
                    .padding(.horizontal, 16).frame(height: 52)
                    .background(QHSurface.background, in: RoundedRectangle(cornerRadius: QHRadius.control, style: .continuous))
                    .onTapGesture { session.startRest() }
                    QHBigButton(title: "Finish workout", systemImage: "checkmark") {
                        path.append(TrainingRoute.finish)
                    }
                }
            }
        }
        .onReceive(timer) { now = $0 }
        .sheet(isPresented: $showingAddExercise) {
            AddExerciseView(session: session).environmentObject(model)
        }
    }

    private var elapsedLabel: String {
        let seconds = max(0, Int(now.timeIntervalSince(session.startedAt)))
        return String(format: "%02d:%02d", seconds / 60, seconds % 60)
    }
    private var restLabel: String {
        guard let end = session.restEndDate else { return "—" }
        let remaining = max(0, Int(end.timeIntervalSince(now)))
        return String(format: "%d:%02d", remaining / 60, remaining % 60)
    }

    private var appleWatchNotice: some View {
        HStack(spacing: 10) {
            Image(systemName: "heart.fill").foregroundStyle(QHDomain.heart.color)
            Text("Links to Apple Health automatically when you finish").font(.system(size: 13)).foregroundStyle(.secondary)
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .background(Color(uiColor: .systemBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func upcomingRow(_ exercise: ActiveExercise) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(exercise.name).font(.system(size: 16, weight: .bold))
                Text("\(exercise.sets.count) set\(exercise.sets.count == 1 ? "" : "s") planned" + (exercise.previousSets.first.map { " · last \($0)" } ?? ""))
                    .font(.system(size: 13)).foregroundStyle(.secondary)
            }
            Spacer()
            Image(systemName: "chevron.down").foregroundStyle(.secondary)
        }
        .padding(14)
        .background(Color(uiColor: .systemBackground), in: RoundedRectangle(cornerRadius: QHRadius.card, style: .continuous))
    }
}

private struct ActiveExerciseCard: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject var session: ActiveWorkoutSession
    let exerciseIndex: Int

    private var exercise: ActiveExercise { session.exercises[exerciseIndex] }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(exercise.name).font(.system(size: 17, weight: .bold))
                    Text([exercise.muscleGroup, exercise.weightType.capitalized].compactMap { $0 }.joined(separator: " · "))
                        .font(.system(size: 13)).foregroundStyle(.secondary)
                }
                Spacer()
            }
            HStack(spacing: 8) {
                header("Set", width: 36)
                header("Previous", width: nil, align: .leading)
                header("kg", width: 64)
                header("Reps", width: 56)
                header("RIR", width: 52)
            }
            ForEach(Array(exercise.sets.enumerated()), id: \.element.id) { setIndex, set in
                SetRow(session: session, exerciseIndex: exerciseIndex, setIndex: setIndex, previous: exercise.previousSets.indices.contains(setIndex) ? exercise.previousSets[setIndex] : nil)
            }
            Button { session.addSet(exerciseIndex: exerciseIndex) } label: {
                Label("Add set", systemImage: "plus").font(.system(size: 14, weight: .semibold))
                    .frame(maxWidth: .infinity).frame(height: 40)
            }
            .foregroundStyle(QHAccent.primaryTextOnTint)
            .background(QHAccent.primaryTint, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .padding(16)
        .background(Color(uiColor: .systemBackground), in: RoundedRectangle(cornerRadius: QHRadius.card, style: .continuous))
    }

    private func header(_ title: String, width: CGFloat?, align: HorizontalAlignment = .center) -> some View {
        Text(title.uppercased())
            .font(.system(size: 11, weight: .bold)).foregroundStyle(.secondary)
            .frame(width: width, alignment: align == .center ? .center : .leading)
    }
}

private struct SetRow: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject var session: ActiveWorkoutSession
    let exerciseIndex: Int
    let setIndex: Int
    let previous: String?

    private var set: ActiveSetDraft { session.exercises[exerciseIndex].sets[setIndex] }

    var body: some View {
        HStack(spacing: 8) {
            Text("\(setIndex + 1)").font(.system(size: 15, weight: .bold)).foregroundStyle(Color(uiColor: .darkGray)).frame(width: 36)
            Text(previous ?? "—").font(.system(size: 13)).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
            cell("\(Int(set.weightKg))", width: 64)
            cell("\(set.reps)", width: 56)
            cell(set.rir.map { $0.formatted(.number.precision(.fractionLength(0...1))) } ?? "–", width: 52)
        }
        .padding(.top, 6)
        .overlay(alignment: .top) { Divider() }
        .contextMenu {
            stepButton("−1 kg") { update { $0.weightKg = max(0, $0.weightKg - 1) } }
            stepButton("+1 kg") { update { $0.weightKg += 1 } }
            stepButton("−1 rep") { update { $0.reps = max(0, $0.reps - 1) } }
            stepButton("+1 rep") { update { $0.reps += 1 } }
            Button(role: .destructive) { Task { await session.removeSet(exerciseIndex: exerciseIndex, setIndex: setIndex, model: model) } } label: { Label("Remove set", systemImage: "trash") }
        }
    }

    private func cell(_ text: String, width: CGFloat) -> some View {
        Text(text)
            .font(.system(size: 16, weight: .bold))
            .frame(width: width, height: 40)
            .background(QHSurface.background, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private func stepButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(title, action: action)
    }

    private func update(_ change: (inout ActiveSetDraft) -> Void) {
        guard session.exercises.indices.contains(exerciseIndex), session.exercises[exerciseIndex].sets.indices.contains(setIndex) else { return }
        change(&session.exercises[exerciseIndex].sets[setIndex])
        Task { await session.commitSet(exerciseIndex: exerciseIndex, setIndex: setIndex, model: model) }
    }
}

// MARK: - FinishWorkout

struct FinishWorkoutView: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject var session: ActiveWorkoutSession
    @Binding var path: NavigationPath
    @State private var saving = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("\(session.startedAt.formatted(date: .abbreviated, time: .shortened)) – \(Date().formatted(date: .omitted, time: .shortened))")
                        .font(.system(size: 13, weight: .semibold)).foregroundStyle(.secondary)
                    Text("Workout complete").font(.system(size: 30, weight: .heavy))
                }

                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 16) {
                    stat("Duration", "\(elapsedMinutes) min")
                    stat("Volume", "\(Int(session.totalVolumeKg).formatted()) kg")
                    stat("Exercises", "\(session.exercises.count)")
                    stat("Sets", "\(session.totalSetsLogged)")
                }
                .padding(16)
                .qhCard()

                if !personalBests.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("New personal best").font(.system(size: 15, weight: .bold))
                        ForEach(personalBests, id: \.name) { best in
                            HStack {
                                Text(best.name).font(.system(size: 15))
                                Spacer()
                                Text(best.detail).font(.system(size: 15, weight: .bold))
                            }
                        }
                    }
                    .qhCard()
                }

                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 10) {
                        Image(systemName: "heart.fill").foregroundStyle(QHDomain.heart.color)
                        Text("Linked to Apple Health").font(.system(size: 15, weight: .bold))
                    }
                    Text("\(session.workout?.title ?? "Workout") \(session.startedAt.formatted(date: .omitted, time: .shortened))–\(Date().formatted(date: .omitted, time: .shortened))")
                        .font(.system(size: 13)).foregroundStyle(Color(uiColor: .darkGray))
                }
                .qhCard()

                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 10) {
                        Image(systemName: "arrow.up").foregroundStyle(QHAccent.strava)
                        Text("Ready for Strava").font(.system(size: 15, weight: .bold))
                    }
                    Text("“\(session.workout?.title ?? "Workout")” · \(session.exercises.count) exercises · \(session.totalSetsLogged) sets included")
                        .font(.system(size: 13)).foregroundStyle(Color(uiColor: .darkGray))
                }
                .padding(16)
                .background(QHAccent.stravaTint.opacity(0.5), in: RoundedRectangle(cornerRadius: QHRadius.card, style: .continuous))
                .overlay { RoundedRectangle(cornerRadius: QHRadius.card, style: .continuous).strokeBorder(QHAccent.stravaTint, lineWidth: 1) }

                if let error = session.error { Text(error).foregroundStyle(.red) }
            }
            .padding(16)
            .padding(.bottom, 130)
        }
        .background(QHSurface.background)
        .navigationBarBackButtonHidden(true)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Keep training") { path.removeLast() }
            }
        }
        .safeAreaInset(edge: .bottom) {
            QHStickyBar {
                QHBigButton(title: "Save & upload to Strava", systemImage: "arrow.up", background: QHAccent.strava, isLoading: saving) {
                    Task { await save(uploadToStrava: true) }
                }
                QHBigButton(title: "Save without uploading", background: .clear, foreground: QHAccent.primary) {
                    Task { await save(uploadToStrava: false) }
                }
            }
        }
    }

    private var elapsedMinutes: Int { max(0, Int(Date().timeIntervalSince(session.startedAt) / 60)) }

    private struct PersonalBest { let name: String; let detail: String }
    private var personalBests: [PersonalBest] {
        session.exercises.compactMap { exercise in
            guard let best = exercise.sets.filter({ $0.serverId != nil }).max(by: { $0.weightKg < $1.weightKg }), best.weightKg > 0 else { return nil }
            return PersonalBest(name: exercise.name, detail: "\(Int(best.weightKg)) kg × \(best.reps)")
        }
    }

    private func save(uploadToStrava: Bool) async {
        saving = true; defer { saving = false }
        await model.syncProgressa()
        if uploadToStrava, let workout = session.workout {
            await model.refreshStravaQueue()
            if let matched = model.displayWorkouts.first(where: { $0.externalWorkoutId == workout.id || $0.progressaWorkoutTitle == workout.title }) {
                await model.uploadStravaWorkouts(ids: [matched.id])
            }
        }
        session.reset()
        path.removeLast(path.count)
    }

    private func stat(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.system(size: 13)).foregroundStyle(.secondary)
            Text(value).font(.qhValue(24, weight: .heavy))
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}
