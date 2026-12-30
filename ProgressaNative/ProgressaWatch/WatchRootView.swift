import SwiftUI

struct WatchRootView: View {
    @ObservedObject var model: WatchSessionModel
    @ObservedObject var rest: RestTimer

    var body: some View {
        Group {
            if let recording = model.recording, recording.isOwnOutdoor {
                WatchOutdoorView(model: model, title: recording.title, activity: recording.activity, isIndoor: recording.isIndoor, target: recording.target)
            } else if let workout = model.workout {
                workoutView(workout).userActivity(WatchHandoff.activity) { $0.isEligibleForHandoff = true; $0.title = workout.title }
            } else {
                WatchHomeView(model: model)
            }
        }
        .sheet(item: $model.summary) { WatchSummaryView(summary: $0, usesPounds: model.usesPounds) }
        .alert("Progressa", isPresented: Binding(get: { model.message != nil }, set: { if !$0 { model.message = nil } })) {
            Button("OK") {}
        } message: { Text(model.message ?? "") }
    }

    @ViewBuilder private func workoutView(_ workout: WatchActiveWorkout) -> some View {
        if !model.hasControls { WatchPassiveView(model: model, rest: rest, workout: workout) }
        else if workout.activity == .strength { WatchStrengthView(model: model, rest: rest, workout: workout) }
        else { WatchOutdoorView(model: model, title: workout.title, activity: workout.activity, isIndoor: false, target: workout.target) }
    }
}

struct WatchHomeView: View {
    @ObservedObject var model: WatchSessionModel

    var body: some View {
        NavigationStack {
            List {
                if !model.isSignedIn {
                    Label("Open Progressa on your iPhone and sign in.", systemImage: "iphone").font(.footnote).foregroundStyle(WatchColor.muted)
                }
                if !model.plannedToday.isEmpty {
                    Section("Today") { ForEach(model.plannedToday) { planned($0) } }
                }
                Section("Start") {
                    start("Strength", "dumbbell.fill") { await model.startStrength() }
                    ForEach([WatchActivity.run, .ride, .walk, .hike]) { activity in
                        start(activity.title, activity.systemImage) { await model.startOutdoor(activity) }
                    }
                    start("Indoor run", "figure.run.treadmill") { await model.startOutdoor(.run, isIndoor: true) }
                    start("Indoor ride", "figure.indoor.cycle") { await model.startOutdoor(.ride, isIndoor: true) }
                }
                Section {
                    NavigationLink { WatchSettingsView(model: model) } label: { row("Settings", "gearshape.fill", WatchColor.muted) }
                    if model.pendingCount > 0 { WatchPendingLabel(count: model.pendingCount) }
                }
            }
            .navigationTitle("Progressa")
            .disabled(model.isStarting)
            .overlay { if model.isStarting { ProgressView() } }
        }
    }

    private func start(_ title: String, _ image: String, _ action: @escaping () async -> Void) -> some View {
        Button { Task { await action() } } label: { row(title, image, WatchColor.accent) }.disabled(!model.isSignedIn)
    }

    private func row(_ title: String, _ image: String, _ color: Color) -> some View {
        HStack(spacing: 10) {
            Image(systemName: image).foregroundStyle(color).frame(width: 26).accessibilityHidden(true)
            Text(title).font(.headline)
        }
    }

    private func planned(_ session: WatchPlannedSession) -> some View {
        Button { Task { await model.start(session) } } label: {
            HStack(spacing: 10) {
                Image(systemName: session.activity.systemImage).foregroundStyle(WatchColor.accent).frame(width: 26).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(session.title).font(.headline).lineLimit(2)
                    Text(detail(session)).font(.caption2).foregroundStyle(WatchColor.muted).lineLimit(2)
                }
            }
        }
        .disabled(session.needsPhone)
    }

    private func detail(_ session: WatchPlannedSession) -> String {
        if session.needsPhone { return "Start this one on your iPhone" }
        if session.activity == .strength { return "\(session.exercises.count) exercise\(session.exercises.count == 1 ? "" : "s")" }
        return session.target ?? session.subtitle
    }
}

/// What the phone does not have yet.
struct WatchPendingLabel: View {
    let count: Int
    var body: some View {
        Label("\(count) change\(count == 1 ? "" : "s") waiting for iPhone", systemImage: "iphone.slash")
            .font(.caption2).foregroundStyle(WatchColor.warning).listRowBackground(Color.clear)
    }
}

struct WatchSummaryView: View {
    let summary: WatchSessionModel.Summary
    let usesPounds: Bool
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                Label(summary.title, systemImage: summary.activity.systemImage).font(.headline).foregroundStyle(WatchColor.accent)
                Text(OutdoorTrack.timeText(summary.seconds)).font(.display(34, relativeTo: .largeTitle))
                if summary.activity == .strength {
                    let rules = SetFieldRules(usesPounds: usesPounds)
                    WatchMetric(value: "\(summary.setCount)", unit: summary.setCount == 1 ? "set" : "sets")
                    if summary.volumeKg > 0 { WatchMetric(value: rules.display(kg: summary.volumeKg).formatted(.number.precision(.fractionLength(0))), unit: "\(rules.weightUnit) volume") }
                } else if let meters = summary.result?.distanceMeters {
                    let speed = WatchText.speed(summary.activity, meters: meters, seconds: summary.seconds)
                    WatchMetric(value: WatchText.distance(meters), unit: "km")
                    WatchMetric(value: speed.value, unit: speed.unit)
                }
                if let average = summary.result?.averageHeartRate {
                    WatchMetric(value: "\(Int(average.rounded()))", unit: "avg bpm", systemImage: "heart.fill", color: WatchColor.heart)
                }
                if let energy = summary.result?.energyKcal { WatchMetric(value: WatchText.energy(energy), unit: "kcal") }
                if summary.isSaving { ProgressView("Saving").font(.footnote) }
                else if summary.result?.healthUUID != nil { Label("Saved in Apple Health", systemImage: "checkmark.circle.fill").font(.footnote).foregroundStyle(WatchColor.success) }
                Button("Done") { dismiss() }.buttonStyle(WatchPrimaryButton()).padding(.top, 4)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .navigationTitle("Finished")
    }
}

/// With the controls off, the watch measures and everything else happens on the phone.
struct WatchPassiveView: View {
    @ObservedObject var model: WatchSessionModel
    @ObservedObject var rest: RestTimer
    let workout: WatchActiveWorkout

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(workout.title).font(.headline).foregroundStyle(WatchColor.accent).lineLimit(1)
            Text(workout.startedAt, style: .timer).font(.display(36, relativeTo: .largeTitle)).lineLimit(1).minimumScaleFactor(0.6)
            WatchMetric(value: WatchText.heartRate(model.live), unit: "bpm", systemImage: "heart.fill", color: WatchColor.heart, size: 26)
            if let countdown = rest.countdown {
                HStack { Image(systemName: "timer"); WatchRestClock(countdown: countdown) }.foregroundStyle(WatchColor.accent)
            }
            Spacer(minLength: 0)
            if model.isRecordingWorkout { Text("Log and finish on your iPhone.").font(.caption2).foregroundStyle(WatchColor.muted).fixedSize(horizontal: false, vertical: true) }
            else { Button("Measure on watch") { Task { await model.recordHere() } }.buttonStyle(WatchPrimaryButton()) }
        }
        .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 6)
    }
}

struct WatchRestClock: View {
    let countdown: RestCountdown
    var body: some View {
        TimelineView(.periodic(from: countdown.startedAt, by: 1)) { Text(RestCountdown.text(countdown.remaining(at: $0.date))).font(.display(24)) }
    }
}

struct WatchSettingsView: View {
    @ObservedObject var model: WatchSessionModel

    var body: some View {
        List {
            Section("Rest timer") {
                Stepper(value: binding(\.rest.seconds), in: RestTimerSettings.range, step: RestTimerSettings.step) { Text(RestCountdown.text(model.settings.rest.seconds)).font(.display(20)) }
                Toggle("Start after each set", isOn: binding(\.rest.startsAfterSet))
                Toggle("Alert when over", isOn: binding(\.rest.alertEnabled))
            }
            Section("Logging") {
                Picker("Weight", selection: binding(\.weightUnit)) {
                    Text("As on iPhone").tag(WatchSettings.WeightUnit.profile)
                    Text("kg").tag(WatchSettings.WeightUnit.kg)
                    Text("lb").tag(WatchSettings.WeightUnit.lb)
                }
                Picker("Crown, weight", selection: binding(\.weightStepKg)) {
                    ForEach(WatchSettings.weightStepChoices, id: \.self) { Text(WatchSettings.stepText($0, usesPounds: model.usesPounds)).tag($0) }
                }
                Picker("Crown, reps", selection: binding(\.repsStep)) { ForEach(Array(WatchSettings.repsSteps), id: \.self) { Text("\($0)").tag($0) } }
                Toggle("Haptics", isOn: binding(\.hapticsEnabled))
            }
            Section {
                Toggle("Join workouts from iPhone", isOn: binding(\.recordsWithWatch))
                Toggle("Controls on watch", isOn: binding(\.watchHasControls))
            } footer: { Text("These settings stay the same on your iPhone.") }
        }
        .navigationTitle("Settings")
    }

    private func binding<Value>(_ path: WritableKeyPath<WatchSettings, Value>) -> Binding<Value> {
        Binding(get: { model.settings[keyPath: path] }, set: { value in model.change { $0[keyPath: path] = value } })
    }
}
