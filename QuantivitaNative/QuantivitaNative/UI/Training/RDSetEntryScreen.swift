import SwiftUI

private struct SetSheetTarget: Identifiable {
    let id = UUID()
    let setIndex: Int? // nil = adding a new set
}

/// SetEntry: exercise name + meta, "Last time" card with +1 rep shortcut, set rows with
/// kg/reps editable in place and a tap-to-edit RIR cell, "+ Add set" opens the same sheet
/// used to edit a set (weight, reps, RIR, side, warm-up, all filled in up front), button
/// "Add to workout" — one exercise at a time (AddExercise is single-select: adding an
/// exercise opens straight here, and this always goes back to the workout rather than
/// chaining into the next exercise).
struct RDSetEntryScreen: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject var session: ActiveWorkoutSession
    let index: Int
    var onAddedToWorkout: () -> Void

    @State private var presentingSet: SetSheetTarget?

    // index is fixed for this screen's whole lifetime, but exercises can still shrink out
    // from under it (Discard workout, or removing this exercise's last set) while this
    // screen hasn't been torn down yet — same stale-index crash as RDActiveWorkoutScreen's
    // weightBinding (TestFlight build 57: "Index out of range" in a Binding getter right
    // after a reset()). A direct session.exercises[index] traps; fall back to a harmless
    // placeholder for that one frame instead.
    private var exercise: ActiveExercise {
        session.exercise(at: index) ?? ActiveExercise(id: "", exerciseId: "", name: "", weightType: "standard", sortOrder: 0)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: RDSpacing.md) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(exercise.name).font(.system(size: 26, weight: .heavy)).foregroundStyle(RDColor.ink).lineLimit(2)
                    Text([exercise.muscleGroup, exercise.weightType.capitalized].compactMap { $0 }.joined(separator: " · "))
                        .font(RDFont.body()).foregroundStyle(RDColor.muted)
                }
                .padding(.top, RDSpacing.xs)

                if let previous = exercise.previousSets.first {
                    HStack(spacing: RDSpacing.md) {
                        Image(systemName: "arrow.triangle.2.circlepath").foregroundStyle(RDColor.primary)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Last time").font(RDFont.caption()).foregroundStyle(RDColor.mutedAlt)
                            Text(exercise.previousSets.joined(separator: " · ")).font(RDFont.bodyBold()).foregroundStyle(RDColor.ink)
                        }
                        Spacer()
                        Button("+1 rep") { addRepToLastSet(from: previous) }
                            .font(RDFont.bodyBold())
                            .padding(.horizontal, RDSpacing.md).frame(height: 36)
                            .foregroundStyle(.white)
                            .background(RDColor.primary, in: RoundedRectangle(cornerRadius: RDRadius.chip, style: .continuous))
                    }
                    .padding(.horizontal, RDSpacing.md).padding(.vertical, RDSpacing.md)
                    .background(RDColor.primaryTint, in: RoundedRectangle(cornerRadius: RDRadius.card, style: .continuous))
                }

                RDCard {
                    HStack {
                        Text("SET").frame(width: 52, alignment: .leading)
                        Text("KG").frame(maxWidth: .infinity)
                        Text("REPS").frame(maxWidth: .infinity)
                        Text("RIR").frame(width: 52)
                        Color.clear.frame(width: 32)
                    }
                    .font(.system(size: 11, weight: .bold)).foregroundStyle(RDColor.muted)
                    ForEach(Array(exercise.sets.enumerated()), id: \.element.id) { setIndex, _ in setRow(setIndex) }
                    RDButton(title: "+ Add set", style: .tint, size: .compact) { presentingSet = SetSheetTarget(setIndex: nil) }
                }
            }
            .padding(.horizontal, RDSpacing.lg)
            .padding(.vertical, RDSpacing.md)
            .padding(.bottom, 100)
        }
        .background(RDColor.background)
        .navigationTitle(exercise.name)
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom) {
            RDBottomActionBar {
                RDButton(title: "Add to workout", style: .primary, size: .large) { onAddedToWorkout() }
            }
        }
        .task { if exercise.sets.isEmpty { presentingSet = SetSheetTarget(setIndex: nil) } }
        .sheet(item: $presentingSet) { target in
            if let setIndex = target.setIndex, exercise.sets.indices.contains(setIndex) {
                let set = exercise.sets[setIndex]
                RDSetDetailSheet(isEditing: true, weightKg: set.weightKg, reps: set.reps, rir: set.rir,
                                  side: set.side == "left" ? 1 : (set.side == "right" ? 2 : 0), isWarmup: set.isWarmup) { weightKg, reps, rir, side, isWarmup in
                    update(setIndex) { $0.weightKg = weightKg; $0.reps = reps; $0.rir = rir; $0.side = side; $0.isWarmup = isWarmup }
                }
            } else {
                let defaults = defaultsForNewSet()
                RDSetDetailSheet(isEditing: false, weightKg: defaults.weightKg, reps: defaults.reps, rir: defaults.rir,
                                  side: defaults.side, isWarmup: exercise.sets.isEmpty) { weightKg, reps, rir, side, isWarmup in
                    Task { await session.addSet(exerciseIndex: index, weightKg: weightKg, reps: reps, rir: rir, side: side, isWarmup: isWarmup, model: model) }
                }
            }
        }
    }

    private func defaultsForNewSet() -> (weightKg: Double, reps: Int, rir: Double?, side: Int) {
        if let last = exercise.sets.last {
            return (last.weightKg, last.reps, last.rir, last.side == "left" ? 1 : (last.side == "right" ? 2 : 0))
        }
        if let previous = exercise.previousSets.first {
            let parts = previous.split(separator: "×").map { $0.trimmingCharacters(in: .whitespaces) }
            return (Double(parts.first ?? "") ?? 0, Int(parts.count > 1 ? parts[1] : "") ?? 0, nil, 0)
        }
        return (0, 0, nil, 0)
    }

    private func setRow(_ setIndex: Int) -> some View {
        let set = exercise.sets.indices.contains(setIndex) ? exercise.sets[setIndex] : ActiveSetDraft()
        return HStack(spacing: RDSpacing.md) {
            Text("\(setIndex + 1)").font(RDFont.bodyBold()).foregroundStyle(RDColor.ink).frame(width: 52, alignment: .leading)
            numberField(weightBinding(setIndex))
            numberField(repsBinding(setIndex))
            Button { presentingSet = SetSheetTarget(setIndex: setIndex) } label: {
                Text(set.rir.map { $0.formatted(.number.precision(.fractionLength(0...1))) } ?? "–")
                    .font(.system(size: 16, weight: .bold)).foregroundStyle(RDColor.ink)
                    .frame(width: 52, height: 44)
                    .background(RDColor.background, in: RoundedRectangle(cornerRadius: RDRadius.control, style: .continuous))
            }
            Button { Task { await session.removeSet(exerciseIndex: index, setIndex: setIndex, model: model) } } label: {
                Image(systemName: "xmark").foregroundStyle(RDColor.destructive)
            }
            .frame(width: 32, height: 32)
        }
        .padding(.top, 2)
    }

    private func weightBinding(_ setIndex: Int) -> Binding<Double> {
        Binding(
            // Same stale-index risk as RDActiveWorkoutScreen's weightBinding: this closure
            // can be re-invoked after exercise.sets has already shrunk, in the same render
            // pass that's about to remove this row.
            get: { session.set(exerciseIndex: index, setIndex: setIndex)?.weightKg ?? 0 },
            set: { newValue in update(setIndex) { $0.weightKg = safeWeightKg(newValue) } }
        )
    }

    private func repsBinding(_ setIndex: Int) -> Binding<Double> {
        Binding(get: { Double(session.set(exerciseIndex: index, setIndex: setIndex)?.reps ?? 0) }, set: { newValue in update(setIndex) { $0.reps = safeRepsCount(newValue) } })
    }

    private func numberField(_ value: Binding<Double>) -> some View {
        TextField("0", value: value, format: .number)
            .keyboardType(.decimalPad)
            .multilineTextAlignment(.center)
            .font(RDFont.headline()).foregroundStyle(RDColor.ink)
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(RDColor.background, in: RoundedRectangle(cornerRadius: RDRadius.control, style: .continuous))
    }

    private func addRepToLastSet(from previous: String) {
        guard let lastIndex = exercise.sets.indices.last else { return }
        let reps = Int(previous.split(separator: "×").last?.trimmingCharacters(in: .whitespaces) ?? "") ?? exercise.sets[lastIndex].reps
        update(lastIndex) { $0.reps = reps + 1 }
    }

    private func update(_ setIndex: Int, _ change: (inout ActiveSetDraft) -> Void) {
        guard session.exercises.indices.contains(index), session.exercises[index].sets.indices.contains(setIndex) else { return }
        change(&session.exercises[index].sets[setIndex])
        Task { await session.commitSet(exerciseIndex: index, setIndex: setIndex, model: model) }
    }
}
