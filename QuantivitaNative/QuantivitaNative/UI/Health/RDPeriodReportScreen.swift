import SwiftUI

/// Health > Trends > Report (Insights phase 4). A week or month next to the one before,
/// shareable as an image or as text.
struct RDPeriodReportScreen: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.displayScale) private var displayScale
    @State private var period: ReportPeriod = .week
    @State private var offset = 0
    @State private var workouts: [Workout] = []

    private var current: PeriodSummary { summary(offset) }
    private var previous: PeriodSummary { summary(offset - 1) }

    private func summary(_ offset: Int) -> PeriodSummary {
        let interval = PeriodReportMath.interval(period, offset: offset)
        return PeriodReportMath.summary(
            interval, workouts: workouts, scores: model.scoreHistory(days: 75), history: model.baselineHistory,
            weights: model.weightHistory, restingHeartRate: model.summary.restingHeartBpm
        )
    }

    var body: some View {
        let current = current, previous = previous
        let card = RDPeriodReportCard(
            title: PeriodReportMath.title(current.interval, period: period),
            highlights: PeriodReportMath.highlights(current, previous: previous, period: period),
            rows: PeriodReportMath.rows(current, previous: previous),
            comparison: period == .week ? "vs week before" : "vs month before"
        )
        ScrollView {
            VStack(alignment: .leading, spacing: RDSpacing.md) {
                RDSegmentedControl(options: [(value: ReportPeriod.week, title: "Week"), (value: ReportPeriod.month, title: "Month")], selection: $period)
                HStack {
                    Button { offset -= 1 } label: { Image(systemName: "chevron.left") }
                        .frame(width: RDMetrics.minTouchTarget, height: RDMetrics.minTouchTarget)
                        .accessibilityLabel("Previous \(period.rawValue.lowercased())")
                    Spacer()
                    Text(offset == 0 ? "This \(period.rawValue.lowercased())" : card.title).font(RDFont.bodyBold()).foregroundStyle(RDColor.ink)
                    Spacer()
                    Button { offset += 1 } label: { Image(systemName: "chevron.right") }
                        .frame(width: RDMetrics.minTouchTarget, height: RDMetrics.minTouchTarget)
                        .disabled(offset >= 0)
                        .accessibilityLabel("Next \(period.rawValue.lowercased())")
                }
                .foregroundStyle(RDColor.primaryText)
                card
                HStack(spacing: RDSpacing.md) {
                    if let image = renderedImage(card) {
                        ShareLink(item: image, preview: SharePreview(card.title, image: image)) {
                            Label("Share image", systemImage: "photo").font(RDFont.bodyBold())
                        }
                    }
                    ShareLink(item: card.plainText) {
                        Label("Share text", systemImage: "text.alignleft").font(RDFont.bodyBold())
                    }
                }
                .foregroundStyle(RDColor.primaryText)
            }
            .padding(.horizontal, RDSpacing.lg)
            .padding(.vertical, RDSpacing.md)
            .padding(.bottom, 40)
        }
        .background(RDColor.background)
        .navigationTitle("Report")
        .navigationBarTitleDisplayMode(.large)
        .onChange(of: period) { offset = 0 }
        .task {
            workouts = await model.workoutHistory(days: 70)
            if model.weightHistory.isEmpty { await model.loadWeightHistory() }
            if model.baselineHistory.isEmpty { await model.loadTrendsHistory() }
        }
    }

    private func renderedImage(_ card: RDPeriodReportCard) -> Image? {
        let renderer = ImageRenderer(content: card.frame(width: 360).padding(RDSpacing.lg).background(RDColor.background))
        renderer.scale = displayScale
        return renderer.uiImage.map { Image(uiImage: $0) }
    }
}

/// The report itself, plain values only so it renders the same on screen and as an image.
struct RDPeriodReportCard: View {
    let title: String
    let highlights: [String]
    let rows: [ReportRow]
    let comparison: String

    var plainText: String {
        var lines = ["Quantivita · \(title)", ""]
        lines += highlights
        lines.append("")
        lines += rows.map { row in "\(row.title): \(row.value)" + (row.change.map { " (\($0) \(comparison))" } ?? "") }
        return lines.joined(separator: "\n")
    }

    var body: some View {
        RDCard {
            Text(title).font(RDFont.cardTitle()).foregroundStyle(RDColor.ink)
            ForEach(highlights, id: \.self) { line in
                Text(line).font(RDFont.caption()).foregroundStyle(RDColor.mutedAlt).fixedSize(horizontal: false, vertical: true)
            }
            VStack(spacing: 0) {
                ForEach(rows) { row in
                    HStack {
                        Text(row.title).font(RDFont.body()).foregroundStyle(RDColor.ink)
                        Spacer()
                        Text(row.value).font(RDFont.bodyBold()).foregroundStyle(RDColor.ink)
                        Text(row.change ?? "").font(RDFont.caption()).foregroundStyle(changeColor(row))
                            .frame(width: 78, alignment: .trailing)
                    }
                    .frame(minHeight: 34)
                }
            }
            .padding(.top, RDSpacing.xs)
            Text("Changes \(comparison).").font(RDFont.caption()).foregroundStyle(RDColor.muted)
        }
    }

    private func changeColor(_ row: ReportRow) -> Color {
        switch row.isImprovement {
        case .some(true): return RDColor.success
        case .some(false): return RDColor.warningText
        case .none: return RDColor.muted
        }
    }
}
