import SwiftUI

/// TrainingLog: segmented Workouts | Exercises, grouped by week with totals, cards with
/// top sets and status row.
struct RDTrainingLogScreen: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject var session: ActiveWorkoutSession
    @Binding var path: NavigationPath
    @State private var tab = Tab.workouts
    @State private var uploadTarget: Workout?
    @Environment(\.openURL) private var openURL
    private enum Tab: Hashable { case workouts, exercises }

    private var trainingWorkouts: [Workout] { model.displayWorkouts.filter { $0.progressaDetails != nil || $0.isProgressa } }
    private var groupedByWeek: [(label: String, workouts: [Workout])] {
        let calendar = Calendar.current
        let groups = Dictionary(grouping: trainingWorkouts) { calendar.component(.weekOfYear, from: $0.startTime) * 100 + calendar.component(.yearForWeekOfYear, from: $0.startTime) }
        let thisWeek = calendar.component(.weekOfYear, from: Date()) * 100 + calendar.component(.yearForWeekOfYear, from: Date())
        return groups.keys.sorted(by: >).map { key in
            let workouts = (groups[key] ?? []).sorted { $0.startTime > $1.startTime }
            let label = key == thisWeek ? "This week" : (key == thisWeek - 1 ? "Last week" : (workouts.first?.startTime.formatted(.dateTime.month(.wide)) ?? ""))
            return (label, workouts)
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: RDSpacing.md) {
                RDSegmentedControl(options: [(value: Tab.workouts, title: "Workouts"), (value: Tab.exercises, title: "Exercises")], selection: $tab)
                    .padding(.top, RDSpacing.xs)

                // Logging is local-first: it writes straight to the homeserver regardless of
                // Progressa, so linking it is an optional add-on shown alongside the list,
                // never a gate in front of it.
                if !model.progressaConnected {
                    RDProgressaLinkCard()
                }
                if tab == .workouts {
                    if trainingWorkouts.isEmpty {
                        RDCard { Text("No workouts yet.").font(RDFont.body()).foregroundStyle(RDColor.muted) }
                    } else {
                        ForEach(groupedByWeek, id: \.label) { group in
                            RDSectionHeader(title: group.label, trailing: "\(group.workouts.count) workout\(group.workouts.count == 1 ? "" : "s") · \(Int(group.workouts.reduce(0) { $0 + ($1.progressaDetails?.totalVolumeKg ?? 0) }).formatted()) kg")
                                .padding(.top, RDSpacing.xs)
                            ForEach(group.workouts) { workout in logCard(workout) }
                        }
                    }
                } else {
                    RDExerciseLogSection()
                }
            }
            .padding(.horizontal, RDSpacing.lg)
            .padding(.vertical, RDSpacing.md)
            .padding(.bottom, 110)
            .rdReportScrollOffset()
        }
        .coordinateSpace(name: "rdScroll")
        .background(RDColor.background)
        .sheet(item: $uploadTarget) { workout in RDUploadScreen(workout: workout) }
    }

    private func logCard(_ workout: Workout) -> some View {
        RDCard {
            Button { path.append(RDTrainingRoute.workoutDetail(workout)) } label: {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(workout.startTime.formatted(date: .abbreviated, time: .shortened)).font(RDFont.caption()).foregroundStyle(RDColor.muted)
                        Text(workout.progressaWorkoutTitle ?? workout.title).font(RDFont.cardTitle()).foregroundStyle(RDColor.ink)
                    }
                    Spacer(minLength: 8)
                    if let details = workout.progressaDetails {
                        VStack(alignment: .trailing, spacing: 2) {
                            Text("\(Int(details.totalVolumeKg).formatted()) kg").font(RDFont.bodyBold()).foregroundStyle(RDColor.ink)
                            Text("\(Int(workout.effectiveDurationMinutes)) min · \(details.totalSets) sets").font(RDFont.caption()).foregroundStyle(RDColor.muted)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.plain)
            if let exercises = workout.progressaDetails?.exercises, !exercises.isEmpty {
                let chips = exercises.prefix(2).map { exercise -> String in
                    guard let set = exercise.sets.first, let weight = set.totalWeightKg ?? set.weightKg, let reps = set.reps else { return exercise.name }
                    return "\(exercise.name) \(Int(weight)) × \(reps)"
                }
                HStack(spacing: 6) {
                    ForEach(chips, id: \.self) { chip in exerciseChip(chip) }
                    if exercises.count > 2 { exerciseChip("+\(exercises.count - 2) more") }
                }
            }
            RDRowDivider()
            statusFooter(workout)
        }
    }

    private func exerciseChip(_ text: String) -> some View {
        Text(text).font(RDFont.captionBold()).foregroundStyle(RDColor.ink)
            .padding(.horizontal, 9).padding(.vertical, 5)
            .background(RDColor.background, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private func statusFooter(_ workout: Workout) -> some View {
        let status = StravaUploadService.status(forWorkoutId: workout.id, in: model.stravaQueue)
        let healthLinked = workout.healthActivityLink != nil || workout.source == "healthkit"
        let footer = RDWorkoutStatusFooter(
            chips: [
                RDInlineStatusChip(text: healthLinked ? "Health linked" : "No Apple Health workout", tone: healthLinked ? .success : .neutral),
                RDInlineStatusChip(text: status.chipText, tone: status.chipTone, showMarker: false),
            ],
            actionTitle: status.actionTitle,
            actionStyle: .strava,
            action: status.actionTitle != nil ? { uploadTarget = workout } : nil
        )
        return Group {
            if let activityURL = status.activityURL {
                Button { openURL(activityURL) } label: { footer }.buttonStyle(.plain)
            } else {
                footer
            }
        }
    }
}

/// "Exercises" tab of the training log: the user's exercise library, reusing AddExercise's
/// list content without its multi-select chrome — matches TrainingLog.dc.html linking
/// straight to AddExercise for this view.
struct RDExerciseLogSection: View {
    @EnvironmentObject private var model: AppModel
    @State private var options: [TrainingExerciseOption] = []

    var body: some View {
        VStack(alignment: .leading, spacing: RDSpacing.md) {
            if model.exerciseSearchUnavailable {
                RDUnavailableNotice(text: "Exercise search is temporarily unavailable")
            }
            RDListCard {
                ForEach(Array(options.enumerated()), id: \.element.id) { index, option in
                    if index > 0 { RDRowDivider() }
                    NavigationLink {
                        RDExerciseEditorScreen(existing: option)
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(option.name).font(RDFont.bodyBold()).foregroundStyle(RDColor.ink)
                                Text([option.primaryMuscleName, option.weightType.capitalized].compactMap { $0 }.joined(separator: " · "))
                                    .font(RDFont.caption()).foregroundStyle(RDColor.muted)
                            }
                            Spacer()
                        }
                        .padding(.horizontal, RDSpacing.lg)
                        .frame(minHeight: 60)
                    }
                }
            }
        }
        .task { options = await model.searchTrainingExercises("").sorted { $0.name < $1.name } }
    }
}
