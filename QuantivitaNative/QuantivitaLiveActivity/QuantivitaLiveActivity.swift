import ActivityKit
import SwiftUI
import WidgetKit

@main
struct QuantivitaLiveActivityBundle: WidgetBundle {
    var body: some Widget {
        QuantivitaWorkoutActivity()
        BodyBatteryHomeWidget()
        RecoveryWidget()
        StressWidget()
        TotalEnergyWidget()
        ActiveRestingEnergyWidget()
        VitalsOverviewWidget()
    }
}

/// Quantivita huisstijl: mint on dark, like the watch app.
private let mint = Color(red: 0x4F / 255, green: 0xE3 / 255, blue: 0xC1 / 255)
private let heartRed = Color(red: 1, green: 0x9C / 255, blue: 0x9C / 255)

struct QuantivitaWorkoutActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: QuantivitaWorkoutAttributes.self) { context in
            LockScreenView(context: context)
                .activityBackgroundTint(Color(red: 0x0B / 255, green: 0x0F / 255, blue: 0x14 / 255))
                .activitySystemActionForegroundColor(mint)
                .widgetURL(context.attributes.url)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Label { Text(context.state.title).lineLimit(1) } icon: {
                        Image(systemName: context.attributes.symbol).foregroundStyle(mint)
                    }
                    .font(.subheadline.weight(.semibold))
                }
                DynamicIslandExpandedRegion(.trailing) {
                    ElapsedText(state: context.state).font(.headline).frame(width: 90, alignment: .trailing)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    MetricsRow(context: context).font(.subheadline.weight(.medium)).padding(.top, 4)
                }
            } compactLeading: {
                Image(systemName: context.attributes.symbol).foregroundStyle(mint)
            } compactTrailing: {
                ElapsedText(state: context.state).font(.caption.weight(.semibold)).frame(width: 52)
            } minimal: {
                Image(systemName: context.attributes.symbol).foregroundStyle(mint)
            }
            .widgetURL(context.attributes.url)
            .keylineTint(mint)
        }
        // Lets the Apple Watch Smart Stack show this activity, the way Strava's appears.
        .supplementalActivityFamilies([.small])
    }
}

private struct LockScreenView: View {
    let context: ActivityViewContext<QuantivitaWorkoutAttributes>
    @Environment(\.activityFamily) private var family

    var body: some View {
        if family == .small {
            // Apple Watch Smart Stack / CarPlay: compact, glanceable.
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Image(systemName: context.attributes.symbol).foregroundStyle(mint)
                    Text(context.state.title).lineLimit(1)
                }
                .font(.caption.weight(.semibold))
                ElapsedText(state: context.state).font(.title3.weight(.semibold)).foregroundStyle(.white)
                MetricsRow(context: context).font(.caption.weight(.medium))
            }
            .padding(10)
        } else {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Label(context.state.title, systemImage: context.attributes.symbol)
                        .font(.subheadline.weight(.semibold)).foregroundStyle(mint).lineLimit(1)
                    Spacer(minLength: 8)
                    ElapsedText(state: context.state).font(.title2.weight(.semibold)).foregroundStyle(.white).frame(maxWidth: 120, alignment: .trailing)
                }
                MetricsRow(context: context).font(.subheadline.weight(.medium))
            }
            .padding(14)
        }
    }
}

private struct MetricsRow: View {
    let context: ActivityViewContext<QuantivitaWorkoutAttributes>

    var body: some View {
        HStack(spacing: 14) {
            Label { Text(context.state.heartRate.map { "\($0) bpm" } ?? "-- bpm") } icon: {
                Image(systemName: "heart.fill").foregroundStyle(heartRed)
            }
            if context.attributes.showsDistance, let meters = context.state.distanceMeters {
                Text(String(format: "%.2f km", meters / 1000))
            }
            Spacer(minLength: 0)
            if context.state.pausedElapsed != nil {
                Text("Paused").foregroundStyle(.secondary)
            }
        }
        .foregroundStyle(.white)
        .monospacedDigit()
    }
}

private struct ElapsedText: View {
    let state: QuantivitaWorkoutAttributes.ContentState

    var body: some View {
        if let paused = state.pausedElapsed {
            let seconds = Int(paused)
            Text(seconds >= 3600
                 ? String(format: "%d:%02d:%02d", seconds / 3600, (seconds % 3600) / 60, seconds % 60)
                 : String(format: "%d:%02d", seconds / 60, seconds % 60))
                .monospacedDigit().multilineTextAlignment(.trailing)
        } else {
            Text(timerInterval: state.timerStart...state.timerStart.addingTimeInterval(12 * 3600), countsDown: false)
                .monospacedDigit().multilineTextAlignment(.trailing)
        }
    }
}

#Preview("Run", as: .content, using: QuantivitaWorkoutAttributes(workoutID: "preview", symbol: "figure.run", showsDistance: true)) {
    QuantivitaWorkoutActivity()
} contentStates: {
    QuantivitaWorkoutAttributes.ContentState(title: "Run", timerStart: .now.addingTimeInterval(-1260), pausedElapsed: nil, heartRate: 148, distanceMeters: 4210)
}
