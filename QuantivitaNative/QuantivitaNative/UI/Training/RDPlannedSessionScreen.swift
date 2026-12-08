import SwiftUI

/// Training > Plans > Planned session (docs/design/plans/screens/PlannedSession.dc.html). Shows a
/// single scheduled session's exercise breakdown with "Last time" numbers pulled from logged
/// history — this screen itself never writes to the log. "Start workout from this" creates a
/// real, independent copy via `ActiveWorkoutSession` (the actual start-workout-as-copy wiring is
/// Fase 4); for now it is a placeholder so the screen is complete and reviewable on its own.
struct RDPlannedSessionScreen: View {
    @EnvironmentObject private var model: AppModel
    let sessionId: String
    @Binding var path: NavigationPath

    private var session: ScheduledSession? { model.planLibrary.sessions.first { $0.id == sessionId } }
    private var resolved: (plan: TrainingPlan, day: PlanDay)? {
        guard let session else { return nil }
        return model.planLibrary.resolvedPlanDay(for: session)
    }

    var body: some View {
        ScrollView {
            if let session, let resolved {
                content(session: session, plan: resolved.plan, day: resolved.day)
            } else {
                Text("This session is no longer available.").foregroundStyle(RDColor.muted).padding(RDSpacing.lg)
            }
        }
        .background(RDColor.background)
        .navigationBarHidden(true)
    }

    private func content(session: ScheduledSession, plan: TrainingPlan, day: PlanDay) -> some View {
        VStack(alignment: .leading, spacing: RDSpacing.md) {
            header(session: session, plan: plan, day: day)

            if day.kind == .running, let target = day.runTarget {
                runTargetCard(target)
            } else {
                ForEach(day.exercises.sorted { $0.order < $1.order }) { exercise in
                    exerciseRow(exercise)
                }
            }

            if let notes = day.notes, !notes.isEmpty {
                RDCard {
                    Text("Notes").font(RDFont.bodyBold()).foregroundStyle(RDColor.ink)
                    Text(notes).font(RDFont.caption()).foregroundStyle(RDColor.mutedAlt)
                }
            }

            RDUnavailableNotice(text: "This is a plan, not a logged workout. It won't appear in your log, Progress Index, Apple Health or Strava until you start it.")

            bottomActions(plan: plan, day: day)
        }
        .padding(.horizontal, RDSpacing.lg)
        .padding(.vertical, RDSpacing.md)
        .padding(.bottom, 110)
    }

    private func header(session: ScheduledSession, plan: TrainingPlan, day: PlanDay) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Button { path.removeLast() } label: {
                HStack(spacing: 4) { Image(systemName: "chevron.left"); Text("Plan") }
                    .font(.system(size: 17)).foregroundStyle(RDColor.primary)
            }

            HStack(spacing: 8) {
                Text("PLANNED").font(RDFont.captionBold()).foregroundStyle(RDColor.primaryTintText)
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(RDColor.primaryTint, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                Text(session.date.formatted(.dateTime.weekday(.wide).day().month(.wide)))
                    .font(RDFont.caption()).foregroundStyle(RDColor.muted)
            }
            .padding(.top, RDSpacing.sm)

            Text(day.name).font(RDFont.title()).foregroundStyle(RDColor.ink).rdTightTracking().padding(.top, RDSpacing.xs)

            Button {
                path.append(RDTrainingRoute.planDetail(planId: plan.id))
            } label: {
                Text("From \(plan.name) · week \(day.week)").font(RDFont.caption()).foregroundStyle(RDColor.primary)
            }

            HStack(spacing: RDSpacing.sm) {
                Button {
                    // Move to other day is Fase 3 (plan calendar) — not wired yet.
                } label: {
                    Text("Move to other day").font(RDFont.captionBold()).foregroundStyle(RDColor.primary)
                        .padding(.horizontal, 12).frame(height: 36)
                        .background(RDColor.surface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                Button {
                    path.append(RDTrainingRoute.planDetail(planId: plan.id))
                } label: {
                    Text("Edit session").font(RDFont.captionBold()).foregroundStyle(RDColor.primary)
                        .padding(.horizontal, 12).frame(height: 36)
                        .background(RDColor.surface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
            }
            .padding(.top, RDSpacing.xs)
        }
    }

    private func runTargetCard(_ target: RunTarget) -> some View {
        RDCard {
            Text("Target").font(RDFont.bodyBold()).foregroundStyle(RDColor.ink)
            HStack(alignment: .firstTextBaseline, spacing: RDSpacing.sm) {
                if let distance = target.distanceKm {
                    Text(distance.formatted(.number.precision(.fractionLength(0...1))) + " km")
                        .font(.system(size: 28, weight: .bold)).foregroundStyle(RDColor.run)
                }
                Text(target.style).font(RDFont.caption()).foregroundStyle(RDColor.muted)
            }
        }
    }

    private func exerciseRow(_ exercise: PlannedExercise) -> some View {
        let lastTime = ActiveWorkoutSession.previousSets(for: exercise.exerciseName, in: model.displayWorkouts)
        return RDCard {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(exercise.exerciseName).font(RDFont.bodyBold()).foregroundStyle(RDColor.ink)
                    Text("\(exercise.targetSets) sets × \(exercise.repRangeLabel) reps" + (exercise.targetRIR != nil ? " · RIR \(exercise.targetRIR!)" : ""))
                        .font(RDFont.caption()).foregroundStyle(RDColor.muted)
                }
                Spacer()
            }
            if !lastTime.isEmpty {
                HStack(spacing: 6) {
                    Text("Last time:").font(RDFont.caption()).foregroundStyle(RDColor.mutedAlt)
                    Text(lastTime.joined(separator: ", ")).font(RDFont.captionBold()).foregroundStyle(RDColor.mutedAlt)
                }
            }
            if let notes = exercise.notes, !notes.isEmpty {
                Text(notes).font(RDFont.caption()).foregroundStyle(RDColor.muted).italic()
            }
        }
    }

    private func bottomActions(plan: TrainingPlan, day: PlanDay) -> some View {
        VStack(spacing: RDSpacing.sm) {
            RDButton(title: "Start workout from this", style: .primary, size: .large) {
                // Start-workout-as-copy wiring is Fase 4 — not wired yet.
            }
            RDButton(title: "Save as template", style: .outline, size: .large) {
                // Save as template is Fase 4 — not wired yet.
            }
        }
        .padding(.top, RDSpacing.sm)
    }
}

#Preview("Planned session — strength") {
    let model = AppModel()
    let day = PlanDay(id: "d1", week: 1, index: 1, name: "Push day", kind: .strength, runTarget: nil, notes: "Focus on controlled tempo, especially the eccentric.", exercises: [
        PlannedExercise(id: "e1", order: 0, exerciseName: "Incline Smith Machine Chest Press", targetSets: 4, repRangeLow: 6, repRangeHigh: 8, targetRIR: 2, notes: nil),
        PlannedExercise(id: "e2", order: 1, exerciseName: "Dumbbell Chest Press", targetSets: 3, repRangeLow: 10, repRangeHigh: 12, targetRIR: 2, notes: "Slow eccentric")
    ])
    let plan = TrainingPlan(
        id: "p1", name: "Push / Pull / Legs", type: .strength, weeksCount: 4, sessionsPerWeek: 3,
        progressionNote: nil, status: .scheduled, source: .app, sourceClient: nil, createdAt: .now, reviewedAt: nil, days: [day]
    )
    model.planLibrary = TrainingPlanLibrary(
        plans: [plan],
        sessions: [ScheduledSession(id: "s1", date: .now, weekNumber: 1, source: .plan(planId: "p1", dayId: "d1"))]
    )
    return NavigationStack { RDPlannedSessionScreen(sessionId: "s1", path: .constant(NavigationPath())) }
        .environmentObject(model)
}

#Preview("Planned session — running") {
    let model = AppModel()
    let day = PlanDay(id: "d1", week: 1, index: 1, name: "Easy run", kind: .running, runTarget: RunTarget(distanceKm: 8, style: "Easy / conversational pace"), notes: nil, exercises: [])
    let plan = TrainingPlan(
        id: "p1", name: "Half marathon base", type: .running, weeksCount: 8, sessionsPerWeek: 3,
        progressionNote: nil, status: .scheduled, source: .app, sourceClient: nil, createdAt: .now, reviewedAt: nil, days: [day]
    )
    model.planLibrary = TrainingPlanLibrary(
        plans: [plan],
        sessions: [ScheduledSession(id: "s1", date: .now, weekNumber: 1, source: .plan(planId: "p1", dayId: "d1"))]
    )
    return NavigationStack { RDPlannedSessionScreen(sessionId: "s1", path: .constant(NavigationPath())) }
        .environmentObject(model)
}
