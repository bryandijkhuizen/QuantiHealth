import Foundation

/// This week of the plan, day by day, against what was done.
enum WeekPlan {
    enum Status: String {
        case done, missed, live, today, planned
        /// The day has passed but no data has arrived since, so "missed" would claim too much.
        case noData

        var label: String {
            switch self {
            case .done: "Done"
            case .missed: "Missed"
            case .live: "In progress"
            case .today: "Today"
            case .planned: "Planned"
            case .noData: "No data yet"
            }
        }
    }

    struct DayEntry: Identifiable, Equatable {
        var day: Day
        var session: PlanSession
        var workout: DashWorkout?
        var status: Status

        var id: Day { day }

        var what: String { session.title + (session.km.map { " \(Fmt.plain($0)) km" } ?? "") }
    }

    /// A planned session counts as done when a workout of that sport was recorded that day.
    /// A missed session is only reported, never moved.
    static func days(_ week: PlanWeek, data: TrainingData, liveSport: Sport? = nil) -> [DayEntry] {
        week.days.enumerated().compactMap { i, session in
            guard let session else { return nil }
            let d = week.monday + i
            let w = data.log.first { $0.day == d && $0.sport == session.sport }
            let status: Status = w != nil ? .done
                : d > data.asOf && d < data.today ? .noData
                : d < data.today ? .missed
                : d == data.today ? (liveSport == session.sport ? .live : .today)
                : .planned
            return DayEntry(day: d, session: session, workout: w, status: status)
        }
    }

    /// "2 done · 1 missed · 4 to go, 4 h 23"
    static func summary(_ days: [DayEntry]) -> String {
        func n(_ s: Status) -> Int { days.filter { $0.status == s }.count }
        let left = days.filter { [.today, .live, .planned].contains($0.status) }
        var parts = ["\(n(.done)) done"]
        if n(.missed) > 0 { parts.append("\(n(.missed)) missed") }
        if n(.noData) > 0 { parts.append("\(n(.noData)) without data") }
        // A plan without durations only counts the sessions.
        let seconds = left.reduce(0) { $0 + $1.session.seconds }
        parts.append("\(left.count) to go" + (seconds > 0 ? ", \(Fmt.hm(seconds))" : ""))
        return parts.joined(separator: " · ")
    }
}
