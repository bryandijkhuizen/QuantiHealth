import SwiftUI

/// The app's push destinations, routed with `NavigationLink(value:)` everywhere.
/// `.navigationDestination(for:)` must be attached *inside* the NavigationStack's content
/// (wrapping its root, not chained onto the NavigationStack from outside) — attached outside,
/// SwiftUI logs "misplaced... It will be ignored" and every push silently no-ops.
enum RDHealthRoute: Hashable {
    case workoutDetail(Workout)
    case heart(HeartRoute)
    case recovery
    case trainingLoad
    case performance
    case sleep
    case report
    case bodyBattery
    case stress
    case metric(HealthMetric)
    case nutrition
}

/// Mind's own push destinations (docs/design/mind/PROMPT.md) — a second Hashable type on
/// the same NavigationPath as RDHealthRoute, same multi-type-path pattern SwiftUI supports
/// (and the reason RDAppShell uses a plain `NavigationPath`
/// rather than `[RDHealthRoute]`). Setup/Session/Summary all carry a `path` binding of their
/// own rather than using `.navigationDestination(isPresented:)`, so Summary's Save/Skip can
/// pop all the way back to Mind's root in one assignment (`path = NavigationPath()`).
enum RDMindRoute: Hashable {
    case setup(MindSessionType)
    case session(MindSessionConfig)
    case summary(MindSession)
}

/// The app shell: five tabs in one NavigationStack. The header and tab bar show only while its
/// path is empty — pushed screens like Detail get their own full-screen chrome instead.
struct RDAppShell: View {
    @ObservedObject private var handoff = TrainingHandoff.shared
    // Opens on Log.
    @State private var selection = 3
    @State private var path = NavigationPath()
    @State private var scrollOffset: CGFloat = 0
    @State private var showHandoff = false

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
                case 0: RDHealthTodayScreen()
                case 1: RDTrendsScreen()
                case 2: RDMindHomeScreen()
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
                    RDAppHeader(title: items[selection].title, showDivider: scrollOffset < -1)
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
                case .performance:
                    RDPerformanceScreen()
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
                case .nutrition:
                    RDNutritionScreen()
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
                    if let leftover = handoff.leftover {
                        RDTrainingHandoffBar(leftover: leftover) { showHandoff = true }
                            .padding(.horizontal, RDSpacing.lg)
                    }
                    RDTabBar(items: items, selection: $selection)
                        .padding(.horizontal, RDSpacing.lg)
                        .padding(.bottom, RDSpacing.sm)
                }
            }
        }
        .background(RDColor.background)
        .sheet(isPresented: $showHandoff) { RDTrainingHandoffSheet(handoff: handoff) }
        .onChange(of: selection) { _ in path = NavigationPath(); scrollOffset = 0 }
    }
}

#Preview { RDAppShell().environmentObject(AppModel()) }
