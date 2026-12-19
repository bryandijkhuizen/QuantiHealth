import SwiftUI

/// Health mode's push destinations, routed with `NavigationLink(value:)` everywhere.
/// `.navigationDestination(for:)` must be attached *inside* the NavigationStack's content
/// (wrapping its root, not chained onto the NavigationStack from outside) — attached outside,
/// SwiftUI logs "misplaced... It will be ignored" and every push silently no-ops.
enum RDHealthRoute: Hashable {
    case workoutDetail(Workout)
    case heart(HeartRoute)
    case recovery
    case trainingLoad
    case sleep
    case report
    case bodyBattery
    case stress
    case metric(HealthMetric)
}

/// Mind's own push destinations (docs/design/mind/PROMPT.md) — a second Hashable type on
/// the same NavigationPath as RDHealthRoute, same multi-type-path pattern SwiftUI supports
/// (and the same reason RDHealthTabs/RDTrainingTabs already use a plain `NavigationPath`
/// rather than `[RDHealthRoute]`). Setup/Session/Summary all carry a `path` binding of their
/// own rather than using `.navigationDestination(isPresented:)`, so Summary's Save/Skip can
/// pop all the way back to Mind's root in one assignment (`path = NavigationPath()`).
enum RDMindRoute: Hashable {
    case setup(MindSessionType)
    case session(MindSessionConfig)
    case summary(MindSession)
}

/// Training mode's push destinations, same `.navigationDestination` placement rule as
/// RDHealthRoute. `.active`/`.finish` keep the shared ActiveWorkoutSession, not a Workout
/// value, as the source of truth while a workout is in progress.
enum RDTrainingRoute: Hashable {
    case active
    case finish
    case activeOutdoor
    case workoutDetail(Workout)
    case planDetail(planId: String)
    case plannedSession(sessionId: String)
    case planCalendar
    case planSession(date: Date)
    case schedulePlan(planId: String)
    case useAsTemplate(planId: String, dayId: String)
    case newPlan
    case strengthProgress
    case performance
}

/// The app shell — the dashboard stage's only UI since Fase 6 removed the old one and the
/// useRedesignUI flag. Pinned Health/Training toggle above a floating tab bar per mode,
/// matching Main.dc.html and TrainingToday.dc.html.
struct RDAppShell: View {
    @EnvironmentObject private var model: AppModel
    // Opens straight into Training if a workout was left in progress when the app last
    // quit, so RDTrainingTabs' own resumeIfNeeded() has a path to land the user back on it.
    @State private var mode: RDMode = ActiveWorkoutSession.hasPersistedSession() ? .training : .health
    // Owned here, not inside RDTrainingTabs, so a live GPS recording survives a
    // Health↔Training mode switch (RDTrainingTabs itself is recreated on every switch).
    @StateObject private var outdoorSession = ActiveOutdoorSession()

    var body: some View {
        Group {
            switch mode {
            case .health: RDHealthTabs(mode: $mode)
            case .training: RDTrainingTabs(mode: $mode, outdoorSession: outdoorSession)
            }
        }
        .onChange(of: model.handoffToActiveWorkoutRequested) { _, requested in
            // Only switches mode here — RDTrainingTabs.onAppear is what reads and clears the
            // flag, since it's the one deciding whether to auto-navigate straight to .active
            // (an explicit handoff/Resume tap) versus just landing on Today's in-progress card
            // (an ordinary relaunch or mode switch — see RDTrainingTabs.onAppear below).
            guard requested else { return }
            mode = .training
        }
    }
}

/// Health mode's 5 tabs, matching Main.dc.html's nav.
///
/// One NavigationStack per mode, with the mode toggle and tab bar shown only while its path
/// is empty — pushed screens like Detail get their own full-screen chrome instead, matching
/// the mockups (which never show the toggle or tab bar there).
private struct RDHealthTabs: View {
    @EnvironmentObject private var model: AppModel
    @Binding var mode: RDMode
    // Still defaults to Log — index 3 now that Mind has taken Log's old slot (2).
    @State private var selection = 3
    @State private var path = NavigationPath()
    @State private var scrollOffset: CGFloat = 0

    // Index moved out: it already lives in Training's own tabbar (RDTrainingTabs below), and
    // docs/design/mind/PROMPT.md §1 asks for it to stay there rather than in both — "Progress
    // Index blijft in de Training-tabbar" — freeing this slot for Mind.
    private let items = [
        RDTabItem(title: "Today", systemImage: "sun.max.fill"),
        RDTabItem(title: "Trends", systemImage: "chart.xyaxis.line"),
        RDTabItem(title: "Mind", systemImage: "figure.mind.and.body"),
        RDTabItem(title: "Log", systemImage: "list.bullet"),
        RDTabItem(title: "You", systemImage: "person.crop.circle"),
    ]

    var body: some View {
        NavigationStack(path: $path) {
            Group {
                switch selection {
                case 0: RDHealthTodayScreen(mode: $mode)
                case 1: RDTrendsScreen()
                case 2: RDMindHomeScreen(mode: $mode)
                case 3: RDWorkoutLogScreen()
                default: RDYouScreen()
                }
            }
            .safeAreaInset(edge: .top, spacing: 0) {
                // Attached here, inside the NavigationStack's own root content, not chained
                // onto the NavigationStack from outside: outside, the inset is applied through
                // the hosting UINavigationController's layout pass, which can momentarily use a
                // stale (zero) top inset on the first frame after a conditional branch swap
                // below (e.g. loading -> error), letting that screen's content render one row
                // too high, hidden under the header for that frame. Inside, it's plain SwiftUI
                // safe-area propagation to the ScrollView, which doesn't have that timing gap.
                if path.isEmpty {
                    RDAppHeader(mode: $mode, title: items[selection].title, showDivider: scrollOffset < -1) { EmptyView() }
                }
            }
            .onPreferenceChange(RDScrollOffsetKey.self) { scrollOffset = $0 }
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: RDHealthRoute.self) { route in
                switch route {
                case .workoutDetail(let workout):
                    if workout.isOutdoorActivityType { RDOutdoorActivityDetailScreen(workout: workout) }
                    else { RDWorkoutDetailScreen(workout: workout) }
                case .heart(let heartRoute):
                    RDHeartDestination(route: heartRoute)
                case .recovery:
                    RDRecoveryDetailScreen()
                case .trainingLoad:
                    RDTrainingLoadScreen()
                case .sleep:
                    RDSleepScreen()
                case .report:
                    RDPeriodReportScreen()
                case .bodyBattery:
                    RDBodyBatteryScreen()
                case .stress:
                    RDStressScreen()
                case .metric(let metric):
                    RDMetricDetailScreen(metric: metric)
                }
            }
            .navigationDestination(for: RDMindRoute.self) { route in
                switch route {
                case .setup(let type): RDMindSetupScreen(initialType: type, path: $path)
                case .session(let config): RDMindSessionScreen(config: config, path: $path)
                case .summary(let session): RDMindSummaryScreen(session: session, path: $path)
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            if path.isEmpty {
                VStack(spacing: RDSpacing.sm) {
                    // Today (selection 0) already shows the full "Workout in progress" card
                    // (RDHealthTodayScreen) — the slim bar is for every *other* tab, per the
                    // dec11 handoff's "Resume-balk boven de tabbar op alle andere tabs".
                    if selection != 0, let resume = ActiveWorkoutSession.persistedSummary() {
                        RDResumeWorkoutBar(title: resume.title, startedAt: resume.startedAt) {
                            model.handoffToActiveWorkoutRequested = true
                        }
                        .padding(.horizontal, RDSpacing.lg)
                    }
                    RDTabBar(items: items, selection: $selection)
                        .padding(.horizontal, RDSpacing.lg)
                        .padding(.bottom, RDSpacing.sm)
                }
            }
        }
        .background(RDColor.background)
        .onChange(of: selection) { _ in path = NavigationPath(); scrollOffset = 0 }
    }
}

/// Training mode's 4 tabs, matching TrainingToday.dc.html's nav (no Trends). Owns the
/// single ActiveWorkoutSession shared across Today → ActiveWorkout → AddExercise →
/// SetEntry → FinishWorkout (reused from the existing UI — it's session/service state,
/// not a View, so it isn't subject to the "never reuse old UI Views" rule).
private struct RDTrainingTabs: View {
    @EnvironmentObject private var model: AppModel
    @Binding var mode: RDMode
    @StateObject private var session = ActiveWorkoutSession()
    @ObservedObject var outdoorSession: ActiveOutdoorSession
    @State private var selection = 0
    @State private var path = NavigationPath()
    @State private var scrollOffset: CGFloat = 0
    @State private var loggingWorkout = false

    private let items = [
        RDTabItem(title: "Today", systemImage: "dumbbell.fill"),
        RDTabItem(title: "Plans", systemImage: "calendar"),
        RDTabItem(title: "Log", systemImage: "list.bullet.clipboard"),
        RDTabItem(title: "Index", systemImage: "chart.line.uptrend.xyaxis"),
        RDTabItem(title: "You", systemImage: "person.crop.circle"),
    ]

    var body: some View {
        NavigationStack(path: $path) {
            Group {
                switch selection {
                case 0: RDTrainingTodayScreen(session: session, outdoorSession: outdoorSession, path: $path, selection: $selection)
                case 1: RDPlansScreen(path: $path)
                case 2: RDTrainingLogScreen(session: session, path: $path)
                case 3: RDProgressIndexScreen()
                default: RDYouScreen()
                }
            }
            .safeAreaInset(edge: .top, spacing: 0) {
                // See RDHealthTabs for why this is attached inside the NavigationStack's root
                // content rather than chained onto the NavigationStack from outside.
                if path.isEmpty {
                    RDAppHeader(mode: $mode, title: items[selection].title, showDivider: scrollOffset < -1) {
                        headerActions
                    }
                }
            }
            .onPreferenceChange(RDScrollOffsetKey.self) { scrollOffset = $0 }
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: RDTrainingRoute.self) { route in
                switch route {
                case .active: RDActiveWorkoutScreen(session: session, path: $path)
                case .finish: RDFinishWorkoutScreen(session: session, path: $path)
                case .activeOutdoor: RDLiveOutdoorScreen(session: outdoorSession, path: $path)
                case .workoutDetail(let workout):
                    if workout.isOutdoorActivityType { RDOutdoorActivityDetailScreen(workout: workout) }
                    else { RDWorkoutDetailScreen(workout: workout) }
                case .planDetail(let planId): RDPlanDetailScreen(planId: planId, path: $path)
                case .plannedSession(let sessionId): RDPlannedSessionScreen(sessionId: sessionId, path: $path)
                case .planCalendar: RDPlanCalendarScreen(path: $path)
                case .planSession(let date): RDPlanSessionScreen(date: date, path: $path)
                case .schedulePlan(let planId): RDSchedulePlanScreen(planId: planId, path: $path)
                case .useAsTemplate(let planId, let dayId): RDUseAsTemplateScreen(planId: planId, dayId: dayId, session: session, path: $path)
                case .newPlan: RDNewPlanScreen(path: $path)
                case .strengthProgress: RDStrengthProgressScreen()
                case .performance: RDPerformanceScreen()
                }
            }
            // The outdoor/workout detail screens pushed above (and reachable from Training,
            // not just Health) carry heart-rate tiles/charts that deep-link into Heart's own
            // screens via RDHealthRoute.heart — same destination type and cases as RDHealthTabs,
            // registered here too since each mode's NavigationStack only resolves routes pushed
            // on its own path.
            .navigationDestination(for: RDHealthRoute.self) { route in
                switch route {
                case .workoutDetail(let workout):
                    if workout.isOutdoorActivityType { RDOutdoorActivityDetailScreen(workout: workout) }
                    else { RDWorkoutDetailScreen(workout: workout) }
                case .heart(let heartRoute):
                    RDHeartDestination(route: heartRoute)
                case .recovery:
                    RDRecoveryDetailScreen()
                case .trainingLoad:
                    RDTrainingLoadScreen()
                case .sleep:
                    RDSleepScreen()
                case .report:
                    RDPeriodReportScreen()
                case .bodyBattery:
                    RDBodyBatteryScreen()
                case .stress:
                    RDStressScreen()
                case .metric(let metric):
                    RDMetricDetailScreen(metric: metric)
                }
            }
        }
        .onAppear {
            // Resumes a workout left in progress — whether the app was quit mid-workout, or
            // the user just switched to Health and back (RDTrainingTabs, and its session with
            // it, is recreated each time mode changes, so without this the in-memory state
            // would otherwise be lost even within the same app run).
            session.resumeIfNeeded()
            // Only auto-navigate straight to .active/.activeOutdoor for an explicit handoff
            // (Resume tapped from Health mode, or a watch/Live-Activity continuation via
            // handleContinuedActivity()) — an ordinary relaunch or mode switch must land on
            // Today's "Workout in progress" card instead, per the dec11 handoff (problem 2:
            // Resume was auto-jumping straight into the workout with no card and no choice).
            if model.handoffToActiveWorkoutRequested {
                model.handoffToActiveWorkoutRequested = false
                if session.isActive && path.isEmpty { path.append(RDTrainingRoute.active) }
                if outdoorSession.isActive && path.isEmpty { path.append(RDTrainingRoute.activeOutdoor) }
            }
            // Needed even with no workout active yet: a watch-initiated "Strength"/"Run"
            // tap (Deel C screen 29) asks this session to create one from scratch, before
            // the user has ever tapped Start on the iPhone side in this app run.
            session.attachModel(model)
        }
        .onChange(of: model.handoffToActiveWorkoutRequested) { _, requested in
            // onAppear above only fires when RDTrainingTabs (re)mounts — a handoff requested
            // while Training mode is already showing (no mode switch, so no remount) needs
            // this instead.
            guard requested else { return }
            model.handoffToActiveWorkoutRequested = false
            if session.isActive && path.isEmpty { path.append(RDTrainingRoute.active) }
            if outdoorSession.isActive && path.isEmpty { path.append(RDTrainingRoute.activeOutdoor) }
        }
        .safeAreaInset(edge: .bottom) {
            if path.isEmpty {
                VStack(spacing: RDSpacing.sm) {
                    // Today (selection 0) shows the full in-progress card itself
                    // (RDTrainingTodayScreen) — the slim bar is for every other Training tab.
                    if selection != 0, session.isActive {
                        RDResumeWorkoutBar(title: session.workout?.title ?? "Workout", startedAt: session.startedAt) {
                            path.append(RDTrainingRoute.active)
                        }
                        .padding(.horizontal, RDSpacing.lg)
                    }
                    RDTabBar(items: items, selection: $selection)
                        .padding(.horizontal, RDSpacing.lg)
                        .padding(.bottom, RDSpacing.sm)
                }
            }
        }
        .background(RDColor.background)
        .onChange(of: selection) { _ in path = NavigationPath(); scrollOffset = 0 }
    }

    /// Row-2 header actions for the tabs that can start a workout (Today/Plans/Log) — the
    /// log-workout "+" is always the same shared action regardless of which of those three
    /// is active, so a workout can always be started no matter which one the user is on.
    @ViewBuilder private var headerActions: some View {
        if selection == 0 || selection == 1 || selection == 2 {
            if selection == 1 {
                Button { path.append(RDTrainingRoute.planCalendar) } label: {
                    Image(systemName: "calendar")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(RDColor.primary)
                        .frame(width: 44, height: 44)
                        .background(RDColor.surface, in: Circle())
                }
            }
            RDHeaderActionButton(systemImage: "plus", accessibilityLabel: "Log workout", isLoading: loggingWorkout) {
                Task {
                    loggingWorkout = true; defer { loggingWorkout = false }
                    await session.start(title: "Workout", model: model)
                    if session.isActive { path.append(RDTrainingRoute.active) }
                }
            }
        }
    }
}

#Preview { RDAppShell() }
