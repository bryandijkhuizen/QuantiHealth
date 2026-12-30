import SwiftUI

/// Below a workout in progress: the rest timer and Finish.
struct WorkoutBottomBar: View {
    @EnvironmentObject private var model: ProgressaModel
    @Environment(\.pgAccent) private var accent
    @ObservedObject var rest: RestTimer
    let onFinish: () -> Void
    @State private var showingTimer = false

    var body: some View {
        VStack(spacing: PGSpacing.sm) {
            if let countdown = rest.countdown {
                HStack(spacing: PGSpacing.sm) {
                    Button { rest.add(-RestTimerSettings.step) } label: { Text("−15").font(PGFont.captionBold()) }
                        .buttonStyle(.pgRound).accessibilityLabel("15 seconds less rest")
                    Button { showingTimer = true } label: {
                        VStack(spacing: 2) {
                            Text("Rest").font(PGFont.micro()).foregroundStyle(PGColor.muted)
                            RestClock(countdown: countdown, size: 24)
                        }.frame(maxWidth: .infinity).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                    Button { rest.add(RestTimerSettings.step) } label: { Text("+15").font(PGFont.captionBold()) }
                        .buttonStyle(.pgRound).accessibilityLabel("15 seconds more rest")
                    Button { rest.stop() } label: { Image(systemName: "forward.end.fill") }.buttonStyle(.pgRound).accessibilityLabel("Skip rest")
                }
            }
            HStack(spacing: PGSpacing.sm) {
                if rest.countdown == nil {
                    Button { rest.start() } label: {
                        Label(RestCountdown.text(rest.settings.seconds), systemImage: "timer").frame(minHeight: PGMetrics.primaryButtonHeight)
                    }
                    .buttonStyle(.pgSecondary)
                    .accessibilityLabel("Start rest, \(RestCountdown.text(rest.settings.seconds))")
                    .contextMenu { Button("Rest Timer Settings", systemImage: "gearshape") { showingTimer = true } }
                }
                Button(action: onFinish) {
                    HStack { if model.isChangingWorkout { ProgressView().tint(PGColor.onAccent) }; Label("Finish workout", systemImage: "checkmark") }
                }
                .buttonStyle(.pgPrimary).disabled(model.isChangingWorkout)
            }
        }
        .sheet(isPresented: $showingTimer) { RestTimerSheet(rest: rest) }
    }
}

struct RestClock: View {
    let countdown: RestCountdown
    var size: CGFloat = 20
    var body: some View {
        TimelineView(.periodic(from: countdown.startedAt, by: 1)) { context in
            Text(RestCountdown.text(countdown.remaining(at: context.date)))
                .font(PGFont.display(size)).monospacedDigit().foregroundStyle(PGColor.ink)
        }
    }
}

struct RestTimerSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.pgAccent) private var accent
    @ObservedObject var rest: RestTimer

    var body: some View {
        NavigationStack {
            PGForm {
                Section {
                    VStack(spacing: PGSpacing.lg) {
                        if let countdown = rest.countdown {
                            TimelineView(.periodic(from: countdown.startedAt, by: 1)) { context in
                                let total = max(1, countdown.endsAt.timeIntervalSince(countdown.startedAt))
                                ZStack {
                                    Circle().stroke(PGColor.surfaceRaised, lineWidth: 10)
                                    Circle().trim(from: 0, to: countdown.remaining(at: context.date) / total)
                                        .stroke(accent.color, style: StrokeStyle(lineWidth: 10, lineCap: .round)).rotationEffect(.degrees(-90))
                                    Text(RestCountdown.text(countdown.remaining(at: context.date))).font(PGFont.display(44)).monospacedDigit()
                                        .foregroundStyle(PGColor.ink)
                                }.frame(width: 180, height: 180)
                            }
                            HStack(spacing: PGSpacing.sm) {
                                Button("−15 s") { rest.add(-RestTimerSettings.step) }
                                Button("+15 s") { rest.add(RestTimerSettings.step) }
                                Button { rest.start() } label: { Image(systemName: "arrow.counterclockwise") }.accessibilityLabel("Restart rest")
                            }.buttonStyle(.pgSecondary)
                            Button("Stop") { rest.stop() }.buttonStyle(PGSecondaryButtonStyle(fullWidth: true, role: .destructive))
                        } else {
                            Text(RestCountdown.text(rest.settings.seconds)).font(PGFont.display(44)).foregroundStyle(PGColor.ink)
                            Button("Start rest") { rest.start() }.buttonStyle(.pgPrimary)
                        }
                    }
                    .frame(maxWidth: .infinity).padding(.vertical, PGSpacing.md)
                }
                RestSettingsSection(rest: rest)
            }
            .navigationTitle("Rest timer").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}

struct RestSettingsSection: View {
    @ObservedObject var rest: RestTimer

    var body: some View {
        Section {
            Stepper(value: $rest.settings.seconds, in: RestTimerSettings.range, step: RestTimerSettings.step) {
                LabeledContent("Rest time", value: RestCountdown.text(rest.settings.seconds))
            }
            Toggle("Start after each set", isOn: $rest.settings.startsAfterSet)
            Toggle("Alert when rest is over", isOn: $rest.settings.alertEnabled)
        } header: { Text("Rest timer").pgHeader() } footer: {
            Text("A vibration in Progressa, a notification when your phone is locked or you use another app.")
        }
    }
}

/// Me › Workout settings.
struct WorkoutSettingsView: View {
    @ObservedObject var rest: RestTimer
    @ObservedObject var health: StrengthHealthSync
    var watch: PhoneWatchLink?

    var body: some View {
        PGForm {
            RestSettingsSection(rest: rest)
            Section {
                Toggle("Save strength workouts", isOn: $health.isEnabled)
            } header: { Text("Apple Health").pgHeader() } footer: {
                Text("If your watch or another app recorded the same workout, Progressa links that one and does not add a second.")
            }
            if let watch { WatchSettingsSection(watch: watch) }
        }
        .navigationTitle("Workout settings")
        .onChange(of: health.isEnabled) { if $0 { Task { await health.requestAccess() } } }
    }
}

struct WorkoutSettingsLink: View {
    let live: LiveWorkoutModel
    var body: some View {
        NavigationLink { WorkoutSettingsView(rest: live.rest, health: live.health, watch: live.watch) } label: {
            PGNavRow(title: "Workout settings", subtitle: "Rest timer and Apple Health", systemImage: "timer")
        }
    }
}

/// Only there when Progressa is on a paired Apple Watch.
private struct WatchSettingsSection: View {
    @ObservedObject var watch: PhoneWatchLink

    var body: some View {
        if watch.isInstalled {
            Section {
                Toggle("Measure with Apple Watch", isOn: binding(\.recordsWithWatch))
                Toggle("Controls on Apple Watch", isOn: binding(\.watchHasControls))
                Toggle("Haptics", isOn: binding(\.hapticsEnabled))
                Picker("Weight unit", selection: binding(\.weightUnit)) {
                    Text("As in your profile").tag(WatchSettings.WeightUnit.profile)
                    Text("kg").tag(WatchSettings.WeightUnit.kg)
                    Text("lb").tag(WatchSettings.WeightUnit.lb)
                }
                Picker("Crown step, weight", selection: binding(\.weightStepKg)) {
                    ForEach(WatchSettings.weightStepChoices, id: \.self) { Text(WatchSettings.stepText($0, usesPounds: watch.usesPoundsOnWatch)).tag($0) }
                }
                Picker("Crown step, reps", selection: binding(\.repsStep)) { ForEach(Array(WatchSettings.repsSteps), id: \.self) { Text("\($0)").tag($0) } }
            } header: { Text("Apple Watch").pgHeader() } footer: {
                Text("A workout you start here also starts on your watch, for live heart rate and one entry in Apple Health. With the controls off, the watch only measures. Rest settings are the same on both.")
            }
        }
    }

    private func binding<Value>(_ path: WritableKeyPath<WatchSettings, Value>) -> Binding<Value> {
        Binding(get: { watch.settings[keyPath: path] }, set: { value in watch.change { $0[keyPath: path] = value } })
    }
}

/// An outdoor workout that was started on the watch; the phone only shows it.
struct WatchLiveBar: View {
    @ObservedObject var watch: PhoneWatchLink

    var body: some View {
        if let live = watch.outdoorOnWatch {
            TimelineView(.periodic(from: live.date, by: 1)) { context in
                if live.isCurrent(at: context.date) {
                    HStack(spacing: PGSpacing.md) {
                        Image(systemName: live.isPaused ? "pause.fill" : live.activity.systemImage).foregroundStyle(PGColor.muted).accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 0) {
                            Text("\(live.activity.title) on Apple Watch").font(PGFont.headline()).foregroundStyle(PGColor.ink).lineLimit(1)
                            Text(detail(live)).font(PGFont.caption()).foregroundStyle(PGColor.muted)
                        }
                        Spacer(minLength: PGSpacing.sm)
                        Text(OutdoorTrack.timeText(live.activeSeconds + (live.isPaused ? 0 : max(0, context.date.timeIntervalSince(live.date)))))
                            .font(PGFont.display(20)).foregroundStyle(PGColor.ink)
                    }
                    .padding(.horizontal, PGSpacing.lg).frame(height: LiveResumeBar.height - 8)
                    .background(PGColor.surface, in: Capsule())
                    .overlay(Capsule().strokeBorder(PGColor.line, lineWidth: 1))
                    .padding(.horizontal, PGSpacing.lg).accessibilityElement(children: .combine)
                }
            }
        }
    }

    private func detail(_ live: WatchLive) -> String {
        [String(format: "%.2f km", (live.distanceMeters ?? 0) / 1_000), live.heartRate.map { "\(Int($0.rounded())) bpm" }].compactMap { $0 }.joined(separator: " · ")
    }
}
