import SwiftUI

/// Health mode's push destinations, routed with `NavigationLink(value:)` everywhere.
/// `.navigationDestination(for:)` must be attached *inside* the NavigationStack's content
/// (wrapping its root, not chained onto the NavigationStack from outside) — attached outside,
/// SwiftUI logs "misplaced... It will be ignored" and every push silently no-ops.
enum RDHealthRoute: Hashable {
    case workoutDetail(Workout)
    case syncCenter
}

/// Training mode's push destinations, same `.navigationDestination` placement rule as
/// RDHealthRoute. `.active`/`.finish` keep the shared ActiveWorkoutSession, not a Workout
/// value, as the source of truth while a workout is in progress.
enum RDTrainingRoute: Hashable {
    case active
    case finish
    case workoutDetail(Workout)
    case syncCenter
    case planDetail(planId: String)
    case plannedSession(sessionId: String)
    case planCalendar
    case planSession(date: Date)
    case schedulePlan(planId: String)
    case useAsTemplate(planId: String, dayId: String)
    case newPlan
}

/// The app shell — the dashboard stage's only UI since Fase 6 removed the old one and the
/// useRedesignUI flag. Pinned Health/Training toggle above a floating tab bar per mode,
/// matching Main.dc.html and TrainingToday.dc.html.
struct RDAppShell: View {
    // Opens straight into Training if a workout was left in progress when the app last
    // quit, so RDTrainingTabs' own resumeIfNeeded() has a path to land the user back on it.
    @State private var mode: RDMode = ActiveWorkoutSession.hasPersistedSession() ? .training : .health
    // Owned here, not inside RDTrainingTabs, so a workout started in Training mode still
    // has a resume bar/card while the user is looking at Health mode's tabs too — Health
    // mode has no session of its own to show one from otherwise.
    @StateObject private var session = ActiveWorkoutSession()

    var body: some View {
        switch mode {
        case .health: RDHealthTabs(mode: $mode, session: session)
        case .training: RDTrainingTabs(mode: $mode, session: session)
        }
    }
}

/// Health mode's 5 tabs, matching Main.dc.html's nav.
///
/// One NavigationStack per mode, with the mode toggle and tab bar shown only while its path
/// is empty — pushed screens like Detail/Upload/SyncCenter get their own full-screen chrome
/// instead, matching the mockups (which never show the toggle or tab bar there).
private struct RDHealthTabs: View {
    @Binding var mode: RDMode
    @ObservedObject var session: ActiveWorkoutSession
    @State private var selection = 2
    @State private var path = NavigationPath()
    @State private var scrollOffset: CGFloat = 0

    private let items = [
        RDTabItem(title: "Today", systemImage: "sun.max.fill"),
        RDTabItem(title: "Trends", systemImage: "chart.xyaxis.line"),
        RDTabItem(title: "Log", systemImage: "list.bullet"),
        RDTabItem(title: "Index", systemImage: "chart.line.uptrend.xyaxis"),
        RDTabItem(title: "You", systemImage: "person.crop.circle"),
    ]

    var body: some View {
        NavigationStack(path: $path) {
            Group {
                switch selection {
                case 0: RDHealthTodayScreen()
                case 1: RDTrendsScreen()
                case 2: RDWorkoutLogScreen()
                case 3: RDProgressIndexScreen()
                default: RDYouScreen { path.append(RDHealthRoute.syncCenter) }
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
                case .workoutDetail(let workout): RDWorkoutDetailScreen(workout: workout)
                case .syncCenter: RDSyncCenterScreen()
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            // Shown on every Health tab while a workout runs elsewhere — Health mode has
            // no "Today" card of its own, so this is the only resume surface it gets.
            if path.isEmpty, let summary = session.resumeSummary {
                RDResumeBar(summary: summary) { mode = .training }
            }
        }
        .safeAreaInset(edge: .bottom) {
            if path.isEmpty {
                RDTabBar(items: items, selection: $selection)
                    .padding(.horizontal, RDSpacing.lg)
                    .padding(.bottom, RDSpacing.sm)
            }
        }
        .background(RDColor.background)
        .onChange(of: selection) { _ in path = NavigationPath(); scrollOffset = 0 }
    }
}

/// Training mode's 4 tabs, matching TrainingToday.dc.html's nav (no Trends). The session
/// is owned by RDAppShell (not here) so Health mode can show a resume bar for it too; this
/// view just reads/drives it across Today → ActiveWorkout → AddExercise → SetEntry →
/// FinishWorkout (reused from the existing UI — it's session/service state, not a View, so
/// it isn't subject to the "never reuse old UI Views" rule).
private struct RDTrainingTabs: View {
    @EnvironmentObject private var model: AppModel
    @Binding var mode: RDMode
    @ObservedObject var session: ActiveWorkoutSession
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
                case 0: RDTrainingTodayScreen(session: session, path: $path, selection: $selection)
                case 1: RDPlansScreen(path: $path)
                case 2: RDTrainingLogScreen(session: session, path: $path)
                case 3: RDProgressIndexScreen()
                default: RDYouScreen { path.append(RDTrainingRoute.syncCenter) }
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
                case .workoutDetail(let workout): RDWorkoutDetailScreen(workout: workout)
                case .syncCenter: RDSyncCenterScreen()
                case .planDetail(let planId): RDPlanDetailScreen(planId: planId, path: $path)
                case .plannedSession(let sessionId): RDPlannedSessionScreen(sessionId: sessionId, path: $path)
                case .planCalendar: RDPlanCalendarScreen(path: $path)
                case .planSession(let date): RDPlanSessionScreen(date: date, path: $path)
                case .schedulePlan(let planId): RDSchedulePlanScreen(planId: planId, path: $path)
                case .useAsTemplate(let planId, let dayId): RDUseAsTemplateScreen(planId: planId, dayId: dayId, session: session, path: $path)
                case .newPlan: RDNewPlanScreen(path: $path)
                }
            }
        }
        .onAppear {
            // Resumes a workout left in progress — whether the app was quit mid-workout, or
            // the user just switched to Health and back (RDTrainingTabs, and its session with
            // it, is recreated each time mode changes, so without this the in-memory state
            // would otherwise be lost even within the same app run).
            session.resumeIfNeeded()
            if session.isActive && path.isEmpty { path.append(RDTrainingRoute.active) }
            Task { await session.checkForOrphanedWorkout(model: model) }
        }
        .alert(
            "Workout still open",
            isPresented: Binding(get: { session.orphanedWorkout != nil }, set: { if !$0 { session.orphanedWorkout = nil } })
        ) {
            Button("Resume") {
                session.adoptOrphaned(model: model)
                if path.isEmpty { path.append(RDTrainingRoute.active) }
            }
            Button("Finish now") { Task { await session.finishOrphaned(model: model) } }
            Button("Not now", role: .cancel) {}
        } message: {
            Text("\"\(session.orphanedWorkout?.title ?? "A workout")\" is still open from an earlier session.")
        }
        .confirmationDialog(
            "Workout still running",
            isPresented: Binding(get: { session.staleWorkoutPrompt != nil }, set: { if !$0 { session.staleWorkoutPrompt = nil } }),
            titleVisibility: .visible
        ) {
            if let prompt = session.staleWorkoutPrompt {
                Button("Finish at \(prompt.lastActivityAt.formatted(date: .omitted, time: .shortened))") {
                    Task { await session.finishStaleWorkout(model: model) }
                }
            }
            Button("Resume") {
                session.resumeStaleWorkout()
                if path.isEmpty { selection = 0; path.append(RDTrainingRoute.active) }
            }
            Button("Discard", role: .destructive) { Task { await session.discardStaleWorkout(model: model) } }
        } message: {
            Text("\"\(session.staleWorkoutPrompt?.workoutTitle ?? "A workout")\" has been running for over 12 hours.")
        }
        .safeAreaInset(edge: .bottom) {
            // Not shown on Today (selection 0) — RDTrainingTodayScreen shows the full card
            // there instead — nor while the active workout itself is on screen (path.isEmpty).
            if path.isEmpty, selection != 0, let summary = session.resumeSummary {
                RDResumeBar(summary: summary) { resumeFromOtherTab() }
            }
        }
        .safeAreaInset(edge: .bottom) {
            if path.isEmpty {
                RDTabBar(items: items, selection: $selection)
                    .padding(.horizontal, RDSpacing.lg)
                    .padding(.bottom, RDSpacing.sm)
            }
        }
        .background(RDColor.background)
        .onChange(of: selection) { _ in path = NavigationPath(); scrollOffset = 0 }
    }

    /// Resuming from a tab other than Today: switch to Today first (whose onChange above
    /// resets `path` to empty) and only then push .active, on the next run-loop turn — doing
    /// both in the same synchronous block would have the onChange's reset clobber the push.
    private func resumeFromOtherTab() {
        selection = 0
        Task { @MainActor in path.append(RDTrainingRoute.active) }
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
