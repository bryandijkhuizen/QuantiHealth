import XCTest
@testable import VitaplateNative

final class PortionAndRecipeTests: XCTestCase {
    private let salmon = Nutrients(kcal: 208, protein: 20, carbs: 0, fat: 13.5, saturatedFat: 3, fibre: 0, salt: 0.12)

    func testPortion() {
        let portion = PortionRule.nutrients(per100: salmon, amount: 150)
        XCTAssertEqual(portion.kcal, 312, accuracy: 0.0001)
        XCTAssertEqual(portion.protein, 30, accuracy: 0.0001)
        XCTAssertEqual(portion.saturatedFat ?? -1, 4.5, accuracy: 0.0001)
    }

    func testPortionKeepsUnroundedValues() {
        let portion = PortionRule.nutrients(per100: salmon, amount: 87.5)
        XCTAssertEqual(portion.kcal, 182, accuracy: 0.0001)
        XCTAssertEqual(portion.fat, 11.8125, accuracy: 0.0001)
        XCTAssertEqual(DisplayFormat.whole(portion.fat), "12")
    }

    func testNegativeAmountCountsAsZero() {
        XCTAssertEqual(PortionRule.nutrients(per100: salmon, amount: -10).kcal, 0)
    }

    func testUnknownExtrasStayUnknown() {
        let a = Nutrients(kcal: 100, protein: 1, carbs: 1, fat: 1)
        let b = Nutrients(kcal: 100, protein: 1, carbs: 1, fat: 1, salt: 0.5)
        XCTAssertNil((a + a).salt)
        XCTAssertEqual((a + b).salt, 0.5)
        XCTAssertNil((a + b).fibre)
    }

    func testRecipePerServing() {
        let ingredients = [
            RecipeRule.Ingredient(per100: Nutrients(kcal: 348, protein: 13, carbs: 62, fat: 2.5), amount: 200),
            RecipeRule.Ingredient(per100: salmon, amount: 250),
            RecipeRule.Ingredient(per100: Nutrients(kcal: 33, protein: 2.8, carbs: 4, fat: 0.4), amount: 300),
            RecipeRule.Ingredient(per100: Nutrients(kcal: 169, protein: 2.5, carbs: 4, fat: 15), amount: 100),
        ]
        let serving = RecipeRule.perServing(ingredients, servings: 2)
        XCTAssertEqual(DisplayFormat.whole(serving.kcal), "742")
        XCTAssertEqual(RecipeRule.amountPerServing(ingredients, servings: 2), 425)
        XCTAssertEqual(RecipeRule.perServing(ingredients, servings: 0), RecipeRule.total(ingredients))
    }

    func testMacroEnergyCheck() {
        XCTAssertEqual(MacroEnergyCheck.energy(protein: 11, carbs: 54, fat: 20), 440)
        XCTAssertTrue(MacroEnergyCheck.matches(kcal: 452, protein: 11, carbs: 54, fat: 20))
        XCTAssertFalse(MacroEnergyCheck.matches(kcal: 452, protein: 11, carbs: 20, fat: 20))
        XCTAssertTrue(MacroEnergyCheck.matches(kcal: 40, protein: 1, carbs: 4, fat: 0))
    }
}

final class PlanRuleTests: XCTestCase {
    private let plan = PlanSettings(
        restDayMaximum: 2000, trainingExtra: 300, trainingDays: [.monday, .thursday],
        proteinGrams: 150, fatGrams: 70
    )

    func testChosenDaysDecideTheMaximum() {
        XCTAssertEqual(PlanRule.dayMaximum(plan, on: .monday), 2300)
        XCTAssertEqual(PlanRule.dayMaximum(plan, on: .tuesday), 2000)
    }

    func testCarbsNeverBelowZero() {
        XCTAssertEqual(PlanRule.carbs(dayMaximum: 1000, proteinGrams: 200, fatGrams: 100), 0)
    }

    func testWeekdayFromDate() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Amsterdam")!
        let tuesday = calendar.date(from: DateComponents(year: 2026, month: 12, day: 22))!
        XCTAssertEqual(Weekday(date: tuesday, calendar: calendar), .tuesday)
        let sunday = calendar.date(from: DateComponents(year: 2026, month: 12, day: 27))!
        XCTAssertEqual(Weekday(date: sunday, calendar: calendar), .sunday)
    }

    func testOldDaysKeepTheirOwnPlan() {
        let day: (Int) -> Date = { Date(timeIntervalSince1970: Double($0) * 86_400) }
        let plans = [(from: day(10), max: 2000.0), (from: day(20), max: 2400.0)]
        XCTAssertNil(PlanHistory.plan(for: day(5), in: plans) { $0.from })
        XCTAssertEqual(PlanHistory.plan(for: day(15), in: plans) { $0.from }?.max, 2000)
        XCTAssertEqual(PlanHistory.plan(for: day(20), in: plans) { $0.from }?.max, 2400)
        XCTAssertEqual(PlanHistory.plan(for: day(99), in: plans) { $0.from }?.max, 2400)
    }
}

final class GoalAndSafetyTests: XCTestCase {
    private func input(_ kind: GoalKind, pace: Double, goal: Double = 70) -> GoalInput {
        GoalInput(kind: kind, currentWeight: 80, goalWeight: goal, pace: pace, expenditure: 2500, trainingDayCount: 0, trainingExtra: 0)
    }

    func testLosingSubtracts() {
        XCTAssertEqual(GoalRule.averageNeeded(input(.loseWeight, pace: 0.5)), 1950, accuracy: 0.001)
        XCTAssertEqual(GoalRule.weeks(input(.loseWeight, pace: 0.5)), 20)
    }

    func testMaintainKeepsExpenditure() {
        let outcome = GoalRule.outcome(input(.maintain, pace: 0.5))
        XCTAssertEqual(outcome.averageNeeded, 2500)
        XCTAssertEqual(outcome.weeks, 0)
    }

    func testWeeksRoundUp() {
        XCTAssertEqual(GoalRule.weeks(input(.loseWeight, pace: 0.3)), 34)
        XCTAssertEqual(GoalRule.weeks(input(.loseWeight, pace: 0.5, goal: 85)), 0)
    }

    func testPlanNeverGoesBelowFloor() {
        let floor = SafetyRule.planFloor(restingEnergy: 1812)
        XCTAssertEqual(floor, 1850)
        let outcome = GoalRule.outcome(input(.loseWeight, pace: 1.0), floor: floor)
        XCTAssertEqual(outcome.restDayMaximum, 1850)
        XCTAssertTrue(outcome.hitsFloor)
        XCTAssertFalse(GoalRule.outcome(input(.loseWeight, pace: 0.25), floor: floor).hitsFloor)
    }

    func testFloorRoundsUp() {
        XCTAssertEqual(SafetyRule.planFloor(restingEnergy: 1800), 1800)
        XCTAssertEqual(SafetyRule.planFloor(restingEnergy: 1801), 1850)
    }

    func testMinimumGoalWeight() {
        XCTAssertEqual(SafetyRule.minimumGoalWeight(heightCm: 180), 59.94, accuracy: 0.001)
        XCTAssertEqual(SafetyRule.bmi(weightKg: 59.94, heightCm: 180), 18.5, accuracy: 0.001)
    }

    func testPaceWarnings() {
        XCTAssertNil(SafetyRule.paceWarning(kind: .loseWeight, pace: 1.0, hitsFloor: false))
        XCTAssertEqual(SafetyRule.paceWarning(kind: .loseWeight, pace: 1.05, hitsFloor: false), .losingTooFast)
        XCTAssertNil(SafetyRule.paceWarning(kind: .buildMuscle, pace: 0.5, hitsFloor: false))
        XCTAssertEqual(SafetyRule.paceWarning(kind: .buildMuscle, pace: 0.55, hitsFloor: false), .gainingTooFast)
        XCTAssertEqual(SafetyRule.paceWarning(kind: .loseWeight, pace: 0.5, hitsFloor: true), .hitsFloor)
    }
}

final class ExpenditureRuleTests: XCTestCase {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }
    private let today = Date(timeIntervalSince1970: 1_800_000_000)

    private func day(_ offset: Int, active: Double?, resting: Double?) -> EnergyDay {
        EnergyDay(date: calendar.date(byAdding: .day, value: -offset, to: calendar.startOfDay(for: today))!, active: active, resting: resting)
    }

    func testAveragesCompleteDaysOnly() {
        var days = (1...10).map { day($0, active: 700, resting: 1850) }
        days.append(day(11, active: nil, resting: 1850))
        days.append(day(12, active: 5000, resting: nil))
        XCTAssertEqual(ExpenditureRule.measuredAverage(days, today: today, calendar: calendar), .measured(kcal: 2550, days: 10))
    }

    func testLeavesOutTodayAndOlderThan28Days() {
        var days = (1...7).map { day($0, active: 500, resting: 1500) }
        days.append(day(0, active: 9000, resting: 1500))
        days.append(day(29, active: 9000, resting: 1500))
        XCTAssertEqual(ExpenditureRule.measuredAverage(days, today: today, calendar: calendar)?.kcal, 2000)
    }

    func testTooFewDaysGivesNothing() {
        let days = (1...6).map { day($0, active: 500, resting: 1500) }
        XCTAssertNil(ExpenditureRule.measuredAverage(days, today: today, calendar: calendar))
    }

    func testMifflinStJeor() {
        XCTAssertEqual(ExpenditureRule.mifflinStJeor(weightKg: 80, heightCm: 180, ageYears: 30, sex: .male), 1780)
        XCTAssertEqual(ExpenditureRule.mifflinStJeor(weightKg: 65, heightCm: 168, ageYears: 40, sex: .female), 1339)
        XCTAssertEqual(
            ExpenditureRule.estimate(weightKg: 80, heightCm: 180, ageYears: 30, sex: .male, activity: .moderate).kcal,
            2759, accuracy: 0.001
        )
    }
}

final class NumberEntryTests: XCTestCase {
    func testCommaAndPoint() {
        XCTAssertEqual(NumberEntry.parse("87,5"), 87.5)
        XCTAssertEqual(NumberEntry.parse("87.5"), 87.5)
        XCTAssertEqual(NumberEntry.parse(" 150 "), 150)
        XCTAssertEqual(NumberEntry.parse(",5"), 0.5)
    }

    func testInvalidText() {
        for text in ["", " ", ",", "1,2,3", "1.2.3", "abc", "12g", "-5"] {
            XCTAssertNil(NumberEntry.parse(text), text)
        }
    }

    func testCommit() {
        XCTAssertEqual(NumberEntry.commit("", previous: 150, range: 1...2000), 150)
        XCTAssertEqual(NumberEntry.commit("x", previous: 150, range: 1...2000), 150)
        XCTAssertEqual(NumberEntry.commit("0", previous: 150, range: 1...2000), 1)
        XCTAssertEqual(NumberEntry.commit("99999", previous: 150, range: 1...2000), 2000)
        XCTAssertEqual(NumberEntry.commit("87,5", previous: 150, range: 1...2000), 87.5)
    }

    func testStep() {
        XCTAssertEqual(NumberEntry.step(150, by: 5, up: true, range: 1...2000), 155)
        XCTAssertEqual(NumberEntry.step(87.5, by: 5, up: true, range: 1...2000), 90)
        XCTAssertEqual(NumberEntry.step(87.5, by: 5, up: false, range: 1...2000), 85)
        XCTAssertEqual(NumberEntry.step(0.1, by: 0.05, up: true, range: 0.05...1.5), 0.15)
        XCTAssertEqual(NumberEntry.step(2000, by: 5, up: true, range: 1...2000), 2000)
        XCTAssertEqual(NumberEntry.step(1, by: 5, up: false, range: 1...2000), 1)
    }
}

final class DisplayFormatTests: XCTestCase {
    private let dutch = Locale(identifier: "nl_NL")
    private let american = Locale(identifier: "en_US")

    func testFollowsRegion() {
        XCTAssertEqual(DisplayFormat.whole(1575, locale: american), "1,575")
        XCTAssertEqual(DisplayFormat.whole(1575, locale: dutch), "1.575")
        XCTAssertEqual(DisplayFormat.pace(0.15, locale: dutch), "0,15")
    }

    func testRounding() {
        XCTAssertEqual(DisplayFormat.whole(181.5, locale: american), "182")
        XCTAssertEqual(DisplayFormat.oneDecimal(4.45, locale: american), "4.5")
        XCTAssertEqual(DisplayFormat.whole(-0.2, locale: american), "0")
        XCTAssertEqual(DisplayFormat.amount(150, locale: american), "150")
        XCTAssertEqual(DisplayFormat.amount(87.5, locale: american), "87.5")
    }
}
