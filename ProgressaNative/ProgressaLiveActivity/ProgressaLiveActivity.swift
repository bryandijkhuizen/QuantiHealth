import ActivityKit
import SwiftUI
import WidgetKit

@main
struct ProgressaLiveActivityBundle: WidgetBundle {
    var body: some Widget { ProgressaWorkoutActivity() }
}

struct ProgressaWorkoutActivity: Widget {
    // Progressa design tokens (the extension does not share the app's design system).
    // Accent fill #AFA3F3 stays legible on the black Island and on the dark lock-screen card.
    private let islandPurple = Color(red: 0xAF / 255, green: 0xA3 / 255, blue: 0xF3 / 255)
    private let ground = Color(red: 0x0B / 255, green: 0x0F / 255, blue: 0x14 / 255)
    private let ink = Color(red: 0xF4 / 255, green: 0xF6 / 255, blue: 0xF8 / 255)
    private let muted = Color(red: 0xA9 / 255, green: 0xB3 / 255, blue: 0xC1 / 255)

    var body: some WidgetConfiguration {
        ActivityConfiguration(for: WorkoutActivityAttributes.self) { context in
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Label("Workout in progress", systemImage: "dumbbell").font(.subheadline.weight(.semibold))
                        .foregroundStyle(islandPurple)
                    Spacer(minLength: 8)
                    elapsed(context.state).font(.title2.weight(.semibold)).foregroundStyle(ink).frame(maxWidth: 110)
                }
                Text(context.state.title).font(.headline).foregroundStyle(ink).lineLimit(1).privacySensitive()
                HStack {
                    Text("\(context.state.loggedSets) sets logged").foregroundStyle(muted)
                    Spacer()
                    Label("Continue", systemImage: "arrow.up.forward").foregroundStyle(islandPurple)
                }.font(.subheadline.weight(.medium))
            }
            .padding(16)
            .activityBackgroundTint(ground)
            .activitySystemActionForegroundColor(ink)
            .widgetURL(context.attributes.url)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Image(systemName: "dumbbell").font(.title3).foregroundStyle(islandPurple).accessibilityLabel("Progressa workout")
                }
                DynamicIslandExpandedRegion(.trailing) {
                    elapsed(context.state).font(.headline).frame(width: 90)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(context.state.title).font(.headline).lineLimit(1).privacySensitive()
                        HStack {
                            Text("\(context.state.loggedSets) sets logged")
                            Spacer()
                            Label("Open", systemImage: "arrow.up.forward").foregroundStyle(islandPurple)
                        }.font(.subheadline.weight(.medium))
                    }.padding(.bottom, 8)
                }
            } compactLeading: {
                Image(systemName: "dumbbell").foregroundStyle(islandPurple).accessibilityLabel("Workout in progress")
            } compactTrailing: {
                elapsed(context.state).font(.caption.weight(.semibold)).frame(width: 52)
            } minimal: {
                Text("\(context.state.loggedSets)").font(.caption.weight(.semibold))
                    .foregroundStyle(islandPurple).accessibilityLabel("\(context.state.loggedSets) sets logged")
            }
            .widgetURL(context.attributes.url)
            .keylineTint(islandPurple)
        }
    }

    private func elapsed(_ state: WorkoutActivityAttributes.ContentState) -> some View {
        Text(timerInterval: state.startedAt...max(state.startedAt, state.startedAt.addingTimeInterval(8 * 3600)), countsDown: false)
            .monospacedDigit().multilineTextAlignment(.trailing)
            .accessibilityLabel("Workout duration")
    }
}

@available(iOS 17.0, *)
#Preview("Workout", as: .content, using: WorkoutActivityAttributes(workoutID: "preview")) {
    ProgressaWorkoutActivity()
} contentStates: {
    WorkoutActivityAttributes.ContentState(title: "Push Day", startedAt: .now.addingTimeInterval(-1260), loggedSets: 8, exerciseName: "Bench Press", endedAt: nil)
}

@available(iOS 17.0, *)
#Preview("Dynamic Island", as: .dynamicIsland(.expanded), using: WorkoutActivityAttributes(workoutID: "preview")) {
    ProgressaWorkoutActivity()
} contentStates: {
    WorkoutActivityAttributes.ContentState(title: "Push Day", startedAt: .now.addingTimeInterval(-1260), loggedSets: 8, exerciseName: "Bench Press", endedAt: nil)
}
