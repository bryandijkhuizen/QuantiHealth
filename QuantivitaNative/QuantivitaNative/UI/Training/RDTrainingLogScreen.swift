import SwiftUI
import UIKit

/// TrainingLog: segmented Workouts | Exercises, grouped by week with totals, cards with
/// top sets and status row.
struct RDTrainingLogScreen: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject var session: ActiveWorkoutSession
    @Binding var path: NavigationPath
    @State private var tab = Tab.workouts
    @State private var linkingWorkout: Workout?
    private enum Tab: Hashable { case workouts, exercises }

    private var trainingWorkouts: [Workout] { model.trainingLog }
    /// One section per calendar week, keyed by the week's start date so two weeks in the same
    /// month never share a ForEach id (that made SwiftUI show the first section twice).
    private var groupedByWeek: [(key: Date, label: String, workouts: [Workout])] {
        let calendar = Calendar.current
        func weekStart(_ date: Date) -> Date { calendar.dateInterval(of: .weekOfYear, for: date)?.start ?? calendar.startOfDay(for: date) }
        let groups = Dictionary(grouping: trainingWorkouts) { weekStart($0.startTime) }
        let thisWeek = weekStart(Date())
        let lastWeek = calendar.date(byAdding: .weekOfYear, value: -1, to: thisWeek) ?? thisWeek
        return groups.keys.sorted(by: >).map { key in
            let workouts = (groups[key] ?? []).sorted { $0.startTime > $1.startTime }
            let label: String
            if key == thisWeek { label = "This week" }
            else if key == lastWeek { label = "Last week" }
            else {
                let end = calendar.date(byAdding: .day, value: 6, to: key) ?? key
                label = "\(key.formatted(.dateTime.day().month(.abbreviated))) – \(end.formatted(.dateTime.day().month(.abbreviated)))"
            }
            return (key, label, workouts)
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
                        ForEach(groupedByWeek, id: \.key) { group in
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
            .padding(.bottom, 130)
            .rdReportScrollOffset()
        }
        .refreshable { await model.refreshTrainingWorkouts() }
        .coordinateSpace(name: "rdScroll")
        .task { await model.refreshTrainingWorkouts(showErrors: false) }
        .background(RDColor.background)
        .sheet(item: $linkingWorkout) { RDLinkHealthWorkoutSheet(training: $0) }
    }

    private func logCard(_ workout: Workout) -> some View {
        RDCard {
            Button { path.append(RDTrainingRoute.workoutDetail(workout)) } label: {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(workout.startTime.formatted(date: .abbreviated, time: .shortened)).font(RDFont.caption()).foregroundStyle(RDColor.muted)
                        Text(workout.progressaWorkoutTitle ?? workout.title).font(RDFont.cardTitle()).foregroundStyle(RDColor.ink)
                            .lineLimit(2).fixedSize(horizontal: false, vertical: true)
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
                    if exercises.count > 2 { exerciseChip("+\(exercises.count - 2) more").fixedSize().layoutPriority(1) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            RDRowDivider()
            statusFooter(workout)
        }
    }

    /// "x-apple-health://" is the documented URL scheme for opening the Health app directly.
    private func openAppleHealth() {
        if let url = URL(string: "x-apple-health://") { UIApplication.shared.open(url) }
    }

    private func exerciseChip(_ text: String) -> some View {
        Text(text).font(RDFont.captionBold()).foregroundStyle(RDColor.ink)
            .lineLimit(1).truncationMode(.middle)
            .padding(.horizontal, 9).padding(.vertical, 5)
            .background(RDColor.background, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private func statusFooter(_ workout: Workout) -> some View {
        let healthLinked = workout.healthActivityLink != nil || workout.source == "healthkit"
        let canLink = workout.isProgressa && workout.externalWorkoutId != nil
        return RDWorkoutStatusFooter(
            chips: [
                RDInlineStatusChip(
                    text: healthLinked ? "Saved to Apple Health" : (canLink ? "Link Apple Health workout" : "No Apple Health workout"),
                    tone: healthLinked ? .success : .neutral,
                    onTap: healthLinked ? openAppleHealth : (canLink ? { linkingWorkout = workout } : nil)
                ),
            ]
        )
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

/// Picks the Health workout (e.g. one started in the Workout app on Apple Watch) that belongs
/// to a training workout logged here, for when "Record with Apple Watch" is off.
struct RDLinkHealthWorkoutSheet: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let training: Workout
    @State private var linkingId: String?
    @State private var failed = false

    private var candidates: [Workout] { ProgressaWorkoutLinker.healthLinkCandidates(for: training, in: model.workouts) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: RDSpacing.md) {
                    Text("Choose the Apple Health workout you recorded for \(training.progressaWorkoutTitle ?? training.title) on \(training.startTime.formatted(date: .abbreviated, time: .shortened)).")
                        .font(RDFont.body()).foregroundStyle(RDColor.muted)
                        .fixedSize(horizontal: false, vertical: true)
                    if failed {
                        RDUnavailableNotice(text: model.message ?? "Could not link the Apple Health workout.")
                    }
                    if candidates.isEmpty {
                        RDCard {
                            Text("No Apple Health workouts within 6 hours of this training. If you just finished it on your watch, it can take a moment to appear.")
                                .font(RDFont.body()).foregroundStyle(RDColor.muted)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    } else {
                        RDListCard {
                            ForEach(Array(candidates.enumerated()), id: \.element.id) { index, health in
                                if index > 0 { RDRowDivider() }
                                candidateRow(health)
                            }
                        }
                    }
                }
                .padding(.horizontal, RDSpacing.lg)
                .padding(.vertical, RDSpacing.md)
            }
            .background(RDColor.background)
            .navigationTitle("Link Apple Health workout")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .task { await model.refreshHealth() }
        }
    }

    private func candidateRow(_ health: Workout) -> some View {
        Button {
            Task {
                linkingId = health.id
                failed = false
                let linked = await model.linkTrainingWorkout(training, to: health)
                linkingId = nil
                if linked { dismiss() } else { failed = true }
            }
        } label: {
            HStack(spacing: RDSpacing.md) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(health.title).font(RDFont.bodyBold()).foregroundStyle(RDColor.ink)
                    Text(detail(health)).font(RDFont.caption()).foregroundStyle(RDColor.muted)
                }
                Spacer()
                if linkingId == health.id {
                    ProgressView()
                } else {
                    Image(systemName: "link").foregroundStyle(RDColor.primaryText)
                }
            }
            .padding(.horizontal, RDSpacing.lg).frame(minHeight: 60)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(linkingId != nil)
    }

    private func detail(_ health: Workout) -> String {
        var parts = [
            health.startTime.formatted(date: .abbreviated, time: .shortened),
            "\(Int(health.effectiveDurationMinutes.rounded())) min",
        ]
        if health.averageHeartRate > 0 { parts.append("♥ \(Int(health.averageHeartRate)) bpm") }
        if let source = health.sourceName, !source.isEmpty { parts.append(source) }
        return parts.joined(separator: " · ")
    }
}
