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
}

/// The from-scratch app shell, behind the useRedesignUI flag (Settings > Developer).
/// Pinned Health/Training toggle above a floating tab bar per mode, matching Main.dc.html
/// and TrainingToday.dc.html. Independent of RootView's old DashboardContainer/AppEnvironment.
struct RDAppShell: View {
    @State private var mode: RDMode = .health

    var body: some View {
        switch mode {
        case .health: RDHealthTabs(mode: $mode)
        case .training: RDTrainingTabs(mode: $mode)
        }
    }
}

/// Health mode's 5 tabs, matching Main.dc.html's nav. Only "Log" is in scope for this
/// redesign (Fase 3); the rest are placeholders until/unless the user asks for them too.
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
            .navigationDestination(for: RDHealthRoute.self) { route in
                switch route {
                case .workoutDetail(let workout): RDWorkoutDetailScreen(workout: workout)
                case .syncCenter: RDSyncCenterScreen()
                }
            }
        }
        .safeAreaInset(edge: .top) {
            if path.isEmpty {
                RDModeToggle(mode: $mode)
                    .padding(.top, RDSpacing.xs)
                    .padding(.bottom, 2)
                    .frame(maxWidth: .infinity)
                    .background(RDColor.background)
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

    private let items = [
        RDTabItem(title: "Today", systemImage: "dumbbell.fill"),
        RDTabItem(title: "Log", systemImage: "list.bullet.clipboard"),
        RDTabItem(title: "Index", systemImage: "chart.line.uptrend.xyaxis"),
        RDTabItem(title: "You", systemImage: "person.crop.circle"),
    ]

    var body: some View {
        NavigationStack(path: $path) {
            Group {
                switch selection {
                case 0: RDTrainingTodayScreen(session: session, path: $path, selection: $selection)
                case 1: RDTrainingLogScreen(session: session, path: $path)
                case 2: RDProgressIndexScreen()
                default: RDYouScreen { path.append(RDTrainingRoute.syncCenter) }
                }
            }
            .navigationDestination(for: RDTrainingRoute.self) { route in
                switch route {
                case .active: RDActiveWorkoutScreen(session: session, path: $path)
                case .finish: RDFinishWorkoutScreen(session: session, path: $path)
                case .workoutDetail(let workout): RDWorkoutDetailScreen(workout: workout)
                case .syncCenter: RDSyncCenterScreen()
                }
            }
        }
        .safeAreaInset(edge: .top) {
            if path.isEmpty {
                RDModeToggle(mode: $mode)
                    .padding(.top, RDSpacing.xs)
                    .padding(.bottom, 2)
                    .frame(maxWidth: .infinity)
                    .background(RDColor.background)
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

#Preview { RDAppShell() }
