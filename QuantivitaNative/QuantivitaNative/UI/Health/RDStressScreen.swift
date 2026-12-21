import Charts
import SwiftUI

extension StressLevel {
    var color: Color {
        switch self {
        case .rest: return RDColor.mind
        case .low: return RDColor.mind.opacity(0.55)
        case .medium: return RDColor.strava.opacity(0.7)
        case .high: return RDColor.strava
        }
    }
}

/// Health > Today > Stress. Today's estimated stress (StressScorer): the average, a 15-minute
/// timeline, time per band and how it feeds Body Battery.
struct RDStressScreen: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: RDSpacing.md) {
                if let stress = model.stress {
                    summaryCard(stress)
                    timelineCard(stress)
                    bandsCard(stress)
                } else {
                    RDCard {
                        Text("Not enough data yet").font(RDFont.cardTitle()).foregroundStyle(RDColor.ink)
                        Text("Stress needs at least an hour of heart-rate or HRV readings while you are awake and sitting still. Wear your Apple Watch and check back later today.")
                            .font(RDFont.caption()).foregroundStyle(RDColor.muted).fixedSize(horizontal: false, vertical: true)
                    }
                }
                NavigationLink(value: RDHealthRoute.bodyBattery) {
                    RDInsightLinkCard(title: "Body Battery \(model.dailyScores.bodyBattery.score)%", subtitle: "Stress drains it, calm periods add a little back", systemImage: "battery.75percent")
                }
                .buttonStyle(.plain)
                RDCard {
                    Text("How stress is measured").font(RDFont.bodyBold()).foregroundStyle(RDColor.ink)
                    Text("Apple Health has no stress value, so Quantivita estimates one from your heart rate and heart rate variability while you are awake and still, compared with your own resting heart rate and recent HRV. A raised heart rate and lower HRV than usual mean more stress. Workouts, walking and sleep are left out. 0–25 is rest, 26–50 low, 51–75 medium and 76–100 high.")
                        .font(RDFont.caption()).foregroundStyle(RDColor.muted).fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.horizontal, RDSpacing.lg)
            .padding(.vertical, RDSpacing.md)
            .padding(.bottom, 40)
        }
        .background(RDColor.background)
        .navigationTitle("Stress")
        .navigationBarTitleDisplayMode(.large)
        .refreshable { await model.refreshStress(); model.rescoreToday() }
    }

    private func summaryCard(_ stress: StressResult) -> some View {
        RDCard {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("\(stress.score)").font(RDFont.largeTitle()).foregroundStyle(RDColor.ink)
                Text("/ 100").font(RDFont.body()).foregroundStyle(RDColor.muted)
                Spacer()
                Text(stress.level.label.uppercased())
                    .font(RDFont.micro()).tracking(0.5).foregroundStyle(RDColor.background)
                    .padding(.horizontal, 10).padding(.vertical, 5)
                    .background(stress.level.color, in: Capsule())
            }
            Text(stress.summary).font(RDFont.caption()).foregroundStyle(RDColor.muted).fixedSize(horizontal: false, vertical: true)
            if let peak = stress.peak, peak.score > 50 {
                Text("Highest at \(peak.start.formatted(date: .omitted, time: .shortened)): \(peak.score)")
                    .font(RDFont.captionBold()).foregroundStyle(RDColor.ink)
            }
        }
    }

    private func timelineCard(_ stress: StressResult) -> some View {
        RDCard {
            Text("Today").font(RDFont.bodyBold()).foregroundStyle(RDColor.ink)
            Chart(stress.blocks) { block in
                BarMark(x: .value("Time", block.start, unit: .minute), y: .value("Stress", block.score), width: .fixed(3))
                    .foregroundStyle(block.level.color)
            }
            .chartYScale(domain: 0...100)
            .chartYAxis { AxisMarks(position: .trailing, values: [0, 25, 50, 75, 100]) }
            .chartXAxis { AxisMarks(values: .stride(by: .hour, count: 3)) { _ in AxisValueLabel(format: .dateTime.hour()) } }
            .frame(height: 140)
            .accessibilityLabel("Stress per 15 minutes today")
            Text("Gaps are workouts, walking, sleep or time without a reading.")
                .font(RDFont.caption()).foregroundStyle(RDColor.muted)
        }
    }

    private func bandsCard(_ stress: StressResult) -> some View {
        RDCard {
            Text("Time per level").font(RDFont.bodyBold()).foregroundStyle(RDColor.ink)
            ForEach(StressLevel.allCases.reversed(), id: \.self) { level in
                HStack {
                    Circle().fill(level.color).frame(width: 10, height: 10)
                    Text(level.label).font(RDFont.body()).foregroundStyle(RDColor.ink)
                    Spacer()
                    Text(Self.duration(stress.minutes(level))).font(RDFont.bodyBold()).foregroundStyle(RDColor.ink)
                }
            }
            Text("\(stress.hrvReadings) HRV reading\(stress.hrvReadings == 1 ? "" : "s") today")
                .font(RDFont.caption()).foregroundStyle(RDColor.muted)
        }
    }

    static func duration(_ minutes: Double) -> String {
        let total = Int(minutes.rounded())
        return total >= 60 ? "\(total / 60)h \(total % 60)m" : "\(total)m"
    }
}
