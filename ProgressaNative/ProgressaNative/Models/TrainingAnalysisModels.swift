import Foundation

/// One logged workout as the statistics need it.
struct AnalysisWorkout: Decodable, Equatable, Identifiable {
    struct Details: Decodable, Equatable { var exercises: [StrengthExercise] }

    var id: String
    var title: String
    var startTime: Date
    var durationMinutes: Double
    var details: Details?

    init(id: String, title: String, startTime: Date, durationMinutes: Double, details: Details? = nil) {
        self.id = id; self.title = title; self.startTime = startTime; self.durationMinutes = durationMinutes; self.details = details
    }

    private enum CodingKeys: String, CodingKey {
        case id, title, startTime, durationMinutes
        case details = "progressaDetails"
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            id: try values.decode(String.self, forKey: .id), title: try values.decodeIfPresent(String.self, forKey: .title) ?? "",
            startTime: try values.decode(Date.self, forKey: .startTime),
            durationMinutes: try values.decodeIfPresent(Double.self, forKey: .durationMinutes) ?? 0,
            details: try values.decodeIfPresent(Details.self, forKey: .details)
        )
    }
}

struct StrengthExercise: Decodable, Equatable {
    var name: String
    var muscleGroup: String?
    var sets: [StrengthSet]
}

struct StrengthSet: Decodable, Equatable {
    var weightKg: Double?
    var totalWeightKg: Double?
    var reps: Int?
    var isWarmup: Bool?
}

struct StrengthHistory: Decodable { var workouts: [AnalysisWorkout]? }

// MARK: Progress Index

/// Each exercise against its first logged day; computed by the shared `progress_index` function.
struct StrengthIndex: Decodable, Equatable {
    struct Measurement: Decodable, Equatable {
        let day: String
        let total: Double
        let reps: Int
    }
    struct Exercise: Decodable, Equatable, Identifiable {
        let id, name: String
        let days: Int
        let baseline, current: Measurement
        let index: Double
    }
    let loggedDates: [String]
    let exercises: [Exercise]
}

/// The totals the Progress Index screen shows, over the exercises the user picked.
struct IndexSummary: Equatable {
    struct Group: Equatable, Identifiable {
        let name: String
        let index: Double
        var id: String { name }
    }
    let exercises: [StrengthIndex.Exercise]
    /// The plain average of the exercises; nil without any.
    let overall: Double?
    let muscleGroups: [Group]

    /// `chosen` nil means every exercise.
    init(_ all: [StrengthIndex.Exercise], chosen: Set<String>?, library: [ProgressaExerciseLibraryItem]) {
        func average(_ rows: [StrengthIndex.Exercise]) -> Double { rows.map(\.index).reduce(0, +) / Double(rows.count) }
        func muscle(_ row: StrengthIndex.Exercise) -> String {
            library.first { $0.id == row.id }?.muscleGroup
                ?? library.first { $0.name.caseInsensitiveCompare(row.name) == .orderedSame }?.muscleGroup
                ?? "Other"
        }
        let visible = all.filter { chosen?.contains($0.id) ?? true }
        exercises = visible.sorted { $0.index > $1.index }
        overall = visible.isEmpty ? nil : average(visible)
        muscleGroups = Dictionary(grouping: visible, by: muscle).map { Group(name: $0.key, index: average($0.value)) }
            .sorted { $0.index != $1.index ? $0.index > $1.index : $0.name < $1.name }
    }
}

// MARK: Weekly goals

/// The weekly goals calendar; computed by the server (week-progress.js).
struct TrainingProgress: Decodable, Equatable {
    struct Day: Decodable, Equatable {
        enum Status: String { case done, planned, missed, rest }
        var date: String
        var status: String
        var planned: String?
        /// Whether strength was trained; `done` also counts runs and rides. Older servers leave it out.
        var strengthDone: Bool?
        var state: Status { Status(rawValue: status) ?? .rest }
    }
    struct Week: Decodable, Equatable, Identifiable {
        var week: Int
        var start: String
        var current: Bool
        var days: [Day]
        var strengthSessions: Int
        var strengthOk: Bool
        var id: String { start }
    }
    struct Goals: Decodable, Equatable {
        var minStrengthSessions: Int
    }
    var goals: Goals
    /// Weeks run Monday to Sunday, oldest first.
    var weeks: [Week]
    var strengthStreak: Int
    var completedWeeks: [Week] { weeks.filter { !$0.current } }
    var currentWeek: Week? { weeks.last(where: \.current) }
}
