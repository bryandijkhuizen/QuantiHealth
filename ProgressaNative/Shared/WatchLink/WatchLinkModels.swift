import Foundation
import HealthKit

// What the iPhone and the Apple Watch tell each other. Compiled into both apps.
//
// The phone owns the workout. It publishes one `PhoneState`; only the newest counts. Everything the
// user does on the watch is a `WatchEvent` with its own id: the watch keeps it until the phone lists
// that id as handled, and the phone handles an id once. So a set can arrive late, but never twice.

enum WatchActivity: String, Codable, CaseIterable, Identifiable {
    case strength, run, ride, walk, hike

    var id: String { rawValue }
    var isOutdoorSport: Bool { self != .strength }

    var title: String {
        switch self {
        case .strength: "Strength"; case .run: "Run"; case .ride: "Ride"; case .walk: "Walk"; case .hike: "Hike"
        }
    }

    var systemImage: String {
        switch self {
        case .strength: "dumbbell.fill"; case .run: "figure.run"; case .ride: "bicycle"; case .walk: "figure.walk"; case .hike: "figure.hiking"
        }
    }

    var hkType: HKWorkoutActivityType {
        switch self {
        case .strength: .traditionalStrengthTraining; case .run: .running; case .ride: .cycling; case .walk: .walking; case .hike: .hiking
        }
    }

    init(_ type: HKWorkoutActivityType) {
        self = Self.allCases.first { $0.hkType == type } ?? .strength
    }

    init(_ activity: RecordingActivity) { self.init(activity.hkType) }
}

struct WatchSettings: Codable, Equatable {
    enum WeightUnit: String, Codable, CaseIterable { case profile, kg, lb }

    static let weightStepChoices: [Double] = [0.5, 1, 1.25, 2.5, 5, 10]
    static let repsSteps: ClosedRange<Int> = 1...5

    var rest = RestTimerSettings()
    var weightUnit = WeightUnit.profile
    /// One step of the Digital Crown.
    var weightStepKg: Double = 2.5
    var repsStep = 1
    var hapticsEnabled = true
    /// The watch starts along with a workout that is started on the phone.
    var recordsWithWatch = true
    /// Off: the watch only measures and everything is done on the phone.
    var watchHasControls = true
    /// The newest change wins, whichever device made it.
    var changedAt = Date.distantPast
}

extension WatchSettings {
    /// A step in pounds is a round number too: 2.5 kg is 5 lb.
    static func step(_ kg: Double, usesPounds: Bool) -> Double { usesPounds ? kg * 2 : kg }

    static func stepText(_ kg: Double, usesPounds: Bool) -> String {
        let rules = SetFieldRules(usesPounds: usesPounds)
        return "\(rules.format(step(kg, usesPounds: usesPounds))) \(rules.weightUnit)"
    }

    /// `count` turns of the Digital Crown from what is there now. Turning RIR below zero clears it.
    func stepped(_ values: SetValues, _ kind: SetFieldKind, by count: Int, rules: SetFieldRules) -> SetValues {
        var result = values
        switch kind {
        case .weight:
            let shown = rules.display(kg: values.weightKg ?? 0) + Double(count) * Self.step(weightStepKg, usesPounds: rules.usesPounds)
            result.weightKg = rules.kilograms(min(rules.display(kg: 500), max(0, (shown * 100).rounded() / 100)))
        case .reps: result.reps = min(100, max(1, (values.reps ?? 0) + count * repsStep))
        case .rir:
            // One below zero stands for "not filled in".
            let steps = Int((values.rir ?? -0.5) * 2) + count
            result.rir = steps < 0 ? nil : min(10, Double(steps) / 2)
        }
        return result
    }
}

struct WatchSet: Codable, Equatable, Identifiable {
    let id: String
    var values: SetValues
    var baseKg: Double = 0
}

struct WatchExercise: Codable, Equatable, Identifiable {
    /// The exercise block in the workout.
    let id: String
    let exerciseId: String
    var name: String
    var muscleGroup: String?
    var weightType = ProgressaWeightType.standard
    var sets: [WatchSet] = []
    var previous: [SetValues] = []

    /// What a new set starts with: the set before it, or else the first one of last time.
    var nextValues: SetValues {
        if let last = sets.last?.values { return SetValues(weightKg: last.weightKg, reps: last.reps, side: last.side) }
        guard let first = previous.first else { return SetValues() }
        return SetValues(weightKg: first.weightKg, reps: first.reps, side: first.side, isWarmup: first.isWarmup)
    }

    /// The same exercise for another workout, under new ids.
    func copy() -> WatchExercise {
        var copy = WatchExercise(id: WatchLinkID.new(), exerciseId: exerciseId, name: name, muscleGroup: muscleGroup, weightType: weightType, previous: previous)
        copy.sets = sets.map { WatchSet(id: WatchLinkID.new(), values: $0.values) }
        return copy
    }
}

enum WatchLinkID { static func new() -> String { UUID().uuidString.lowercased() } }

/// The workout that is going on: a strength workout, or an outdoor recording made on the phone.
struct WatchActiveWorkout: Codable, Equatable, Identifiable {
    let id: String
    var activity: WatchActivity
    var title: String
    var startedAt: Date
    var exercises: [WatchExercise] = []
    /// Sets typed on the phone that were never logged.
    var unloggedSets = 0
    var isPaused = false
    var target: String?

    var setCount: Int { exercises.reduce(0) { $0 + $1.sets.count } }
    var volumeKg: Double {
        exercises.filter { $0.weightType != .bodyweight }.flatMap(\.sets)
            .reduce(0) { $0 + (($1.values.weightKg ?? 0) + $1.baseKg) * Double($1.values.reps ?? 0) }
    }
}

struct WatchPlannedSession: Codable, Equatable, Identifiable {
    let id: String
    var date: Date
    var title: String
    var subtitle: String
    var activity: WatchActivity
    var isIndoor = false
    var target: String?
    var exercises: [WatchExercise] = []
    /// An exercise in the plan is not in the library: it has to be chosen on the phone first.
    var needsPhone = false
}

struct RestState: Codable, Equatable {
    var countdown: RestCountdown?
    var changedAt = Date.distantPast
}

/// A workout that is over for the watch as well.
struct EndedWorkout: Codable, Equatable {
    let id: String
    /// nil: thrown away, or saved without the watch.
    var end: Date?
}

struct PhoneState: Codable, Equatable {
    var sentAt = Date.distantPast
    var userId: String?
    var usesPounds = false
    var savesStrengthToHealth = true
    var settings = WatchSettings()
    var workout: WatchActiveWorkout?
    var rest = RestState()
    var planned: [WatchPlannedSession] = []
    var recentExercises: [WatchExercise] = []
    var ended: [EndedWorkout] = []
    /// Recordings the watch saved for a workout the phone had already saved itself.
    var recordingsToDelete: [UUID] = []
    var handled: [UUID] = []

    func isSame(as other: PhoneState) -> Bool {
        var copy = other
        copy.sentAt = sentAt
        return copy == self
    }
}

/// What the watch measured and saved in Apple Health.
struct WatchRecordingResult: Codable, Equatable {
    let workoutId: String
    /// nil when nothing was saved: refused, thrown away or taken over by another app.
    var healthUUID: UUID?
    var activity: WatchActivity
    var start: Date
    var end: Date
    /// Without pauses.
    var activeSeconds: TimeInterval
    var energyKcal: Double?
    var distanceMeters: Double?
    var averageHeartRate: Double?
    var maxHeartRate: Double?
}

struct WatchEvent: Codable, Equatable, Identifiable {
    enum Action: Codable, Equatable {
        case start(title: String, startedAt: Date, exercises: [WatchExercise])
        case addExercise(WatchExercise)
        case logSet(blockId: String, setId: String, values: SetValues)
        case editSet(blockId: String, setId: String, values: SetValues)
        case deleteSet(blockId: String, setId: String)
        case pause(Bool)
        /// `isRecorded`: the watch recorded it, and its result follows.
        case finish(end: Date, isRecorded: Bool)
        case recorded(WatchRecordingResult)
        case settings(WatchSettings)
    }

    let id: UUID
    let userId: String
    /// Empty for settings.
    let workoutId: String
    let date: Date
    let action: Action
}

/// Measurements during a workout. A lost one does not matter.
struct WatchLive: Codable, Equatable {
    static let lifetime: TimeInterval = 60

    let workoutId: String
    var activity: WatchActivity
    var date: Date
    var activeSeconds: TimeInterval
    var isPaused: Bool
    var heartRate: Double?
    var heartRateDate: Date?
    var distanceMeters: Double?
    var energyKcal: Double?

    func isCurrent(at now: Date) -> Bool { now.timeIntervalSince(date) < Self.lifetime }
}

enum WatchPacket: Codable {
    case hello
    case state(PhoneState)
    case events([WatchEvent])
    case rest(RestState)
    case live(WatchLive)

    /// Compressed: a message between the devices may be at most 65 kB.
    var data: Data? {
        guard let json = try? JSONEncoder().encode(self) else { return nil }
        return try? (json as NSData).compressed(using: .zlib) as Data
    }

    init?(_ data: Data) {
        guard let json = try? (data as NSData).decompressed(using: .zlib) as Data,
              let packet = try? JSONDecoder().decode(WatchPacket.self, from: json) else { return nil }
        self = packet
    }
}

/// Small Codable values in UserDefaults, readable while the phone is locked.
struct WatchLinkStorage {
    let defaults: UserDefaults

    func read<Value: Decodable>(_ key: String) -> Value? {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(Value.self, from: $0) }
    }

    func write(_ value: some Encodable, _ key: String) {
        if let data = try? JSONEncoder().encode(value) { defaults.set(data, forKey: key) }
    }
}

/// Written with the watch's workout in Apple Health, next to the Progressa workout id.
enum WatchHealthKeys {
    static let recordedBy = "com.progressa.recordedBy"
    static let watch = "watch"

    static func isWatchRecording(_ metadata: [String: Any]?) -> Bool { metadata?[recordedBy] as? String == watch }
}

/// Lets the phone open the workout that is on the watch.
enum WatchHandoff { static let activity = "com.progressa.activeWorkout" }
