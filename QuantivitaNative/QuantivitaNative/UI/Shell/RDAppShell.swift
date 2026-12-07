import SwiftUI

/// The from-scratch app shell, behind the useRedesignUI flag (Settings > Developer).
/// Pinned Health/Training toggle above a floating tab bar per mode, matching Main.dc.html
/// and TrainingToday.dc.html. Independent of RootView's old DashboardContainer/AppEnvironment.
struct RDAppShell: View {
    @State private var mode: RDMode = .health

    var body: some View {
        Group {
            switch mode {
            case .health: RDHealthTabs()
            case .training: RDTrainingTabs()
            }
        }
        .safeAreaInset(edge: .top) {
            RDModeToggle(mode: $mode)
                .padding(.top, RDSpacing.xs)
                .padding(.bottom, 2)
                .frame(maxWidth: .infinity)
                .background(RDColor.background)
        }
    }
}

/// Health mode's 5 tabs, matching Main.dc.html's nav. Only "Log" is in scope for this
/// redesign (Fase 3); the rest are placeholders until/unless the user asks for them too.
private struct RDHealthTabs: View {
    @State private var selection = 2

    private let items = [
        RDTabItem(title: "Today", systemImage: "sun.max.fill"),
        RDTabItem(title: "Trends", systemImage: "chart.xyaxis.line"),
        RDTabItem(title: "Log", systemImage: "list.bullet"),
        RDTabItem(title: "Index", systemImage: "chart.line.uptrend.xyaxis"),
        RDTabItem(title: "You", systemImage: "person.crop.circle"),
    ]

    var body: some View {
        RDTabShell(items: items, selection: $selection) {
            switch selection {
            case 0: RDPlaceholderScreen(title: "Today")
            case 1: RDPlaceholderScreen(title: "Trends")
            case 2: NavigationStack { RDPlaceholderScreen(title: "Workout log", message: "Built in Fase 3.") }
            case 3: RDPlaceholderScreen(title: "Progress Index")
            default: RDYouPlaceholder()
            }
        }
    }
}

/// Training mode's 4 tabs, matching TrainingToday.dc.html's nav (no Trends).
private struct RDTrainingTabs: View {
    @State private var selection = 0

    private let items = [
        RDTabItem(title: "Today", systemImage: "dumbbell.fill"),
        RDTabItem(title: "Log", systemImage: "list.bullet.clipboard"),
        RDTabItem(title: "Index", systemImage: "chart.line.uptrend.xyaxis"),
        RDTabItem(title: "You", systemImage: "person.crop.circle"),
    ]

    var body: some View {
        RDTabShell(items: items, selection: $selection) {
            switch selection {
            case 0: NavigationStack { RDPlaceholderScreen(title: "Training today", message: "Built in Fase 5.") }
            case 1: RDPlaceholderScreen(title: "Training log", message: "Built in Fase 5.")
            case 2: RDPlaceholderScreen(title: "Progress Index")
            default: RDYouPlaceholder()
            }
        }
    }
}

/// Floating-pill tab bar (RDTabBar) as a real navigation control, reserved via
/// safeAreaInset so content scrolls clear of it — not a stock TabView, per the mockups.
private struct RDTabShell<Content: View>: View {
    let items: [RDTabItem]
    @Binding var selection: Int
    @ViewBuilder var content: () -> Content

    var body: some View {
        content()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .safeAreaInset(edge: .bottom) {
                RDTabBar(items: items, selection: $selection)
                    .padding(.horizontal, RDSpacing.lg)
                    .padding(.bottom, RDSpacing.sm)
            }
            .background(RDColor.background)
    }
}

#Preview { RDAppShell() }
