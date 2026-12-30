import SwiftUI

/// Slim bar above the tab bar while a strength workout from before training moved to Progressa
/// is still open (TrainingHandoff).
struct RDTrainingHandoffBar: View {
    let leftover: TrainingHandoff.Leftover
    let onOpen: () -> Void

    var body: some View {
        Button(action: onOpen) {
            HStack(spacing: RDSpacing.sm) {
                Image(systemName: "figure.strengthtraining.traditional").foregroundStyle(RDColor.primaryText)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Unfinished workout").font(RDFont.captionBold()).foregroundStyle(RDColor.ink)
                    Text("\(leftover.workout.title) · \(leftover.startedAt.formatted(.dateTime.day().month().hour().minute()))")
                        .font(RDFont.caption()).foregroundStyle(RDColor.muted).lineLimit(1)
                }
                Spacer()
                Text("Open").font(RDFont.bodyBold()).foregroundStyle(RDColor.primaryText)
            }
            .padding(.horizontal, RDSpacing.md)
            .frame(height: 52)
            .background(RDColor.primaryTint)
            .background(RDColor.surface)
            .clipShape(RoundedRectangle(cornerRadius: RDRadius.control, style: .continuous))
        }
        .buttonStyle(.plain)
    }
}

struct RDTrainingHandoffSheet: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var handoff: TrainingHandoff
    @State private var confirmingFinish = false
    @State private var confirmingRemove = false
    @State private var finishing = false

    var body: some View {
        NavigationStack {
            ScrollView {
                if let leftover = handoff.leftover {
                    VStack(alignment: .leading, spacing: RDSpacing.md) {
                        summaryCard(leftover)
                        if !leftover.unsaved.isEmpty { unsavedCard(leftover) }
                        if let error = handoff.error {
                            Text(error).font(RDFont.caption()).foregroundStyle(RDColor.destructive)
                        }
                        RDButton(title: "Continue in Progressa", style: .primary) { Task { await handoff.continueInProgressa() } }
                        RDButton(title: finishing ? "Finishing…" : "Finish workout", style: .tint) {
                            if leftover.unsaved.isEmpty { finish() } else { confirmingFinish = true }
                        }
                        .disabled(finishing)
                        Button("Remove from Quantivita", role: .destructive) { confirmingRemove = true }
                            .font(RDFont.caption())
                            .frame(maxWidth: .infinity)
                    }
                    .padding(RDSpacing.lg)
                }
            }
            .background(RDColor.background)
            .navigationTitle("Unfinished workout")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
            .confirmationDialog("Finish without the unsaved sets?", isPresented: $confirmingFinish, titleVisibility: .visible) {
                Button("Finish workout", role: .destructive) { finish() }
                Button("Cancel", role: .cancel) {}
            } message: { Text("Sets you have not saved are removed.") }
            .confirmationDialog("Remove from Quantivita?", isPresented: $confirmingRemove, titleVisibility: .visible) {
                Button("Remove", role: .destructive) { handoff.clear() }
                Button("Cancel", role: .cancel) {}
            } message: { Text("The workout stays open in Progressa. Sets you have not saved are removed.") }
            .onChange(of: handoff.leftover == nil) { _, isGone in if isGone { dismiss() } }
        }
    }

    private func finish() {
        finishing = true
        Task { await handoff.finish(model: model); finishing = false }
    }

    private func summaryCard(_ leftover: TrainingHandoff.Leftover) -> some View {
        RDCard {
            Text(leftover.workout.title).font(RDFont.cardTitle()).foregroundStyle(RDColor.ink)
            Text("Strength workouts are now logged in Progressa. This one is already there, with \(leftover.savedSetCount) saved set\(leftover.savedSetCount == 1 ? "" : "s").")
                .font(RDFont.body()).foregroundStyle(RDColor.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func unsavedCard(_ leftover: TrainingHandoff.Leftover) -> some View {
        RDCard {
            Text("Not saved yet").font(RDFont.headline()).foregroundStyle(RDColor.ink)
            Text("Save the sets you did. The rest can be planned sets.").font(RDFont.caption()).foregroundStyle(RDColor.muted)
            ForEach(leftover.unsaved, id: \.entry.id) { exercise, entry in
                RDRowDivider()
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(exercise.name).font(RDFont.bodyBold()).foregroundStyle(RDColor.ink)
                        Text(label(entry)).font(RDFont.caption()).foregroundStyle(RDColor.muted)
                    }
                    Spacer()
                    if handoff.savingSetId == entry.id {
                        ProgressView()
                    } else {
                        Button("Save") { Task { await handoff.save(entry, of: exercise, model: model) } }
                            .font(RDFont.bodyBold()).foregroundStyle(RDColor.primaryTintText)
                            .frame(minWidth: 44, minHeight: 44)
                            .disabled(handoff.savingSetId != nil)
                            .accessibilityLabel("Save \(exercise.name), \(label(entry))")
                    }
                }
            }
        }
    }

    private func label(_ entry: TrainingHandoff.Leftover.Entry) -> String {
        var parts = ["\(entry.weightKg.formatted(.number.precision(.fractionLength(0...2)))) kg × \(entry.reps)"]
        if let rir = entry.rir { parts.append("RIR \(rir.formatted())") }
        if let side = entry.side { parts.append(side.capitalized) }
        if entry.isWarmup { parts.append("Warm-up") }
        return parts.joined(separator: " · ")
    }
}
