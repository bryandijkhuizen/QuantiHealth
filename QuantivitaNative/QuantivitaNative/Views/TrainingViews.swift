import SwiftUI

/// Training side of the app: Progressa's workouts/routines, unified via the shared
/// database (see docs/progressa-integration.md §2.4/§7). Rebuilt on the redesign
/// handoff's logging flow: TrainingToday → ActiveWorkout → AddExercise → SetEntry →
/// ActiveWorkout → FinishWorkout, all on one shared NavigationStack + ActiveWorkoutSession
/// so the in-progress workout survives pushing through the sub-screens.
struct TrainingTabView: View {
    @EnvironmentObject private var model: AppModel
    @StateObject private var session = ActiveWorkoutSession()
    @State private var path = NavigationPath()
    @State private var logPath = NavigationPath()

    var body: some View {
        TabView {
            NavigationStack(path: $path) {
                TrainingTodayView(session: session, path: $path)
                    .trainingRouteDestinations(session: session, path: $path)
            }
            .tabItem { Label("Today", systemImage: "dumbbell.fill") }
            NavigationStack(path: $logPath) {
                TrainingLogView(session: session, path: $logPath)
                    .trainingRouteDestinations(session: session, path: $logPath)
            }
            .tabItem { Label("Log", systemImage: "list.bullet.clipboard") }
            NavigationStack { if let id = model.indexAccountID { StrengthIndexView(accountID: id).id(id) } }.tabItem { Label("Progress Index", systemImage: "chart.line.uptrend.xyaxis") }
            NavigationStack { SettingsView() }.tabItem { Label("You", systemImage: "person.crop.circle") }
        }
        .environmentObject(session)
    }
}

/// The single shared route type pushed on the Training tab's NavigationStack for the
/// active-workout flow — keeps ActiveWorkoutSession, not a Workout value, as the source
/// of truth while a workout is in progress.
enum TrainingRoute: Hashable { case active, finish }

private extension View {
    /// Registers the active-workout destinations on whichever NavigationStack hosts this
    /// view, so both the Today and Log tabs can push into the same shared session.
    func trainingRouteDestinations(session: ActiveWorkoutSession, path: Binding<NavigationPath>) -> some View {
        navigationDestination(for: TrainingRoute.self) { route in
            switch route {
            case .active: ActiveWorkoutView(session: session, path: path)
            case .finish: FinishWorkoutView(session: session, path: path)
            }
        }
    }
}

// MARK: - TrainingToday

private struct TrainingTodayView: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject var session: ActiveWorkoutSession
    @Binding var path: NavigationPath
    @State private var starting = false

    private var trainingWorkouts: [Workout] {
        model.displayWorkouts.filter { $0.progressaDetails != nil || $0.isProgressa }
    }
    private var latest: Workout? { trainingWorkouts.first }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if !model.progressaConnected {
                    ProgressaLinkPrompt()
                } else {
                    startCard
                    weekSummaryCard
                    if let latest {
                        Text("Latest workout").font(.system(size: 13, weight: .semibold)).foregroundStyle(.secondary).textCase(.uppercase)
                        LatestWorkoutCard(workout: latest)
                    }
                }
            }
            .padding(.horizontal, 16).padding(.top, 8).padding(.bottom, 18)
        }
        .navigationTitle("Training")
        .navigationDestination(for: Workout.self) { WorkoutDetailView(workout: $0) }
        .refreshable { await model.refreshAll() }
        .background(QHSurface.background.ignoresSafeArea())
    }

    private var startCard: some View {
        VStack(spacing: 10) {
            QHBigButton(title: "Start workout", systemImage: "plus", background: QHAccent.primary, isLoading: starting) {
                Task {
                    starting = true; defer { starting = false }
                    await session.start(title: "Workout", model: model)
                    if session.isActive { path.append(TrainingRoute.active) }
                }
            }
            HStack(spacing: 8) {
                quickAction(title: "Repeat last", value: latest?.title ?? "No workouts yet", detail: latest.map { "\($0.progressaDetails?.exerciseCount ?? 0) exercises" } ?? "") {
                    guard let latest else { return }
                    Task {
                        starting = true; defer { starting = false }
                        await session.startRepeatingLast(from: latest, model: model)
                        if session.isActive { path.append(TrainingRoute.active) }
                    }
                }
                .disabled(latest == nil)
                quickAction(title: "From sequence", value: "Not set up", detail: "Coming soon") {}
                    .disabled(true)
            }
        }
        .qhCard()
    }

    private func quickAction(title: String, value: String, detail: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
                Text(value).font(.system(size: 15, weight: .bold)).foregroundStyle(.primary).lineLimit(1)
                Text(detail).font(.system(size: 12)).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .background(QHSurface.background, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private var weekSummaryCard: some View {
        let week = weekWorkouts
        return VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                Text("This week").font(.system(size: 17, weight: .bold))
                Spacer()
                NavigationLink("See log") { TrainingLogView(session: session, path: $path) }.font(.system(size: 14, weight: .semibold))
            }
            HStack(spacing: 6) {
                ForEach(weekDays, id: \.self) { day in
                    VStack(spacing: 6) {
                        Text(day.symbol).font(.system(size: 12)).foregroundStyle(.secondary)
                        Circle()
                            .fill(day.hasWorkout ? QHAccent.primary : Color(uiColor: .systemGray5))
                            .overlay { if day.isToday { Circle().strokeBorder(Color.primary, lineWidth: 2) } }
                            .frame(width: 32, height: 32)
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            Divider()
            HStack {
                weekStat("\(week.count)", "Workouts")
                weekStat("\(totalSets(week))", "Sets")
                weekStat("\(Int(totalVolume(week)).formatted()) kg", "Volume")
            }
        }
        .qhCard()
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
    private var weekWorkouts: [Workout] {
        let weekAgo = Calendar.current.date(byAdding: .day, value: -7, to: Date()) ?? .distantPast
        return trainingWorkouts.filter { $0.startTime >= weekAgo }
    }
    private func totalSets(_ workouts: [Workout]) -> Int { workouts.reduce(0) { $0 + ($1.progressaDetails?.totalSets ?? 0) } }
    private func totalVolume(_ workouts: [Workout]) -> Double { workouts.reduce(0) { $0 + ($1.progressaDetails?.totalVolumeKg ?? 0) } }

    private func weekStat(_ value: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value).font(.system(size: 22, weight: .heavy))
            Text(label).font(.system(size: 12)).foregroundStyle(.secondary)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct LatestWorkoutCard: View {
    @EnvironmentObject private var model: AppModel
    let workout: Workout
    @State private var uploading = false

    private var stravaItem: StravaQueueItem? { model.stravaQueue.first { $0.id == workout.id } }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            NavigationLink(value: workout) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("\(workout.startTime.formatted(date: .abbreviated, time: .omitted)) \(workout.startTime.formatted(date: .omitted, time: .shortened))")
                        .font(.system(size: 13)).foregroundStyle(.secondary)
                    Text(workout.title).font(.system(size: 20, weight: .bold))
                    HStack(spacing: 24) {
                        stat("\(Int(workout.effectiveDurationMinutes)) min", "Duration")
                        if let details = workout.progressaDetails {
                            stat("\(details.exerciseCount)", "Exercises")
                            stat("\(details.totalSets)", "Sets")
                        }
                    }
                }
                .foregroundStyle(.primary)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.plain)
            Divider()
            HStack(spacing: 12) {
                HStack(spacing: 12) {
                    QHStatusLabel(text: workout.healthActivityLink != nil || workout.source == "healthkit" ? "Health linked" : "No Apple Health workout",
                                  color: workout.healthActivityLink != nil || workout.source == "healthkit" ? QHAccent.success : .secondary)
                    if model.stravaConnected {
                        QHStatusLabel(text: stravaStatusText, color: isOnStrava ? QHAccent.success : QHAccent.strava)
                    }
                }
                Spacer(minLength: 8)
                if model.stravaConnected, !isOnStrava {
                    QHInlineActionButton(title: uploading ? "Uploading…" : "Upload", background: QHAccent.stravaTint, foreground: QHAccent.stravaTextOnTint) {
                        Task { uploading = true; await model.uploadStravaWorkouts(ids: [workout.id]); uploading = false }
                    }
                }
            }
        }
        .qhCard()
    }

    private var isOnStrava: Bool { stravaItem?.state == "ready" || stravaItem?.state == "existing" }
    private var stravaStatusText: String { isOnStrava ? "On Strava" : "Not on Strava" }

    private func stat(_ value: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value).font(.system(size: 18, weight: .bold))
            Text(label).font(.system(size: 12)).foregroundStyle(.secondary)
        }
    }
}

// MARK: - TrainingLog

struct TrainingLogView: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject var session: ActiveWorkoutSession
    @Binding var path: NavigationPath
    @State private var tab: Tab = .workouts
    @State private var starting = false
    private enum Tab { case workouts, exercises }

    private var trainingWorkouts: [Workout] {
        model.displayWorkouts.filter { $0.progressaDetails != nil || $0.isProgressa }
    }
    private var groupedByWeek: [(label: String, workouts: [Workout])] {
        let calendar = Calendar.current
        let groups = Dictionary(grouping: trainingWorkouts) { calendar.component(.weekOfYear, from: $0.startTime) * 100 + calendar.component(.yearForWeekOfYear, from: $0.startTime) }
        let thisWeek = calendar.component(.weekOfYear, from: Date()) * 100 + calendar.component(.yearForWeekOfYear, from: Date())
        return groups.keys.sorted(by: >).map { key in
            let workouts = (groups[key] ?? []).sorted { $0.startTime > $1.startTime }
            let label = key == thisWeek ? "This week" : (key == thisWeek - 1 ? "Last week" : "\(workouts.first?.startTime.formatted(.dateTime.month(.wide)) ?? "")")
            return (label, workouts)
        }
    }

    var body: some View {
        List {
            Section {
                Picker("View", selection: $tab) {
                    Text("Workouts").tag(Tab.workouts)
                    Text("Exercises").tag(Tab.exercises)
                }
                .pickerStyle(.segmented)
            }
            .listRowBackground(Color.clear).listRowSeparator(.hidden)
            .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))

            if tab == .workouts {
                ForEach(groupedByWeek, id: \.label) { group in
                    Section {
                        ForEach(group.workouts) { workout in
                            TrainingLogCard(workout: workout)
                                .listRowBackground(Color.clear).listRowSeparator(.hidden)
                                .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))
                        }
                    } header: {
                        HStack {
                            Text(group.label).font(.system(size: 17, weight: .bold)).foregroundStyle(.primary).textCase(nil)
                            Spacer()
                            Text("\(group.workouts.count) workout\(group.workouts.count == 1 ? "" : "s") · \(Int(group.workouts.reduce(0) { $0 + ($1.progressaDetails?.totalVolumeKg ?? 0) }).formatted()) kg")
                                .font(.system(size: 13)).foregroundStyle(.secondary).textCase(nil)
                        }
                    }
                }
            } else {
                ExerciseLogSection()
                    .listRowBackground(Color.clear).listRowSeparator(.hidden)
                    .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))
            }
        }
        .scrollContentBackground(.hidden)
        .background(QHSurface.background)
        .overlay {
            if !model.progressaConnected {
                ProgressaLinkPrompt()
            } else if tab == .workouts, trainingWorkouts.isEmpty {
                QHEmptyState(systemImage: "dumbbell.fill", title: "No workouts", message: "Log a workout in Progressa to see it here.")
            }
        }
        .navigationTitle("Training log")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    Task {
                        starting = true; defer { starting = false }
                        await session.start(title: "Workout", model: model)
                        if session.isActive { path.append(TrainingRoute.active) }
                    }
                } label: {
                    if starting { ProgressView() } else { Image(systemName: "plus") }
                }
                .disabled(starting)
                .accessibilityLabel("Log workout")
            }
        }
        .navigationDestination(for: Workout.self) { WorkoutDetailView(workout: $0) }
        .refreshable { await model.refreshAll() }
    }
}

private struct TrainingLogCard: View {
    @EnvironmentObject private var model: AppModel
    let workout: Workout
    @State private var uploading = false

    private var stravaItem: StravaQueueItem? { model.stravaQueue.first { $0.id == workout.id } }
    private var isOnStrava: Bool { stravaItem?.state == "ready" || stravaItem?.state == "existing" }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            NavigationLink(value: workout) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(workout.startTime.formatted(date: .abbreviated, time: .shortened)).font(.system(size: 13)).foregroundStyle(.secondary)
                        Text(workout.title).font(.system(size: 20, weight: .bold))
                    }
                    Spacer(minLength: 8)
                    VStack(alignment: .trailing, spacing: 2) {
                        if let details = workout.progressaDetails {
                            Text("\(Int(details.totalVolumeKg).formatted()) kg").font(.system(size: 17, weight: .bold))
                            Text("\(Int(workout.effectiveDurationMinutes)) min · \(details.totalSets) sets").font(.system(size: 12)).foregroundStyle(.secondary)
                        }
                    }
                }
                .foregroundStyle(.primary)
            }
            .buttonStyle(.plain)
            if let exercises = workout.progressaDetails?.exercises, !exercises.isEmpty {
                let chips = exercises.prefix(2).map { exercise -> String in
                    guard let set = exercise.sets.first, let weight = set.totalWeightKg ?? set.weightKg, let reps = set.reps else { return exercise.name }
                    return "\(exercise.name) \(Int(weight)) × \(reps)"
                }
                HStack(spacing: 6) {
                    ForEach(chips, id: \.self) { chip in
                        Text(chip).font(.system(size: 12, weight: .semibold))
                            .padding(.horizontal, 9).padding(.vertical, 5)
                            .background(QHSurface.background, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                    if exercises.count > 2 {
                        Text("+\(exercises.count - 2) more").font(.system(size: 12, weight: .semibold))
                            .padding(.horizontal, 9).padding(.vertical, 5)
                            .background(QHSurface.background, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                }
            }
            Divider()
            HStack(spacing: 12) {
                QHStatusLabel(text: workout.healthActivityLink != nil || workout.source == "healthkit" ? "Health linked" : "No Apple Health workout",
                              color: workout.healthActivityLink != nil || workout.source == "healthkit" ? QHAccent.success : .secondary)
                Spacer(minLength: 8)
                if model.stravaConnected {
                    if isOnStrava {
                        QHStatusLabel(text: "On Strava", color: QHAccent.success, style: .check)
                    } else {
                        QHInlineActionButton(title: uploading ? "Uploading…" : "Upload", background: QHAccent.stravaTint, foreground: QHAccent.stravaTextOnTint) {
                            Task { uploading = true; await model.uploadStravaWorkouts(ids: [workout.id]); uploading = false }
                        }
                    }
                }
            }
        }
        .qhCard()
    }
}

/// "Exercises" tab of the training log: the user's exercise library, reusing AddExercise's
/// list content without its multi-select chrome.
private struct ExerciseLogSection: View {
    @EnvironmentObject private var model: AppModel
    @State private var options: [TrainingExerciseOption] = []

    var body: some View {
        ForEach(options) { option in
            NavigationLink { ExerciseEditorView(existing: option) } label: {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(option.name).font(.system(size: 15, weight: .semibold))
                        Text([option.primaryMuscleName, option.weightType.capitalized].compactMap { $0 }.joined(separator: " · "))
                            .font(.system(size: 13)).foregroundStyle(.secondary)
                    }
                    Spacer()
                }
            }
        }
        .task { options = await model.searchTrainingExercises("").sorted { $0.name < $1.name } }
    }
}

/// Shown wherever Training content requires Progressa to be linked first — the
/// unified strength-training experience only applies once linked (identity option (a),
/// docs/progressa-integration.md §0), so there is no shadow data to show before that.
private struct ProgressaLinkPrompt: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        QHCard {
            VStack(alignment: .leading, spacing: QHSpacing.md) {
                QHSectionHeader(title: "Link Progressa", systemImage: "dumbbell.fill", domain: .training)
                Text("Connect your Progressa account to bring your strength-training workouts into Quantivita.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Button { Task { await model.connectProgressa() } } label: {
                    if model.isLoading { ProgressView().frame(maxWidth: .infinity) }
                    else { Text("Connect Progressa").frame(maxWidth: .infinity) }
                }
                .buttonStyle(.borderedProminent)
                .disabled(model.isLoading)
            }
        }
        .padding(.horizontal, 18).padding(.top, 8)
    }
}
