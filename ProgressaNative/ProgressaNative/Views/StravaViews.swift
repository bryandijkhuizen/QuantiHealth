import SwiftUI

/// Connecting, with the words Strava asks apps to use.
struct StravaConnectButton: View {
    @ObservedObject var strava: StravaModel

    var body: some View {
        Button { Task { await strava.connect() } } label: {
            HStack { if strava.isBusy { ProgressView() }; Text("Connect with Strava") }
        }
        .buttonStyle(.pgPrimary).disabled(strava.isBusy)
    }
}

/// Everything that goes to Strava, before it goes.
struct StravaShareSheet: View {
    @EnvironmentObject private var model: ProgressaModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @Environment(\.pgAccent) private var accent
    @ObservedObject var strava: StravaModel
    let workoutId: String
    @State private var title = ""

    private var workout: ProgressaWorkout? { model.workout(id: workoutId) }
    private var state: StravaModel.ShareState? { strava.shares[workoutId] }

    var body: some View {
        NavigationStack {
            PGForm {
                if let workout {
                    if case .done(let result) = state {
                        Section {
                            Label(Self.text(result), systemImage: result.result == .processing ? "clock" : "checkmark.circle.fill").foregroundStyle(PGColor.ink)
                            if let url = strava.activityURL(workoutId: workoutId) {
                                Button("View on Strava") { openURL(url) }.buttonStyle(.pgPrimary)
                            }
                        } footer: {
                            if result.result == .created || result.result == .processing { Text(StravaSettingsView.healthCopy) }
                        }
                    } else {
                        Section { TextField("Title", text: $title) } header: { Text("Title").pgHeader() }
                        Section {
                            ForEach(workout.exercises.filter { $0.sets.contains { ($0.reps ?? 0) > 0 } }) { exercise in
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(exercise.name).font(PGFont.headline()).foregroundStyle(PGColor.ink)
                                    Text(setsText(exercise)).font(PGFont.caption()).foregroundStyle(PGColor.muted)
                                }.accessibilityElement(children: .combine)
                            }
                        } header: { Text("Exercises").pgHeader() } footer: {
                            Text("Progressa also sends the times, and your calories and heart rate if Apple Health has them. Who can see it is up to your settings in Strava.")
                        }
                        Section {
                            if let problem { Text(problem).font(PGFont.caption()).foregroundStyle(PGColor.danger) }
                            if strava.isConnected {
                                Button { share(workout) } label: {
                                    HStack { if state == .sharing { ProgressView().tint(PGColor.onAccent) }; Text("Share to Strava") }
                                }.buttonStyle(.pgPrimary).disabled(state == .sharing || workout.totalSets == 0)
                            } else {
                                StravaConnectButton(strava: strava)
                            }
                        } footer: { Text(StravaSettingsView.waitForRecording) }.pgPlainRow()
                    }
                }
            }
            .navigationTitle("Strava").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(isDone ? "Done" : "Cancel") { dismiss() } } }
            .interactiveDismissDisabled(state == .sharing)
            .onAppear { strava.clearShare(workoutId); strava.problem = nil; title = workout?.title ?? "" }
        }
        .environment(\.pgTabBarInset, 0)
    }

    private var isDone: Bool { if case .done = state { return true }; return false }

    private var problem: String? {
        if case .failed(let text) = state { return text }
        return strava.problem
    }

    private func share(_ workout: ProgressaWorkout) {
        let calories = model.healthMetadata[workoutId]?.calories
        Task { await strava.share(workout, title: title, usesPounds: model.measurementUnitSystem == .imperial, calories: calories) }
    }

    private func setsText(_ exercise: ProgressaExercise) -> String {
        let rules = SetFieldRules(usesPounds: model.measurementUnitSystem == .imperial)
        return exercise.sets.filter { ($0.reps ?? 0) > 0 }.map { set in
            let reps = "\(set.reps ?? 0)"
            guard let kg = set.weightKg, kg > 0 else { return "\(reps) reps" }
            return "\(rules.format(rules.display(kg: kg))) \(rules.weightUnit) × \(reps)"
        }.joined(separator: ", ")
    }

    static func text(_ result: StravaShareResult) -> String {
        switch result.result {
        case .created: return "Your workout is on Strava, with every exercise and set."
        case .added: return "Strava already had this workout. Your exercises are now in its description."
        case .updated: return "The exercises in the description on Strava are up to date."
        case .processing: return "Strava has your workout and is still processing it. It appears there shortly."
        }
    }
}

/// In a finished workout: share it, or open it on Strava.
struct StravaWorkoutSection: View {
    @ObservedObject var strava: StravaModel
    let workoutId: String
    let onShare: () -> Void

    var body: some View {
        if strava.isAvailable {
            Section {
                if let url = strava.activityURL(workoutId: workoutId) {
                    Link("View on Strava", destination: url)
                    Button("Send exercises again", action: onShare)
                } else {
                    Button(action: onShare) { Label("Share to Strava", systemImage: "square.and.arrow.up") }
                }
            } header: { Text("Strava").pgHeader() }
        }
    }
}

struct StravaMenuButton: View {
    @ObservedObject var strava: StravaModel
    let onShare: () -> Void

    var body: some View {
        if strava.isAvailable { Button("Share to Strava", systemImage: "square.and.arrow.up", action: onShare) }
    }
}

/// Me › Strava. Only there when this user can connect.
struct StravaSettingsLink: View {
    @ObservedObject var strava: StravaModel

    var body: some View {
        if strava.isAvailable {
            NavigationLink { StravaSettingsView(strava: strava) } label: {
                PGNavRow(title: "Strava", subtitle: strava.isConnected ? "Connected" : "Share workouts with your exercises", systemImage: "square.and.arrow.up")
            }
        }
    }
}

struct StravaSettingsView: View {
    @ObservedObject var strava: StravaModel
    @State private var confirming = false

    static let waitForRecording = "Recorded with Apple Watch, and does Strava take that by itself? Wait until it is on Strava. Progressa then adds your exercises to it."
    static let healthCopy = "Strava can save what you share in Apple Health too. To stop that, turn off “Send to Health” in Strava, under Settings › Manage Apps and Devices › Health."

    var body: some View {
        PGForm {
            Section {
                if strava.isConnected {
                    Label("Connected", systemImage: "checkmark.circle.fill").foregroundStyle(PGColor.ink)
                    Button("Disconnect", role: .destructive) { confirming = true }
                        .buttonStyle(PGSecondaryButtonStyle(fullWidth: true, role: .destructive)).disabled(strava.isBusy)
                } else {
                    StravaConnectButton(strava: strava)
                }
                if let problem = strava.problem { Text(problem).font(PGFont.caption()).foregroundStyle(PGColor.danger) }
            } footer: {
                Text("You choose which workouts go to Strava: after finishing one, or later from the workout itself. If Strava already has it from Apple Health, Progressa adds your exercises there.\n\n\(Self.waitForRecording)\n\n\(Self.healthCopy)")
            }
        }
        .navigationTitle("Strava")
        .task { await strava.refresh() }
        .confirmationDialog("Disconnect Strava?", isPresented: $confirming, titleVisibility: .visible) {
            Button("Disconnect", role: .destructive) { Task { await strava.disconnect() } }
        } message: {
            Text(strava.status?.viaQuantivita == true
                 ? "Progressa can no longer share. Quantivita stays connected, and your activities stay on Strava."
                 : "Progressa can no longer share. Your activities stay on Strava.")
        }
    }
}
