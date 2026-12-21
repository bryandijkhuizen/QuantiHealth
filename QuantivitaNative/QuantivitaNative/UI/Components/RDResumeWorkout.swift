import SwiftUI

/// Slim bar shown above the tab bar on every tab except Training Today (which shows the
/// full RDResumeWorkoutCard instead) while a workout is in progress — dec11 handoff problem
/// 2's "Resume-balk boven de tabbar op alle andere tabs (Health en Training)".
struct RDResumeWorkoutBar: View {
    let title: String
    let startedAt: Date
    let onResume: () -> Void

    var body: some View {
        Button(action: onResume) {
            HStack(spacing: RDSpacing.sm) {
                Image(systemName: "figure.strengthtraining.traditional")
                    .foregroundStyle(RDColor.primaryText)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Workout in progress").font(RDFont.captionBold()).foregroundStyle(RDColor.ink)
                    Text("\(title) · started \(startedAt.formatted(date: .omitted, time: .shortened))")
                        .font(RDFont.caption()).foregroundStyle(RDColor.muted)
                }
                Spacer()
                Text("Resume").font(RDFont.bodyBold()).foregroundStyle(RDColor.primaryText)
            }
            .padding(.horizontal, RDSpacing.md)
            .frame(height: 52)
            .background(RDColor.primaryTint, in: RoundedRectangle(cornerRadius: RDRadius.control, style: .continuous))
        }
        .buttonStyle(.plain)
    }
}

/// Full "Workout in progress" card for Training Today, replacing the Start-workout card
/// while a session is active — dec11 handoff problem 2: Resume must offer a real choice
/// (Resume / Finish now / Discard), not a silent auto-jump back into the workout.
struct RDResumeWorkoutCard: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject var session: ActiveWorkoutSession
    @Binding var path: NavigationPath
    @State private var discarding = false
    @State private var confirmingDiscard = false

    var body: some View {
        RDCard(background: RDColor.primaryTint) {
            HStack(spacing: RDSpacing.sm) {
                Image(systemName: "figure.strengthtraining.traditional").foregroundStyle(RDColor.primaryText)
                Text("Workout in progress").font(RDFont.headline()).foregroundStyle(RDColor.ink)
                Spacer()
            }
            Text("\(session.workout?.title ?? "Workout") · started \(session.startedAt.formatted(date: .omitted, time: .shortened))")
                .font(RDFont.caption()).foregroundStyle(RDColor.mutedAlt)
            HStack(spacing: RDSpacing.sm) {
                RDButton(title: "Resume", style: .primary, size: .medium, fillWidth: false) {
                    path.append(RDTrainingRoute.active)
                }
                RDButton(title: "Finish now", style: .outline, size: .medium, fillWidth: false) {
                    path.append(RDTrainingRoute.finish)
                }
                Spacer()
                Button {
                    confirmingDiscard = true
                } label: {
                    if discarding { ProgressView() } else { Text("Discard").font(RDFont.bodyBold()).foregroundStyle(RDColor.destructive) }
                }
                .disabled(discarding)
            }
        }
        .confirmationDialog(
            "Discard this workout?", isPresented: $confirmingDiscard, titleVisibility: .visible
        ) {
            Button("Discard", role: .destructive) {
                discarding = true
                Task {
                    await session.discard(model: model)
                    discarding = false
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This removes it from Progressa too. This can't be undone.")
        }
    }
}

/// The "A workout is already in progress" sheet for dec11 handoff problem 3 — shown instead
/// of the raw 409/constraint error when Start hits a workout Progressa already has open
/// (typically one this device's local session doesn't know about: a cleared app, or a
/// workout started/left open on another device). Resume/Finish/Discard act directly on that
/// workout via ActiveWorkoutSession's `*Conflicting` methods.
private struct RDActiveWorkoutConflictSheet: ViewModifier {
    @EnvironmentObject private var model: AppModel
    @ObservedObject var session: ActiveWorkoutSession
    @Binding var path: NavigationPath
    @State private var confirmingDiscard = false

    func body(content: Content) -> some View {
        content
            .confirmationDialog(
                "A workout is already in progress",
                isPresented: Binding(get: { session.conflict != nil }, set: { if !$0 { session.conflict = nil } }),
                titleVisibility: .visible
            ) {
                Button("Resume workout") {
                    session.resumeConflicting(model: model)
                    path.append(RDTrainingRoute.active)
                }
                Button("Finish it now") {
                    Task { await session.finishConflicting(model: model) }
                }
                Button("Discard it", role: .destructive) { confirmingDiscard = true }
                Button("Cancel", role: .cancel) { session.conflict = nil }
            } message: {
                if let conflict = session.conflict {
                    Text("\(conflict.title ?? "Workout") started at \((conflict.startedAt ?? Date()).formatted(date: .omitted, time: .shortened)). Finish or discard it before starting a new one.")
                }
            }
            .confirmationDialog(
                "Discard this workout?", isPresented: $confirmingDiscard, titleVisibility: .visible
            ) {
                Button("Discard", role: .destructive) {
                    Task { await session.discardConflicting(model: model) }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("This removes it from Progressa too. This can't be undone.")
            }
    }
}

extension View {
    func activeWorkoutConflictSheet(session: ActiveWorkoutSession, path: Binding<NavigationPath>) -> some View {
        modifier(RDActiveWorkoutConflictSheet(session: session, path: path))
    }
}
