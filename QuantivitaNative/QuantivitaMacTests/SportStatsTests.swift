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

    func testShortPeriodsStartAtTodayAndMonday() {
        let thursday = DayMath.weekStart(DayMath.day(2026, 12, 24)) + 3
        let data = TrainingData(log: [], today: thursday, asOf: thursday, trackingStart: thursday - 400)
        let today = Period.make(.today, data: data), week = Period.make(.week, data: data)
        XCTAssertEqual([today.start, today.end, today.previousStart, today.previousEnd], [thursday, thursday, thursday - 1, thursday - 1])
        XCTAssertEqual([week.start, week.end, week.previousStart, week.previousEnd], [thursday - 3, thursday, thursday - 10, thursday - 7])
    }
}
