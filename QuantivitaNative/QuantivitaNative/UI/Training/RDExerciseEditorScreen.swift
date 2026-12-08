import SwiftUI

/// ExerciseEditor: name, weight type as 3 selectable cards (Standard / Bodyweight /
/// Assisted with explanation). The mockup also shows muscle group, equipment and a Strava
/// name picker, but `createTrainingCustomExercise` only accepts name + weight type — there
/// is no write API for the others yet, so (matching the existing app's own scope choice)
/// they're left out rather than built as controls with nothing to save to.
struct RDExerciseEditorScreen: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    var existing: TrainingExerciseOption?
    var onCreate: ((TrainingExerciseOption) -> Void)?

    @State private var name = ""
    @State private var weightType = "standard"
    @State private var saving = false

    private let weightTypes: [(id: String, label: String, hint: String)] = [
        ("standard", "Standard", "The weight you lift, e.g. 30 kg on the bar."),
        ("bodyweight", "Bodyweight", "Your body weight plus any added weight."),
        ("assisted", "Assisted", "Your body weight minus the machine assistance."),
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: RDSpacing.lg) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Name").font(RDFont.captionBold()).foregroundStyle(RDColor.muted)
                    TextField("e.g. Incline Smith Machine Chest Press", text: $name)
                        .font(RDFont.body())
                        .padding(.horizontal, 14).frame(height: 50)
                        .background(RDColor.surface, in: RoundedRectangle(cornerRadius: RDRadius.control, style: .continuous))
                        .disabled(existing != nil)
                }

                VStack(alignment: .leading, spacing: RDSpacing.sm) {
                    Text("How is the weight counted?").font(RDFont.captionBold()).foregroundStyle(RDColor.muted)
                    ForEach(weightTypes, id: \.id) { type in
                        Button {
                            guard existing == nil else { return }
                            weightType = type.id
                        } label: {
                            HStack(spacing: RDSpacing.md) {
                                Circle()
                                    .strokeBorder(weightType == type.id ? RDColor.primary : RDColor.inactiveBorder, lineWidth: weightType == type.id ? 7 : 2)
                                    .frame(width: 22, height: 22)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(type.label).font(RDFont.bodyBold()).foregroundStyle(RDColor.ink)
                                    Text(type.hint).font(RDFont.caption()).foregroundStyle(RDColor.muted)
                                }
                                Spacer()
                            }
                            .padding(RDSpacing.md)
                            .background(RDColor.surface, in: RoundedRectangle(cornerRadius: RDRadius.row, style: .continuous))
                            .overlay {
                                RoundedRectangle(cornerRadius: RDRadius.row, style: .continuous)
                                    .strokeBorder(weightType == type.id ? RDColor.primary : .clear, lineWidth: 2)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }

                Text(existing != nil
                     ? "Muscle group, equipment and Strava name aren't editable for existing exercises yet."
                     : "Muscle group and a Strava name match can be set later, once this exercise appears in your library.")
                    .font(RDFont.caption()).foregroundStyle(RDColor.muted)
            }
            .padding(.horizontal, RDSpacing.lg)
            .padding(.vertical, RDSpacing.md)
        }
        .background(RDColor.background)
        .navigationTitle(existing == nil ? "New exercise" : existing!.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if existing == nil {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        Task { await create() }
                    } label: {
                        if saving { ProgressView() } else { Text("Save").bold() }
                    }
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || saving)
                }
            }
        }
        .onAppear {
            if let existing { name = existing.name; weightType = existing.weightType }
        }
    }

    private func create() async {
        saving = true; defer { saving = false }
        if let created = await model.createTrainingCustomExercise(name: name.trimmingCharacters(in: .whitespaces), weightType: weightType) {
            onCreate?(created)
            dismiss()
        }
    }
}
