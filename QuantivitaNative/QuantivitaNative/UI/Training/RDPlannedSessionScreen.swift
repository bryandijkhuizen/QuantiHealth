import SwiftUI
import HealthKit
import WorkoutKit

/// Training > Plans > Planned session (docs/design/plans/screens/PlannedSession.dc.html). Shows a
/// single scheduled session's exercise breakdown with "Last time" numbers pulled from logged
/// history — this screen itself never writes to the log. "Start workout from this" and "Save as
/// template" both open Fase 4's RDUseAsTemplateScreen, which makes the actual copy.
struct RDPlannedSessionScreen: View {
    @EnvironmentObject private var model: AppModel
    let sessionId: String
    @Binding var path: NavigationPath
    @State private var watchStatus: String?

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
        .toolbar(.hidden, for: .navigationBar)
    }

    private func content(session: ScheduledSession, plan: TrainingPlan, day: PlanDay) -> some View {
        VStack(alignment: .leading, spacing: RDSpacing.md) {
            header(session: session, plan: plan, day: day)

            if day.kind == .running || day.kind == .cycling, let target = day.runTarget {
                runTargetCard(target, kind: day.kind)
                watchButton(session: session, day: day)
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

            Button {
                // Move to other day is Fase 3 (plan calendar) — not wired yet.
            } label: {
                Text("Move to other day").font(RDFont.captionBold()).foregroundStyle(RDColor.primary)
                    .padding(.horizontal, 12).frame(height: 36)
                    .background(RDColor.surface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
            .padding(.top, RDSpacing.xs)
        }
    }

    private func runTargetCard(_ target: RunTarget, kind: TrainingPlanType) -> some View {
        RDCard {
            Text("Target").font(RDFont.bodyBold()).foregroundStyle(RDColor.ink)
            HStack(alignment: .firstTextBaseline, spacing: RDSpacing.sm) {
                if let distance = target.distanceKm {
                    Text(distance.formatted(.number.precision(.fractionLength(0...1))) + " km")
                        .font(.system(size: 28, weight: .bold)).foregroundStyle(RDColor.run)
                } else if let minutes = target.durationMin {
                    Text(minutes.formatted(.number.precision(.fractionLength(0))) + " min")
                        .font(.system(size: 28, weight: .bold)).foregroundStyle(RDColor.run)
                }
                Text(target.style).font(RDFont.caption()).foregroundStyle(RDColor.muted)
            }
            let details = (target.distanceKm != nil && target.durationMin != nil
                ? [target.durationMin!.formatted(.number.precision(.fractionLength(0))) + " min"] : [])
                + target.targetLabels
                + [target.platform?.capitalized, target.indoor == true ? "indoor" : nil].compactMap { $0 }
            if !details.isEmpty {
                Text(details.joined(separator: " · ")).font(RDFont.captionBold()).foregroundStyle(RDColor.mutedAlt)
            }
            if let description = target.description, !description.isEmpty {
                Text(description).font(RDFont.caption()).foregroundStyle(RDColor.mutedAlt)
            }
            if let structure = target.structure, !structure.isEmpty {
                structureBar(PlanSegment.flattened(structure))
                    .padding(.top, RDSpacing.xs)
                ForEach(Array(structure.enumerated()), id: \.offset) { _, segment in
                    if segment.kind == "repeat" {
                        Text("\(segment.repeatCount ?? 1)×").font(RDFont.captionBold()).foregroundStyle(RDColor.ink)
                        ForEach(Array((segment.segments ?? []).enumerated()), id: \.offset) { _, inner in
                            segmentRow(inner).padding(.leading, RDSpacing.md)
                        }
                    } else {
                        segmentRow(segment)
                    }
                }
            }
        }
    }

    private func segmentRow(_ segment: PlanSegment) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: RDSpacing.sm) {
            Text(segment.kindLabel).font(RDFont.captionBold()).foregroundStyle(segment.kind == "work" ? RDColor.run : RDColor.ink)
            Text(segment.summary).font(RDFont.caption()).foregroundStyle(RDColor.muted)
            Spacer(minLength: 0)
        }
    }

    /// Warmup and cooldown outlined, work filled, recovery light — widths by distance or time.
    private func structureBar(_ steps: [PlanSegment]) -> some View {
        let weights = steps.map { max(0.3, $0.distanceKm ?? (($0.durationMin ?? 1) / 6)) }
        let total = max(weights.reduce(0, +), 0.1)
        return GeometryReader { proxy in
            HStack(spacing: 2) {
                ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                    RoundedRectangle(cornerRadius: 3, style: .continuous)
                        .fill(step.kind == "work" ? RDColor.run : step.kind == "recovery" ? RDColor.separatorStrong : Color.clear)
                        .overlay(RoundedRectangle(cornerRadius: 3, style: .continuous)
                            .stroke(step.kind == "warmup" || step.kind == "cooldown" ? RDColor.inactiveBorder : Color.clear, lineWidth: 1))
                        .frame(width: max(2, (proxy.size.width - CGFloat(steps.count - 1) * 2) * weights[index] / total))
                }
            }
        }
        .frame(height: 14)
    }

    @ViewBuilder
    private func watchButton(session: ScheduledSession, day: PlanDay) -> some View {
        if #available(iOS 17.0, *) {
            VStack(alignment: .leading, spacing: RDSpacing.xs) {
                RDButton(title: "Stuur naar Apple Watch", style: .outline, size: .large) {
                    Task { watchStatus = await PlanWatchWorkout.schedule(day: day, on: session.date) }
                }
                if let watchStatus {
                    Text(watchStatus).font(RDFont.caption()).foregroundStyle(RDColor.muted)
                }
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
                path.append(RDTrainingRoute.useAsTemplate(planId: plan.id, dayId: day.id))
            }
            RDButton(title: "Save as template", style: .outline, size: .large) {
                path.append(RDTrainingRoute.useAsTemplate(planId: plan.id, dayId: day.id))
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


/// Builds a WorkoutKit custom workout from a planned run or ride and schedules it in the Workout app
/// on the paired Apple Watch, with distance/time goals and pace, power or heart-rate alerts.
@available(iOS 17.0, *)
enum PlanWatchWorkout {
    static func customWorkout(for day: PlanDay) -> CustomWorkout? {
        guard let target = day.runTarget else { return nil }
        let activity: HKWorkoutActivityType = day.kind == .cycling ? .cycling : .running
        let location: HKWorkoutSessionLocationType = target.indoor == true ? .indoor : .outdoor
        let structure = target.structure ?? []
        if structure.isEmpty {
            let whole = PlanSegment(kind: "work", distanceKm: target.distanceKm, durationMin: target.distanceKm == nil ? target.durationMin : nil,
                                    paceMin: target.paceMin, paceMax: target.paceMax, hrMax: target.hrMax,
                                    powerWMin: target.powerWMin, powerWMax: target.powerWMax)
            return CustomWorkout(activity: activity, location: location, displayName: day.name,
                                 blocks: [IntervalBlock(steps: [interval(.work, whole, activity: activity)], iterations: 1)])
        }
        var warmup: WorkoutStep?
        var cooldown: WorkoutStep?
        var blocks: [IntervalBlock] = []
        for (index, segment) in structure.enumerated() {
            switch segment.kind {
            case "warmup" where index == 0:
                warmup = step(segment, activity: activity)
            case "cooldown" where index == structure.count - 1:
                cooldown = step(segment, activity: activity)
            case "repeat":
                let steps = (segment.segments ?? []).map { inner in
                    interval(inner.kind == "recovery" ? .recovery : .work, inner, activity: activity)
                }
                if !steps.isEmpty { blocks.append(IntervalBlock(steps: steps, iterations: max(1, segment.repeatCount ?? 1))) }
            default:
                blocks.append(IntervalBlock(steps: [interval(segment.kind == "recovery" ? .recovery : .work, segment, activity: activity)], iterations: 1))
            }
        }
        return CustomWorkout(activity: activity, location: location, displayName: day.name, warmup: warmup, blocks: blocks, cooldown: cooldown)
    }

    static func goal(_ segment: PlanSegment) -> WorkoutGoal {
        if let km = segment.distanceKm { return .distance(km, .kilometers) }
        if let minutes = segment.durationMin { return .time(minutes, .minutes) }
        return .open
    }

    static func step(_ segment: PlanSegment, activity: HKWorkoutActivityType) -> WorkoutStep {
        WorkoutStep(goal: goal(segment), alert: alert(segment, activity: activity))
    }

    static func interval(_ purpose: IntervalStep.Purpose, _ segment: PlanSegment, activity: HKWorkoutActivityType) -> IntervalStep {
        IntervalStep(purpose, goal: goal(segment), alert: alert(segment, activity: activity))
    }

    static func alert(_ segment: PlanSegment, activity: HKWorkoutActivityType) -> (any WorkoutAlert)? {
        if activity == .running, let fast = speedKmh(segment.paceMin), let slow = speedKmh(segment.paceMax ?? segment.paceMin) {
            return SpeedRangeAlert.speed(min(fast, slow)...max(fast, slow), unit: .kilometersPerHour)
        }
        if activity == .cycling, let low = segment.powerWMin ?? segment.powerWMax, let high = segment.powerWMax ?? segment.powerWMin {
            return PowerRangeAlert.power(Double(min(low, high))...Double(max(low, high)), unit: .watts)
        }
        if let hrMax = segment.hrMax {
            return HeartRateRangeAlert.heartRate(60...Double(hrMax))
        }
        return nil
    }

    /// "6:20" per km → km/h.
    static func speedKmh(_ pace: String?) -> Double? {
        guard let parts = pace?.split(separator: ":"), parts.count == 2,
              let minutes = Double(parts[0]), let seconds = Double(parts[1]) else { return nil }
        let total = minutes + seconds / 60
        return total > 0 ? 60 / total : nil
    }

    /// Returns a short status line for the screen.
    @MainActor
    static func schedule(day: PlanDay, on date: Date) async -> String {
        guard let custom = customWorkout(for: day) else { return "Deze sessie kan niet naar de Watch." }
        let scheduler = WorkoutScheduler.shared
        var state = await scheduler.authorizationState
        if state != .authorized { state = await scheduler.requestAuthorization() }
        guard state == .authorized else { return "Geef Quantivita toegang tot geplande workouts in Instellingen." }
        var components = Calendar.current.dateComponents([.year, .month, .day], from: date)
        components.hour = 7
        await scheduler.schedule(WorkoutPlan(.custom(custom)), at: components)
        return "Staat klaar in de Workout-app op je Apple Watch."
    }
}
