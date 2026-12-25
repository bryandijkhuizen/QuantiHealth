import XCTest

final class SportStatsTests: XCTestCase {
    private func workout(_ id: String, _ sport: Sport, day: Day, km: Double? = nil, seconds: Double = 3600) -> DashWorkout {
        DashWorkout(id: id, sport: sport, day: day, startMinute: 600, title: id, seconds: seconds, distanceKm: km)
    }

    func testRecordAtTheTime() {
        var a = workout("a", .skating, day: 10), b = workout("b", .skating, day: 12), c = workout("c", .skating, day: 14), d = workout("d", .skating, day: 16)
        a.bestLapSeconds = 46; b.bestLapSeconds = 45; c.bestLapSeconds = 45.5; d.bestLapSeconds = 44
        let road = workout("road", .skating, day: 11)
        // Lower is better for a lap. The first session only sets the starting point; one without laps is skipped.
        XCTAssertEqual(Records.atTheTime([d, c, road, b, a], higherIsBetter: false) { $0.bestLapSeconds }, ["b", "d"])
        // Higher is better for an estimated maximum: only a value above everything before it counts.
        XCTAssertEqual(Records.atTheTime([d, c, b, a], higherIsBetter: true) { $0.bestLapSeconds }, [])
        XCTAssertEqual(Records.atTheTime([c, b], higherIsBetter: true) { $0.bestLapSeconds }, ["c"])
    }

    func testFiltersTreatUnknownAsOutdoorAndRoad() {
        var indoor = workout("i", .cycling, day: 1, km: 30); indoor.indoor = true
        let unknown = workout("u", .cycling, day: 2, km: 40)
        XCTAssertEqual([indoor, unknown].filter(SportFilter.keep(.cycling, "in")!).map(\.id), ["i"])
        XCTAssertEqual([indoor, unknown].filter(SportFilter.keep(.cycling, "out")!).map(\.id), ["u"])
        XCTAssertNil(SportFilter.keep(.cycling, nil))
        XCTAssertNil(SportFilter.keep(.running, "in"))
    }

    func testLiftsTakeFirstAndLastOfThePeriod() {
        func session(_ id: String, _ day: Day, _ entries: [LiftEntry]) -> DashWorkout {
            var w = workout(id, .strength, day: day); w.exercises = entries; return w
        }
        func bench(_ rm: Double) -> LiftEntry { LiftEntry(name: "Bench press", muscle: "Chest", sets: 4, reps: 6, kg: 70, estimatedMax: rm) }
        let row = LiftEntry(name: "Seated row", muscle: "Back", sets: 3, reps: 10, kg: 60, estimatedMax: 80)
        let lifts = StrengthStats.lifts([session("new", 20, [bench(86)]), session("mid", 15, [bench(85), row]), session("old", 10, [bench(82)])])
        XCTAssertEqual(lifts.map(\.name), ["Bench press", "Seated row"])
        XCTAssertEqual(lifts[0].count, 3)
        XCTAssertEqual(lifts[0].lastDay, 20)
        XCTAssertEqual(lifts[0].change, 4)
        // Done once: there is nothing to compare.
        XCTAssertNil(lifts[1].change)
    }

    func testSetsPerMuscleAreAWeeklyAverageInMonths() {
        var w = workout("s", .strength, day: 5)
        w.exercises = [LiftEntry(name: "Squat", muscle: "Legs", sets: 4, reps: 5, kg: 100, estimatedMax: 116), LiftEntry(name: "Leg press", muscle: "Legs", sets: 3, reps: 10, kg: 160, estimatedMax: 213)]
        let bucket = Bucket(start: 0, end: 27, workouts: [w], partial: false, label: "", longLabel: "")
        var period = Period(key: .year, start: 0, end: 27, unit: .week)
        XCTAssertEqual(StrengthStats.sets(bucket, muscle: "Legs", period: period, asOf: 27), 7)
        XCTAssertEqual(StrengthStats.sets(bucket, muscle: "Chest", period: period, asOf: 27), 0)
        period.unit = .month
        XCTAssertEqual(StrengthStats.sets(bucket, muscle: "Legs", period: period, asOf: 27), 1.75)
        // Only two weeks of the month were tracked so far.
        XCTAssertEqual(StrengthStats.sets(bucket, muscle: "Legs", period: period, asOf: 13), 3.5)
    }

    func testCyclingBestKnowsWhetherItIsARecord() {
        let long = workout("long", .cycling, day: 30, km: 80), short = workout("short", .cycling, day: 60, km: 40), other = workout("other", .cycling, day: 61, km: 55)
        let best = CyclingStats.best("Longest ride", in: [other, short], all: [other, short, long]) { $0.distanceKm }
        XCTAssertEqual(best?.workout.id, "other")
        XCTAssertEqual(best?.isRecord, false)
        XCTAssertEqual(CyclingStats.best("Longest ride", in: [long], all: [other, short, long]) { $0.distanceKm }?.isRecord, true)
        // Nothing measured: no row, not a zero.
        XCTAssertNil(CyclingStats.best("Most climb", in: [other, short], all: [long]) { $0.climbMeters })
    }

    func testMiddleLap() {
        XCTAssertEqual(SkatingStats.middleLap([50, 44, 47, 46, 45]), 46)
        XCTAssertNil(SkatingStats.middleLap([]))
    }

    func testSecondaryMuscleGroupsCountForHalf() {
        XCTAssertEqual(StrengthStats.secondaryMuscles(name: "Chest Press", main: "Chest"), ["Arms", "Shoulders"])
        XCTAssertEqual(StrengthStats.secondaryMuscles(name: "Romanian Deadlift", main: "Legs"), ["Glutes", "Back"])
        XCTAssertEqual(StrengthStats.secondaryMuscles(name: "Biceps Pull", main: "Arms"), [])
        XCTAssertEqual(StrengthStats.secondaryMuscles(name: "Fly", main: "Chest"), [])
        XCTAssertEqual(StrengthStats.secondaryMuscles(name: "CINDY", main: ""), [])
        var w = DashWorkout(id: "s", sport: .strength, day: 10, startMinute: 600, title: "Push", seconds: 3600, heartRate: nil)
        w.exercises = [LiftEntry(name: "Chest Press", muscle: "Chest", secondary: ["Arms", "Shoulders"], sets: 4, reps: 8, kg: 60, estimatedMax: 76),
                       LiftEntry(name: "Bicep Curl", muscle: "Arms", sets: 3, reps: 10, kg: 12, estimatedMax: 16)]
        let period = Period(key: .week, start: 8, end: 14, previousStart: 1, previousEnd: 7, previousLabel: "last week", unit: .week)
        XCTAssertEqual(StrengthStats.setsPerWeek([w], muscle: "Arms", period: period), 5)
        XCTAssertEqual(StrengthStats.setsPerWeek([w], muscle: "Shoulders", period: period), 2)
        XCTAssertEqual(StrengthStats.setsPerWeek([w], muscle: "Chest", period: period), 4)
        let parts = StrengthStats.setParts([w], muscle: "Arms", period: period)
        XCTAssertEqual(parts.direct, 3); XCTAssertEqual(parts.secondary, 4)
    }

    func testMuscleGroupComesFromTheNameWhenNoneIsStored() {
        let groups = ["Lat Pull": "Back", "Cable Lateral Raise": "Shoulders", "Hanging Leg Raise": "Core", "Seated Leg Curl": "Legs",
                      "iso Lateral Low Row": "Back", "Pushups": "Chest", "Kettlebell Overhead Press": "Shoulders", "Hip Thrust": "Glutes",
                      "Overhead Tricep": "Arms", "Farmer walk": "",
                      "One Arm Dumbell Row": "Back", "Single Arm Lat Pulldown": "Back", "Straight Arm Pulldown": "Back",
                      "Kettlebell Floor Press (één arm)": "Chest", "Dumbell Lat Raise": "Shoulders", "Kettlebell Skull Crusher": "Arms",
                      "Overhead Extensions": "Arms", "Leg Extensions": "Legs", "Rotary Torso": "Core"]
        for (name, group) in groups { XCTAssertEqual(StrengthStats.muscleGroup(stored: "", name: name), group, name) }
        XCTAssertEqual(StrengthStats.muscleGroup(stored: "Quadriceps", name: "Machine 4"), "Legs")
        XCTAssertEqual(StrengthStats.muscleGroup(stored: nil, name: "Bench press"), "Chest")
    }

    func testVolumeStatusFollowsTheRuleOfThumb() {
        XCTAssertEqual([0, 3, 7, 10, 20, 21].map { StrengthStats.Volume.of($0) }, [.none, .low, .below, .onTrack, .onTrack, .high])
    }

    func testShortPeriodsStartAtTodayAndMonday() {
        let thursday = DayMath.weekStart(DayMath.day(2026, 12, 24)) + 3
        let data = TrainingData(log: [], today: thursday, asOf: thursday, trackingStart: thursday - 400)
        let today = Period.make(.today, data: data), week = Period.make(.week, data: data)
        XCTAssertEqual([today.start, today.end, today.previousStart, today.previousEnd], [thursday, thursday, thursday - 1, thursday - 1])
        XCTAssertEqual([week.start, week.end, week.previousStart, week.previousEnd], [thursday - 3, thursday, thursday - 10, thursday - 7])
    }
}
