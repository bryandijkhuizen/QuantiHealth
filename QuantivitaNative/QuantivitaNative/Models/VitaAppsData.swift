import Foundation

/// What Vitaskate and Vitaplate know and Apple Health does not: lap times, and the food plan.
/// Computed by the server, with the same numbers as Quantivita for Mac. Read only.
struct VitaAppsData: Decodable, Equatable {
    var revision: String?
    var workouts: [Session]
    var nutrition: Nutrition?

    struct Session: Decodable, Equatable {
        var startTime: String
        /// Every lap in seconds; only for a track of about 400 m.
        var lapSeconds: [Double]?
        /// Per lap, whether it can be the best one: no pause, and a sure start. An older server leaves it out.
        var lapCounts: [Bool]?
        var bestLapSeconds: Double?
    }

    struct Nutrition: Decodable, Equatable {
        var plan: Plan?
        var days: [FoodRow]

        struct Plan: Decodable, Equatable {
            var restDayMaximum: Double
            var trainingExtra: Double?
            var trainingWeekdays: [Int]?
            var proteinGrams: Double?
            var fatGrams: Double?
        }
    }

    struct FoodRow: Decodable, Equatable, Identifiable {
        /// yyyy-MM-dd.
        var date: String
        var kcal: Double
        var protein: Double?
        var carbs: Double?
        var fat: Double?
        /// "vitaplate", or "health" for a day that only Apple Health has.
        var source: String?

        var id: String { date }
    }

    // MARK: Nutrition

    var foodPlan: FoodPlan? {
        nutrition?.plan.map {
            FoodPlan(restDayMaximum: $0.restDayMaximum, trainingExtra: $0.trainingExtra ?? 0, trainingWeekdays: $0.trainingWeekdays ?? [],
                     proteinGrams: $0.proteinGrams, fatGrams: $0.fatGrams)
        }
    }

    /// The logged days, oldest first. What Vitaplate logged today wins; otherwise today comes
    /// straight from Apple Health on this iPhone, which is ahead of the server's copy.
    func foodDays(today: String, summary: HealthSummary) -> [FoodRow] {
        var days = (nutrition?.days ?? []).sorted { $0.date < $1.date }
        let logged = days.last { $0.date == today }
        if logged?.source != "vitaplate", summary.dietaryEnergyKcal > 0, summary.day == today {
            let grams = { (value: Double) in value > 0 ? value : nil }
            days.removeAll { $0.date == today }
            days.append(FoodRow(date: today, kcal: summary.dietaryEnergyKcal, protein: grams(summary.dietaryProteinG),
                                carbs: grams(summary.dietaryCarbohydratesG), fat: grams(summary.dietaryFatG), source: "health"))
        }
        return days
    }

    // MARK: Skating

    /// An Apple Health workout and its Vitaskate session start this close together (the server's rule too).
    static let sameSessionSeconds: TimeInterval = 5 * 60
    /// Skating, and "other": Apple Health's skating has no type code of its own here.
    private static let skatingTypeCodes = [0, 39]

    /// The laps Vitaskate recorded for this workout from Apple Health, nil when it has none.
    func laps(for workout: Workout) -> SkatingLaps? {
        guard !workout.isProgressa, Self.skatingTypeCodes.contains(workout.typeCode) else { return nil }
        let near = workouts.compactMap { session -> (session: Session, gap: TimeInterval)? in
            guard let start = Self.date(session.startTime) else { return nil }
            let gap = abs(start.timeIntervalSince(workout.startTime))
            return gap <= Self.sameSessionSeconds ? (session, gap) : nil
        }
        return near.min { $0.gap < $1.gap }.flatMap { SkatingLaps($0.session) }
    }

    private static func date(_ text: String) -> Date? {
        (try? Date(text, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true))) ?? (try? Date(text, strategy: .iso8601))
    }
}

/// The laps of one session on a 400 m track, with the best one the server picked.
struct SkatingLaps: Equatable {
    struct Lap: Equatable, Identifiable {
        var number: Int
        var seconds: Double
        /// False for a lap with a pause or an unsure start: shown, but never the best.
        var counts: Bool
        var id: Int { number }
    }

    var laps: [Lap]
    var bestSeconds: Double?
    var bestNumber: Int?

    init?(_ session: VitaAppsData.Session) {
        guard let seconds = session.lapSeconds, !seconds.isEmpty else { return nil }
        let counts = session.lapCounts ?? []
        laps = seconds.enumerated().map { index, value in
            Lap(number: index + 1, seconds: value, counts: counts.indices.contains(index) ? counts[index] : true)
        }
        bestSeconds = session.bestLapSeconds
        bestNumber = laps.first { $0.counts && $0.seconds == session.bestLapSeconds }?.number
    }
}

#if DEBUG
extension VitaAppsData {
    /// Made-up data for the launch argument `-uiTestingVitaApps`.
    static func sample(now: Date = .now) -> (workouts: [Workout], summary: HealthSummary, vitaApps: VitaAppsData) {
        let start = now.addingTimeInterval(-7200)
        let skating = Workout(id: "skating-sample", title: "Skating", startTime: start, durationMinutes: 21, energyKcal: 260,
                              distanceMeters: 9600, averageHeartRate: 141, maxHeartRate: 168, sourceName: "Vitaskate")
        let run = Workout(id: "run-sample", title: "Running", startTime: start.addingTimeInterval(-86_400), durationMinutes: 40,
                          energyKcal: 410, distanceMeters: 7100, typeCode: 1, sourceName: "Apple Watch")
        var laps = (0..<24).map { 46 + (sin(Double($0) * 1.7) * 14).rounded() / 10 }
        laps[2] = 41.0; laps[5] = 44.2; laps[8] = 92.4
        let session = Session(startTime: start.addingTimeInterval(60).ISO8601Format(), lapSeconds: laps,
                              lapCounts: laps.indices.map { $0 != 2 && $0 != 8 }, bestLapSeconds: 44.2)
        let plan = Nutrition.Plan(restDayMaximum: 2300, trainingExtra: 350, trainingWeekdays: [1, 3, 5, 6], proteinGrams: 150, fatGrams: 75)
        let days = (0..<90).reversed().filter { $0 % 13 != 6 }.map { back -> FoodRow in
            let wave = sin(Double(back) * 1.3), share = back == 0 ? 0.55 : 1.0
            return FoodRow(date: DailyHealthRows.dayKey(now.addingTimeInterval(-86_400 * Double(back))), kcal: ((2400 + wave * 300) * share).rounded(),
                           protein: ((140 + wave * 18) * share).rounded(), carbs: ((250 + wave * 40) * share).rounded(), fat: ((72 + wave * 9) * share).rounded(), source: "vitaplate")
        }
        var summary = HealthSummary()
        summary.day = DailyHealthRows.dayKey(now)
        summary.dietaryWaterMl = 1200
        return ([skating, run], summary, VitaAppsData(workouts: [session], nutrition: Nutrition(plan: plan, days: days)))
    }
}
#endif
