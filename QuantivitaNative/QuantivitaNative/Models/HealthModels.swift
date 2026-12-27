import CoreLocation
import Foundation

struct HealthSummary: Codable, Equatable {
    var sleepMinutes = 0.0
    var sleepREMMinutes = 0.0
    var sleepCoreMinutes = 0.0
    var sleepDeepMinutes = 0.0
    var sleepAwakeMinutes = 0.0
    var sleepInBedMinutes = 0.0
    var hrvMs = 0.0
    var restingHeartBpm = 0.0
    var respiratoryRate = 0.0
    var oxygenSaturation = 0.0
    var activeEnergyKcal = 0.0
    var basalEnergyKcal = 0.0
    var dietaryEnergyKcal = 0.0
    var dietaryWaterMl = 0.0
    var dietaryCarbohydratesG = 0.0
    var dietaryProteinG = 0.0
    var dietaryFatG = 0.0
    var steps = 0.0
    var bodyTemperatureC = 0.0
    var wristTemperatureC = 0.0
    var bodyMassKg = 0.0
    var heightCm = 0.0
    var bodyFatPercent = 0.0
    var birthYear = 0
    var birthMonth = 0
    var birthDay = 0
    var biologicalSex = 0
    var vo2MaxSamples: [VO2MaxSample]?
    /// Local calendar day (yyyy-MM-dd) the day totals were read for. Nil in summaries cached
    /// by older versions. A summary of another day must be reloaded before it is shown as today.
    var day: String?

    var hasSleepData: Bool { sleepMinutes > 0 }
    var hasAnyHealthData: Bool {
        steps > 0 || activeEnergyKcal > 0 || hrvMs > 0 || restingHeartBpm > 0 ||
        sleepMinutes > 0 || bodyMassKg > 0 || dietaryEnergyKcal > 0
    }
}

struct VO2MaxSample: Codable, Equatable {
    let time: Date
    let millilitersPerKilogramPerMinute: Double
}

struct WeightSample: Codable, Identifiable, Equatable {
    let date: Date
    let kg: Double
    var id: Date { date }
}

/// A single-value-over-time sample, for metrics that (unlike WeightSample) have no
/// dedicated model yet: HRV and resting heart rate history (Trends screen sparklines).
struct BiomarkerSample: Codable, Identifiable, Equatable {
    let date: Date
    let value: Double
    var id: Date { date }
}

/// Whether a rising value is good news for this metric — HRV rising is recovery improving,
/// resting heart rate rising is the opposite. Trends' delta color follows this, not the
/// direction of the arrow.
enum BiomarkerGoodDirection {
    case higherIsBetter
    case lowerIsBetter

    func isImprovement(change: Double) -> Bool {
        switch self {
        case .higherIsBetter: return change > 0
        case .lowerIsBetter: return change < 0
        }
    }
}

extension Array where Element == BiomarkerSample {
    /// Collapses same-day samples into one average per day, in chronological order — a Trends
    /// sparkline plots this instead of every individual HealthKit measurement, which is too
    /// noisy to read as a trend.
    func dailyAveraged(calendar: Calendar = .current) -> [BiomarkerSample] {
        let grouped = Dictionary(grouping: self) { calendar.startOfDay(for: $0.date) }
        return grouped.map { day, samples in
            BiomarkerSample(date: day, value: samples.map(\.value).reduce(0, +) / Double(samples.count))
        }.sorted { $0.date < $1.date }
    }
}

struct Workout: Codable, Identifiable, Hashable {
    let id: String
    var source = "healthkit"
    var externalWorkoutId: String?
    var title: String
    var startTime: Date
    var durationMinutes: Double
    var energyKcal: Double
    var totalEnergyKcal: Double
    var distanceMeters: Double
    var elevationGainMeters: Double
    var averageHeartRate: Double
    var maxHeartRate: Double
    var typeCode: Int
    var hasRoute: Bool
    var sourceName: String?
    var sourceBundleIdentifier: String?
    var progressaWorkoutTitle: String?
    var healthActivityLink: HealthActivityLink?
    var progressaDetails: ProgressaDetails?
    var telemetry: WorkoutTelemetry?
    var avgPowerWatts: Double?
    var maxPowerWatts: Double?
    var normalizedPowerWatts: Double?
    var avgCadenceRpm: Double?
    var maxCadenceRpm: Double?
    var elapsedDurationMinutes: Double?
    var provider: String?
    var importedVia: String?
    var metricsNote: String?
    var merge: WorkoutMerge?
    var duplicateSources: [WorkoutSource]?
    var distanceAvailable: Bool?
    var energyAvailable: Bool?
    var stravaEnrichment: StravaEnrichment?

    var isProgressa: Bool { source == "progressa" }
    /// Running (1), walking (2), cycling (3) or hiking (8) — the types the dec11 handoff's
    /// outdoor-activity detail/map screen covers (RDOutdoorActivityDetailScreen), as opposed
    /// to the strength-training detail screen every other type still uses.
    var isOutdoorActivityType: Bool { !isProgressa && [1, 2, 3, 8].contains(typeCode) }
    /// Yoga and Pilates: movement for range of motion and control, tagged "Mobility" in the
    /// log. Not mindfulness — that stays Mind's own sessions.
    var isMobilitySession: Bool { !isProgressa && [7, 12].contains(typeCode) }
    var effectiveDurationMinutes: Double {
        guard durationMinutes <= 0, let details = progressaDetails else { return durationMinutes }
        return min(180, Double(details.totalSets) * 2.5 + Double(details.exerciseCount) * 4)
    }
    /// A log with sets but no duration that started in the last six hours is still being
    /// logged: the server only knows its duration once it's finished. The sets-based estimate
    /// above is meant for old logs that were never given an end time, not for this one.
    func isStillBeingLogged(now: Date = .now) -> Bool {
        guard durationMinutes <= 0, progressaDetails != nil else { return false }
        let age = now.timeIntervalSince(startTime)
        return age >= 0 && age < 6 * 3600
    }
    /// Whole minutes for display, or a dash while the log is still open.
    func shownDurationMinutes(now: Date = .now) -> String {
        isStillBeingLogged(now: now) ? "–" : "\(Int(effectiveDurationMinutes))"
    }
    var effectiveEnergyKcal: Double {
        guard energyKcal <= 0, let details = progressaDetails else { return energyKcal }
        return min(900, effectiveDurationMinutes * 4.5 + details.totalVolumeKg / 120)
    }
    /// Health's own climb, or Strava's when Health has none (a Strava-written ride has no
    /// route, so its HealthKit copy always says 0 m).
    var effectiveElevationGainMeters: Double {
        guard elevationGainMeters <= 0, let strava = stravaEnrichment?.detail?.totalElevationGainMeters else {
            return elevationGainMeters
        }
        return max(0, strava)
    }

    enum CodingKeys: String, CodingKey {
        case id, source, externalWorkoutId, title, startTime, durationMinutes, energyKcal
        case totalEnergyKcal, distanceMeters, elevationGainMeters, averageHeartRate
        case maxHeartRate, typeCode, hasRoute, sourceName, sourceBundleIdentifier
        case progressaWorkoutTitle, healthActivityLink, progressaDetails, telemetry
        case avgPowerWatts, maxPowerWatts, normalizedPowerWatts, avgCadenceRpm, maxCadenceRpm, elapsedDurationMinutes, provider, importedVia, metricsNote, merge, duplicateSources, distanceAvailable, energyAvailable, stravaEnrichment
    }

    init(
        id: String, source: String = "healthkit", externalWorkoutId: String? = nil,
        title: String, startTime: Date, durationMinutes: Double, energyKcal: Double,
        totalEnergyKcal: Double = 0, distanceMeters: Double = 0,
        elevationGainMeters: Double = 0, averageHeartRate: Double = 0,
        maxHeartRate: Double = 0, typeCode: Int = 0, hasRoute: Bool = false,
        sourceName: String? = nil, sourceBundleIdentifier: String? = nil,
        progressaWorkoutTitle: String? = nil, healthActivityLink: HealthActivityLink? = nil,
        progressaDetails: ProgressaDetails? = nil
    ) {
        self.id = id
        self.source = source
        self.externalWorkoutId = externalWorkoutId
        self.title = title
        self.startTime = startTime
        self.durationMinutes = durationMinutes
        self.energyKcal = energyKcal
        self.totalEnergyKcal = totalEnergyKcal
        self.distanceMeters = distanceMeters
        self.elevationGainMeters = elevationGainMeters
        self.averageHeartRate = averageHeartRate
        self.maxHeartRate = maxHeartRate
        self.typeCode = typeCode
        self.hasRoute = hasRoute
        self.sourceName = sourceName
        self.sourceBundleIdentifier = sourceBundleIdentifier
        self.progressaWorkoutTitle = progressaWorkoutTitle
        self.healthActivityLink = healthActivityLink
        self.progressaDetails = progressaDetails
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(String.self, forKey: .id)
        source = try values.decodeIfPresent(String.self, forKey: .source) ?? "healthkit"
        externalWorkoutId = try values.decodeIfPresent(String.self, forKey: .externalWorkoutId)
        title = try values.decodeIfPresent(String.self, forKey: .title) ?? "Workout"
        startTime = try values.decodeFlexibleDate(forKey: .startTime)
        durationMinutes = values.decodeLossyDouble(forKey: .durationMinutes)
        energyKcal = values.decodeLossyDouble(forKey: .energyKcal)
        totalEnergyKcal = values.decodeLossyDouble(forKey: .totalEnergyKcal)
        distanceMeters = values.decodeLossyDouble(forKey: .distanceMeters)
        elevationGainMeters = values.decodeLossyDouble(forKey: .elevationGainMeters)
        averageHeartRate = values.decodeLossyDouble(forKey: .averageHeartRate)
        maxHeartRate = values.decodeLossyDouble(forKey: .maxHeartRate)
        typeCode = (try? values.decode(Int.self, forKey: .typeCode)) ?? 0
        hasRoute = (try? values.decode(Bool.self, forKey: .hasRoute)) ?? false
        sourceName = try values.decodeIfPresent(String.self, forKey: .sourceName)
        sourceBundleIdentifier = try values.decodeIfPresent(String.self, forKey: .sourceBundleIdentifier)
        progressaWorkoutTitle = try values.decodeIfPresent(String.self, forKey: .progressaWorkoutTitle)
        healthActivityLink = try values.decodeIfPresent(HealthActivityLink.self, forKey: .healthActivityLink)
        progressaDetails = try values.decodeIfPresent(ProgressaDetails.self, forKey: .progressaDetails)
        telemetry = try values.decodeIfPresent(WorkoutTelemetry.self, forKey: .telemetry)
        avgPowerWatts = try values.decodeIfPresent(Double.self, forKey: .avgPowerWatts)
        maxPowerWatts = try values.decodeIfPresent(Double.self, forKey: .maxPowerWatts)
        normalizedPowerWatts = try values.decodeIfPresent(Double.self, forKey: .normalizedPowerWatts)
        avgCadenceRpm = try values.decodeIfPresent(Double.self, forKey: .avgCadenceRpm)
        maxCadenceRpm = try values.decodeIfPresent(Double.self, forKey: .maxCadenceRpm)
        elapsedDurationMinutes = try values.decodeIfPresent(Double.self, forKey: .elapsedDurationMinutes)
        provider = try values.decodeIfPresent(String.self, forKey: .provider)
        importedVia = try values.decodeIfPresent(String.self, forKey: .importedVia)
        metricsNote = try values.decodeIfPresent(String.self, forKey: .metricsNote)
        merge = try values.decodeIfPresent(WorkoutMerge.self, forKey: .merge)
        duplicateSources = try values.decodeIfPresent([WorkoutSource].self, forKey: .duplicateSources)
        distanceAvailable = try values.decodeIfPresent(Bool.self, forKey: .distanceAvailable)
        energyAvailable = try values.decodeIfPresent(Bool.self, forKey: .energyAvailable)
        stravaEnrichment = try values.decodeIfPresent(StravaEnrichment.self, forKey: .stravaEnrichment)
    }
}

/// Optional measured data; absent permissions/data remain absent rather than zero.
struct WorkoutTelemetry: Codable, Hashable {
    struct HeartRate: Codable, Hashable { let time: String; let bpm: Double; var endTime: String? }
    struct Speed: Codable, Hashable { let time: String; let metersPerSecond: Double }
    struct Event: Codable, Hashable {
        let type: String
        let startTime: String
        let endTime: String
        var metadata: [String: String]?
    }
    struct Activity: Codable, Hashable {
        let id: String
        let startTime: String
        let endTime: String
        let durationSeconds: Double
        let activityTypeRaw: UInt
        let distanceMeters: Double?
        let metadata: [String: String]?
    }
    struct Split: Codable, Hashable { let distanceMeters: Double; let durationSeconds: Double }
    var heartRateSamples: [HeartRate] = []
    var speedSamples: [Speed] = []
    var workoutEvents: [Event] = []
    var kilometerSplits: [Split] = []
    var splitMethod: String?
    var cadenceStepsPerMinute: Double?
    var runningPowerWatts: Double?
    var runningStrideLengthMeters: Double?
    var runningGroundContactTimeMilliseconds: Double?
    var runningVerticalOscillationMeters: Double?
    var appleWorkoutPlan: AppleWorkoutPlan?
    var appleWorkoutPlanStatus: String?
    var appleWorkoutActivities: [Activity]?
    var workoutEndTime: String?
    /// The GPS route for Quantivita for Mac: [latitude, longitude, altitude in metres, seconds after the start].
    /// Thinned out by WorkoutFidelity.routePoints. nil when nothing was recorded.
    var routePoints: [[Double]]?
    /// HealthKit's own indoor flag (treadmill, trainer). nil when the recording app did not set it.
    var indoorWorkout: Bool?
    struct CyclingSample: Codable, Hashable { let time: String; let endTime: String; let value: Double }
    var normalizedPowerWatts: Double?
    var powerSamples: [CyclingSample]?
    var cadenceSamples: [CyclingSample]?
    // Running: averages and peaks from the workout's own HealthKit statistics, plus the
    // measured power series. All optional, so rows without them decode and upload as before.
    var runningSpeedMetersPerSecond: Double?
    var maxRunningSpeedMetersPerSecond: Double?
    var maxRunningPowerWatts: Double?
    var runningPowerSamples: [CyclingSample]?
    // Swimming: totals, pool/open water, pool length and one row per length (lap event).
    struct SwimLap: Codable, Hashable {
        let startTime: String
        let endTime: String
        let durationSeconds: Double
        var strokeStyle: String?
        var strokeCount: Double?
    }
    var swimmingDistanceMeters: Double?
    var swimmingStrokeCount: Double?
    var swimmingLocationType: String?
    var swimmingLapLengthMeters: Double?
    var swimLaps: [SwimLap]?
}

/// Read-only enrichment of a Strava-sourced HealthKit workout, fetched from the
/// quantivita-mcp server (StravaEnrichmentService) — never built or requested on-device,
/// since the Strava access token only ever lives server-side. Decodes the server's own
/// camelCase JSON one-to-one, same as TrainingWorkoutDetail elsewhere in this file.
struct StravaEnrichment: Codable, Hashable {
    struct Series: Codable, Hashable { var data: [Double] }
    struct Detail: Codable, Hashable {
        var sportType: String?
        var type: String?
        var trainer = false
        var deviceName: String?
        var deviceWatts = false
        var averageWatts: Double?
        var weightedAverageWatts: Double?
        var maxWatts: Double?
        var kilojoules: Double?
        var averageHeartrate: Double?
        var maxHeartrate: Double?
        var averageCadence: Double?
        var sufferScore: Double?
        var distanceMeters: Double?
        var movingTimeSeconds: Double?
        var elapsedTimeSeconds: Double?
        var totalElevationGainMeters: Double?
        /// [lat, lon] pairs decoded server-side from Strava's encoded polyline — the only
        /// route source for a virtual/trainer activity, which has no HealthKit GPS route.
        var mapPolyline: [[Double]]?

        /// `mapPolyline` as map-ready coordinates, or nil when there's nothing to draw a
        /// line with (missing, or too short to be a route).
        var routeCoordinates: [CLLocationCoordinate2D]? {
            guard let pairs = mapPolyline, pairs.count > 1 else { return nil }
            return pairs.map { CLLocationCoordinate2D(latitude: $0[0], longitude: $0[1]) }
        }
    }
    struct Streams: Codable, Hashable {
        var time: Series?
        var watts: Series?
        var heartrate: Series?
    }
    struct Computed: Codable, Hashable {
        var isVirtual = false
        var hasPowerMeter = false
        var deviceName: String?
        var normalizedPowerWatts: Double?
        // A window the activity's too short for comes back as null (e.g. no 60-minute
        // best power on a 45-minute ride) — [String: Double] would fail to decode the
        // whole dictionary on any null entry, so each value stays optional.
        var bestPowerWatts: [String: Double?]?
        var decouplingPercent: Double?
        var variabilityIndex: Double?
        var powerZoneMinutes: [String: Double]?
        var heartRateZoneMinutes: [String: Double]?
    }
    var status: String
    var stravaActivityId: String?
    var detail: Detail?
    var streams: Streams?
    var computed: Computed?
    var fetchedAt: String?
    /// Server-side version of the derived device name (e.g. "Vitaride"); missing on records
    /// cached before Vitaride rides were recognised.
    var deviceNameVersion: Int?

    /// A virtual ride cached without a device name before the server could derive one.
    var needsDeviceNameRefresh: Bool {
        computed?.isVirtual == true && detail?.deviceName == nil && (deviceNameVersion ?? 0) < 1
    }
}

struct AppleWorkoutPlan: Codable, Hashable {
    struct Step: Codable, Hashable {
        let purpose: String
        var targetSeconds: Double?
        var targetDistanceMeters: Double?
        var targetEnergyKcal: Double?
    }
    struct Block: Codable, Hashable {
        let iterations: Int
        let steps: [Step]
    }
    var source = "healthkit-workout-plan"
    let id: String
    let blocks: [Block]
    let warmup: Step?
    let cooldown: Step?
}

struct HealthActivityLink: Codable, Hashable {
    let healthStart: String
    let healthEnd: String
    let activityType: String
    let durationSeconds: Double?
}

struct ProgressaDetails: Codable, Hashable {
    var exerciseCount: Int
    var totalSets: Int
    var totalVolumeKg: Double
    var hasVolumeData: Bool
    var exercises: [ProgressaExercise]

    /// False for an empty or unfinished log (0 kg volume and no set with reps or weight),
    /// matching the server's `emptyLog` flag. Such a log is not a training session, so it
    /// must not label a Health activity (e.g. a Strava ride) as Progressa.
    var hasRealSets: Bool {
        totalVolumeKg > 0 || exercises.contains { exercise in
            exercise.sets.contains { set in
                (set.reps ?? 0) > 0 || (set.totalWeightKg ?? set.weightKg ?? 0) > 0
            }
        }
    }
}

struct ProgressaExercise: Codable, Hashable, Identifiable {
    var id: String
    var name: String
    var muscleGroup: String?
    var sets: [ProgressaSet]
}

struct ProgressaSet: Codable, Hashable, Identifiable {
    var id: String { "\(createdAt ?? "")-\(weightKg ?? 0)-\(reps ?? 0)-\(side ?? "")" }
    var baseWeightKg: Double? = nil
    var addedWeightKg: Double? = nil
    var totalWeightKg: Double? = nil
    var weightKg: Double?
    var reps: Int?
    var rir: Double?
    var side: String?
    var isWarmup: Bool?
    var createdAt: String?
}

// MARK: - Training tab write parity (§2.10)
// Distinct from ProgressaDetails/ProgressaExercise/ProgressaSet above (which decode the
// read-only workout-history shape from /integrations/progressa/workouts): these model the
// /training/* write endpoints' request/response shapes exactly, one-to-one with the Progressa
// Postgres rows they create (services/quantivita-mcp/server/src/shared-db.js's
// createProgressaWorkout/addProgressaExercise/addProgressaSet/updateProgressaSet).

struct TrainingWorkout: Codable, Identifiable, Hashable {
    var id: String
    var title: String
    var startTime: String
    // nil for a workout still in progress (or a server response that predates this field).
    // Added so finishTrainingWorkout can verify end_time was actually set by the Finish
    // call's read-back, instead of treating "the request didn't throw" as success on its
    // own — dec11 handoff problem 1.
    var endTime: String? = nil
    var createdAt: String

    enum CodingKeys: String, CodingKey {
        case id, title
        case startTime = "start_time"
        case endTime = "end_time"
        case createdAt = "created_at"
    }
}

struct TrainingExerciseOption: Codable, Identifiable, Hashable {
    var id: String
    var name: String
    var isBuiltin: Bool
    var primaryMuscleName: String?
    var weightType: String

    enum CodingKeys: String, CodingKey {
        case id, name
        case isBuiltin = "is_builtin"
        case primaryMuscleName = "primary_muscle_name"
        case weightType = "weight_type"
    }
}

struct TrainingExerciseBlock: Codable, Hashable {
    var id: String
    var workoutId: String
    var exerciseId: String
    var sortOrder: Int

    enum CodingKeys: String, CodingKey {
        case id
        case workoutId = "workout_id"
        case exerciseId = "exercise_id"
        case sortOrder = "sort_order"
    }
}

struct TrainingSetRecord: Codable, Identifiable, Hashable {
    var id: String
    var baseWeightKg: Double?
    var weightKg: Double?
    var reps: Int?
    var rir: Double?
    var side: String?
    var isWarmup: Bool
    var createdAt: String?

    enum CodingKeys: String, CodingKey {
        case id
        case baseWeightKg = "base_weight_kg"
        case weightKg = "weight_kg"
        case reps, rir, side
        case isWarmup = "is_warmup"
        case createdAt = "created_at"
    }
}

struct TrainingExerciseResult: Codable { var block: TrainingExerciseBlock; var sets: [TrainingSetRecord] }

/// The editable shape of one workout — real block/set ids, not the aggregated-by-exercise-name
/// shape `ProgressaDetails` uses for display. Comes from the server's own camelCase JSON
/// (GET .../training/workouts/:id/detail), not Supabase's snake_case, so no CodingKeys needed.
struct TrainingWorkoutDetail: Codable {
    var workout: TrainingWorkoutDetailWorkout
    var exercises: [TrainingWorkoutDetailExercise]
}
struct TrainingWorkoutDetailWorkout: Codable {
    var id: String
    var title: String
    var startTime: String
    var endTime: String?
}
struct TrainingWorkoutDetailExercise: Codable, Identifiable {
    var blockId: String
    var exerciseId: String
    var exerciseName: String
    var sortOrder: Int
    var sets: [TrainingWorkoutDetailSet]
    var id: String { blockId }
}
struct TrainingWorkoutDetailSet: Codable, Identifiable {
    var id: String
    var weightKg: Double?
    var baseWeightKg: Double?
    var reps: Int?
    var rir: Double?
    var side: String?
    var isWarmup: Bool
}

/// What the user types for one set in the new-workout editor, before it has a server id.
/// Mirrors ProgressaNative's ProgressaSetInput.isValidForEntry rule exactly, so Quantivita
/// rejects the same inputs Progressa would.
struct TrainingSetInput: Hashable {
    var weightKg: Double?
    var reps: Int?
    var rir: Double?
    var side: String?
    var isWarmup: Bool = false

    var isValidForEntry: Bool {
        guard let reps, reps > 0, let weightKg, weightKg >= 0 else { return false }
        if let rir, !(0...10).contains(rir) { return false }
        return true
    }
}

struct RecoveryResult: Equatable {
    let score: Int
    let confidence: Double
    let contributors: [String: Double?]
    let notes: [String]
    var label = ""
    var summary = ""
    var capsApplied: [String] = []
    var calibrationStatus: CalibrationStatus = .insufficientData
}

private extension KeyedDecodingContainer {
    func decodeLossyDouble(forKey key: Key) -> Double {
        if let value = try? decode(Double.self, forKey: key) { return value }
        if let value = try? decode(Int.self, forKey: key) { return Double(value) }
        if let value = try? decode(String.self, forKey: key) { return Double(value) ?? 0 }
        return 0
    }

    func decodeFlexibleDate(forKey key: Key) throws -> Date {
        if let seconds = try? decode(Double.self, forKey: key) {
            return Self.date(fromNumericSeconds: seconds)
        }
        let raw = try decode(String.self, forKey: key)
        if let seconds = Double(raw) {
            return Self.date(fromNumericSeconds: seconds)
        }
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = fractional.date(from: raw) ?? ISO8601DateFormatter().date(from: raw) { return date }
        throw DecodingError.dataCorruptedError(forKey: key, in: self, debugDescription: "Unsupported date: \(raw)")
    }

    private static func date(fromNumericSeconds seconds: Double) -> Date {
        let normalized = seconds > 10_000_000_000 ? seconds / 1000 : seconds
        if normalized < Date(timeIntervalSinceReferenceDate: 0).timeIntervalSince1970 {
            return Date(timeIntervalSinceReferenceDate: normalized)
        }
        return Date(timeIntervalSince1970: normalized)
    }
}

/// Every body measurement the server knows: weight from Apple Health, the rest from Progressa.
struct BodyMeasurements: Decodable, Equatable {
    struct Entry: Decodable, Equatable {
        let date: String
        let type: String
        let value: Double
        let unit: String
        let source: String
    }
    struct Row: Identifiable, Equatable {
        let type, title, unit, date: String
        let value: Double
        /// Latest minus the first measurement on or after `since`; nil with fewer than two.
        let change: Double?
        var id: String { type }
    }
    let entries: [Entry]

    static let titles: [(type: String, title: String)] = [
        ("body_fat", "Body fat"), ("waist", "Waist"), ("chest", "Chest"), ("hips", "Hips"), ("neck", "Neck"),
        ("left_arm", "Left arm"), ("right_arm", "Right arm"), ("left_thigh", "Left thigh"), ("right_thigh", "Right thigh"),
    ]

    /// One row per measured type other than weight, in a fixed order. `entries` is oldest first.
    func rows(since: String) -> [Row] {
        Self.titles.compactMap { item in
            let own = entries.filter { $0.type == item.type }
            guard let last = own.last else { return nil }
            let first = own.first { $0.date >= since }
            let change = first.flatMap { $0.date == last.date && $0.value == last.value ? nil : last.value - $0.value }
            return Row(type: item.type, title: item.title, unit: last.unit, date: last.date, value: last.value, change: change)
        }
    }
}

struct StrengthIndex: Decodable {
    struct Measurement: Decodable {
        let day: String
        let total, base, added, estimate: Double
        let reps: Int
    }
    struct Exercise: Decodable, Identifiable {
        let id, name: String
        let days: Int
        let baseline, current: Measurement
        let index: Double
    }
    let loggedDates: [String]
    let exercises: [Exercise]
}

struct WorkoutSource: Codable, Hashable, Identifiable {
    let id: String
    let title: String?
    let startTime: String?
    let endTime: String?
    let durationMinutes: Double?
    let sourceName: String?
    let provider: String?
    let importedVia: String?
    let externalWorkoutId: String?
}
struct WorkoutMerge: Codable, Hashable {
    let id: String
    let sourceWorkoutIds: [String]
    let strategy: String
    let createdAt: String
    let createdBy: String
    let sources: [WorkoutSource]
    let warnings: [String]
}
struct WorkoutMergeState: Codable {
    var workouts: [Workout] = []
    var hiddenWorkoutIds: [String] = []
    func applying(to originals: [Workout]) -> [Workout] {
        let hidden = Set(hiddenWorkoutIds + workouts.map(\.id))
        return (originals.filter { !hidden.contains($0.id) } + workouts).sorted { $0.startTime > $1.startTime }
    }
}
struct WorkoutMergePreview: Decodable {
    let workout: Workout
    let sources: [WorkoutSource]
    let overlapSeconds: Double
    let warnings: [String]
    let canMerge: Bool
    let strategy: String
}
