import SwiftUI

/// Edit sheet for the health profile fields on the You screen. Built fresh rather than
/// reusing SettingsView's private HealthProfileEditor (old UI), but calls the same
/// AppModel.saveHealthProfile write path.
struct RDHealthProfileEditorScreen: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var hasBirthdate = false
    @State private var birthdate = Date.now
    @State private var biologicalSex = 0
    @State private var weight = ""
    @State private var height = ""
    @State private var bodyFat = ""
    @State private var saving = false

    var body: some View {
        NavigationStack {
            Form {
                Section("Personal") {
                    Toggle("Set date of birth", isOn: $hasBirthdate)
                    if hasBirthdate { DatePicker("Date of birth", selection: $birthdate, in: ...Date.now, displayedComponents: .date) }
                    Picker("Biological sex", selection: $biologicalSex) {
                        Text("Not set").tag(0); Text("Female").tag(1); Text("Male").tag(2); Text("Other").tag(3)
                    }
                }
                Section("Body measurements") {
                    measurementField("Weight", value: $weight, unit: "kg")
                    measurementField("Height", value: $height, unit: "cm")
                    measurementField("Body fat", value: $bodyFat, unit: "%")
                }
            }
            .navigationTitle("Health profile")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(saving ? "Saving…" : "Save") {
                        Task {
                            saving = true
                            await model.saveHealthProfile(
                                birthdate: hasBirthdate ? birthdate : nil, biologicalSex: biologicalSex,
                                bodyMassKg: number(weight), heightCm: number(height), bodyFatPercent: number(bodyFat)
                            )
                            saving = false; dismiss()
                        }
                    }.disabled(saving)
                }
            }
            .onAppear {
                biologicalSex = model.summary.biologicalSex
                weight = display(model.summary.bodyMassKg); height = display(model.summary.heightCm); bodyFat = display(model.summary.bodyFatPercent)
                if model.summary.birthYear > 0,
                   let date = Calendar.current.date(from: DateComponents(
                    year: model.summary.birthYear, month: model.summary.birthMonth, day: model.summary.birthDay
                   )) { hasBirthdate = true; birthdate = date }
            }
        }
    }

    private func measurementField(_ title: String, value: Binding<String>, unit: String) -> some View {
        HStack { TextField(title, text: value).keyboardType(.decimalPad); Text(unit).foregroundStyle(.secondary) }
    }
    private func number(_ value: String) -> Double? {
        Double(value.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: ",", with: "."))
    }
    private func display(_ value: Double) -> String { value > 0 ? value.formatted(.number.precision(.fractionLength(0...1))) : "" }
}
