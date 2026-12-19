import SwiftUI

/// Health > Today > Body Battery. The ring, what charged and drained it today, and links
/// to the two things that feed it most (Recovery and Sleep).
struct RDBodyBatteryScreen: View {
    @EnvironmentObject private var model: AppModel

    private var battery: BodyBatteryResult { model.dailyScores.bodyBattery }
    private var hasData: Bool { model.recovery.confidence > 0.1 }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: RDSpacing.md) {
                RDCard {
                    HStack {
                        Spacer()
                        RDBatteryRing(score: hasData ? battery.score : nil, size: 160, lineWidth: 16)
                        Spacer()
                    }
                    Text(hasData ? battery.title : "Not enough data yet")
                        .font(RDFont.cardTitle()).foregroundStyle(RDColor.ink)
                        .frame(maxWidth: .infinity)
                        .multilineTextAlignment(.center)
                    Text(hasData ? battery.summary : "Body Battery needs sleep or heart-rate data from last night.")
                        .font(RDFont.caption()).foregroundStyle(RDColor.muted)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if hasData {
                    RDCard {
                        RDContributionBars(
                            factors: battery.factors,
                            total: battery.score,
                            footnote: battery.factors.contains { $0.label == "Stress drain" } ? nil : "Stress: not measured yet"
                        )
                    }
                }
                NavigationLink(value: RDHealthRoute.stress) {
                    RDInsightLinkCard(title: model.stress.map { "Stress \($0.score) · \($0.level.label)" } ?? "Stress", subtitle: "Heart rate and HRV while awake and still", systemImage: "waveform.path.ecg")
                }
                .buttonStyle(.plain)
                NavigationLink(value: RDHealthRoute.recovery) {
                    RDInsightLinkCard(title: "Recovery \(model.recovery.score)%", subtitle: "HRV and resting heart rate against your normal", systemImage: "heart.text.square")
                }
                .buttonStyle(.plain)
                NavigationLink(value: RDHealthRoute.sleep) {
                    RDInsightLinkCard(title: "Sleep", subtitle: "Stages, time asleep and bedtimes", systemImage: "bed.double")
                }
                .buttonStyle(.plain)
                RDCard {
                    Text("How Body Battery works").font(RDFont.bodyBold()).foregroundStyle(RDColor.ink)
                    Text("It starts from your recovery and sleep, then drains with activity, steps, strain and stress through the day. Calm, low-stress periods add a little back.")
                        .font(RDFont.caption()).foregroundStyle(RDColor.muted).fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.horizontal, RDSpacing.lg)
            .padding(.vertical, RDSpacing.md)
            .padding(.bottom, 40)
        }
        .background(RDColor.background)
        .navigationTitle("Body Battery")
        .navigationBarTitleDisplayMode(.large)
    }
}
