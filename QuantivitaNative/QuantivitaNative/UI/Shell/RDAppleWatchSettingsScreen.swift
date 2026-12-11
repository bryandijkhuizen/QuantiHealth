import SwiftUI

/// Dec 11 handoff part 3 — "Apple Watch" sheet from You, showing the same six settings as
/// the watch's own Menu (28b), read/written through the same shared WatchAppSettingsStore so
/// a change here reaches the watch exactly like a change there reaches here.
struct RDAppleWatchSettingsScreen: View {
    @EnvironmentObject private var settingsStore: WatchAppSettingsStore
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section("Weight unit") {
                    Picker("Weight unit", selection: Binding(
                        get: { settingsStore.settings.weightUnit },
                        set: { value in settingsStore.update { $0.weightUnit = value } }
                    )) {
                        ForEach(WatchWeightUnit.allCases) { unit in Text(unit.title.uppercased()).tag(unit) }
                    }
                    .pickerStyle(.segmented)
                }
                Section("Crown step (Log set on the watch)") {
                    Stepper(value: Binding(
                        get: { settingsStore.settings.crownStepKg },
                        set: { value in settingsStore.update { $0.crownStepKg = max(0.5, value) } }
                    ), in: 0.5...25, step: 0.5) {
                        rowLabel("Weight step", value: "\(watchFormat(settingsStore.settings.crownStepKg)) kg")
                    }
                    Stepper(value: Binding(
                        get: { settingsStore.settings.crownStepReps },
                        set: { value in settingsStore.update { $0.crownStepReps = max(1, value) } }
                    ), in: 1...5, step: 1) {
                        rowLabel("Reps step", value: "\(watchFormat(settingsStore.settings.crownStepReps)) rep\(settingsStore.settings.crownStepReps == 1 ? "" : "s")")
                    }
                }
                Section("Rest timer") {
                    Stepper(value: Binding(
                        get: { settingsStore.settings.restTimerSeconds },
                        set: { value in settingsStore.update { $0.restTimerSeconds = max(15, value) } }
                    ), in: 15...300, step: 15) {
                        rowLabel("Duration", value: watchTimeText(settingsStore.settings.restTimerSeconds))
                    }
                    Toggle("Haptic alert", isOn: Binding(
                        get: { settingsStore.settings.restTimerHapticEnabled },
                        set: { value in settingsStore.update { $0.restTimerHapticEnabled = value } }
                    ))
                    Toggle("Auto-start after Save set", isOn: Binding(
                        get: { settingsStore.settings.autoStartRestAfterSaveSet },
                        set: { value in settingsStore.update { $0.autoStartRestAfterSaveSet = value } }
                    ))
                }
                Section("Watch") {
                    Toggle("Haptics", isOn: Binding(
                        get: { settingsStore.settings.hapticsEnabled },
                        set: { value in settingsStore.update { $0.hapticsEnabled = value } }
                    ))
                    Button("Sync with Apple Watch now") { settingsStore.syncNow() }
                    if let lastSyncedAt = settingsStore.lastSyncedAt {
                        Text("Last synced \(lastSyncedAt.formatted(date: .omitted, time: .shortened))")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle("Apple Watch")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
    }

    private func rowLabel(_ title: String, value: String) -> some View {
        HStack {
            Text(title)
            Spacer()
            Text(value).foregroundStyle(.secondary)
        }
    }
}

// watchFormat/watchTimeText in WatchWorkoutView.swift are `private` to that watch-only file
// and not visible here, so this screen keeps its own equivalents rather than sharing them.
private func watchFormat(_ value: Double) -> String {
    value.truncatingRemainder(dividingBy: 1) == 0 ? "\(Int(value))" : String(format: "%.1f", value)
}

private func watchTimeText(_ seconds: TimeInterval) -> String {
    let total = Int(seconds)
    return String(format: "%02d:%02d", total / 60, total % 60)
}
