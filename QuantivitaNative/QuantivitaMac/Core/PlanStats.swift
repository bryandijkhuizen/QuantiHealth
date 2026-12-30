import Foundation

/// Figures for the Plan page.
enum PlanStats {
    struct SportProgress: Identifiable, Equatable {
        var sport: Sport
        var plannedSeconds: Double
        var doneSeconds: Double
        var sessions: Int
        var doneSessions: Int

        var id: Sport { sport }
    }

    /// Planned against done per sport, in the order the sports first occur in the week.
    /// Done is the time of the workout that was recorded, not the planned time.
    static func progress(_ days: [WeekPlan.DayEntry]) -> [SportProgress] {
        var order: [Sport] = []
        for day in days where !order.contains(day.session.sport) { order.append(day.session.sport) }
        return order.map { sport in
            let own = days.filter { $0.session.sport == sport }
            return SportProgress(sport: sport, plannedSeconds: own.reduce(0) { $0 + $1.session.seconds },
                                 doneSeconds: own.reduce(0) { $0 + ($1.workout?.seconds ?? 0) },
                                 sessions: own.count, doneSessions: own.filter { $0.workout != nil }.count)
        }
    }

    static func seconds(_ week: PlanWeek) -> Double { week.days.compactMap { $0?.seconds }.reduce(0, +) }

    /// The week of the plan that `today` falls in, counted from 1. nil before the start or after the last week.
    static func weekNumber(_ goal: PlanGoal, today: Day) -> Int? {
        let n = (DayMath.weekStart(today) - DayMath.weekStart(goal.startDay)) / 7 + 1
        return today >= goal.startDay && n <= max(goal.totalWeeks, 1) ? n : nil
    }

    /// "Your best half marathon is 1:53:40, from 12 Oct. The goal is 3:40 faster."
    static func gap(_ goal: PlanGoal, data: TrainingData) -> String? {
        guard let target = goal.targetSeconds, let best = BestEfforts.bestHalfMarathon(data.log.filter { $0.sport == .running }) else { return nil }
        let start = "Your best half marathon is \(Fmt.clock(best.seconds)), from \(data.fmt.date(best.workout.day))."
        let diff = best.seconds - target
        return diff > 0 ? "\(start) The goal is \(Fmt.mmss(diff)) faster." : "\(start) That is already under the goal."
    }
}
