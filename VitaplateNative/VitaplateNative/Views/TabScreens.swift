import SwiftUI

// The four tabs and the Log food sheet. Phase 1 only sets up the frame;
// each screen gets its content in its own phase.

struct TodayScreen: View {
    var body: some View {
        VPScreen(title: String(localized: "Today"), caption: Date.now.formatted(.dateTime.weekday(.wide).day().month(.wide))) {
            EmptyView()
        }
    }
}

struct WeekScreen: View {
    var body: some View {
        VPScreen(title: String(localized: "Week")) { EmptyView() }
    }
}

struct FoodsScreen: View {
    var body: some View {
        VPScreen(title: String(localized: "Foods")) { EmptyView() }
    }
}

struct PlanScreen: View {
    var body: some View {
        VPScreen(title: String(localized: "Plan")) { EmptyView() }
    }
}

struct LogFoodSheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView { EmptyView() }
                .frame(maxWidth: .infinity)
                .background(VPColor.ground)
                .navigationTitle(String(localized: "Log food"))
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(String(localized: "Cancel")) { dismiss() }
                            .tint(VPColor.honeyText)
                    }
                }
        }
    }
}
