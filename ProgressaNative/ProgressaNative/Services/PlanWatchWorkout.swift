import Foundation
import HealthKit
import WorkoutKit

/// Puts a planned run or ride in the Workout app on the paired Apple Watch, with its goals and
/// pace, power or heart-rate alerts.
@available(iOS 17.0, *)
enum PlanWatchWorkout {
    static func customWorkout(title: String, kind: TrainingPlanType, target: RunTarget) -> CustomWorkout {
        let activity: HKWorkoutActivityType = kind == .cycling ? .cycling : .running
        let structure = target.structure ?? []
        var warmup: WorkoutStep?
        var cooldown: WorkoutStep?
        var blocks: [IntervalBlock] = []
        for (index, segment) in structure.enumerated() {
            switch segment.kind {
            case "warmup" where index == 0:
                warmup = WorkoutStep(goal: goal(segment), alert: alert(segment, activity: activity))
            case "cooldown" where index == structure.count - 1:
                cooldown = WorkoutStep(goal: goal(segment), alert: alert(segment, activity: activity))
            case "repeat":
                let steps = (segment.segments ?? []).map { interval($0, activity: activity) }
                if !steps.isEmpty { blocks.append(IntervalBlock(steps: steps, iterations: max(1, segment.repeatCount ?? 1))) }
            default:
                blocks.append(IntervalBlock(steps: [interval(segment, activity: activity)], iterations: 1))
            }
        }
        if structure.isEmpty {
            let whole = PlanSegment(kind: "work", distanceKm: target.distanceKm, durationMin: target.distanceKm == nil ? target.durationMin : nil,
                                    paceMin: target.paceMin, paceMax: target.paceMax, hrMax: target.hrMax,
                                    powerWMin: target.powerWMin, powerWMax: target.powerWMax)
            blocks = [IntervalBlock(steps: [interval(whole, activity: activity)], iterations: 1)]
        }
        return CustomWorkout(activity: activity, location: target.indoor == true ? .indoor : .outdoor, displayName: title,
                             warmup: warmup, blocks: blocks, cooldown: cooldown)
    }

    private static func goal(_ segment: PlanSegment) -> WorkoutGoal {
        if let km = segment.distanceKm { return .distance(km, .kilometers) }
        if let minutes = segment.durationMin { return .time(minutes, .minutes) }
        return .open
    }

    private static func interval(_ segment: PlanSegment, activity: HKWorkoutActivityType) -> IntervalStep {
        IntervalStep(segment.kind == "recovery" ? .recovery : .work, goal: goal(segment), alert: alert(segment, activity: activity))
    }

    private static func alert(_ segment: PlanSegment, activity: HKWorkoutActivityType) -> (any WorkoutAlert)? {
        if activity == .running, let fast = speedKmh(segment.paceMin ?? segment.paceMax), let slow = speedKmh(segment.paceMax ?? segment.paceMin) {
            return SpeedRangeAlert.speed(min(fast, slow)...max(fast, slow), unit: .kilometersPerHour)
        }
        if activity == .cycling, let low = segment.powerWMin ?? segment.powerWMax, let high = segment.powerWMax ?? segment.powerWMin {
            return PowerRangeAlert.power(Double(min(low, high))...Double(max(low, high)), unit: .watts)
        }
        if let hrMax = segment.hrMax, hrMax > 60 { return HeartRateRangeAlert.heartRate(60...Double(hrMax)) }
        return nil
    }

    /// "6:20" per km → km/h.
    static func speedKmh(_ pace: String?) -> Double? {
        guard let parts = pace?.split(separator: ":"), parts.count == 2, let minutes = Double(parts[0]), let seconds = Double(parts[1]) else { return nil }
        let total = minutes + seconds / 60
        return total > 0 ? 60 / total : nil
    }

    /// Returns a short line about how it went.
    @MainActor
    static func schedule(_ training: PlannedTraining, on date: Date) async -> String {
        guard let target = training.runTarget else { return "This session has no target to send." }
        let scheduler = WorkoutScheduler.shared
        var state = await scheduler.authorizationState
        if state != .authorized { state = await scheduler.requestAuthorization() }
        guard state == .authorized else { return "Allow Progressa to schedule workouts in Settings first." }
        var components = Calendar.current.dateComponents([.year, .month, .day], from: date)
        components.hour = 7
        await scheduler.schedule(WorkoutPlan(.custom(customWorkout(title: training.title, kind: training.kind, target: target))), at: components)
        return "Ready in the Workout app on your Apple Watch."
    }
}
