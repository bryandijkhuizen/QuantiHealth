import SwiftUI

/// Routes a `HeartRoute` value (carried by `RDHealthRoute.heart`) to the matching Heart screen.
/// Registered once per `NavigationStack` that can push `RDHealthRoute` — see `RDAppShell.swift`.
struct RDHeartDestination: View {
    let route: HeartRoute

    var body: some View {
        switch route {
        case .overview:
            RDHeartHomeScreen()
        case .day(let date):
            RDHeartDayScreen(day: date)
        case .hour(let interval):
            RDHeartHourScreen(interval: interval)
        case .trend(let metric, let period, let selected):
            RDHeartTrendScreen(metric: metric, period: period, selected: selected)
        }
    }
}
