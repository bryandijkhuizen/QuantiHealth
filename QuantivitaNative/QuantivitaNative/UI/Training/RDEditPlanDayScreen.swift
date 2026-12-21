import SwiftUI

/// Training > Plans > New plan > Edit plan day (docs/design/plans/screens/EditPlanDay.dc.html).
/// Presented as a sheet over RDNewPlanScreen, editing one template day in place via `$day` — the
/// caller is responsible for propagating that template across every week (NewPlan's days
/// "repeat every week" by design; per-week divergence is an RDPlanDetailScreen/MCP-only
/// capability the data model supports but this basic creation wizard doesn't expose).
/// Design deviation: the mock's compact Sets/Reps/RIR number boxes imply a wheel picker on tap;
/// built here as plain +/− steppers instead, which is less visually faithful but fully usable.
struct RDEditPlanDayScreen: View {
    @EnvironmentObject private var model: AppModel
    @Binding var day: PlanDay
    let dayNumber: Int
    let totalDays: Int
    @Environment(\.dismiss) private var dismiss

    @State private var showExercisePicker = false
    @State private var showCopyFromWorkout = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: RDSpacing.md) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Day name").font(RDFont.captionBold()).foregroundStyle(RDColor.muted)
                        TextField("e.g. Legs", text: $day.name)
                            .font(RDFont.headline()).foregroundStyle(RDColor.ink)
                            .padding(.horizontal, 14).frame(height: 50)
                            .background(RDColor.surface, in: RoundedRectangle(cornerRadius: RDRadius.control, style: .continuous))
                    }

                    Button { showCopyFromWorkout = true } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "arrow.triangle.2.circlepath").foregroundStyle(RDColor.primaryText)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Copy from a past workout").font(RDFont.bodyBold()).foregroundStyle(RDColor.ink)
                                Text("Takes the exercises, not the logged sets").font(RDFont.caption()).foregroundStyle(RDColor.muted)
                            }
                            Spacer()
                            Image(systemName: "chevron.right").font(RDFont.sized(13, .bold)).foregroundStyle(RDColor.muted)
                        }
                        .padding(RDSpacing.md)
                        .background(RDColor.surface, in: RoundedRectangle(cornerRadius: RDRadius.row, style: .continuous))
                    }
                    .buttonStyle(.plain)

                    HStack {
                        Text("Exercises").font(RDFont.headline()).foregroundStyle(RDColor.ink)
                        Spacer()
                    }

                    ForEach($day.exercises) { $exercise in
                        exerciseRow($exercise)
                    }

                    Button { showExercisePicker = true } label: {
                        Text("+ Add exercise")
                            .font(RDFont.bodyBold()).foregroundStyle(RDColor.primaryTintText)
                            .frame(maxWidth: .infinity).frame(height: RDMetrics.secondaryButtonHeight)
                            .overlay(RoundedRectangle(cornerRadius: RDRadius.control, style: .continuous).strokeBorder(RDColor.dashedBorder, style: StrokeStyle(lineWidth: 2, dash: [6, 4])))
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, RDSpacing.lg)
                .padding(.vertical, RDSpacing.md)
                .padding(.bottom, 130)
            }
            .background(RDColor.background)
            .navigationTitle("Day \(dayNumber) of \(totalDays)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
            .safeAreaInset(edge: .bottom) {
                Button {
                    dismiss()
                } label: {
                    Text("Done · \(day.exercises.count) exercise\(day.exercises.count == 1 ? "" : "s")")
                        .font(RDFont.headline()).foregroundStyle(RDColor.surface)
                        .frame(maxWidth: .infinity).frame(height: RDMetrics.primaryButtonHeight)
                        .background(RDColor.primary, in: RoundedRectangle(cornerRadius: RDRadius.control, style: .continuous))
                }
                .padding(.horizontal, RDSpacing.lg)
                .padding(.vertical, RDSpacing.sm)
                .background(RDColor.hudPanel).background(.ultraThinMaterial)
            }
            .sheet(isPresented: $showExercisePicker) {
                RDExercisePickerSheet { option in
                    day.exercises.append(PlannedExercise(id: UUID().uuidString, order: day.exercises.count, exerciseName: option.name, targetSets: 3, repRangeLow: 8, repRangeHigh: 10, targetRIR: 2, notes: nil))
                }
            }
            .sheet(isPresented: $showCopyFromWorkout) {
                RDCopyFromWorkoutSheet(workouts: model.displayWorkouts) { workout in
                    guard let details = workout.progressaDetails else { return }
                    day.exercises = details.exercises.enumerated().map { index, exercise in
                        PlannedExercise(
                            id: UUID().uuidString, order: index, exerciseName: exercise.name,
                            targetSets: max(exercise.sets.count, 1), repRangeLow: exercise.sets.first?.reps ?? 8,
                            repRangeHigh: nil, targetRIR: nil, notes: nil
                        )
                    }
                }
            }
        }
    }

    private func exerciseRow(_ exercise: Binding<PlannedExercise>) -> some View {
        RDCard {
            HStack {
                Text(exercise.wrappedValue.exerciseName).font(RDFont.headline()).foregroundStyle(RDColor.ink)
                Spacer()
                Button {
                    day.exercises.removeAll { $0.id == exercise.wrappedValue.id }
                } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(RDColor.destructive)
                }
            }
            HStack(spacing: RDSpacing.sm) {
                miniStepper(label: "Sets", value: exercise.targetSets, range: 1...10)
                miniStepper(label: "Reps from", value: exercise.repRangeLow, range: 1...30)
                miniStepper(label: "Reps to", value: Binding(
                    get: { exercise.wrappedValue.repRangeHigh ?? exercise.wrappedValue.repRangeLow },
                    set: { exercise.wrappedValue.repRangeHigh = $0 }
                ), range: 1...30)
                miniStepper(label: "Target RIR", value: Binding(
                    get: { exercise.wrappedValue.targetRIR ?? 2 },
                    set: { exercise.wrappedValue.targetRIR = $0 }
                ), range: 0...5)
            }
        }
    }

    private func miniStepper(label: String, value: Binding<Int>, range: ClosedRange<Int>) -> some View {
        VStack(spacing: 4) {
            Text(label).font(RDFont.sized(10, .semibold)).foregroundStyle(RDColor.muted)
            HStack(spacing: 0) {
                Button { value.wrappedValue = max(range.lowerBound, value.wrappedValue - 1) } label: {
                    Image(systemName: "minus").font(RDFont.sized(11, .bold)).frame(width: 26, height: 32)
                }
                Text("\(value.wrappedValue)").font(RDFont.bodyBold()).foregroundStyle(RDColor.ink).frame(minWidth: 18)
                Button { value.wrappedValue = min(range.upperBound, value.wrappedValue + 1) } label: {
                    Image(systemName: "plus").font(RDFont.sized(11, .bold)).frame(width: 26, height: 32)
                }
            }
            .foregroundStyle(RDColor.primaryText)
            .background(RDColor.background, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .frame(maxWidth: .infinity)
    }
}

/// Minimal single-tap-to-add exercise search, scoped to plan editing — unlike
/// RDAddExerciseScreen (which is wired to ActiveWorkoutSession and multi-select + SetEntry
/// paging), this just appends one PlannedExercise and dismisses.
private struct RDExercisePickerSheet: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let onPick: (TrainingExerciseOption) -> Void

    @State private var query = ""
    @State private var catalog: [TrainingExerciseOption] = []

    private var filtered: [TrainingExerciseOption] {
        catalog.filter { query.isEmpty || $0.name.localizedCaseInsensitiveContains(query) }.sorted { $0.name < $1.name }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: RDSpacing.md) {
                    HStack(spacing: RDSpacing.sm) {
                        Image(systemName: "magnifyingglass").foregroundStyle(RDColor.muted)
                        TextField("Search exercises", text: $query).font(RDFont.body())
                    }
                    .padding(.horizontal, 14).frame(height: 48)
                    .background(RDColor.surface, in: RoundedRectangle(cornerRadius: RDRadius.control, style: .continuous))

                    if model.exerciseSearchUnavailable {
                        RDUnavailableNotice(text: "Exercise search is temporarily unavailable")
                    }

                    RDListCard {
                        ForEach(Array(filtered.enumerated()), id: \.element.id) { index, option in
                            if index > 0 { RDRowDivider() }
                            Button {
                                onPick(option)
                                dismiss()
                            } label: {
                                HStack {
                                    Text(option.name).font(RDFont.bodyBold()).foregroundStyle(RDColor.ink)
                                    Spacer()
                                    Image(systemName: "plus.circle.fill").foregroundStyle(RDColor.primaryText)
                                }
                                .padding(.horizontal, RDSpacing.lg).frame(minHeight: 56)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .padding(.horizontal, RDSpacing.lg)
                .padding(.vertical, RDSpacing.md)
            }
            .background(RDColor.background)
            .navigationTitle("Add exercise")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .task { catalog = await model.searchTrainingExercises("") }
        }
    }
}

/// "Copy from a past workout": picks a logged workout and hands its exercise names back —
/// never the logged sets themselves, matching the mock's own note.
private struct RDCopyFromWorkoutSheet: View {
    @Environment(\.dismiss) private var dismiss
    let workouts: [Workout]
    let onPick: (Workout) -> Void

    private var strengthWorkouts: [Workout] {
        workouts.filter { $0.progressaDetails != nil }.sorted { $0.startTime > $1.startTime }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                RDListCard {
                    ForEach(Array(strengthWorkouts.prefix(30).enumerated()), id: \.element.id) { index, workout in
                        if index > 0 { RDRowDivider() }
                        Button {
                            onPick(workout)
                            dismiss()
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(workout.progressaWorkoutTitle ?? workout.title).font(RDFont.bodyBold()).foregroundStyle(RDColor.ink)
                                    Text("\(workout.startTime.formatted(.dateTime.day().month(.abbreviated))) · \(workout.progressaDetails?.exerciseCount ?? 0) exercises")
                                        .font(RDFont.caption()).foregroundStyle(RDColor.muted)
                                }
                                Spacer()
                            }
                            .padding(.horizontal, RDSpacing.lg).frame(minHeight: 60)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, RDSpacing.lg)
                .padding(.vertical, RDSpacing.md)
            }
            .background(RDColor.background)
            .navigationTitle("Copy from a workout")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
    }
}

#Preview("Edit plan day") {
    struct Wrapper: View {
        @State var day = PlanDay(id: "d1", week: 1, index: 1, name: "Legs", kind: .strength, runTarget: nil, notes: nil, exercises: [
            PlannedExercise(id: "e1", order: 0, exerciseName: "Leg Press", targetSets: 4, repRangeLow: 8, repRangeHigh: 10, targetRIR: 2, notes: nil)
        ])
        var body: some View {
            RDEditPlanDayScreen(day: $day, dayNumber: 3, totalDays: 3).environmentObject(AppModel())
        }
    }
    return Wrapper()
}
