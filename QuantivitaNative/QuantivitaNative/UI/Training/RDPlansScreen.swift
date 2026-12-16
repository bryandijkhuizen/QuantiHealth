import SwiftUI

/// Training > Plans (docs/design/plans/screens/Plans.dc.html). "Coming up" shows the single
/// nearest upcoming ScheduledSession across every plan/template/ad-hoc run; "My plans" lists
/// every TrainingPlan with a derived status badge (DRAFT / NOT SCHEDULED / SCHEDULED, or
/// NEW · VIA MCP for an unreviewed MCP draft). The calendar button opens Fase 3's
/// RDPlanCalendarScreen; "+ New plan" opens Fase 4's RDNewPlanScreen.
struct RDPlansScreen: View {
    @EnvironmentObject private var model: AppModel
    @Binding var path: NavigationPath

    private var library: TrainingPlanLibrary { model.planLibrary }
    private var nextSession: ScheduledSession? { library.upcomingSessions.first }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: RDSpacing.md) {
                Text("Schedules you plan ahead. Nothing here is logged until you start a workout from it.")
                    .font(RDFont.caption()).foregroundStyle(RDColor.muted)
                    .padding(.top, RDSpacing.xs)

                RDSectionHeader(title: "Voortgang")
                RDWeekProgressCard()

                if let nextSession {
                    RDSectionHeader(title: "Coming up")
                    comingUpCard(nextSession)
                }

                RDSectionHeader(title: "My plans")
                if library.plans.isEmpty {
                    RDCard {
                        Text("No training plans yet").font(RDFont.bodyBold()).foregroundStyle(RDColor.ink)
                        Text("Create a plan to schedule workouts ahead of time.")
                            .font(RDFont.caption()).foregroundStyle(RDColor.muted)
                        Text("Tip: ask Claude to build a plan for you. It shows up here to review.")
                            .font(RDFont.caption()).foregroundStyle(RDColor.muted)
                    }
                } else {
                    ForEach(library.plans) { plan in planCard(plan) }
                }

                newPlanButton
            }
            .padding(.horizontal, RDSpacing.lg)
            .padding(.vertical, RDSpacing.md)
            .padding(.bottom, 110)
            .rdReportScrollOffset()
        }
        .coordinateSpace(name: "rdScroll")
        .background(RDColor.background)
        .refreshable { await model.syncPlans() }
        .task { await model.syncPlans() }
        .onAppear(perform: openRequestedPlan)
        .onChange(of: model.requestedPlanId) { _ in openRequestedPlan() }
    }

    /// quantivita://plans/<id> (the link MCP tools hand to Claude) lands here.
    private func openRequestedPlan() {
        guard let planId = model.requestedPlanId, library.plan(withId: planId) != nil else { return }
        model.requestedPlanId = nil
        path.append(RDTrainingRoute.planDetail(planId: planId))
    }

    private func comingUpCard(_ session: ScheduledSession) -> some View {
        let display = library.display(for: session)
        return Button {
            path.append(RDTrainingRoute.plannedSession(sessionId: session.id))
        } label: {
            HStack(spacing: RDSpacing.md) {
                VStack(spacing: 0) {
                    Text(session.date.formatted(.dateTime.weekday(.abbreviated)).uppercased())
                        .font(RDFont.captionBold()).foregroundStyle(RDColor.primaryTintText)
                    Text(session.date.formatted(.dateTime.day()))
                        .font(.system(size: 22, weight: .heavy)).foregroundStyle(RDColor.primaryTintText)
                }
                .frame(width: 52, height: 56)
                .background(RDColor.primaryTint, in: RoundedRectangle(cornerRadius: 14, style: .continuous))

                VStack(alignment: .leading, spacing: 2) {
                    Text(display.title).font(RDFont.headline()).foregroundStyle(RDColor.ink)
                    Text(display.subtitle).font(RDFont.caption()).foregroundStyle(RDColor.muted)
                }
                Spacer()
                Image(systemName: "chevron.right").font(.system(size: 14, weight: .bold)).foregroundStyle(RDColor.muted)
            }
            .padding(RDSpacing.lg)
            .background(RDColor.surface, in: RoundedRectangle(cornerRadius: RDRadius.card, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private func planCard(_ plan: TrainingPlan) -> some View {
        let progress = scheduleProgress(plan)
        return Button {
            path.append(RDTrainingRoute.planDetail(planId: plan.id))
        } label: {
            RDCard {
                HStack(alignment: .top, spacing: RDSpacing.sm) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(plan.name).font(RDFont.cardTitle()).foregroundStyle(RDColor.ink)
                        Text("\(plan.weeksCount) weeks · \(plan.sessionsPerWeek) sessions a week · \(plan.type.rawValue)")
                            .font(RDFont.caption()).foregroundStyle(RDColor.muted)
                    }
                    Spacer()
                    statusBadge(plan, progress: progress)
                }

                if let proposal = library.openProposal(forPlan: plan.id) {
                    Label("\(proposal.sourceClient ?? "An AI assistant") suggests changes", systemImage: "sparkles")
                        .font(RDFont.captionBold()).foregroundStyle(RDColor.mcp)
                }

                if plan.source == .mcp && plan.reviewedAt == nil {
                    Text("Created by \(plan.sourceClient ?? "an AI assistant") via MCP. Check it before you schedule it.")
                        .font(RDFont.caption()).foregroundStyle(RDColor.mutedAlt)
                    RDButton(title: "Review plan", style: .tint, size: .medium) {
                        path.append(RDTrainingRoute.planDetail(planId: plan.id))
                    }
                } else if let progress {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(progress.rangeLabel).font(RDFont.caption()).foregroundStyle(RDColor.mutedAlt)
                            Spacer()
                            Text(progress.weekLabel).font(RDFont.caption()).foregroundStyle(RDColor.mutedAlt)
                        }
                        GeometryReader { geo in
                            RoundedRectangle(cornerRadius: 3).fill(RDColor.weekDotInactive)
                                .overlay(alignment: .leading) {
                                    RoundedRectangle(cornerRadius: 3).fill(RDColor.primary)
                                        .frame(width: geo.size.width * progress.fraction)
                                }
                        }
                        .frame(height: 6)
                    }
                } else if !plan.hasIncompleteDays {
                    RDButton(title: "Schedule in calendar", systemImage: "calendar", style: .tint, size: .medium) {
                        path.append(RDTrainingRoute.schedulePlan(planId: plan.id))
                    }
                }
            }
        }
        .buttonStyle(.plain)
    }

    private func statusBadge(_ plan: TrainingPlan, progress: ScheduleProgress?) -> some View {
        let (text, color, tint): (String, Color, Color) = {
            if plan.source == .mcp && plan.reviewedAt == nil { return ("NEW · VIA MCP", RDColor.mcp, RDColor.mcpTint) }
            if progress != nil { return ("SCHEDULED", RDColor.success, RDColor.successTint) }
            if plan.hasIncompleteDays { return ("DRAFT", RDColor.mutedAlt, RDColor.background) }
            return ("NOT SCHEDULED", RDColor.mutedAlt, RDColor.background)
        }()
        return Text(text)
            .font(RDFont.micro())
            .foregroundStyle(color)
            .padding(.horizontal, 8).padding(.vertical, 4)
            .background(tint, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
    }

    private struct ScheduleProgress {
        let rangeLabel: String
        let weekLabel: String
        let fraction: Double
    }

    /// nil when the plan has no session scheduled today or in the future.
    private func scheduleProgress(_ plan: TrainingPlan) -> ScheduleProgress? {
        let planSessions = library.sessions(forPlan: plan.id)
        guard let first = planSessions.map(\.date).min(), let last = planSessions.map(\.date).max() else { return nil }
        let today = Date.now
        guard last >= Calendar.current.startOfDay(for: today) else { return nil }
        let daysSinceStart = Calendar.current.dateComponents([.day], from: Calendar.current.startOfDay(for: first), to: today).day ?? 0
        let currentWeek = min(plan.weeksCount, max(1, daysSinceStart / 7 + 1))
        let rangeLabel = "\(first.formatted(.dateTime.day().month(.abbreviated))) – \(last.formatted(.dateTime.day().month(.abbreviated)))"
        return ScheduleProgress(
            rangeLabel: rangeLabel,
            weekLabel: "Week \(currentWeek) of \(plan.weeksCount)",
            fraction: Double(currentWeek) / Double(plan.weeksCount)
        )
    }

    private var newPlanButton: some View {
        Button {
            path.append(RDTrainingRoute.newPlan)
        } label: {
            Text("+ New plan")
                .font(RDFont.bodyBold())
                .foregroundStyle(RDColor.primaryTintText)
                .frame(maxWidth: .infinity)
                .frame(height: RDMetrics.primaryButtonHeight)
                .overlay(
                    RoundedRectangle(cornerRadius: RDRadius.control, style: .continuous)
                        .strokeBorder(RDColor.dashedBorder, style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
                )
        }
        .buttonStyle(.plain)
    }
}

#Preview("Plans — with data") {
    let model = AppModel()
    let plan = TrainingPlan(
        id: "p1", name: "Push / Pull / Legs", type: .strength, weeksCount: 4, sessionsPerWeek: 3,
        progressionNote: "Add 1 rep per set each week.", status: .scheduled, source: .app, sourceClient: nil,
        createdAt: .now, reviewedAt: nil,
        days: [
            PlanDay(id: "d1", week: 1, index: 1, name: "Push day", kind: .strength, runTarget: nil, notes: nil, exercises: [
                PlannedExercise(id: "e1", order: 0, exerciseName: "Bench Press", targetSets: 4, repRangeLow: 6, repRangeHigh: 8, targetRIR: 2, notes: nil)
            ])
        ]
    )
    let draftPlan = TrainingPlan(
        id: "p2", name: "Half marathon base", type: .running, weeksCount: 8, sessionsPerWeek: 3,
        progressionNote: nil, status: .draft, source: .app, sourceClient: nil, createdAt: .now, reviewedAt: nil, days: []
    )
    let mcpPlan = TrainingPlan(
        id: "p3", name: "Upper / Lower", type: .strength, weeksCount: 6, sessionsPerWeek: 4,
        progressionNote: nil, status: .draft, source: .mcp, sourceClient: "Claude", createdAt: .now, reviewedAt: nil,
        days: [PlanDay(id: "d2", week: 1, index: 1, name: "Upper", kind: .strength, runTarget: nil, notes: nil, exercises: [])]
    )
    model.planLibrary = TrainingPlanLibrary(
        plans: [mcpPlan, plan, draftPlan],
        sessions: [ScheduledSession(id: "s1", date: .now.addingTimeInterval(86400), weekNumber: 1, source: .plan(planId: "p1", dayId: "d1"))]
    )
    return NavigationStack { RDPlansScreen(path: .constant(NavigationPath())) }
        .environmentObject(model)
}

#Preview("Plans — empty") {
    NavigationStack { RDPlansScreen(path: .constant(NavigationPath())) }
        .environmentObject(AppModel())
}


/// Weekly goals calendar (GET /training-progress): a dot per day, then a check for "2× kracht" and
/// for the whole week (kracht plus 1 run ≥ 10 km or 2 runs ≥ 5 km). Read-only.
struct RDWeekProgressCard: View {
    @EnvironmentObject private var model: AppModel
    @State private var progress: TrainingProgress?
    @State private var loaded = false
    private let dayLetters = ["M", "D", "W", "D", "V", "Z", "Z"]

    var body: some View {
        RDCard {
            if let progress, !progress.weeks.isEmpty {
                HStack(spacing: RDSpacing.md) {
                    stat("Krachtreeks", "\(progress.strengthStreak) \(progress.strengthStreak == 1 ? "week" : "weken")")
                    stat("Akkoord", "\(progress.weeksOk) van \(progress.weeksCompleted)")
                }
                HStack(spacing: 0) {
                    Text("").frame(width: 48, alignment: .leading)
                    ForEach(0..<7, id: \.self) { index in
                        Text(dayLetters[index]).font(RDFont.caption()).foregroundStyle(RDColor.muted).frame(maxWidth: .infinity)
                    }
                    Text("K").font(RDFont.caption()).foregroundStyle(RDColor.muted).frame(width: 26)
                    Text("OK").font(RDFont.caption()).foregroundStyle(RDColor.muted).frame(width: 26)
                }
                .padding(.top, RDSpacing.xs)
                ForEach(progress.weeks.suffix(8)) { week in
                    row(week)
                }
                Text("K = minimaal 2× kracht · OK = kracht en 1 run van 10 km of 2 runs van 5 km")
                    .font(RDFont.caption()).foregroundStyle(RDColor.muted)
            } else {
                Text(loaded ? "Nog geen voortgang beschikbaar." : "Voortgang laden…")
                    .font(RDFont.caption()).foregroundStyle(RDColor.muted)
            }
        }
        .task {
            progress = await model.loadTrainingProgress()
            loaded = true
        }
    }

    private func stat(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(RDFont.caption()).foregroundStyle(RDColor.muted)
            Text(value).font(RDFont.headline()).foregroundStyle(RDColor.ink)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(RDSpacing.sm)
        .background(RDColor.background, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private func row(_ week: TrainingProgress.Week) -> some View {
        HStack(spacing: 0) {
            Text("Wk \(week.week)").font(week.current ? RDFont.captionBold() : RDFont.caption())
                .foregroundStyle(RDColor.ink).frame(width: 48, alignment: .leading)
            ForEach(week.days, id: \.date) { day in
                dot(day.status).frame(maxWidth: .infinity)
            }
            mark(week.strengthOk, pending: week.current).frame(width: 26)
            mark(week.weekOk, pending: week.current).frame(width: 26)
        }
        .padding(.vertical, 4)
        .background(week.current ? RDColor.background : Color.clear, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    @ViewBuilder
    private func dot(_ status: String) -> some View {
        switch status {
        case "done": Circle().fill(RDColor.success).frame(width: 10, height: 10)
        case "planned": Circle().fill(RDColor.separatorStrong).frame(width: 10, height: 10)
        case "missed": Circle().stroke(RDColor.destructive, lineWidth: 1).frame(width: 9, height: 9)
        default: Circle().stroke(RDColor.inactiveBorder, lineWidth: 1).frame(width: 9, height: 9)
        }
    }

    @ViewBuilder
    private func mark(_ ok: Bool, pending: Bool) -> some View {
        if ok {
            Image(systemName: "checkmark.circle.fill").font(.system(size: 13)).foregroundStyle(RDColor.success)
        } else if pending {
            Image(systemName: "circle.dashed").font(.system(size: 13)).foregroundStyle(RDColor.inactiveBorder)
        } else {
            Image(systemName: "xmark.circle.fill").font(.system(size: 13)).foregroundStyle(RDColor.destructive)
        }
    }
}
