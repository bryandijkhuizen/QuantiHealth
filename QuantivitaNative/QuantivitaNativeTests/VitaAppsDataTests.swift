import XCTest
@testable import QuantivitaNative

final class VitaAppsDataTests: XCTestCase {
    /// The answer of `/mac/dashboard?only=vita`.
    private func decode(lapCounts: String = #""lapCounts":[true,false,false,true],"#) throws -> VitaAppsData {
        try JSONDecoder().decode(VitaAppsData.self, from: Data("""
        {"revision":"abc","serverTime":"2026-12-19T15:00:00.000Z","timeZone":"Europe/Amsterdam","workouts":[
          {"id":"vitaskate-1","sport":"skating","startTime":"2026-12-19T12:40:00.000Z","lapSeconds":[44.4,41.0,90.0,46.2],\(lapCounts)"bestLapSeconds":44.4},
          {"id":"vitaskate-2","sport":"skating","startTime":"2026-12-12T09:00:00.000Z","lapSeconds":null,"lapCounts":null,"bestLapSeconds":null}],
         "nutrition":{"plan":{"restDayMaximum":2200,"trainingExtra":300,"trainingWeekdays":[1,3],"proteinGrams":150,"fatGrams":70},
          "days":[{"date":"2026-12-18","kcal":2100,"protein":120,"carbs":null,"fat":null,"waterMl":null,"source":"health"},
                  {"date":"2026-12-19","kcal":1200,"protein":71,"carbs":130,"fat":55,"waterMl":1800,"source":"vitaplate"}]}}
        """.utf8))
    }

    private func workout(_ start: String, typeCode: Int = 0) throws -> Workout {
        Workout(id: "hk", title: "Skating", startTime: try Date(start, strategy: .iso8601), durationMinutes: 56, energyKcal: 0, typeCode: typeCode)
    }

    func testLapsBelongToTheWorkoutThatStartedAtTheSameTime() throws {
        let data = try decode()
        XCTAssertEqual(data.laps(for: try workout("2026-12-19T12:38:00Z"))?.laps.map(\.seconds), [44.4, 41.0, 90.0, 46.2])
        XCTAssertNil(data.laps(for: try workout("2026-12-19T12:34:00Z")))
        // A run at that moment is not the skating session.
        XCTAssertNil(data.laps(for: try workout("2026-12-19T12:40:00Z", typeCode: 1)))
        // A session on the road has no laps.
        XCTAssertNil(data.laps(for: try workout("2026-12-12T09:00:00Z")))
    }

    func testALapWithAPauseOrUnsureStartIsNeverTheBest() throws {
        let laps = try XCTUnwrap(try decode().laps(for: try workout("2026-12-19T12:40:00Z")))
        XCTAssertEqual(laps.bestSeconds, 44.4)
        XCTAssertEqual(laps.bestNumber, 1)
        XCTAssertEqual(laps.laps.map(\.counts), [true, false, false, true])
    }

    func testAnOlderServerWithoutLapCountsStillGivesTheBestLap() throws {
        let laps = try XCTUnwrap(try decode(lapCounts: "").laps(for: try workout("2026-12-19T12:40:00Z")))
        XCTAssertEqual(laps.bestNumber, 1)
        XCTAssertTrue(laps.laps.allSatisfy(\.counts))
    }

    func testTheMaximumIsHigherOnATrainingDay() throws {
        let plan = try XCTUnwrap(try decode().foodPlan)
        XCTAssertEqual(plan.maximum(weekday: 1), 2500)
        XCTAssertEqual(plan.maximum(weekday: 2), 2200)
        XCTAssertTrue(plan.isTrainingDay(weekday: 3))
        XCTAssertFalse(plan.isTrainingDay(weekday: 7))
        XCTAssertEqual(plan.carbGrams(weekday: 2), 243)
    }

    func testWeekdaysCountFromMonday() throws {
        // 14 December 2026 is a Monday.
        XCTAssertEqual(try ["2026-12-14", "2026-12-19", "2026-12-20"].map { RDNutritionScreen.weekday(try XCTUnwrap(RDNutritionScreen.date($0))) }, [1, 6, 7])
    }

    func testVitaplateWinsTodayAndAppleHealthFillsADayItDoesNotHave() throws {
        let data = try decode()
        var summary = HealthSummary()
        summary.dietaryEnergyKcal = 1500
        summary.day = "2026-12-19"
        XCTAssertEqual(data.foodDays(today: "2026-12-19", summary: summary).last?.kcal, 1200)
        summary.day = "2026-12-20"
        let days = data.foodDays(today: "2026-12-20", summary: summary)
        XCTAssertEqual(days.map(\.date), ["2026-12-18", "2026-12-19", "2026-12-20"])
        XCTAssertEqual(days.last?.kcal, 1500)
        XCTAssertNil(days.last?.protein)
        // Yesterday's summary is not today's food.
        XCTAssertEqual(data.foodDays(today: "2026-12-21", summary: summary).last?.date, "2026-12-19")
    }

    func testWithoutAPlanThereIsNone() throws {
        let data = try JSONDecoder().decode(VitaAppsData.self, from: Data(#"{"workouts":[],"nutrition":{"plan":null,"days":[]}}"#.utf8))
        XCTAssertNil(data.foodPlan)
    }
}
