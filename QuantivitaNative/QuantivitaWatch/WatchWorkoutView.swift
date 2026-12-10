import SwiftUI
import HealthKit

/// The watch's only screen: live timer/heart rate/kcal plus Pause/End, driven entirely by
/// WatchWorkoutManager. The session itself is started either locally (Start button, for
/// standalone watch testing) or remotely when the iPhone calls startWatchApp(with:) — in
/// that case WatchWorkoutManagerLaunchHandler.start(with:) (QuantivitaWatchApp.swift) calls
/// into the same manager before this view ever appears idle.
struct WatchWorkoutView: View {
    @EnvironmentObject private var manager: WatchWorkoutManager
    @State private var ending = false

    private var timeText: String {
        let total = Int(manager.elapsedSeconds)
        return String(format: "%02d:%02d", total / 60, total % 60)
    }

    var body: some View {
        Group {
            if manager.justFinished {
                finishedSummary
            } else {
                liveOrIdle
            }
        }
        .padding()
        .onAppear { manager.recoverIfNeeded() }
    }

    // Not a ScrollView before: on the watch's small screen, a long lastError (a raw
    // HealthKit NSError message, arbitrary length) wrapped past what fit in this fixed
    // VStack and got clipped — "unable to perform end..." was genuinely all that was ever
    // visible, not a display artifact. Scrollable now so the whole message can be read.
    private var liveOrIdle: some View {
        ScrollView {
            VStack(spacing: 8) {
                Text(timeText)
                    .font(.system(size: 34, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                HStack(spacing: 16) {
                    Label(manager.heartRateBpm.map { "\(Int($0)) bpm" } ?? "-- bpm", systemImage: "heart.fill")
                    Label("\(Int(manager.activeEnergyKcal)) kcal", systemImage: "flame.fill")
                }
                .font(.footnote)
                .foregroundStyle(.secondary)
                if let error = manager.lastError {
                    Text(error).font(.caption2).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
                }
                if manager.isActive {
                    HStack(spacing: 12) {
                        Button(manager.runningState == .paused ? "Resume" : "Pause") {
                            manager.runningState == .paused ? manager.resume() : manager.pause()
                        }
                        Button("End") {
                            guard !ending else { return }
                            ending = true
                            Task {
                                await manager.finish(metadata: manager.defaultMetadata())
                                ending = false
                            }
                        }
                        .tint(.red)
                        .disabled(ending)
                    }
                } else {
                    Button("Start") {
                        manager.start(activityType: .traditionalStrengthTraining, externalId: UUID().uuidString)
                    }
                }
            }
        }
    }

    /// Shown right after a workout saves — a minimal "it's done, here's what got recorded"
    /// screen (reusing the same stats liveOrIdle already tracked) instead of dropping
    /// straight back to a bare Start button with no acknowledgement. Not a recovery-score
    /// view: that's computed on the iPhone from a much wider slice of Health data than this
    /// companion app has any access to.
    private var finishedSummary: some View {
        VStack(spacing: 10) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 32))
                .foregroundStyle(.green)
            Text("Workout saved")
                .font(.headline)
            Text(timeText)
                .font(.system(size: 22, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(.secondary)
            HStack(spacing: 16) {
                Label(manager.heartRateBpm.map { "\(Int($0)) bpm" } ?? "-- bpm", systemImage: "heart.fill")
                Label("\(Int(manager.activeEnergyKcal)) kcal", systemImage: "flame.fill")
            }
            .font(.footnote)
            .foregroundStyle(.secondary)
            Spacer()
            Button("Done") { manager.dismissSummary() }
        }
    }
}

#Preview {
    WatchWorkoutView().environmentObject(WatchWorkoutManager())
}
