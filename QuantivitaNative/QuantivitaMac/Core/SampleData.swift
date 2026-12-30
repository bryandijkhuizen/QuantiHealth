import Foundation

/// Everything the screens show: the training log and what goes with it.
/// It comes from the server (ServerDashboard) or from the invented sample log.
struct Dashboard {
    var data: TrainingData
    var zones: [HeartZone]
    var plan: [PlanWeek]
    var today: TodayValues
    var health: [HealthReading]
    /// Resting heart rate and HRV per day, oldest first.
    var heartDays: [HeartDay] = []
    /// Steps and energy per day, oldest first.
    var activityDays: [ActivityDay] = []
    /// What was eaten per day, oldest first, and the plan from Vitaplate.
    var foodDays: [FoodDay] = []
    var foodPlan: FoodPlan?
    /// false when the server is too old to send food: the page then says so instead of "nothing logged".
    var foodAvailable = true
    var goal: PlanGoal?
    /// When each source last brought data in. Empty for sample data.
    var sources: [SourceStatus] = []
    var isSample = false
    /// Set when the iPhone has sent nothing for days: the moment it last did.
    var staleSince: Date?

    /// Values of today that keep changing during the day. nil when nothing was measured yet.
    struct TodayValues {
        var steps: Int?
        var energyKcal: Int?
        var heartRate: Int?
        /// Last night's resting heart rate. Shown when there is no current heart rate, which the iPhone does not send.
        var restingHeartRate: Int?
    }

    struct SourceStatus: Identifiable, Equatable {
        var name: String
        var connected: Bool
        var lastReceived: Date?
        /// What the time stands for, when it is not simply "data received".
        var note: String?

        var id: String { name }
    }

    /// The latest measurement against the normal range of the last 60 days.
    struct HealthReading: Identifiable {
        var label: String
        var value: String
        var unit: String
        var isHeartRate = false
        /// Position of the value and the normal range on the scale.
        var scale: ClosedRange<Double>
        /// nil until there are enough days to say what is normal.
        var normal: ClosedRange<Double>?
        var position: Double
        var normalText: String
        var estimate = false
        /// Set when the value falls outside the normal range.
        var outside: String?

        var id: String { label }
    }

    private struct File: Decodable {
        var today: Day
        var trackingStart: Day
        var zones: [[String]]
        var log: [Row]
        var plan: [Week]
        var goal: Goal?
        var phases: [[PhasePart]]?

        struct Goal: Decodable { var name: String, d: Day, t: Double?, start: Day }
        /// A phase is written as ["Base", 4].
        enum PhasePart: Decodable {
            case name(String), weeks(Int)
            init(from decoder: Decoder) throws {
                let c = try decoder.singleValueContainer()
                if let n = try? c.decode(Int.self) { self = .weeks(n) } else { self = .name(try c.decode(String.self)) }
            }
        }

        struct Row: Decodable {
            var id: Int, sport: String, d: Day, min: Int, title: String, sec: Double
            var kind: String?, dist: Double?, hr: Double?, zones: [Double]?, splits: [Double]?, elev: Double?
            var indoor: Bool?, power: Double?, np: Double?, cad: Double?
            var ice: Bool?, lap: Double?, laps: [Double]?
            var sets: Int?, vol: Double?, ex: [Lift]?
        }

        struct Lift: Decodable { var name: String, m: String, sets: Int, reps: Int, kg: Double, rm: Double }
        struct Week: Decodable { var m: Day, ph: String, days: [Session?] }
        struct Session: Decodable { var sp: String, t: String, s: Double, km: Double? }
    }

    /// The invented training log from the design prototype (docs/design/mac-dashboard/prototype/data.js),
    /// exported by Scripts/export_mac_sample.js. Shown to look around without signing in.
    static func loadSample(from url: URL) throws -> Dashboard {
        let file = try JSONDecoder().decode(File.self, from: Data(contentsOf: url))
        let log = file.log.compactMap { r -> DashWorkout? in
            guard let sport = Sport(rawValue: r.sport) else { return nil }
            return DashWorkout(
                id: String(r.id), sport: sport, day: r.d, startMinute: r.min, title: r.title, seconds: r.sec, heartRate: r.hr, energyKcal: (Double(r.sec) / 60 * (sport == .strength ? 6 : 10)).rounded(),
                distanceKm: r.dist, climbMeters: r.elev, zoneSeconds: r.zones,
                runKind: r.kind.flatMap(RunKind.init), kmSplits: r.splits,
                indoor: r.indoor, powerWatts: r.power, normalizedPowerWatts: r.np, cadence: r.cad,
                onIce: r.ice, bestLapSeconds: r.lap, lapSeconds: r.laps,
                sets: r.sets, volumeKg: r.vol,
                exercises: r.ex?.map { LiftEntry(name: $0.name, muscle: $0.m, secondary: StrengthStats.secondaryMuscles(name: $0.name, main: $0.m), sets: $0.sets, reps: $0.reps, kg: $0.kg, estimatedMax: $0.rm) })
        }.sorted(by: DashWorkout.newestFirst)
        let plan = file.plan.map { w in
            PlanWeek(monday: w.m, phase: w.ph, days: w.days.map { s in
                s.flatMap { s in Sport(rawValue: s.sp).map { PlanSession(sport: $0, title: s.t, seconds: s.s, km: s.km) } }
            })
        }
        return Dashboard(
            data: TrainingData(log: log, today: file.today, asOf: file.today, trackingStart: file.trackingStart),
            zones: file.zones.map { HeartZone(name: $0[0], range: $0[1]) },
            plan: plan,
            today: TodayValues(steps: 6412, energyKcal: 486, heartRate: 72),
            health: [
                HealthReading(label: "Recovery", value: "71", unit: "%", scale: 30...100, normal: 60...84, position: 71, normalText: "60–84%", estimate: true),
                HealthReading(label: "Sleep", value: "6 h 04", unit: "", scale: 320...520, normal: 395...465, position: 364, normalText: "6 h 35–7 h 45", outside: "Below normal"),
                HealthReading(label: "HRV", value: "58", unit: "ms", scale: 30...85, normal: 49...66, position: 58, normalText: "49–66 ms"),
                HealthReading(label: "Resting HR", value: "50", unit: "bpm", isHeartRate: true, scale: 42...60, normal: 48...53, position: 50, normalText: "48–53 bpm"),
            ],
            heartDays: HeartStats.sample(today: file.today),
            activityDays: ActivityStats.sample(today: file.today, log: log),
            foodDays: NutritionStats.sample(today: file.today).days, foodPlan: NutritionStats.sample(today: file.today).plan,
            goal: file.goal.map { g in
                PlanGoal(name: g.name, raceDay: g.d, targetSeconds: g.t, startDay: g.start, phases: (file.phases ?? []).compactMap { parts in
                    guard parts.count == 2, case .name(let name) = parts[0], case .weeks(let weeks) = parts[1] else { return nil }
                    return PlanGoal.Phase(name: name, weeks: weeks)
                })
            },
            isSample: true)
    }
}
