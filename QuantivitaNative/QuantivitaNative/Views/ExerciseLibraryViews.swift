import SwiftUI

/// AddExercise → SetEntry → (back to ActiveWorkout) — presented as one sheet with its own
/// NavigationStack so SetEntry's per-exercise paging and ExerciseEditor's "+ New" both push
/// within it, then the whole sheet dismisses once the last new exercise's sets are entered.

// MARK: - AddExercise

struct AddExerciseView: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject var session: ActiveWorkoutSession
    @Environment(\.dismiss) private var dismiss

    @State private var query = ""
    @State private var muscleFilter: String?
    @State private var catalog: [TrainingExerciseOption] = []
    @State private var selected: [TrainingExerciseOption] = []
    @State private var pushNewExercise = false
    @State private var pushSetEntry = false
    @State private var startIndex = 0

    private var muscles: [String] {
        Array(Set(catalog.compactMap(\.primaryMuscleName))).sorted()
    }
    private var recent: [TrainingExerciseOption] {
        let names = model.displayWorkouts
            .filter { $0.progressaDetails != nil }
            .sorted { $0.startTime > $1.startTime }
            .flatMap { $0.progressaDetails?.exercises.map(\.name) ?? [] }
        var seen: Set<String> = []
        var ordered: [TrainingExerciseOption] = []
        for name in names {
            guard !seen.contains(name.lowercased()), let option = catalog.first(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) else { continue }
            seen.insert(name.lowercased())
            ordered.append(option)
            if ordered.count == 6 { break }
        }
        return ordered
    }
    private var filtered: [TrainingExerciseOption] {
        catalog.filter { option in
            (muscleFilter == nil || option.primaryMuscleName == muscleFilter)
            && (query.isEmpty || option.name.localizedCaseInsensitiveContains(query))
        }.sorted { $0.name < $1.name }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack(spacing: 10) {
                        Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                        TextField("Search \(catalog.count) exercises", text: $query)
                    }
                }
                Section {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            chip("All", isOn: muscleFilter == nil) { muscleFilter = nil }
                            ForEach(muscles, id: \.self) { muscle in
                                chip(muscle, isOn: muscleFilter == muscle) { muscleFilter = muscle }
                            }
                        }
                    }
                }
                .listRowInsets(EdgeInsets())

                if query.isEmpty, muscleFilter == nil, !recent.isEmpty {
                    Section("Recent") {
                        ForEach(recent) { option in row(option) }
                    }
                }
                Section("My exercises · A–Z") {
                    ForEach(filtered) { option in row(option) }
                }
            }
            .navigationTitle("Add exercise")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .primaryAction) {
                    Button { pushNewExercise = true } label: { Label("New", systemImage: "plus") }
                }
            }
            .safeAreaInset(edge: .bottom) {
                if !selected.isEmpty {
                    QHStickyBar {
                        QHBigButton(title: "Add \(selected.count) exercise\(selected.count == 1 ? "" : "s")", background: QHAccent.primary) {
                            Task { await addSelected() }
                        }
                    }
                }
            }
            .navigationDestination(isPresented: $pushNewExercise) {
                ExerciseEditorView { created in
                    catalog.append(created)
                    selected.append(created)
                }
            }
            .navigationDestination(isPresented: $pushSetEntry) {
                SetEntryView(session: session, index: startIndex, total: selected.count) {
                    dismiss()
                }
            }
            .task { catalog = await model.searchTrainingExercises("") }
        }
    }

    private func chip(_ title: String, isOn: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.system(size: 13, weight: .semibold))
                .padding(.horizontal, 14).frame(height: 34)
        }
        .foregroundStyle(isOn ? .white : .primary)
        .background(isOn ? Color.primary : Color(uiColor: .systemBackground), in: Capsule())
    }

    private func row(_ option: TrainingExerciseOption) -> some View {
        let isSelected = selected.contains(option)
        return Button {
            if isSelected { selected.removeAll { $0.id == option.id } } else { selected.append(option) }
        } label: {
            HStack(spacing: 12) {
                ZStack {
                    Circle().fill(isSelected ? QHAccent.primary : Color.clear)
                    if !isSelected { Circle().strokeBorder(Color(uiColor: .systemGray3), lineWidth: 2) }
                    if isSelected { Image(systemName: "checkmark").font(.system(size: 11, weight: .heavy)).foregroundStyle(.white) }
                }
                .frame(width: 26, height: 26)
                VStack(alignment: .leading, spacing: 2) {
                    Text(option.name).font(.system(size: 15, weight: .semibold))
                    Text(subtitle(for: option)).font(.system(size: 13)).foregroundStyle(subtitleColor(for: option))
                }
            }
        }
        .foregroundStyle(.primary)
    }

    private func subtitle(for option: TrainingExerciseOption) -> String {
        let previous = ActiveWorkoutSession.previousSets(for: option.name, in: model.displayWorkouts).first
        var parts = [option.primaryMuscleName].compactMap { $0 }
        if let previous { parts.append("last \(previous)") } else { parts.append(option.weightType.capitalized) }
        return parts.joined(separator: " · ")
    }
    private func subtitleColor(for option: TrainingExerciseOption) -> Color { .secondary }

    private func addSelected() async {
        startIndex = session.exercises.count
        for option in selected { await session.addExercise(option, model: model, history: model.displayWorkouts) }
        pushSetEntry = true
    }
}

// MARK: - SetEntry

struct SetEntryView: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject var session: ActiveWorkoutSession
    let index: Int
    let total: Int
    var onFinishedAll: () -> Void

    @State private var side = 0 // 0 both, 1 left, 2 right
    @State private var warmupFirstSet = false

    private var exercise: ActiveExercise { session.exercises[index] }
    private var isLast: Bool { index == session.exercises.count - 1 }
    private var ordinal: Int { index - (session.exercises.count - total) + 1 }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(exercise.name).font(.system(size: 26, weight: .heavy)).lineLimit(2)
                    Text([exercise.muscleGroup, exercise.weightType.capitalized].compactMap { $0 }.joined(separator: " · "))
                        .font(.system(size: 14)).foregroundStyle(.secondary)
                }

                if let previous = exercise.previousSets.first {
                    HStack(spacing: 12) {
                        Image(systemName: "arrow.triangle.2.circlepath").foregroundStyle(QHAccent.primary)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Last time").font(.system(size: 13)).foregroundStyle(Color(uiColor: .darkGray))
                            Text(exercise.previousSets.joined(separator: " · ")).font(.system(size: 15, weight: .bold))
                        }
                        Spacer()
                        Button("+1 rep") { addRepToLastSet(from: previous) }
                            .font(.system(size: 14, weight: .semibold))
                            .padding(.horizontal, 12).frame(height: 36)
                            .foregroundStyle(.white)
                            .background(QHAccent.primary, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                    .padding(.horizontal, 14).padding(.vertical, 12)
                    .background(QHAccent.primaryTint, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                }

                VStack(spacing: 4) {
                    HStack {
                        Text("SET").frame(width: 52, alignment: .leading)
                        Text("KG (ADDED)").frame(maxWidth: .infinity)
                        Text("REPS").frame(maxWidth: .infinity)
                        Color.clear.frame(width: 32)
                    }
                    .font(.system(size: 11, weight: .bold)).foregroundStyle(.secondary)
                    ForEach(Array(exercise.sets.enumerated()), id: \.element.id) { setIndex, _ in
                        setRow(setIndex)
                    }
                    Button { session.addSet(exerciseIndex: index) } label: {
                        Text("+ Add set").font(.system(size: 15, weight: .semibold)).frame(maxWidth: .infinity).frame(height: 44)
                    }
                    .foregroundStyle(QHAccent.primaryTextOnTint)
                    .background(QHAccent.primaryTint, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .padding(.top, 4)
                }
                .padding(14)
                .background(Color(uiColor: .systemBackground), in: RoundedRectangle(cornerRadius: QHRadius.card, style: .continuous))

                VStack(alignment: .leading, spacing: 14) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Reps in reserve").font(.system(size: 14, weight: .semibold))
                        HStack(spacing: 6) {
                            ForEach(0...4, id: \.self) { value in
                                rirButton(value)
                            }
                        }
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Side").font(.system(size: 14, weight: .semibold))
                        HStack(spacing: 3) {
                            sideOption("Both", 0)
                            sideOption("Left", 1)
                            sideOption("Right", 2)
                        }
                        .padding(3)
                        .background(QHSurface.background, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Equipment base").font(.system(size: 15, weight: .semibold))
                            Text("Bar or machine weight, added to each set").font(.system(size: 13)).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text("0 kg").font(.system(size: 16, weight: .bold))
                    }
                    .padding(.top, 10).overlay(alignment: .top) { Divider() }
                    Toggle("First set is a warm-up", isOn: $warmupFirstSet)
                        .font(.system(size: 15, weight: .semibold))
                        .onChange(of: warmupFirstSet) { applyWarmup($0) }
                }
                .padding(14)
                .background(Color(uiColor: .systemBackground), in: RoundedRectangle(cornerRadius: QHRadius.card, style: .continuous))
            }
            .padding(16)
            .padding(.bottom, 100)
        }
        .background(QHSurface.background)
        .navigationTitle("Exercise \(max(1, ordinal)) of \(total)")
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom) {
            QHStickyBar {
                QHBigButton(title: isLast ? "Done" : "Next: \(nextName)", background: QHAccent.primary) {
                    if isLast { onFinishedAll() }
                }
            }
        }
        .task {
            if exercise.sets.isEmpty { session.addSet(exerciseIndex: index) }
        }
    }

    private var nextName: String {
        session.exercises.indices.contains(index + 1) ? session.exercises[index + 1].name : ""
    }

    private func setRow(_ setIndex: Int) -> some View {
        let set = exercise.sets[setIndex]
        return HStack(spacing: 10) {
            Text("\(setIndex + 1)").font(.system(size: 15, weight: .bold)).frame(width: 52, alignment: .leading)
            stepper(display: "\(Int(set.weightKg))", onDecrement: { update(setIndex) { $0.weightKg = max(0, $0.weightKg - 1) } }, onIncrement: { update(setIndex) { $0.weightKg += 1 } })
            stepper(display: "\(set.reps)", onDecrement: { update(setIndex) { $0.reps = max(0, $0.reps - 1) } }, onIncrement: { update(setIndex) { $0.reps += 1 } })
            Button { Task { await session.removeSet(exerciseIndex: index, setIndex: setIndex, model: model) } } label: {
                Image(systemName: "xmark").foregroundStyle(Color(uiColor: .systemRed))
            }
            .frame(width: 32, height: 32)
        }
        .padding(.top, 2)
    }

    private func stepper(display: String, onDecrement: @escaping () -> Void, onIncrement: @escaping () -> Void) -> some View {
        HStack(spacing: 0) {
            Button(action: onDecrement) { Text("−").font(.system(size: 20)).foregroundStyle(QHAccent.primary) }.frame(width: 36, height: 44)
            Text(display).font(.system(size: 17, weight: .bold)).frame(maxWidth: .infinity)
            Button(action: onIncrement) { Text("+").font(.system(size: 20)).foregroundStyle(QHAccent.primary) }.frame(width: 36, height: 44)
        }
        .background(QHSurface.background, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func rirButton(_ value: Int) -> some View {
        let isOn = exercise.sets.last?.rir == Double(value) || (value == 4 && (exercise.sets.last?.rir ?? -1) >= 4)
        return Button {
            guard let last = exercise.sets.indices.last else { return }
            update(last) { $0.rir = Double(value) }
        } label: {
            Text(value == 4 ? "4+" : "\(value)")
                .font(.system(size: 15, weight: isOn ? .bold : .semibold))
                .frame(maxWidth: .infinity).frame(height: 40)
        }
        .foregroundStyle(isOn ? .white : .primary)
        .background(isOn ? QHAccent.primary : QHSurface.background, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private func sideOption(_ title: String, _ value: Int) -> some View {
        Button {
            side = value
            for setIndex in exercise.sets.indices {
                update(setIndex) { $0.side = value == 0 ? nil : (value == 1 ? "left" : "right") }
            }
        } label: {
            Text(title).font(.system(size: 14, weight: .semibold)).frame(maxWidth: .infinity).frame(height: 36)
        }
        .foregroundStyle(side == value ? .primary : .secondary)
        .background(side == value ? Color(uiColor: .systemBackground) : .clear, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
    }

    private func addRepToLastSet(from previous: String) {
        guard let lastIndex = exercise.sets.indices.last else { return }
        let reps = Int(previous.split(separator: "×").last?.trimmingCharacters(in: .whitespaces) ?? "") ?? exercise.sets[lastIndex].reps
        update(lastIndex) { $0.reps = reps + 1 }
    }

    private func applyWarmup(_ isOn: Bool) {
        guard let first = exercise.sets.indices.first else { return }
        update(first) { $0.isWarmup = isOn }
    }

    private func update(_ setIndex: Int, _ change: (inout ActiveSetDraft) -> Void) {
        guard session.exercises.indices.contains(index), session.exercises[index].sets.indices.contains(setIndex) else { return }
        change(&session.exercises[index].sets[setIndex])
        Task { await session.commitSet(exerciseIndex: index, setIndex: setIndex, model: model) }
    }
}

// MARK: - ExerciseEditor

struct ExerciseEditorView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    var existing: TrainingExerciseOption?
    var onCreate: ((TrainingExerciseOption) -> Void)?

    @State private var name = ""
    @State private var weightType = "standard"
    @State private var saving = false

    private let weightTypes: [(id: String, label: String, hint: String)] = [
        ("standard", "Standard", "The weight you lift, e.g. 30 kg on the bar."),
        ("bodyweight", "Bodyweight", "Your body weight plus any added weight."),
        ("assisted", "Assisted", "Your body weight minus the machine assistance.")
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Name").font(.system(size: 13, weight: .semibold)).foregroundStyle(.secondary)
                    TextField("e.g. Incline Smith Machine Chest Press", text: $name)
                        .padding(.horizontal, 14).frame(height: 50)
                        .background(Color(uiColor: .systemBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .disabled(existing != nil)
                }

                VStack(alignment: .leading, spacing: 8) {
                    Text("How is the weight counted?").font(.system(size: 13, weight: .semibold)).foregroundStyle(.secondary)
                    ForEach(weightTypes, id: \.id) { type in
                        Button {
                            guard existing == nil else { return }
                            weightType = type.id
                        } label: {
                            HStack(spacing: 12) {
                                Circle()
                                    .strokeBorder(weightType == type.id ? QHAccent.primary : Color(uiColor: .systemGray3), lineWidth: weightType == type.id ? 7 : 2)
                                    .frame(width: 22, height: 22)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(type.label).font(.system(size: 15, weight: .bold)).foregroundStyle(.primary)
                                    Text(type.hint).font(.system(size: 13)).foregroundStyle(.secondary)
                                }
                                Spacer()
                            }
                            .padding(14)
                            .background(Color(uiColor: .systemBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                            .overlay {
                                RoundedRectangle(cornerRadius: 16, style: .continuous)
                                    .strokeBorder(weightType == type.id ? QHAccent.primary : .clear, lineWidth: 2)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }

                if existing != nil {
                    Text("Muscle group, equipment and Strava name aren't editable for existing exercises yet.")
                        .font(.system(size: 13)).foregroundStyle(.secondary)
                } else {
                    Text("Muscle group and a Strava name match can be set later, once this exercise appears in your library.")
                        .font(.system(size: 13)).foregroundStyle(.secondary)
                }
            }
            .padding(16)
        }
        .background(QHSurface.background)
        .navigationTitle(existing == nil ? "New exercise" : existing!.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if existing == nil {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        Task { await create() }
                    } label: {
                        if saving { ProgressView() } else { Text("Save").bold() }
                    }
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || saving)
                }
            }
        }
        .onAppear {
            if let existing { name = existing.name; weightType = existing.weightType }
        }
    }

    private func create() async {
        saving = true; defer { saving = false }
        if let created = await model.createTrainingCustomExercise(name: name.trimmingCharacters(in: .whitespaces), weightType: weightType) {
            onCreate?(created)
            dismiss()
        }
    }
}
