import SwiftUI

/// Training > Plans > Plan detail (docs/design/plans/screens/PlanDetail.dc.html). Each week can
/// have its own exercises/targets (confirmed: not a repeating template), so the week segmented
/// control is fully functional here and switches `plan.days(inWeek:)`. "Schedule"/"Change" opens
/// RDSchedulePlanScreen; "Use as template" opens RDUseAsTemplateScreen. "Edit" (editing an
/// existing plan's settings/days) is shown but not wired — RDNewPlanScreen only covers creating
/// a new plan, not editing one in place; that's a reasonable follow-up, not asked for here.
struct RDPlanDetailScreen: View {
    @EnvironmentObject private var model: AppModel
    let planId: String
    @Binding var path: NavigationPath
    @State private var selectedWeek = 1
    @State private var expandedDayId: String?
    @State private var reviewingProposal: PlanChangeProposal?
    @State private var confirmDelete = false
    @State private var confirmUnschedule = false

    private var plan: TrainingPlan? { model.planLibrary.plan(withId: planId) }

    var body: some View {
        ScrollView {
            if let plan {
                content(for: plan)
            } else {
                Text("This plan is no longer available.").foregroundStyle(RDColor.muted).padding(RDSpacing.lg)
            }
        }
        .background(RDColor.background)
        .toolbar(.hidden, for: .navigationBar)
        .onAppear { expandedDayId = plan?.days(inWeek: selectedWeek).first?.id }
        .onChange(of: selectedWeek) { _ in expandedDayId = plan?.days(inWeek: selectedWeek).first?.id }
        .task { await model.syncPlans() }
        .sheet(item: $reviewingProposal) { proposal in
            RDPlanProposalReviewSheet(proposal: proposal, planName: plan?.name ?? "Plan")
                .environmentObject(model)
        }
        .confirmationDialog("Delete this plan?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete plan", role: .destructive) {
                model.deletePlan(planId)
                path.removeLast()
            }
        }
        .confirmationDialog("Unschedule this plan?", isPresented: $confirmUnschedule, titleVisibility: .visible) {
            Button("Unschedule", role: .destructive) { model.unschedulePlan(planId) }
        } message: {
            Text("Removes its upcoming sessions from your calendar. Sessions that already happened stay.")
        }
    }

    private func content(for plan: TrainingPlan) -> some View {
        VStack(alignment: .leading, spacing: RDSpacing.md) {
            header(plan)

            if let review = reviewBanner(plan) { review }
            if let proposal = model.planLibrary.openProposal(forPlan: plan.id) { proposalBanner(proposal) }
            else if let accepted = model.planLibrary.undoableProposal(forPlan: plan.id) { undoBanner(accepted) }
            if let unmapped = plan.unmappedExercises, !unmapped.isEmpty { unmappedCard(unmapped) }
            if let replaced = plan.replacesPlanIds, !replaced.isEmpty { replacesCard(replaced) }

            scheduleStatusCard(plan)

            if plan.weeksCount > 1 {
                RDSegmentedControl(
                    options: (1...plan.weeksCount).map { (value: $0, title: "Week \($0)") },
                    selection: $selectedWeek
                )
            }

            let days = plan.days(inWeek: selectedWeek).sorted { $0.index < $1.index }
            ForEach(Array(days.enumerated()), id: \.element.id) { index, day in
                dayCard(day, plan: plan, isFirst: index == 0)
            }

            if let note = plan.progressionNote, !note.isEmpty {
                RDCard {
                    Text("Progression").font(RDFont.bodyBold()).foregroundStyle(RDColor.ink)
                    Text(note).font(RDFont.caption()).foregroundStyle(RDColor.mutedAlt)
                }
            }
        }
        .padding(.horizontal, RDSpacing.lg)
        .padding(.vertical, RDSpacing.md)
        .padding(.bottom, 130)
    }

    private func header(_ plan: TrainingPlan) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Button { path.removeLast() } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "chevron.left")
                        Text("Plans")
                    }.font(RDFont.sized(17)).foregroundStyle(RDColor.primaryText)
                }
                Spacer()
                Menu {
                    Button {
                        // Edit (NewPlan/EditPlanDay) is Fase 4 — not wired yet.
                    } label: {
                        Label("Edit", systemImage: "pencil")
                    }
                    Button(role: .destructive) {
                        confirmDelete = true
                    } label: {
                        Label("Delete plan", systemImage: "trash")
                    }
                } label: {
                    Image(systemName: "ellipsis.circle").font(RDFont.sized(20)).foregroundStyle(RDColor.primaryText)
                }
            }
            Text(plan.name).font(RDFont.title()).foregroundStyle(RDColor.ink).rdTightTracking().padding(.top, RDSpacing.xs)
            Text("\(plan.weeksCount) weeks · \(plan.sessionsPerWeek) sessions a week · \(plan.type.rawValue)")
                .font(RDFont.caption()).foregroundStyle(RDColor.muted)
        }
    }

    private func reviewBanner(_ plan: TrainingPlan) -> AnyView? {
        guard plan.source == .mcp, plan.reviewedAt == nil else { return nil }
        return AnyView(
            RDCard(background: RDColor.mcpTint) {
                Text("Created by \(plan.sourceClient ?? "an AI assistant") via MCP")
                    .font(RDFont.bodyBold()).foregroundStyle(RDColor.mcp)
                HStack(spacing: RDSpacing.sm) {
                    RDButton(title: "Keep plan", style: .tint, size: .medium) {
                        model.reviewPlan(plan.id)
                    }
                    RDButton(title: "Delete", style: .outline, size: .medium) {
                        model.deletePlan(plan.id)
                        path.removeLast()
                    }
                }
            }
        )
    }

    private func proposalBanner(_ proposal: PlanChangeProposal) -> some View {
        let count = proposal.reviewItems.count
        return RDCard(background: RDColor.mcpTint) {
            Text("\(proposal.sourceClient ?? "An AI assistant") suggests \(count) change\(count == 1 ? "" : "s")")
                .font(RDFont.bodyBold()).foregroundStyle(RDColor.mcp)
            if let summary = proposal.summary, !summary.isEmpty {
                Text(summary).font(RDFont.caption()).foregroundStyle(RDColor.mutedAlt)
            }
            Text("Nothing changes until you accept.").font(RDFont.caption()).foregroundStyle(RDColor.muted)
            RDButton(title: "Review changes", style: .tint, size: .medium) { reviewingProposal = proposal }
        }
    }

    private func undoBanner(_ proposal: PlanChangeProposal) -> some View {
        RDCard {
            HStack {
                Text("Plan updated with \(proposal.sourceClient ?? "AI") changes")
                    .font(RDFont.caption()).foregroundStyle(RDColor.mutedAlt)
                Spacer()
                Button("Undo") { Task { await model.respondToPlanProposal(proposal.id, action: "undo") } }
                    .font(RDFont.captionBold()).foregroundStyle(RDColor.primaryText)
            }
        }
    }

    /// Exercise mapping (picker) is a follow-up; for now the names are surfaced so the user can
    /// rename them via Edit before scheduling.
    /// A replace_plan draft: keeping or scheduling it archives these plans on the server.
    private func replacesCard(_ planIds: [String]) -> some View {
        let names = planIds.compactMap { model.planLibrary.plan(withId: $0) }.filter { $0.status != .archived }.map(\.name)
        return Group {
            if !names.isEmpty {
                RDCard {
                    Text("Vervangt: \(names.joined(separator: ", "))").font(RDFont.bodyBold()).foregroundStyle(RDColor.ink)
                    Text("Als je dit plan houdt of inplant, worden deze plannen gearchiveerd.")
                        .font(RDFont.caption()).foregroundStyle(RDColor.muted)
                }
            }
        }
    }

    private func unmappedCard(_ names: [String]) -> some View {
        RDCard {
            Text("\(names.count) exercise\(names.count == 1 ? " isn't" : "s aren't") in your library")
                .font(RDFont.bodyBold()).foregroundStyle(RDColor.ink)
            Text(names.joined(separator: ", ")).font(RDFont.caption()).foregroundStyle(RDColor.mutedAlt)
            Text("Progress for these won't link to your logged exercises until the names match.")
                .font(RDFont.caption()).foregroundStyle(RDColor.muted)
        }
    }

    private func scheduleStatusCard(_ plan: TrainingPlan) -> some View {
        let sessions = model.planLibrary.sessions(forPlan: plan.id)
        let dates = sessions.map(\.date).sorted()
        return RDCard {
            HStack(spacing: RDSpacing.md) {
                ZStack {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(dates.isEmpty ? RDColor.background : RDColor.successTint)
                    Image(systemName: "calendar")
                        .foregroundStyle(dates.isEmpty ? RDColor.muted : RDColor.success)
                }
                .frame(width: 40, height: 40)
                VStack(alignment: .leading, spacing: 2) {
                    if let first = dates.first, let last = dates.last {
                        Text("Scheduled").font(RDFont.bodyBold()).foregroundStyle(RDColor.ink)
                        Text("\(first.formatted(.dateTime.day().month(.abbreviated))) – \(last.formatted(.dateTime.day().month(.abbreviated))) · \(dates.count) sessions")
                            .font(RDFont.caption()).foregroundStyle(RDColor.muted)
                    } else {
                        Text("Not scheduled").font(RDFont.bodyBold()).foregroundStyle(RDColor.ink)
                        Text("Add this plan to your calendar").font(RDFont.caption()).foregroundStyle(RDColor.muted)
                    }
                }
                Spacer()
                if !dates.isEmpty {
                    Button {
                        confirmUnschedule = true
                    } label: {
                        Text("Unschedule").font(RDFont.captionBold()).foregroundStyle(RDColor.muted)
                    }
                }
                Button {
                    path.append(RDTrainingRoute.schedulePlan(planId: plan.id))
                } label: {
                    Text(dates.isEmpty ? "Schedule" : "Change").font(RDFont.captionBold()).foregroundStyle(RDColor.primaryText)
                }
            }
        }
    }

    private func dayCard(_ day: PlanDay, plan: TrainingPlan, isFirst: Bool) -> some View {
        let isExpanded = isFirst || expandedDayId == day.id
        return RDCard {
            Button {
                withAnimation { expandedDayId = expandedDayId == day.id ? nil : day.id }
            } label: {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(day.weekday.map { $0.uppercased() } ?? "DAY \(day.index)").font(RDFont.captionBold()).foregroundStyle(RDColor.primaryTintText)
                        Text(day.name).font(RDFont.headline()).foregroundStyle(RDColor.ink)
                    }
                    Spacer()
                    if day.kind == .strength {
                        Text("\(day.exercises.count) exercise\(day.exercises.count == 1 ? "" : "s")")
                            .font(RDFont.caption()).foregroundStyle(RDColor.muted)
                    } else if let target = day.runTarget {
                        Text(target.shortSummary).font(RDFont.caption()).foregroundStyle(RDColor.muted)
                    }
                    if !isFirst {
                        Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                            .font(RDFont.sized(13, .bold)).foregroundStyle(RDColor.muted)
                    }
                }
            }
            .buttonStyle(.plain)

            if isExpanded {
                ForEach(Array(day.exercises.enumerated()), id: \.element.id) { index, exercise in
                    HStack {
                        Text(exercise.exerciseName).font(RDFont.body()).foregroundStyle(RDColor.ink)
                        Spacer()
                        Text("\(exercise.targetSets) × \(exercise.repRangeLabel)")
                            .font(RDFont.bodyBold()).foregroundStyle(RDColor.mutedAlt)
                    }
                    .padding(.top, index == 0 ? RDSpacing.sm : 0)
                    if index == 0 { Divider().overlay(RDColor.separator) }
                }
                HStack {
                    Spacer()
                    Button {
                        path.append(RDTrainingRoute.useAsTemplate(planId: plan.id, dayId: day.id))
                    } label: {
                        Label("Use as template", systemImage: "doc.on.doc")
                            .font(RDFont.captionBold()).foregroundStyle(RDColor.primaryTintText)
                            .padding(.horizontal, 12).frame(height: 36)
                            .background(RDColor.primaryTint, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                }
            }
        }
    }
}

/// Review changes: one row per proposed change (old → new), each with a toggle. Accept applies
/// only the selected rows on the server; Dismiss leaves the plan untouched.
struct RDPlanProposalReviewSheet: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let proposal: PlanChangeProposal
    let planName: String
    @State private var selected: Set<Int> = []
    @State private var isWorking = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: RDSpacing.md) {
                    Text(planName).font(RDFont.title()).foregroundStyle(RDColor.ink)
                    if let summary = proposal.summary, !summary.isEmpty {
                        Text(summary).font(RDFont.caption()).foregroundStyle(RDColor.mutedAlt)
                    }
                    RDCard {
                        ForEach(Array(proposal.reviewItems.enumerated()), id: \.offset) { index, description in
                            Toggle(isOn: Binding(
                                get: { selected.contains(index) },
                                set: { if $0 { selected.insert(index) } else { selected.remove(index) } }
                            )) {
                                Text(description).font(RDFont.body()).foregroundStyle(RDColor.ink)
                            }
                            .tint(RDColor.mcp)
                            if index < proposal.reviewItems.count - 1 { Divider().overlay(RDColor.separator) }
                        }
                    }
                    ForEach(proposal.warnings ?? [], id: \.self) { warning in
                        Text(warning).font(RDFont.caption()).foregroundStyle(RDColor.muted)
                    }
                    RDButton(title: selected.count == proposal.reviewItems.count ? "Accept all" : "Accept selected",
                             style: .primary, isLoading: isWorking) {
                        respond("accept", indexes: changeIndexes)
                    }
                    .disabled(selected.isEmpty || isWorking)
                    RDButton(title: "Dismiss", style: .outline) { respond("dismiss", indexes: nil) }
                        .disabled(isWorking)
                }
                .padding(RDSpacing.lg)
            }
            .background(RDColor.background)
            .navigationTitle("Review changes")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
        }
        .onAppear { selected = Set(proposal.reviewItems.indices) }
    }

    /// `reviewItems` lines up one-to-one with the server's change list (nil = every change).
    /// Without per-change summaries (older server), only accepting everything is safe.
    private var changeIndexes: [Int]? {
        guard proposal.changeSummaries != nil else { return nil }
        return selected.count == proposal.reviewItems.count ? nil : selected.sorted()
    }

    private func respond(_ action: String, indexes: [Int]?) {
        isWorking = true
        Task {
            await model.respondToPlanProposal(proposal.id, action: action, changeIndexes: indexes)
            isWorking = false
            dismiss()
        }
    }
}

#Preview("Plan detail") {
    let model = AppModel()
    let week1 = PlanDay(id: "w1d1", week: 1, index: 1, name: "Push day", kind: .strength, runTarget: nil, notes: nil, exercises: [
        PlannedExercise(id: "e1", order: 0, exerciseName: "Incline Smith Machine Chest Press", targetSets: 4, repRangeLow: 6, repRangeHigh: 8, targetRIR: 2, notes: nil),
        PlannedExercise(id: "e2", order: 1, exerciseName: "Dumbbell Chest Press", targetSets: 3, repRangeLow: 10, repRangeHigh: 12, targetRIR: 2, notes: nil)
    ])
    let week1Day2 = PlanDay(id: "w1d2", week: 1, index: 2, name: "Pull day", kind: .strength, runTarget: nil, notes: nil, exercises: [
        PlannedExercise(id: "e3", order: 0, exerciseName: "Lat Pulldown", targetSets: 4, repRangeLow: 8, repRangeHigh: 10, targetRIR: 2, notes: nil)
    ])
    let week4Day1 = PlanDay(id: "w4d1", week: 4, index: 1, name: "Push day", kind: .strength, runTarget: nil, notes: "Lighter week.", exercises: [
        PlannedExercise(id: "e4", order: 0, exerciseName: "Incline Smith Machine Chest Press", targetSets: 2, repRangeLow: 6, repRangeHigh: 8, targetRIR: 3, notes: nil)
    ])
    let plan = TrainingPlan(
        id: "p1", name: "Push / Pull / Legs", type: .strength, weeksCount: 4, sessionsPerWeek: 3,
        progressionNote: "Add 1 rep per set each week. When you hit the top of the range, add 2.5 kg next week. Week 4 is a lighter week.",
        status: .scheduled, source: .app, sourceClient: nil, createdAt: .now, reviewedAt: nil,
        days: [week1, week1Day2, week4Day1]
    )
    model.planLibrary = TrainingPlanLibrary(
        plans: [plan],
        sessions: [ScheduledSession(id: "s1", date: .now, weekNumber: 1, source: .plan(planId: "p1", dayId: "w1d1"))]
    )
    return NavigationStack { RDPlanDetailScreen(planId: "p1", path: .constant(NavigationPath())) }
        .environmentObject(model)
}
