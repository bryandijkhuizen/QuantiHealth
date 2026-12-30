import Foundation

/// One workout as the statistics need it: a strength log from the server, or a run or ride from
/// Apple Health or from Quantivita's combined workouts.
struct AnalysisWorkout: Decodable, Equatable, Identifiable {
    struct Details: Decodable, Equatable { var exercises: [StrengthExercise] }

    static let run = 1, ride = 3

    var id: String
    var title: String
    var startTime: Date
    var durationMinutes: Double
    var distanceMeters: Double
    var averageHeartRate: Double
    var typeCode: Int
    var avgPowerWatts: Double?
    var normalizedPowerWatts: Double?
    var kilometerSplits: [KilometerSplit]
    var details: Details?
    /// What Strava knows about this workout; see PerformanceData.power.
    var stravaPower: StravaPower?
    /// Written to Apple Health by Strava, so Strava may have its power data.
    var isFromStrava = false
    var elapsedSeconds: Double?

    init(id: String, title: String, startTime: Date, durationMinutes: Double, distanceMeters: Double = 0, averageHeartRate: Double = 0,
         typeCode: Int, avgPowerWatts: Double? = nil, normalizedPowerWatts: Double? = nil, kilometerSplits: [KilometerSplit] = [],
         details: Details? = nil, stravaPower: StravaPower? = nil) {
        self.id = id; self.title = title; self.startTime = startTime; self.durationMinutes = durationMinutes
        self.distanceMeters = distanceMeters; self.averageHeartRate = averageHeartRate; self.typeCode = typeCode
        self.avgPowerWatts = avgPowerWatts; self.normalizedPowerWatts = normalizedPowerWatts
        self.kilometerSplits = kilometerSplits; self.details = details; self.stravaPower = stravaPower
    }

    private enum CodingKeys: String, CodingKey {
        case id, title, startTime, durationMinutes, distanceMeters, averageHeartRate, typeCode, avgPowerWatts, normalizedPowerWatts, kilometerSplits
        case details = "progressaDetails"
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        func number(_ key: CodingKeys) throws -> Double { try values.decodeIfPresent(Double.self, forKey: key) ?? 0 }
        self.init(
            id: try values.decode(String.self, forKey: .id), title: try values.decodeIfPresent(String.self, forKey: .title) ?? "",
            startTime: try values.decode(Date.self, forKey: .startTime), durationMinutes: try number(.durationMinutes),
            distanceMeters: try number(.distanceMeters), averageHeartRate: try number(.averageHeartRate),
            typeCode: Int(try number(.typeCode)), avgPowerWatts: try values.decodeIfPresent(Double.self, forKey: .avgPowerWatts),
            normalizedPowerWatts: try values.decodeIfPresent(Double.self, forKey: .normalizedPowerWatts),
            kilometerSplits: try values.decodeIfPresent([KilometerSplit].self, forKey: .kilometerSplits) ?? [],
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

struct KilometerSplit: Decodable, Equatable {
    var distanceMeters: Double
    var durationSeconds: Double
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
        var state: Status { Status(rawValue: status) ?? .rest }
    }
    struct Week: Decodable, Equatable, Identifiable {
        var week: Int
        var start: String
        var current: Bool
        var days: [Day]
        var strengthSessions: Int
        var runs: [Double]
        var strengthOk: Bool
        var runOk: Bool
        var weekOk: Bool
        var id: String { start }
    }
    struct Goals: Decodable, Equatable {
        var minStrengthSessions: Int
        var longRunKm: Double
        var shortRunKm: Double
        var shortRunsNeeded: Int
    }
    var goals: Goals
    /// Weeks run Monday to Sunday, oldest first.
    var weeks: [Week]
    var strengthStreak: Int
    var weeksOk: Int
    var weeksCompleted: Int
    var currentWeek: Week? { weeks.last(where: \.current) }
}

// MARK: Performance

/// Power of one workout from its Strava activity.
struct StravaPower: Decodable, Equatable {
    var status: String
    var bestPowerWatts: [String: Double?]?
    var normalizedPowerWatts: Double?
    var averageHeartRate: Double?
}

/// What the phone cannot read from Apple Health itself.
struct PerformanceData: Decodable, Equatable {
    var stravaConnected = false
    var ftpWatts: Double?
    /// By Apple Health workout id. A workout that is missing was never looked up on Strava.
    var power: [String: StravaPower] = [:]
    /// Runs and rides combined in Quantivita, and the workouts they replace.
    var merged: [AnalysisWorkout] = []
    var hiddenWorkoutIds: [String] = []

    /// The runs and rides the statistics count, newest first: combined workouts instead of their
    /// parts, so a run recorded in two pieces is not counted twice.
    func workouts(with health: [AnalysisWorkout]) -> [AnalysisWorkout] {
        let hidden = Set(hiddenWorkoutIds + merged.map(\.id))
        return (health.filter { !hidden.contains($0.id) } + merged).map { workout in
            var workout = workout
            if let known = power[workout.id], known.status == "matched" { workout.stravaPower = known }
            return workout
        }
        .sorted { $0.startTime > $1.startTime }
    }

    func neverMatched(in health: [AnalysisWorkout]) -> [AnalysisWorkout] {
        guard stravaConnected else { return [] }
        let hidden = Set(hiddenWorkoutIds)
        return health.filter { $0.isFromStrava && power[$0.id] == nil && !hidden.contains($0.id) }
    }
}

struct StravaMatches: Decodable { var power: [String: StravaPower] }
