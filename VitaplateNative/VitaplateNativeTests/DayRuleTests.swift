import XCTest
@testable import VitaplateNative

final class DayRuleTests: XCTestCase {
    private let plan = PlanSettings(
        restDayMaximum: 2600, trainingExtra: 200, trainingDays: [.monday, .tuesday, .wednesday, .friday],
        proteinGrams: 140, fatGrams: 80
    )
    private let eaten = [
        Nutrients(kcal: 430, protein: 40, carbs: 50, fat: 8),
        Nutrients(kcal: 795, protein: 46, carbs: 93, fat: 24),
    ]

    /// Today in the design: 1,575 left of 2,800 on a training day, 44%.
    func testTrainingDay() {
        let summary = DayRule.summary(eaten: eaten, plan: plan, weekday: .tuesday)
        XCTAssertEqual(summary.maximum, 2800)
        XCTAssertEqual(summary.left, 1575)
        XCTAssertTrue(summary.isTrainingDay)
        XCTAssertEqual(summary.targets?.carbs, 380)
        XCTAssertEqual(Int(((summary.progress ?? 0) * 100).rounded()), 44)
    }

    func testRestDayAndAfterAPortion() {
        let summary = DayRule.summary(eaten: eaten, plan: plan, weekday: .sunday)
        XCTAssertEqual(summary.maximum, 2600)
        XCTAssertEqual(summary.targets?.carbs, 330)
        XCTAssertEqual(summary.adding(Nutrients(kcal: 312, protein: 30, carbs: 0, fat: 20)).left, 1063)
    }

    func testAboveMaximumIsJustANumber() {
        let summary = DayRule.summary(eaten: [Nutrients(kcal: 2890, protein: 0, carbs: 0, fat: 0)], plan: plan, weekday: .friday)
        XCTAssertEqual(summary.left, -90)
    }

    func testWithoutPlan() {
        let summary = DayRule.summary(eaten: eaten, plan: nil, weekday: .tuesday)
        XCTAssertEqual(summary.eaten.kcal, 1225)
        XCTAssertNil(summary.maximum)
        XCTAssertNil(summary.left)
        XCTAssertNil(summary.progress)
    }
}

final class MealRuleTests: XCTestCase {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }

    private func time(_ hour: Int, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: 22, hour: hour, minute: minute))!
    }

    func testSwitchedOffMealWithFoodStaysVisible() {
        XCTAssertEqual(
            MealRule.visible(enabled: [.dinner, .breakfast, .lunch], withFood: [.afterLunch]),
            [.breakfast, .lunch, .afterLunch, .dinner]
        )
    }

    func testSuggestedMealFollowsTheClock() {
        let main: [MealKind] = [.breakfast, .lunch, .dinner]
        XCTAssertEqual(MealRule.suggested(at: time(7), among: main, calendar: calendar), .breakfast)
        XCTAssertEqual(MealRule.suggested(at: time(12, 30), among: main, calendar: calendar), .lunch)
        XCTAssertEqual(MealRule.suggested(at: time(15), among: main, calendar: calendar), .lunch)
        XCTAssertEqual(MealRule.suggested(at: time(15), among: main + [.afterLunch], calendar: calendar), .afterLunch)
        XCTAssertEqual(MealRule.suggested(at: time(18), among: main, calendar: calendar), .dinner)
        XCTAssertEqual(MealRule.suggested(at: time(23), among: main, calendar: calendar), .dinner)
    }

    func testSuggestedMealWithFewMeals() {
        XCTAssertEqual(MealRule.suggested(at: time(7), among: [.dinner, .snacks], calendar: calendar), .dinner)
        XCTAssertEqual(MealRule.suggested(at: time(7), among: [.snacks], calendar: calendar), .snacks)
        XCTAssertEqual(MealRule.suggested(at: time(7), among: [], calendar: calendar), .snacks)
    }
}

final class FrequentFoodsTests: XCTestCase {
    private let salmon = UUID(), potatoes = UUID(), skyr = UUID()

    private func logged(_ food: UUID, _ meal: MealKind, _ amount: Double, day: Double) -> FrequentFoods.Logged {
        FrequentFoods.Logged(foodID: food, meal: meal, amount: amount, loggedAt: Date(timeIntervalSince1970: day * 86_400))
    }

    func testMostLoggedFirstWithLastPortion() {
        let history = [
            logged(salmon, .dinner, 125, day: 1), logged(salmon, .dinner, 150, day: 3), logged(salmon, .dinner, 140, day: 2),
            logged(potatoes, .dinner, 250, day: 4),
            logged(skyr, .breakfast, 250, day: 5),
        ]
        let result = FrequentFoods.suggestions(from: history, meal: .dinner)
        XCTAssertEqual(result.map(\.foodID), [salmon, potatoes])
        XCTAssertEqual(result.first?.amount, 150)
        XCTAssertEqual(result.first?.count, 3)
    }

    func testLimitAndEmpty() {
        let history = (0..<10).map { logged(UUID(), .lunch, 100, day: Double($0)) }
        XCTAssertEqual(FrequentFoods.suggestions(from: history, meal: .lunch, limit: 6).count, 6)
        XCTAssertTrue(FrequentFoods.suggestions(from: history, meal: .dinner).isEmpty)
    }
}

final class PortionPresetsTests: XCTestCase {
    func testDesignExample() {
        let presets = PortionPresets.presets(usualPortion: 125, usualPortionName: "1 fillet", lastAmount: 150)
        XCTAssertEqual(presets.map(\.amount), [100, 125, 150])
        XCTAssertEqual(presets.map(\.name), ["", "1 fillet", ""])
    }

    func testNoDoubles() {
        XCTAssertEqual(PortionPresets.presets(usualPortion: 100, usualPortionName: "", lastAmount: 100).map(\.amount), [100])
        XCTAssertEqual(PortionPresets.presets(usualPortion: 250, usualPortionName: "", lastAmount: nil).map(\.amount), [100, 250])
    }
}

final class FoodSearchTests: XCTestCase {
    func testSearch() {
        XCTAssertTrue(FoodSearch.matches(query: "", name: "Skyr", brand: ""))
        XCTAssertTrue(FoodSearch.matches(query: "sky", name: "Skyr, natural", brand: "Arla"))
        XCTAssertTrue(FoodSearch.matches(query: "arla skyr", name: "Skyr, natural", brand: "Arla"))
        XCTAssertTrue(FoodSearch.matches(query: "creme", name: "Crème fraîche", brand: ""))
        XCTAssertFalse(FoodSearch.matches(query: "oats", name: "Skyr", brand: "Arla"))
    }
}
