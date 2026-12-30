import SwiftUI

enum AnalysisRoute: Hashable { case strengthProgress, performance, progressIndex, weeklyGoals }

extension View {
    /// The statistics screens, for every tab that links to them.
    func analysisDestinations() -> some View {
        navigationDestination(for: AnalysisRoute.self) { route in
            switch route {
            case .strengthProgress: StrengthProgressView()
            case .performance: PerformanceView()
            case .progressIndex: ProgressIndexView()
            case .weeklyGoals: WeeklyGoalsView()
            }
        }
    }
}

/// The way from Stats to the detailed statistics.
struct AnalysisEntrySection: View {
    var body: some View {
        Section {
            row(.strengthProgress, "Strength progress", "Estimated 1RM, sets per muscle group and volume", "chart.line.uptrend.xyaxis")
            row(.progressIndex, "Progress Index", "Every exercise against where you started", "gauge.with.dots.needle.67percent")
            row(.performance, "Performance", "Fastest times, power curve and efficiency", "speedometer")
        } header: { Text("Progress").pgHeader() }
    }

    private func row(_ route: AnalysisRoute, _ title: String, _ subtitle: String, _ systemImage: String) -> some View {
        NavigationLink(value: route) { PGNavRow(title: title, subtitle: subtitle, systemImage: systemImage) }
    }
}

/// A scrolling page of cards on the ground color.
struct AnalysisPage<Content: View>: View {
    let title: String
    @ViewBuilder var content: Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: PGSpacing.md) { content }
                .padding(.horizontal, PGSpacing.lg).padding(.vertical, PGSpacing.md)
        }
        .pgScreen()
        .navigationTitle(title).navigationBarTitleDisplayMode(.inline)
    }
}

/// Loading, a problem with a way to try again, or an empty period.
struct AnalysisNotice: View {
    enum Kind { case loading(String), failed(String, retry: () -> Void), empty(String) }
    let kind: Kind

    var body: some View {
        switch kind {
        case let .loading(text):
            HStack(spacing: PGSpacing.sm) { ProgressView(); Text(text).font(PGFont.caption()).foregroundStyle(PGColor.muted) }
                .frame(maxWidth: .infinity).padding(.vertical, PGSpacing.xl)
        case let .failed(text, retry):
            PGCard {
                Text(text).font(PGFont.body()).foregroundStyle(PGColor.ink)
                Button("Try again", action: retry).buttonStyle(.pgSecondary)
            }
        case let .empty(text):
            PGCard { Text(text).font(PGFont.body()).foregroundStyle(PGColor.muted) }
        }
    }
}

struct AnalysisLegend<Swatch: View>: View {
    let text: String
    @ViewBuilder var swatch: Swatch
    var body: some View {
        HStack(spacing: 6) { swatch; Text(text).font(PGFont.text(12)).foregroundStyle(PGColor.muted) }
    }
}
