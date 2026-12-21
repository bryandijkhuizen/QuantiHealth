import SwiftUI
import WidgetKit

/// Deel C screen 34: circular complication (watch face) + rectangular Smart Stack widget,
/// both backed by the same BodyBatterySharedState the watch app writes. `.never` as the
/// timeline refresh policy is deliberate — the watch app calls
/// WidgetCenter.reloadAllTimelines() itself whenever that state actually changes
/// (WatchWorkoutManager.syncWidgetState), so there's no need for this to also poll on a
/// schedule — "Bijwerken via WidgetKit (timeline), niet vaker dan nodig".
private let teal = Color(red: 0x4F / 255, green: 0xE3 / 255, blue: 0xC1 / 255) // huisstijl mint

struct BodyBatteryEntry: TimelineEntry {
    let date: Date
    let state: BodyBatterySharedState
}

struct BodyBatteryProvider: TimelineProvider {
    func placeholder(in context: Context) -> BodyBatteryEntry {
        BodyBatteryEntry(date: Date(), state: BodyBatterySharedState(bodyBatteryPercent: 50, tip: "Steady energy reserve", nextWorkoutLabel: nil))
    }

    func getSnapshot(in context: Context, completion: @escaping (BodyBatteryEntry) -> Void) {
        completion(BodyBatteryEntry(date: Date(), state: BodyBatterySharedState.load() ?? placeholder(in: context).state))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<BodyBatteryEntry>) -> Void) {
        let state = BodyBatterySharedState.load() ?? placeholder(in: context).state
        completion(Timeline(entries: [BodyBatteryEntry(date: Date(), state: state)], policy: .never))
    }
}

private struct BodyBatteryCircularView: View {
    let state: BodyBatterySharedState

    var body: some View {
        Gauge(value: Double(state.bodyBatteryPercent), in: 0...100) {
            Text("BATT")
        } currentValueLabel: {
            Text("\(state.bodyBatteryPercent)")
        }
        .gaugeStyle(.accessoryCircularCapacity)
        .tint(teal)
    }
}

private struct BodyBatteryRectangularView: View {
    let state: BodyBatterySharedState

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text("QUANTIVITA").font(.system(size: 11, weight: .semibold)).foregroundStyle(teal)
                Spacer()
                Text("Body Battery").font(.system(size: 11)).foregroundStyle(.secondary)
            }
            HStack(alignment: .lastTextBaseline, spacing: 6) {
                Text("\(state.bodyBatteryPercent)%").font(.system(size: 22, weight: .semibold))
                if !state.tip.isEmpty {
                    Text(state.tip).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            // Left nil for now: there's no "next scheduled workout" resolved anywhere in
            // the app yet (Training Today's own "From sequence" is still "Coming soon") —
            // see the Deel C report rather than inventing a fake value here.
            if let next = state.nextWorkoutLabel {
                Text("Next: \(next)").font(.system(size: 11)).foregroundStyle(.secondary)
            }
        }
    }
}

private struct BodyBatteryWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let state: BodyBatterySharedState

    var body: some View {
        switch family {
        case .accessoryCircular: BodyBatteryCircularView(state: state)
        default: BodyBatteryRectangularView(state: state)
        }
    }
}

struct BodyBatteryWidget: Widget {
    let kind = "BodyBatteryWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: BodyBatteryProvider()) { entry in
            BodyBatteryWidgetView(state: entry.state)
        }
        .configurationDisplayName("Body Battery")
        .description("Your current Body Battery reserve.")
        .supportedFamilies([.accessoryCircular, .accessoryRectangular])
    }
}
