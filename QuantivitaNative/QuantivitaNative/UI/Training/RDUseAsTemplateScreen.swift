import SwiftUI

/// Training > Plans > Use as template (docs/design/plans/screens/UseTemplate.dc.html). Always
/// makes a COPY of the plan day — "Start a workout now" hands it to the shared
/// ActiveWorkoutSession via `startFromPlanDay`, "Save to My templates" appends a
/// TrainingPlanTemplate. Either way, editing the result afterwards never changes the plan, and
/// the planned session (if any) stays in the calendar untouched — nothing here mutates `day`.
struct RDUseAsTemplateScreen: View {
    @EnvironmentObject private var model: AppModel
    let planId: String
    let dayId: String
    @ObservedObject var session: ActiveWorkoutSession
    @Binding var path: NavigationPath

    @State private var mode = "start"
    @State private var includeTargets = true
    @State private var includeLastTimeWeights = true
    @State private var includeSessionNotes = false
    @State private var isStarting = false

    private var resolved: (plan: TrainingPlan, day: PlanDay)? {
        guard let plan = model.planLibrary.plan(withId: planId), let day = plan.days.first(where: { $0.id == dayId }) else { return nil }
        return (plan, day)
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            if let resolved {
                ScrollView {
                    content(plan: resolved.plan, day: resolved.day)
                }
                .safeAreaInset(edge: .bottom) { bottomBar(day: resolved.day) }
            } else {
                Text("This plan day is no longer available.").foregroundStyle(RDColor.muted).padding(RDSpacing.lg)
            }
        }
        .background(RDColor.background)
        .toolbar(.hidden, for: .navigationBar)
    }

    private var header: some View {
        HStack {
            Button { path.removeLast() } label: {
                Text("Cancel").font(RDFont.sized(17)).foregroundStyle(RDColor.primaryText)
            }
            Spacer()
            Text("Use as template").font(RDFont.headline()).foregroundStyle(RDColor.ink)
            Spacer()
            Color.clear.frame(width: 56, height: 1)
        }
        .padding(.horizontal, RDSpacing.lg)
        .padding(.top, RDSpacing.sm)
        .padding(.bottom, RDSpacing.xs)
    }

    private func content(plan: TrainingPlan, day: PlanDay) -> some View {
        VStack(alignment: .leading, spacing: RDSpacing.md) {
            VStack(alignment: .leading, spacing: 2) {
                Text(day.name).font(RDFont.title()).foregroundStyle(RDColor.ink).rdTightTracking()
                Text("\(plan.name) · week \(day.week) · \(day.exercises.count) exercise\(day.exercises.count == 1 ? "" : "s")")
                    .font(RDFont.caption()).foregroundStyle(RDColor.muted)
            }

            VStack(alignment: .leading, spacing: RDSpacing.sm) {
                Text("What do you want to do?").font(RDFont.captionBold()).foregroundStyle(RDColor.muted)
                modeOption(id: "start", label: "Start a workout now", hint: "Opens a new workout with these exercises. It goes in your log when you finish.")
                modeOption(id: "save", label: "Save to My templates", hint: "Keep it for later, under Start workout › Templates.")
            }

            VStack(alignment: .leading, spacing: RDSpacing.sm) {
                Text("Copy into it").font(RDFont.captionBold()).foregroundStyle(RDColor.muted)
                RDListCard {
                    toggleRow(title: "Exercises and order", subtitle: nil, isOn: .constant(true), isDisabled: true)
                    RDRowDivider()
                    toggleRow(title: "Target sets and reps", subtitle: "e.g. 4 × 8–10, as empty sets", isOn: $includeTargets)
                    RDRowDivider()
                    toggleRow(title: "Weights from last time", subtitle: "Pre-fills kg as a suggestion", isOn: $includeLastTimeWeights)
                    RDRowDivider()
                    toggleRow(title: "Session notes", subtitle: nil, isOn: $includeSessionNotes)
                }
            }

            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "info.circle").foregroundStyle(RDColor.muted)
                Text("This makes a copy. Changing the workout or template later does not change the plan, and the planned session stays in your calendar.")
                    .font(RDFont.caption()).foregroundStyle(RDColor.muted)
            }

            if let error = session.error {
                RDUnavailableNotice(text: error)
            }
        }
        .padding(.horizontal, RDSpacing.lg)
        .padding(.vertical, RDSpacing.md)
        .padding(.bottom, 130)
    }

    private func modeOption(id: String, label: String, hint: String) -> some View {
        let isSelected = mode == id
        return Button { mode = id } label: {
            HStack(alignment: .top, spacing: 12) {
                Circle()
                    .strokeBorder(isSelected ? RDColor.primary : RDColor.inactiveBorder, lineWidth: isSelected ? 7 : 2)
                    .frame(width: 22, height: 22)
                VStack(alignment: .leading, spacing: 2) {
                    Text(label).font(RDFont.bodyBold()).foregroundStyle(RDColor.ink)
                    Text(hint).font(RDFont.caption()).foregroundStyle(RDColor.muted)
                }
            }
            .padding(RDSpacing.lg)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RDColor.surface, in: RoundedRectangle(cornerRadius: RDRadius.row, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: RDRadius.row, style: .continuous).strokeBorder(isSelected ? RDColor.primary : .clear, lineWidth: 2))
        }
        .buttonStyle(.plain)
    }

    private func toggleRow(title: String, subtitle: String?, isOn: Binding<Bool>, isDisabled: Bool = false) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(RDFont.bodyBold()).foregroundStyle(RDColor.ink)
                if let subtitle { Text(subtitle).font(RDFont.caption()).foregroundStyle(RDColor.muted) }
            }
            Spacer()
            Toggle("", isOn: isOn).labelsHidden().tint(RDColor.primary).disabled(isDisabled)
        }
        .frame(minHeight: 52)
    }

    private func bottomBar(day: PlanDay) -> some View {
        VStack(spacing: 0) {
            RDButton(title: mode == "start" ? "Start workout" : "Save template", style: .primary, size: .large, isLoading: isStarting) {
                Task { await confirm(day: day) }
            }
            .disabled(isStarting)
        }
        .padding(.horizontal, RDSpacing.lg)
        .padding(.top, RDSpacing.sm)
        .padding(.bottom, RDSpacing.sm)
        .background(RDColor.hudPanel).background(.ultraThinMaterial)
    }

    private func confirm(day: PlanDay) async {
        guard let plan = resolved?.plan else { return }
        if mode == "start" {
            isStarting = true
            await session.startFromPlanDay(day, model: model, includeTargets: includeTargets, includeLastTimeWeights: includeLastTimeWeights, history: model.displayWorkouts)
            isStarting = false
            if session.isActive { path.append(RDTrainingRoute.active) }
        } else {
            let template = TrainingPlanTemplate(
                id: UUID().uuidString, name: day.name, sourceLabel: "\(plan.name) · week \(day.week)",
                kind: day.kind, runTarget: day.runTarget, exercises: day.exercises, createdAt: .now
            )
            model.saveAsTemplate(template)
            path.removeLast()
        }
    }
}
