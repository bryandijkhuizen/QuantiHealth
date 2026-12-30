import SwiftUI

/// Corrects a strength workout's name and start/end time. Exercises and sets are edited in
/// Progressa. Saving refreshes the workouts, which RDWorkoutDetailScreen picks up by itself.
struct RDEditWorkoutScreen: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let workout: Workout

    @State private var session: WorkoutEditSession?
    @State private var confirmDiscard = false

    var body: some View {
        NavigationStack {
            Group {
                if let session {
                    EditBody(session: session)
                } else {
                    ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .background(RDColor.background)
            .navigationTitle("Edit workout")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { if session?.isDirty == true { confirmDiscard = true } else { dismiss() } }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { Task { await save() } }
                        .font(RDFont.bodyBold())
                        .disabled(session == nil || session?.isSaving == true)
                }
            }
            .confirmationDialog("Discard changes?", isPresented: $confirmDiscard, titleVisibility: .visible) {
                Button("Discard", role: .destructive) { dismiss() }
                Button("Keep editing", role: .cancel) {}
            }
            .task {
                guard session == nil else { return }
                session = await WorkoutEditSession.load(workout: workout, model: model)
            }
        }
    }

    private func save() async {
        guard let session else { return }
        let ok = await session.save(model: model)
        if ok { dismiss() }
    }
}

private struct EditBody: View {
    @ObservedObject var session: WorkoutEditSession

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: RDSpacing.md) {
                RDCard {
                    TextField("Workout name", text: $session.title).font(RDFont.cardTitle()).foregroundStyle(RDColor.ink)
                    RDRowDivider()
                    DatePicker("Start", selection: $session.startTime, displayedComponents: [.date, .hourAndMinute]).font(RDFont.body())
                    DatePicker("End", selection: $session.endTime, in: session.startTime..., displayedComponents: [.date, .hourAndMinute]).font(RDFont.body())
                }
                if let error = session.error { Text(error).font(RDFont.caption()).foregroundStyle(RDColor.destructive) }
                Text("Change exercises and sets in Progressa.")
                    .font(RDFont.caption()).foregroundStyle(RDColor.muted)
                    .padding(.horizontal, RDSpacing.xs)
            }
            .padding(.horizontal, RDSpacing.lg)
            .padding(.vertical, RDSpacing.md)
        }
    }
}
