import SwiftUI
import UIKit

/// TrainingToday: Start workout (primary), Repeat last / From sequence, week strip +
/// workouts/sets/volume, latest workout with status.
struct RDTrainingTodayScreen: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject var session: ActiveWorkoutSession
    @ObservedObject var outdoorSession: ActiveOutdoorSession
    @Binding var path: NavigationPath
    @Binding var selection: Int
    @State private var starting = false
    @State private var showStartPicker = false
    @State private var linkingWorkout: Workout?

    private var trainingWorkouts: [Workout] { model.trainingLog }
    private var latest: Workout? { trainingWorkouts.first }
    private var weekWorkouts: [Workout] {
        let weekAgo = Calendar.current.date(byAdding: .day, value: -7, to: Date()) ?? .distantPast
        return trainingWorkouts.filter { $0.startTime >= weekAgo }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: RDSpacing.md) {
                Text(Date().formatted(.dateTime.weekday(.wide).day().month(.wide)))
                    .font(RDFont.captionBold()).foregroundStyle(RDColor.muted)
                    .padding(.top, RDSpacing.xs)

                // Logging is local-first: it writes straight to the homeserver regardless of
                // Progressa, so linking it is an optional add-on shown alongside the flow,
                // never a gate in front of it.
                if !model.progressaConnected {
                    RDProgressaLinkCard()
                }
                // Per the dec11 handoff (problem 2), an in-progress workout — strength or
                // outdoor — shows its own resume card instead of "Start workout", so there's
                // no confusing offer to start a second one on top of the one already running.
                if session.isActive {
                    RDResumeWorkoutCard(session: session, path: $path)
                } else if outdoorSession.isActive {
                    outdoorResumeCard
                } else {
                    startCard
                }
                if let error = session.error {
                    RDUnavailableNotice(text: error)
                }
                weekSummaryCard
                if let latest {
                    RDSectionHeader(title: "Latest workout")
                    RDCard { latestWorkoutContent(latest) }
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
        .activeWorkoutConflictSheet(session: session, path: $path)
        .sheet(item: $linkingWorkout) { RDLinkHealthWorkoutSheet(training: $0) }
    }

    private var startCard: some View {
        RDCard {
            RDButton(title: "Start workout", systemImage: "plus", style: .primary, size: .large, isLoading: starting) {
                showStartPicker = true
            }
            .confirmationDialog("Start workout", isPresented: $showStartPicker, titleVisibility: .visible) {
                Button("Strength") { Task { await start(title: "Workout") } }
                Button("Run") { outdoorSession.start(kind: .running); path.append(RDTrainingRoute.activeOutdoor) }
                Button("Ride") { outdoorSession.start(kind: .cycling); path.append(RDTrainingRoute.activeOutdoor) }
                Button("Walk") { outdoorSession.start(kind: .walking); path.append(RDTrainingRoute.activeOutdoor) }
                Button("Cancel", role: .cancel) {}
            }
            HStack(spacing: RDSpacing.sm) {
                quickAction(title: "Repeat last", value: latest.map { $0.progressaWorkoutTitle ?? $0.startTime.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated)) } ?? "No workouts yet", detail: latest.map { "\($0.progressaDetails?.exerciseCount ?? 0) exercises" } ?? "") {
                    guard let latest else { return }
                    Task { await repeatLast(latest) }
                }
                .disabled(latest == nil)
                quickAction(title: "From sequence", value: "Not set up", detail: "Coming soon") {}
                    .disabled(true)
            }
        }
    }

    /// A GPS recording keeps going while minimized (ActiveOutdoorSession is owned above this
    /// screen, at RDAppShell level) — this is the way back into RDLiveOutdoorScreen.
    private var outdoorResumeCard: some View {
        Button { path.append(RDTrainingRoute.activeOutdoor) } label: {
            RDCard {
                HStack {
                    Image(systemName: "location.fill").foregroundStyle(RDColor.primaryText)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(outdoorSession.activityKind.title) in progress").font(RDFont.bodyBold()).foregroundStyle(RDColor.ink)
                        Text(outdoorSession.isPaused ? "Paused" : "Tap to return").font(RDFont.caption()).foregroundStyle(RDColor.muted)
                    }
                    Spacer()
                    Image(systemName: "chevron.right").foregroundStyle(RDColor.muted)
                }
            }
        }
        .buttonStyle(.plain)
    }

    private func quickAction(title: String, value: String, detail: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(RDFont.captionBold()).foregroundStyle(RDColor.muted)
                Text(value).font(RDFont.bodyBold()).foregroundStyle(RDColor.ink).lineLimit(1)
                Text(detail).font(RDFont.caption()).foregroundStyle(RDColor.muted)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(RDSpacing.md)
            .background(RDColor.background, in: RoundedRectangle(cornerRadius: RDRadius.control, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private var weekSummaryCard: some View {
        RDCard {
            HStack(alignment: .firstTextBaseline) {
                Text("This week").font(RDFont.headline()).foregroundStyle(RDColor.ink)
                Spacer()
                Button("See log") { selection = 2 }.font(RDFont.bodyBold())
            }
            HStack(spacing: RDSpacing.sm) {
                ForEach(weekDays, id: \.self) { day in
                    VStack(spacing: 6) {
                        Text(day.symbol).font(RDFont.caption()).foregroundStyle(RDColor.muted)
                        Circle()
                            .fill(day.hasWorkout ? RDColor.training : RDColor.weekDotInactive)
                            .overlay { if day.isToday { Circle().strokeBorder(RDColor.ink, lineWidth: 2) } }
                            .frame(width: 32, height: 32)
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            RDRowDivider()
            HStack {
                weekStat("\(weekWorkouts.count)", "Workouts")
                weekStat("\(totalSets(weekWorkouts))", "Sets")
                weekStat("\(Int(totalVolume(weekWorkouts)).formatted()) kg", "Volume")
            }
        }
    }

    private struct WeekDay: Hashable { let symbol: String; let isToday: Bool; let hasWorkout: Bool }
    private var weekDays: [WeekDay] {
        let calendar = Calendar.current
        let weekday = calendar.component(.weekday, from: Date())
        let mondayOffset = (weekday + 5) % 7
        let monday = calendar.date(byAdding: .day, value: -mondayOffset, to: calendar.startOfDay(for: Date())) ?? Date()
        let symbols = ["M", "T", "W", "T", "F", "S", "S"]
        return (0..<7).map { offset in
            let day = calendar.date(byAdding: .day, value: offset, to: monday) ?? monday
            let hasWorkout = trainingWorkouts.contains { calendar.isDate($0.startTime, inSameDayAs: day) }
            return WeekDay(symbol: symbols[offset], isToday: calendar.isDateInToday(day), hasWorkout: hasWorkout)
        }
    }
    private func totalSets(_ workouts: [Workout]) -> Int { workouts.reduce(0) { $0 + ($1.progressaDetails?.totalSets ?? 0) } }
    private func totalVolume(_ workouts: [Workout]) -> Double { workouts.reduce(0) { $0 + ($1.progressaDetails?.totalVolumeKg ?? 0) } }

    private func weekStat(_ value: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value).font(RDFont.sized(22, .heavy)).foregroundStyle(RDColor.ink)
            Text(label).font(RDFont.caption()).foregroundStyle(RDColor.muted)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func latestWorkoutContent(_ workout: Workout) -> some View {
        VStack(alignment: .leading, spacing: RDSpacing.md) {
            Button { path.append(RDTrainingRoute.workoutDetail(workout)) } label: {
                VStack(alignment: .leading, spacing: RDSpacing.sm) {
                    Text("\(workout.startTime.formatted(date: .abbreviated, time: .omitted)) \(workout.startTime.formatted(date: .omitted, time: .shortened))")
                        .font(RDFont.caption()).foregroundStyle(RDColor.muted)
                    Text(workout.progressaWorkoutTitle ?? workout.title).font(RDFont.cardTitle()).foregroundStyle(RDColor.ink)
                    RDStatRow(tiles: [
                        RDStatTile(value: "\(Int(workout.effectiveDurationMinutes))", label: "Duration", valueSuffix: "min"),
                        RDStatTile(value: "\(workout.progressaDetails?.exerciseCount ?? 0)", label: "Exercises"),
                        RDStatTile(value: "\(workout.progressaDetails?.totalSets ?? 0)", label: "Sets"),
                    ])
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.plain)
            RDRowDivider()
            statusFooter(workout)
        }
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

    /// "x-apple-health://" is the documented URL scheme for opening the Health app directly.
    private func openAppleHealth() {
        if let url = URL(string: "x-apple-health://") { UIApplication.shared.open(url) }
    }

    private func start(title: String) async {
        starting = true; defer { starting = false }
        await session.start(title: title, model: model)
        if session.isActive { path.append(RDTrainingRoute.active) }
    }
    private func repeatLast(_ previous: Workout) async {
        starting = true; defer { starting = false }
        await session.startRepeatingLast(from: previous, model: model)
        if session.isActive { path.append(RDTrainingRoute.active) }
    }
}

/// Shown wherever Training content requires Progressa to be linked first (no shadow data
/// to show before that — docs/progressa-integration.md §0).
struct RDProgressaLinkCard: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        RDCard {
            Text("Link Progressa").font(RDFont.headline()).foregroundStyle(RDColor.ink)
            Text("Connect your Progressa account to bring your strength-training workouts into Quantivita.")
                .font(RDFont.body()).foregroundStyle(RDColor.muted)
            RDButton(title: "Connect Progressa", style: .primary, size: .large, isLoading: model.isLoading) {
                Task { await model.connectProgressa() }
            }
            .disabled(model.isLoading)
        }
    }
}
