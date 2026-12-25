import XCTest
@testable import Quantivita

final class NutritionStatsTests: XCTestCase {
    private let plan = FoodPlan(restDayMaximum: 2000, trainingExtra: 400, trainingWeekdays: [1], proteinGrams: 150, fatGrams: 70)
    private let monday = DayMath.weekStart(DayMath.day(2026, 12, 16))

    func testMaximumIsHigherOnATrainingDay() {
        XCTAssertEqual(plan.maximum(on: monday), 2400)
        XCTAssertEqual(plan.maximum(on: monday + 1), 2000)
        // 2000 - 150 × 4 - 70 × 9 = 770 kcal, at 4 kcal a gram.
        XCTAssertEqual(plan.carbGrams(on: monday + 1), 193)
    }

    func testStatusAgainstTheMaximum() {
        XCTAssertEqual([1000, 1200, 2000, 2100, 2101].map { NutritionStats.Status.of(kcal: $0, maximum: 2000) }, [.low, .onTrack, .onTrack, .onTrack, .over])
    }

    func testAveragesCountOnlyLoggedDays() {
        let days = [FoodDay(day: monday, kcal: 2400, protein: 160), FoodDay(day: monday + 2, kcal: 2600, protein: nil), FoodDay(day: monday - 3, kcal: 1800)]
        let p = Period(key: .days30, start: monday, end: monday + 6, previousStart: monday - 7, previousEnd: monday - 1, previousLabel: "the previous week", unit: .week)
        let s = NutritionStats.summary(days, period: p, plan: plan)
        XCTAssertEqual(s.days.count, 2)
        XCTAssertEqual(s.kcal, 2500)
        XCTAssertEqual(s.protein, 160)
        XCTAssertNil(s.fat)
        XCTAssertEqual(s.onTrack, 1)
        XCTAssertEqual(NutritionStats.change(s, previousLabel: p.previousLabel), Delta(direction: .up, text: "700 kcal more"))
    }
}
