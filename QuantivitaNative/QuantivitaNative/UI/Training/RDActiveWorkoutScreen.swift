import SwiftUI

/// ActiveWorkout: header with start time + running timer, Apple Watch recording notice,
/// exercise card with set table (Set, Previous, kg, Reps, RIR — no checkmarks, long-press
/// to adjust), Add set, collapsed upcoming exercises, dashed Add exercise, bottom bar:
/// rest timer + Finish workout.
struct RDActiveWorkoutScreen: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject var session: ActiveWorkoutSession
    @Binding var path: NavigationPath
    @State private var showingAddExercise = false
    @State private var showingDiscardConfirm = false
    @State private var now = Date()

    private let timer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: RDSpacing.md) {
                appleWatchNotice
                if let error = session.error { RDUnavailableNotice(text: error) }
                ForEach(Array(session.exercises.enumerated()), id: \.element.id) { index, exercise in
                    if index == 0 {
                        activeExerciseCard(exercise, index: index)
                    } else {
                        upcomingRow(exercise)
                    }
                }
                Button { showingAddExercise = true } label: {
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
            .padding(.bottom, 110)
        }
        .background(RDColor.background)
        .navigationBarBackButtonHidden(true)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button { path.removeLast(path.count) } label: { Image(systemName: "chevron.left") }
                    .accessibilityLabel("Back to Today")
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button { showingAddExercise = true } label: { Image(systemName: "plus") }
                    .accessibilityLabel("Add exercise")
            }
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button(role: .destructive) { showingDiscardConfirm = true } label: {
                        Label("Discard workout", systemImage: "trash")
                    }
                } label: { Image(systemName: "ellipsis.circle") }
                    .accessibilityLabel("More")
            }
        }
        .confirmationDialog("Discard this workout?", isPresented: $showingDiscardConfirm, titleVisibility: .visible) {
            Button("Discard workout", role: .destructive) {
                Task {
                    if await session.discard(model: model) { path.removeLast(path.count) }
                }
            }
            Button("Keep training", role: .cancel) {}
        } message: {
            Text("This removes it entirely — nothing is kept.")
        }
        .safeAreaInset(edge: .top) {
            HStack(alignment: .lastTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Started \(session.startedAt.formatted(date: .omitted, time: .shortened))").font(RDFont.captionBold()).foregroundStyle(RDColor.muted)
                    Text(session.workout?.title ?? "Workout").font(RDFont.title()).foregroundStyle(RDColor.ink).rdTightTracking()
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    Text(elapsedLabel).font(.system(size: 28, weight: .heavy)).foregroundStyle(RDColor.primary).monospacedDigit()
                    Text("\(session.totalSetsLogged) sets logged").font(RDFont.caption()).foregroundStyle(RDColor.muted)
                }
            }
            .padding(.horizontal, RDSpacing.lg).padding(.top, RDSpacing.sm).padding(.bottom, RDSpacing.xs)
            .background(RDColor.background)
        }
        .safeAreaInset(edge: .bottom) {
            RDBottomActionBar {
                HStack(spacing: RDSpacing.md) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("REST").font(.system(size: 11, weight: .semibold)).foregroundStyle(RDColor.muted)
                        Text(restLabel).font(.system(size: 18, weight: .heavy)).foregroundStyle(RDColor.ink).monospacedDigit()
                    }
                    .padding(.horizontal, RDSpacing.lg).frame(height: RDMetrics.primaryButtonHeight)
                    .background(RDColor.background, in: RoundedRectangle(cornerRadius: RDRadius.control, style: .continuous))
                    .onTapGesture { session.startRest() }
                    RDButton(title: "Finish workout", systemImage: "checkmark", style: .primary, size: .large) {
                        path.append(RDTrainingRoute.finish)
                    }
                }
            }
        }
        .onReceive(timer) { now = $0 }
        .sheet(isPresented: $showingAddExercise) { RDAddExerciseScreen(session: session) }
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
        HStack(spacing: RDSpacing.md) {
            Image(systemName: "heart.fill").foregroundStyle(RDColor.health)
            Text("Recording on Apple Watch too? It'll link automatically when you finish").font(RDFont.caption()).foregroundStyle(RDColor.mutedAlt)
        }
        .padding(.horizontal, RDSpacing.md).padding(.vertical, RDSpacing.sm)
        .background(RDColor.surface, in: RoundedRectangle(cornerRadius: RDRadius.row, style: .continuous))
    }

    private func upcomingRow(_ exercise: ActiveExercise) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(exercise.name).font(RDFont.headline()).foregroundStyle(RDColor.ink)
                Text("\(exercise.sets.count) set\(exercise.sets.count == 1 ? "" : "s") planned" + (exercise.previousSets.first.map { " · last \($0)" } ?? ""))
                    .font(RDFont.caption()).foregroundStyle(RDColor.muted)
            }
            Spacer()
            Image(systemName: "chevron.down").foregroundStyle(RDColor.muted)
        }
        .padding(RDSpacing.md)
        .background(RDColor.surface, in: RoundedRectangle(cornerRadius: RDRadius.card, style: .continuous))
    }

    private func activeExerciseCard(_ exercise: ActiveExercise, index: Int) -> some View {
        RDCard {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(exercise.name).font(RDFont.headline()).foregroundStyle(RDColor.ink)
                    Text([exercise.muscleGroup, exercise.weightType.capitalized].compactMap { $0 }.joined(separator: " · "))
                        .font(RDFont.caption()).foregroundStyle(RDColor.muted)
                }
                Spacer()
            }
            HStack(spacing: RDSpacing.sm) {
                header("Set", width: 36)
                header("Previous", width: nil, align: .leading)
                header("kg", width: 64)
                header("Reps", width: 56)
                header("RIR", width: 52)
            }
            ForEach(Array(exercise.sets.enumerated()), id: \.element.id) { setIndex, _ in
                setRow(exerciseIndex: index, setIndex: setIndex, previous: exercise.previousSets.indices.contains(setIndex) ? exercise.previousSets[setIndex] : nil)
            }
            RDButton(title: "Add set", systemImage: "plus", style: .tint, size: .compact) { session.addSet(exerciseIndex: index) }
        }
    }

    private func header(_ title: String, width: CGFloat?, align: HorizontalAlignment = .center) -> some View {
        Text(title.uppercased())
            .font(.system(size: 11, weight: .bold)).foregroundStyle(RDColor.muted)
            .frame(width: width, alignment: align == .center ? .center : .leading)
    }

    private func setRow(exerciseIndex: Int, setIndex: Int, previous: String?) -> some View {
        let set = session.exercises[exerciseIndex].sets[setIndex]
        return HStack(spacing: RDSpacing.sm) {
            Text("\(setIndex + 1)").font(RDFont.bodyBold()).foregroundStyle(RDColor.mutedAlt).frame(width: 36)
            Text(previous ?? "—").font(RDFont.caption()).foregroundStyle(RDColor.muted).frame(maxWidth: .infinity, alignment: .leading)
            cell("\(Int(set.weightKg))", width: 64)
            cell("\(set.reps)", width: 56)
            cell(set.rir.map { $0.formatted(.number.precision(.fractionLength(0...1))) } ?? "–", width: 52)
        }
        .padding(.top, RDSpacing.xs)
        .overlay(alignment: .top) { RDRowDivider() }
        .contextMenu {
            stepButton("−1 kg") { update(exerciseIndex: exerciseIndex, setIndex: setIndex) { $0.weightKg = max(0, $0.weightKg - 1) } }
            stepButton("+1 kg") { update(exerciseIndex: exerciseIndex, setIndex: setIndex) { $0.weightKg += 1 } }
            stepButton("−1 rep") { update(exerciseIndex: exerciseIndex, setIndex: setIndex) { $0.reps = max(0, $0.reps - 1) } }
            stepButton("+1 rep") { update(exerciseIndex: exerciseIndex, setIndex: setIndex) { $0.reps += 1 } }
            Button(role: .destructive) { Task { await session.removeSet(exerciseIndex: exerciseIndex, setIndex: setIndex, model: model) } } label: { Label("Remove set", systemImage: "trash") }
        }
    }

    private func cell(_ text: String, width: CGFloat) -> some View {
        Text(text).font(.system(size: 16, weight: .bold)).foregroundStyle(RDColor.ink)
            .frame(width: width, height: 40)
            .background(RDColor.background, in: RoundedRectangle(cornerRadius: RDRadius.chip, style: .continuous))
    }

    private func stepButton(_ title: String, action: @escaping () -> Void) -> some View { Button(title, action: action) }

    private func update(exerciseIndex: Int, setIndex: Int, _ change: (inout ActiveSetDraft) -> Void) {
        guard session.exercises.indices.contains(exerciseIndex), session.exercises[exerciseIndex].sets.indices.contains(setIndex) else { return }
        change(&session.exercises[exerciseIndex].sets[setIndex])
        Task { await session.commitSet(exerciseIndex: exerciseIndex, setIndex: setIndex, model: model) }
    }
}
