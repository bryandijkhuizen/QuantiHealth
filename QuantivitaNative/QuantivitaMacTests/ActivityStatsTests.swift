import XCTest
@testable import Quantivita

final class ActivityStatsTests: XCTestCase {
    private let day = DayMath.day(2026, 12, 20)

    private func period() -> Period {
        Period(key: .days30, start: day, end: day + 2, previousStart: day - 3, previousEnd: day - 1, previousLabel: "the previous days", unit: .week)
    }

    func testTotalNeedsBothParts() {
        XCTAssertEqual(ActivityDay(day: day, activeKcal: 400, restingKcal: 1800).totalKcal, 2200)
        XCTAssertNil(ActivityDay(day: day, activeKcal: 400).totalKcal)
    }

    func testAveragesAndWorkoutShare() {
        let days = [ActivityDay(day: day, steps: 8000, activeKcal: 400, restingKcal: 1800), ActivityDay(day: day + 1, steps: nil, activeKcal: 600),
                    ActivityDay(day: day - 1, steps: 5000, activeKcal: 300)]
        let run = DashWorkout(id: "r", sport: .running, day: day + 1, startMinute: 420, title: "Run", seconds: 1800, heartRate: nil, energyKcal: 250)
        let old = DashWorkout(id: "o", sport: .running, day: day - 5, startMinute: 420, title: "Run", seconds: 1800, heartRate: nil, energyKcal: 900)
        let s = ActivityStats.summary(days, workouts: [run, old], period: period())
        XCTAssertEqual(s.active, 500)
        XCTAssertEqual(s.total, 2200)
        XCTAssertEqual(s.steps, 8000)
        XCTAssertEqual(s.workoutKcal, 250)
        XCTAssertEqual(s.workoutShare, 0.25)
        XCTAssertEqual(ActivityStats.change(s.active, s.previousActive, unit: "kcal", previousLabel: "x"), Delta(direction: .up, text: "200 kcal more"))
        let sports = ActivityStats.bySport([run, old], period: period())
        XCTAssertEqual(sports.map(\.sport), [.running])
        XCTAssertEqual(sports.first?.kcalPerHour, 500)
    }
}
