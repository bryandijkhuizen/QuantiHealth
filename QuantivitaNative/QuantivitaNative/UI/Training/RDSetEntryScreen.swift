import SwiftUI

/// SetEntry: exercise name + meta, "Last time" card with +1 rep shortcut, set rows with
/// −/+ steppers for kg (added) and reps, RIR picker 0–4+, Side (Both/Left/Right),
/// equipment base (display-only — no write API for it yet), warm-up toggle, button
/// "Next: <exercise>".
struct RDSetEntryScreen: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject var session: ActiveWorkoutSession
    let index: Int
    let total: Int
    var onFinishedAll: () -> Void

    @State private var side = 0 // 0 both, 1 left, 2 right
    @State private var warmupFirstSet = false
    @State private var pushNext = false

    private var exercise: ActiveExercise { session.exercises[index] }
    private var isLast: Bool { index == session.exercises.count - 1 }
    private var ordinal: Int { index - (session.exercises.count - total) + 1 }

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
                        Text("KG (ADDED)").frame(maxWidth: .infinity)
                        Text("REPS").frame(maxWidth: .infinity)
                        Color.clear.frame(width: 32)
                    }
                    .font(.system(size: 11, weight: .bold)).foregroundStyle(RDColor.muted)
                    ForEach(Array(exercise.sets.enumerated()), id: \.element.id) { setIndex, _ in setRow(setIndex) }
                    RDButton(title: "+ Add set", style: .tint, size: .compact) { session.addSet(exerciseIndex: index) }
                }

                RDCard {
                    VStack(alignment: .leading, spacing: RDSpacing.sm) {
                        Text("Reps in reserve").font(RDFont.bodyBold()).foregroundStyle(RDColor.ink)
                        HStack(spacing: RDSpacing.sm) { ForEach(0...4, id: \.self) { rirButton($0) } }
                    }
                    VStack(alignment: .leading, spacing: RDSpacing.sm) {
                        Text("Side").font(RDFont.bodyBold()).foregroundStyle(RDColor.ink)
                        RDSegmentedControl(options: [(value: 0, title: "Both"), (value: 1, title: "Left"), (value: 2, title: "Right")], selection: $side)
                            .onChange(of: side) { newValue in
                                for setIndex in exercise.sets.indices {
                                    update(setIndex) { $0.side = newValue == 0 ? nil : (newValue == 1 ? "left" : "right") }
                                }
                            }
                    }
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Equipment base").font(RDFont.bodyBold()).foregroundStyle(RDColor.ink)
                            Text("Bar or machine weight, added to each set").font(RDFont.caption()).foregroundStyle(RDColor.muted)
                        }
                        Spacer()
                        Text("0 kg").font(RDFont.bodyBold()).foregroundStyle(RDColor.ink)
                    }
                    .padding(.top, RDSpacing.sm)
                    .overlay(alignment: .top) { RDRowDivider() }
                    Toggle("First set is a warm-up", isOn: $warmupFirstSet)
                        .font(RDFont.bodyBold())
                        .tint(RDColor.primary)
                        .onChange(of: warmupFirstSet) { applyWarmup($0) }
                }
            }
            .padding(.horizontal, RDSpacing.lg)
            .padding(.vertical, RDSpacing.md)
            .padding(.bottom, 100)
        }
        .background(RDColor.background)
        .navigationTitle("Exercise \(max(1, ordinal)) of \(total)")
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom) {
            RDBottomActionBar {
                RDButton(title: isLast ? "Done" : "Next: \(nextName)", style: .primary, size: .large) {
                    if isLast { onFinishedAll() } else { pushNext = true }
                }
            }
        }
        .task { if exercise.sets.isEmpty { session.addSet(exerciseIndex: index) } }
        .navigationDestination(isPresented: $pushNext) {
            RDSetEntryScreen(session: session, index: index + 1, total: total, onFinishedAll: onFinishedAll)
        }
    }

    private var nextName: String { session.exercises.indices.contains(index + 1) ? session.exercises[index + 1].name : "" }

    private func setRow(_ setIndex: Int) -> some View {
        let set = exercise.sets[setIndex]
        return HStack(spacing: RDSpacing.md) {
            Text("\(setIndex + 1)").font(RDFont.bodyBold()).foregroundStyle(RDColor.ink).frame(width: 52, alignment: .leading)
            RDStepper(value: "\(Int(set.weightKg))", label: "kg",
                      onDecrement: { update(setIndex) { $0.weightKg = max(0, $0.weightKg - 1) } },
                      onIncrement: { update(setIndex) { $0.weightKg += 1 } })
            RDStepper(value: "\(set.reps)", label: "reps",
                      onDecrement: { update(setIndex) { $0.reps = max(0, $0.reps - 1) } },
                      onIncrement: { update(setIndex) { $0.reps += 1 } })
            Button { Task { await session.removeSet(exerciseIndex: index, setIndex: setIndex, model: model) } } label: {
                Image(systemName: "xmark").foregroundStyle(RDColor.destructive)
            }
            .frame(width: 32, height: 32)
        }
        .padding(.top, 2)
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
        .foregroundStyle(isOn ? .white : RDColor.ink)
        .background(isOn ? RDColor.primary : RDColor.background, in: RoundedRectangle(cornerRadius: RDRadius.chip, style: .continuous))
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
