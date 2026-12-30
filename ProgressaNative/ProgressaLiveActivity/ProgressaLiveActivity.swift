import ActivityKit
import SwiftUI
import WidgetKit

@main
struct ProgressaLiveActivityBundle: WidgetBundle {
    var body: some Widget { ProgressaWorkoutActivity() }
}

// Progressa design tokens (the extension does not share the app's design system).
// Accent fill #AFA3F3 stays legible on the black Island and on the dark lock-screen card.
private enum Tint {
    static let accent = Color(red: 0xAF / 255, green: 0xA3 / 255, blue: 0xF3 / 255)
    static let ground = Color(red: 0x0B / 255, green: 0x0F / 255, blue: 0x14 / 255)
    static let ink = Color(red: 0xF4 / 255, green: 0xF6 / 255, blue: 0xF8 / 255)
    static let muted = Color(red: 0xA9 / 255, green: 0xB3 / 255, blue: 0xC1 / 255)
    static let heart = Color(red: 0xFF / 255, green: 0x8A / 255, blue: 0x8A / 255)
}

private typealias ActivityState = WorkoutActivityAttributes.ContentState

struct ProgressaWorkoutActivity: Widget {
    var body: some WidgetConfiguration {
        if #available(iOS 18.0, *) {
            // The small size is the one in the Smart Stack of a paired Apple Watch.
            return configuration.supplementalActivityFamilies([.small])
        } else {
            return configuration
        }
    }

    private var configuration: ActivityConfiguration<WorkoutActivityAttributes> {
        ActivityConfiguration(for: WorkoutActivityAttributes.self) { context in
            Group {
                if #available(iOS 18.0, *) { FamilyCard(attributes: context.attributes, state: context.state) }
                else { LockScreenCard(attributes: context.attributes, state: context.state) }
            }
            .activityBackgroundTint(Tint.ground)
            .activitySystemActionForegroundColor(Tint.ink)
            .widgetURL(context.attributes.url)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Image(systemName: context.attributes.icon).font(.title3).foregroundStyle(Tint.accent).accessibilityLabel("Progressa workout")
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Elapsed(state: context.state).font(.headline).frame(width: 90)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(context.state.title).font(.headline).lineLimit(1).privacySensitive()
                        HStack(spacing: 12) {
                            Progress(attributes: context.attributes, state: context.state)
                            Spacer(minLength: 0)
                            Extras(state: context.state)
                        }.font(.subheadline.weight(.medium))
                    }.padding(.bottom, 8)
                }
            } compactLeading: {
                Image(systemName: context.state.pausedElapsed == nil ? context.attributes.icon : "pause.fill").foregroundStyle(Tint.accent)
                    .accessibilityLabel(context.state.pausedElapsed == nil ? "Workout in progress" : "Workout paused")
            } compactTrailing: {
                Group {
                    if let end = context.state.runningRest { RestCountdownText(end: end).foregroundStyle(Tint.accent) }
                    else { Elapsed(state: context.state) }
                }.font(.caption.weight(.semibold)).frame(width: 52)
            } minimal: {
                if context.attributes.isOutdoor == true {
                    Image(systemName: context.state.pausedElapsed == nil ? context.attributes.icon : "pause.fill")
                        .foregroundStyle(Tint.accent).accessibilityLabel("Workout in progress")
                } else {
                    Text("\(context.state.loggedSets)").font(.caption.weight(.semibold))
                        .foregroundStyle(Tint.accent).accessibilityLabel("\(context.state.loggedSets) sets logged")
                }
            }
            .widgetURL(context.attributes.url)
            .keylineTint(Tint.accent)
        }
    }
}

private extension WorkoutActivityAttributes {
    var icon: String { symbol ?? "dumbbell" }
}

private extension ActivityState {
    var runningRest: Date? { restEndsAt.flatMap { $0 > .now ? $0 : nil } }
    var currentHeartRate: Int? { (heartRateUntil ?? .distantPast) > .now ? heartRate : nil }
}

@available(iOS 18.0, *)
private struct FamilyCard: View {
    @Environment(\.activityFamily) private var family
    let attributes: WorkoutActivityAttributes
    let state: ActivityState

    var body: some View {
        if family == .small {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Image(systemName: attributes.icon).foregroundStyle(Tint.accent)
                    Text(state.pausedElapsed == nil ? state.title : "Paused").lineLimit(1).privacySensitive()
                }.font(.caption.weight(.semibold))
                Elapsed(state: state, alignment: .leading).font(.title2.weight(.semibold))
                HStack(spacing: 8) {
                    if state.runningRest == nil { Progress(attributes: attributes, state: state) }
                    Extras(state: state)
                }.font(.caption2.weight(.medium))
            }
            .foregroundStyle(Tint.ink).padding(8).frame(maxWidth: .infinity, alignment: .leading)
        } else {
            LockScreenCard(attributes: attributes, state: state)
        }
    }
}

private struct LockScreenCard: View {
    let attributes: WorkoutActivityAttributes
    let state: ActivityState

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label(state.pausedElapsed == nil ? "Workout in progress" : "Paused", systemImage: state.pausedElapsed == nil ? attributes.icon : "pause.fill")
                    .font(.subheadline.weight(.semibold)).foregroundStyle(Tint.accent)
                Spacer(minLength: 8)
                Elapsed(state: state).font(.title2.weight(.semibold)).foregroundStyle(Tint.ink).frame(maxWidth: 110)
            }
            Text(state.title).font(.headline).foregroundStyle(Tint.ink).lineLimit(1).privacySensitive()
            HStack(spacing: 12) {
                Progress(attributes: attributes, state: state).foregroundStyle(Tint.muted)
                Spacer(minLength: 0)
                Extras(state: state)
            }.font(.subheadline.weight(.medium))
        }
        .padding(16)
    }
}

/// Sets logged, or the distance.
private struct Progress: View {
    let attributes: WorkoutActivityAttributes
    let state: ActivityState

    var body: some View {
        if attributes.isOutdoor == true {
            Text(String(format: "%.2f km", (state.distanceMeters ?? 0) / 1_000)).monospacedDigit()
        } else {
            Text("\(state.loggedSets) set\(state.loggedSets == 1 ? "" : "s") logged").lineLimit(1)
        }
    }
}

/// The running rest and the heart rate, when there are any.
private struct Extras: View {
    let state: ActivityState

    var body: some View {
        HStack(spacing: 12) {
            if let end = state.runningRest {
                HStack(spacing: 4) {
                    Image(systemName: "timer")
                    RestCountdownText(end: end).frame(maxWidth: 48)
                }.foregroundStyle(Tint.accent).accessibilityElement(children: .combine).accessibilityLabel("Rest")
            }
            if let heartRate = state.currentHeartRate {
                Label("\(heartRate)", systemImage: "heart.fill").foregroundStyle(Tint.heart).monospacedDigit()
                    .privacySensitive().accessibilityLabel("Heart rate \(heartRate)")
            }
        }
    }
}

private struct RestCountdownText: View {
    let end: Date
    var body: some View { Text(timerInterval: Date.now...max(.now, end), countsDown: true).monospacedDigit().multilineTextAlignment(.trailing) }
}

private struct Elapsed: View {
    let state: ActivityState
    var alignment: TextAlignment = .trailing

    var body: some View {
        Group {
            if let paused = state.pausedElapsed { Text(Self.text(paused)) }
            else { Text(timerInterval: state.startedAt...state.startedAt.addingTimeInterval(8 * 3_600), countsDown: false) }
        }
        .monospacedDigit().multilineTextAlignment(alignment)
        .frame(maxWidth: .infinity, alignment: alignment == .leading ? .leading : .trailing)
        .accessibilityLabel("Workout duration")
    }

    private static func text(_ seconds: TimeInterval) -> String {
        let total = Int(seconds), hours = total / 3_600
        return hours > 0 ? String(format: "%d:%02d:%02d", hours, total % 3_600 / 60, total % 60) : String(format: "%d:%02d", total / 60, total % 60)
    }
}

#if DEBUG
private let strengthSample = ActivityState(
    title: "Push Day", startedAt: .now.addingTimeInterval(-1260), loggedSets: 8, exerciseName: "Bench Press", endedAt: nil,
    restEndsAt: .now.addingTimeInterval(75), heartRate: 128, heartRateUntil: .now.addingTimeInterval(100)
)
private let pausedSample = ActivityState(title: "Run", startedAt: .now, loggedSets: 0, exerciseName: nil, endedAt: nil, pausedElapsed: 1_325, distanceMeters: 4_210)

@available(iOS 17.0, *)
#Preview("Workout", as: .content, using: WorkoutActivityAttributes(workoutID: "preview")) {
    ProgressaWorkoutActivity()
} contentStates: { strengthSample }

@available(iOS 17.0, *)
#Preview("Outdoor, paused", as: .content, using: WorkoutActivityAttributes(workoutID: "preview", isOutdoor: true, symbol: "figure.run")) {
    ProgressaWorkoutActivity()
} contentStates: { pausedSample }

@available(iOS 17.0, *)
#Preview("Dynamic Island", as: .dynamicIsland(.expanded), using: WorkoutActivityAttributes(workoutID: "preview")) {
    ProgressaWorkoutActivity()
} contentStates: { strengthSample }
#endif
