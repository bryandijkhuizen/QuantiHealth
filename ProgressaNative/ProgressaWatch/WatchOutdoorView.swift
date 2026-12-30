import SwiftUI

/// Run, ride, walk or hike, started here or on the phone.
struct WatchOutdoorView: View {
    @ObservedObject var model: WatchSessionModel
    let title: String
    let activity: WatchActivity
    let isIndoor: Bool
    let target: String?
    @State private var confirmsDiscard = false
    @State private var confirmsFinish = false

    var body: some View {
        TabView {
            metrics
            controls
        }.tabViewStyle(.verticalPage)
    }

    private var metrics: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let seconds = seconds(at: context.date), speed = WatchText.speed(activity, meters: model.live?.distanceMeters, seconds: seconds)
            VStack(alignment: .leading, spacing: 3) {
                Label(model.isPaused ? "Paused" : title, systemImage: model.isPaused ? "pause.fill" : activity.systemImage)
                    .font(.footnote.weight(.semibold)).foregroundStyle(model.isPaused ? WatchColor.warning : WatchColor.accent).lineLimit(1)
                Text(OutdoorTrack.timeText(seconds)).font(.display(38, relativeTo: .largeTitle)).lineLimit(1).minimumScaleFactor(0.6)
                WatchMetric(value: WatchText.distance(model.live?.distanceMeters), unit: "km", size: 26)
                WatchMetric(value: speed.value, unit: speed.unit, size: 22)
                HStack(spacing: 12) {
                    WatchMetric(value: WatchText.heartRate(model.live), unit: "bpm", systemImage: "heart.fill", color: WatchColor.heart)
                    WatchMetric(value: WatchText.energy(model.live?.energyKcal), unit: "kcal")
                }
                if let target { Text(target).font(.caption2).foregroundStyle(WatchColor.muted).lineLimit(1) }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading).padding(.horizontal, 6)
        }
    }

    /// Between two measurements the clock goes on by itself.
    private func seconds(at date: Date) -> TimeInterval {
        if let live = model.live { return live.activeSeconds + (live.isPaused ? 0 : max(0, date.timeIntervalSince(live.date))) }
        return max(0, date.timeIntervalSince(model.recording?.startedAt ?? model.workout?.startedAt ?? date))
    }

    private var controls: some View {
        ScrollView {
            VStack(spacing: 8) {
                Button { model.setPaused(!model.isPaused) } label: { Label(model.isPaused ? "Resume" : "Pause", systemImage: model.isPaused ? "play.fill" : "pause.fill") }
                    .buttonStyle(WatchPrimaryButton())
                Button { confirmsFinish = true } label: { Label("Finish", systemImage: "checkmark") }.buttonStyle(WatchSecondaryButton())
                if model.recording?.isOwnOutdoor == true {
                    Button { confirmsDiscard = true } label: { Label("Discard", systemImage: "trash") }.buttonStyle(WatchSecondaryButton(color: WatchColor.danger))
                } else if !model.isRecordingWorkout {
                    Button { Task { await model.recordHere() } } label: { Label("Measure on watch", systemImage: "heart.fill") }.buttonStyle(WatchSecondaryButton()).disabled(model.isStarting)
                }
                if model.pendingCount > 0 { WatchPendingLabel(count: model.pendingCount) }
            }
        }
        .confirmationDialog("Finish workout?", isPresented: $confirmsFinish) {
            Button("Finish and save") { Task { await model.finish() } }
            Button("Keep going", role: .cancel) {}
        }
        .confirmationDialog("Discard this workout?", isPresented: $confirmsDiscard) {
            Button("Discard", role: .destructive) { Task { await model.discardOutdoor() } }
            Button("Keep going", role: .cancel) {}
        } message: { Text("Nothing is saved.") }
    }
}
