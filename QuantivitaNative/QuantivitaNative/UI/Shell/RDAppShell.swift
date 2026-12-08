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
    @State private var mode: RDMode = .health

    var body: some View {
        switch mode {
        case .health: RDHealthTabs(mode: $mode)
        case .training: RDTrainingTabs(mode: $mode)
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
    @State private var selection = 2
    @State private var path = NavigationPath()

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
            // Attached here, inside the NavigationStack's own root content, not chained onto
            // the NavigationStack from outside: outside, the inset is applied through the
            // hosting UINavigationController's own layout pass, which can momentarily use a
            // stale (zero) top inset on the first frame after a conditional branch swap above
            // (e.g. loading -> error), letting that screen's content render one row too high,
            // hidden under the toggle pill for that frame. Inside, it's plain SwiftUI safe-area
            // propagation, which doesn't have that timing gap.
            .safeAreaInset(edge: .top) {
                if path.isEmpty {
                    RDModeToggle(mode: $mode)
                        .padding(.top, RDSpacing.xs)
                        .padding(.bottom, RDSpacing.md)
                        .frame(maxWidth: .infinity)
                        .background(.bar)
                }
            }
            .navigationDestination(for: RDHealthRoute.self) { route in
                switch route {
                case .workoutDetail(let workout): RDWorkoutDetailScreen(workout: workout)
                case .syncCenter: RDSyncCenterScreen()
                }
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
        .onChange(of: selection) { _ in path = NavigationPath() }
    }
}

/// Training mode's 4 tabs, matching TrainingToday.dc.html's nav (no Trends). Owns the
/// single ActiveWorkoutSession shared across Today → ActiveWorkout → AddExercise →
/// SetEntry → FinishWorkout (reused from the existing UI — it's session/service state,
/// not a View, so it isn't subject to the "never reuse old UI Views" rule).
private struct RDTrainingTabs: View {
    @Binding var mode: RDMode
    @StateObject private var session = ActiveWorkoutSession()
    @State private var selection = 0
    @State private var path = NavigationPath()
    // Measured RDModeToggle height, applied as explicit top padding to the tab content below.
    // NavigationStack's `.safeAreaInset(edge: .top)` does not reliably reserve this space on a
    // freshly-mounted root (reproduces every time right after switching Health -> Training: the
    // custom title text renders partly behind the toggle pill) — unlike Health's tabs, which use
    // native `.navigationTitle` and are unaffected. Measuring and padding explicitly sidesteps
    // that NavigationStack/safeAreaInset interaction entirely instead of depending on it.
    @State private var toggleHeight: CGFloat = 0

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
            .padding(.top, path.isEmpty ? toggleHeight : 0)
            // See RDHealthTabs for why this is attached inside the NavigationStack's root
            // content rather than chained onto the NavigationStack from outside.
            .safeAreaInset(edge: .top) {
                if path.isEmpty {
                    RDModeToggle(mode: $mode)
                        .padding(.top, RDSpacing.xs)
                        .padding(.bottom, RDSpacing.md)
                        .frame(maxWidth: .infinity)
                        .background(.bar)
                        .background(GeometryReader { geo in
                            Color.clear.preference(key: RDModeToggleHeightKey.self, value: geo.size.height)
                        })
                }
            }
            .onPreferenceChange(RDModeToggleHeightKey.self) { toggleHeight = $0 }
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
        .safeAreaInset(edge: .bottom) {
            if path.isEmpty {
                RDTabBar(items: items, selection: $selection)
                    .padding(.horizontal, RDSpacing.lg)
                    .padding(.bottom, RDSpacing.sm)
            }
        }
        .background(RDColor.background)
        .onChange(of: selection) { _ in path = NavigationPath() }
    }
}

private struct RDModeToggleHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = nextValue() }
}

#Preview { RDAppShell() }
