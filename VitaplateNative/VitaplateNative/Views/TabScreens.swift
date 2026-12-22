import SwiftUI

// Week and Plan get their content in phase 4. Until then they show only their title.

struct WeekScreen: View {
    var body: some View {
        NavigationStack { VPScreen(title: String(localized: "Week")) { EmptyView() } }
    }
}

struct PlanScreen: View {
    var body: some View {
        NavigationStack { VPScreen(title: String(localized: "Plan")) { EmptyView() } }
    }
}
