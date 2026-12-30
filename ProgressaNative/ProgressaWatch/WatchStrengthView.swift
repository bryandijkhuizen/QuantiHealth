import SwiftUI

struct WatchStrengthView: View {
    @ObservedObject var model: WatchSessionModel
    @ObservedObject var rest: RestTimer
    let workout: WatchActiveWorkout
    @State private var confirmsFinish = false

    private var rules: SetFieldRules { SetFieldRules(usesPounds: model.usesPounds) }

    var body: some View {
        NavigationStack {
            List {
                header.listRowBackground(Color.clear).listRowInsets(EdgeInsets())
                WatchRestRow(rest: rest)
                ForEach(workout.exercises) { exercise in NavigationLink(value: exercise.id) { row(exercise) } }
                NavigationLink { WatchExercisePicker(model: model) } label: { Label("Add exercise", systemImage: "plus") }
                if !model.isRecordingWorkout {
                    Button { Task { await model.recordHere() } } label: { Label("Measure heart rate", systemImage: "heart.fill") }.disabled(model.isStarting)
                }
                Button { confirmsFinish = true } label: { Label("Finish workout", systemImage: "checkmark").foregroundStyle(WatchColor.accent) }
                if model.pendingCount > 0 { WatchPendingLabel(count: model.pendingCount) }
            }
            .navigationTitle(workout.title)
            .navigationDestination(for: String.self) { WatchExerciseView(model: model, rest: rest, blockId: $0) }
            .confirmationDialog("Finish workout?", isPresented: $confirmsFinish) {
                Button("Finish") { Task { await model.finish() } }
                Button("Keep training", role: .cancel) {}
            } message: {
                if workout.unloggedSets > 0 { Text("\(workout.unloggedSets) set\(workout.unloggedSets == 1 ? "" : "s") on your iPhone \(workout.unloggedSets == 1 ? "is" : "are") not logged and will be left out.") }
            }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(workout.startedAt, style: .timer).font(.display(34, relativeTo: .largeTitle)).lineLimit(1).minimumScaleFactor(0.6)
            HStack(spacing: 14) {
                WatchMetric(value: WatchText.heartRate(model.live), unit: "bpm", systemImage: "heart.fill", color: WatchColor.heart)
                WatchMetric(value: WatchText.energy(model.live?.energyKcal), unit: "kcal")
            }
        }.padding(.horizontal, 4)
    }

    private func row(_ exercise: WatchExercise) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(exercise.name).font(.headline).lineLimit(2)
            Text(exercise.sets.last.map { "\(exercise.sets.count) set\(exercise.sets.count == 1 ? "" : "s") · \(WatchText.set($0.values, rules))" } ?? "No sets yet")
                .font(.caption2).foregroundStyle(WatchColor.muted)
        }
    }
}

struct WatchRestRow: View {
    @ObservedObject var rest: RestTimer

    var body: some View {
        if let countdown = rest.countdown {
            VStack(spacing: 6) {
                HStack {
                    Image(systemName: "timer").accessibilityHidden(true)
                    WatchRestClock(countdown: countdown)
                    Spacer()
                    Button("Skip") { rest.stop() }.font(.headline).buttonStyle(.plain).padding(.vertical, 6).padding(.leading, 12).contentShape(Rectangle())
                }
                HStack {
                    Button("−15 s") { rest.add(-15) }.frame(maxWidth: .infinity)
                    Button("+15 s") { rest.add(15) }.frame(maxWidth: .infinity)
                }.buttonStyle(.bordered).font(.footnote.weight(.semibold))
            }
            .foregroundStyle(WatchColor.accent).padding(.vertical, 6)
            .listRowBackground(RoundedRectangle(cornerRadius: 22).fill(WatchColor.accent.opacity(0.18)))
        } else {
            Button { rest.start() } label: { Label("Rest \(RestCountdown.text(rest.settings.seconds))", systemImage: "timer") }
        }
    }
}

struct WatchExerciseView: View {
    @ObservedObject var model: WatchSessionModel
    @ObservedObject var rest: RestTimer
    let blockId: String
    @State private var entry: WatchSetEntry?

    private var rules: SetFieldRules { SetFieldRules(usesPounds: model.usesPounds) }

    var body: some View {
        if let exercise = model.workout?.exercises.first(where: { $0.id == blockId }) {
            List {
                Button { entry = WatchSetEntry(exercise: exercise) } label: { Label("Log set \(exercise.sets.count + 1)", systemImage: "plus") }
                    .buttonStyle(WatchPrimaryButton()).listRowBackground(Color.clear).listRowInsets(EdgeInsets())
                if rest.countdown != nil { WatchRestRow(rest: rest) }
                if !exercise.sets.isEmpty {
                    Section("Sets") {
                        ForEach(Array(exercise.sets.enumerated()), id: \.element.id) { index, set in
                            Button { entry = WatchSetEntry(exercise: exercise, set: set, number: index + 1) } label: { row(set, index + 1) }
                                .swipeActions { Button("Delete", systemImage: "trash", role: .destructive) { model.deleteSet(set.id, in: blockId) } }
                        }
                    }
                }
                if !exercise.previous.isEmpty {
                    Section("Last time") {
                        ForEach(Array(exercise.previous.enumerated()), id: \.offset) { index, values in
                            HStack {
                                Text("\(index + 1)").foregroundStyle(WatchColor.muted)
                                Text(WatchText.set(values, rules))
                            }.font(.footnote).listRowBackground(Color.clear)
                        }
                    }
                }
            }
            .navigationTitle(exercise.name)
            .sheet(item: $entry) { WatchSetEntryView(model: model, entry: $0) }
        } else {
            Text("This exercise is no longer in the workout.").font(.footnote).foregroundStyle(WatchColor.muted)
        }
    }

    private func row(_ set: WatchSet, _ number: Int) -> some View {
        HStack {
            Text(set.values.isWarmup ? "W" : "\(number)").font(.display(16)).foregroundStyle(set.values.isWarmup ? WatchColor.warning : WatchColor.muted).frame(width: 20)
            VStack(alignment: .leading, spacing: 1) {
                Text(WatchText.set(set.values, rules)).font(.headline)
                if let rir = set.values.rir { Text("RIR \(rules.format(rir))").font(.caption2).foregroundStyle(WatchColor.muted) }
            }
        }.accessibilityElement(children: .combine)
    }
}

/// What the entry screen is about: a new set, or one that is there already.
struct WatchSetEntry: Identifiable {
    let id = UUID()
    let exercise: WatchExercise
    var set: WatchSet?
    let number: Int
    var values: SetValues

    init(exercise: WatchExercise, set: WatchSet? = nil, number: Int? = nil) {
        self.exercise = exercise
        self.set = set
        self.number = number ?? exercise.sets.count + 1
        values = set?.values ?? exercise.nextValues
    }
}

struct WatchSetEntryView: View {
    @ObservedObject var model: WatchSessionModel
    @State var entry: WatchSetEntry
    @State private var field = SetFieldKind.weight
    @State private var crown = 0.0
    @State private var crownUsed = 0
    @FocusState private var isFocused: Bool
    @Environment(\.dismiss) private var dismiss

    private var rules: SetFieldRules { SetFieldRules(usesPounds: model.usesPounds) }

    var body: some View {
        ScrollView {
            VStack(spacing: 6) {
                VStack(spacing: 6) {
                    HStack(spacing: 6) {
                        tile(.weight, entry.exercise.weightType == .bodyweight ? "+\(rules.weightUnit)" : rules.weightUnit)
                        tile(.reps, "reps")
                        tile(.rir, "RIR")
                    }
                    HStack(spacing: 6) {
                        Button { step(-1) } label: { Image(systemName: "minus") }.accessibilityLabel("Less")
                        Button { step(1) } label: { Image(systemName: "plus") }.accessibilityLabel("More")
                    }.buttonStyle(WatchSecondaryButton())
                }
                .focusable().focused($isFocused)
                .digitalCrownRotation($crown, from: -100_000, through: 100_000, by: 1, sensitivity: .medium, isContinuous: false, isHapticFeedbackEnabled: model.settings.hapticsEnabled)
                .onChange(of: crown) { _, value in
                    let turned = Int(value.rounded()) - crownUsed
                    guard turned != 0 else { return }
                    crownUsed += turned
                    step(turned)
                }
                Button(entry.set == nil ? "Log set" : "Save") { save() }.buttonStyle(WatchPrimaryButton()).disabled(!entry.values.canBeLogged)
                if let last = previous { Text("Last time \(WatchText.set(last, rules))").font(.caption2).foregroundStyle(WatchColor.muted) }
                Toggle("Warm-up", isOn: $entry.values.isWarmup).font(.footnote).padding(.horizontal, 8).padding(.top, 4)
                if let set = entry.set {
                    Button("Delete set") { model.deleteSet(set.id, in: entry.exercise.id); dismiss() }.buttonStyle(WatchSecondaryButton(color: WatchColor.danger))
                }
            }
        }
        .navigationTitle("Set \(entry.number)")
        .onAppear { isFocused = true }
    }

    private var previous: SetValues? {
        let index = entry.number - 1
        return entry.exercise.previous.indices.contains(index) ? entry.exercise.previous[index] : nil
    }

    private func tile(_ kind: SetFieldKind, _ unit: String) -> some View {
        let text = rules.text(kind, of: entry.values)
        return Button { field = kind; isFocused = true } label: {
            VStack(spacing: 0) {
                Text(text.isEmpty ? "–" : text).font(.display(24)).lineLimit(1).minimumScaleFactor(0.5)
                Text(unit).font(.caption2)
            }
            .foregroundStyle(field == kind ? WatchColor.onAccent : WatchColor.ink)
            .frame(maxWidth: .infinity, minHeight: 52)
            .background(field == kind ? WatchColor.accent : WatchColor.surface, in: RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain).accessibilityLabel("\(unit) \(text)").accessibilityAddTraits(field == kind ? .isSelected : [])
    }

    private func step(_ count: Int) { entry.values = model.settings.stepped(entry.values, field, by: count, rules: rules) }

    private func save() {
        if let set = entry.set { model.editSet(set.id, in: entry.exercise.id, to: entry.values) } else { model.logSet(entry.values, in: entry.exercise.id) }
        dismiss()
    }
}

struct WatchExercisePicker: View {
    @ObservedObject var model: WatchSessionModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        List {
            ForEach(model.phone.recentExercises) { exercise in
                Button { model.addExercise(exercise); dismiss() } label: {
                    VStack(alignment: .leading) {
                        Text(exercise.name).font(.headline)
                        if let group = exercise.muscleGroup { Text(group.capitalized).font(.caption2).foregroundStyle(WatchColor.muted) }
                    }
                }
            }
            Text(model.phone.recentExercises.isEmpty ? "Exercises you have done before show up here. Add others on your iPhone." : "Add other exercises on your iPhone.")
                .font(.caption2).foregroundStyle(WatchColor.muted).listRowBackground(Color.clear)
        }
        .navigationTitle("Add exercise")
    }
}
