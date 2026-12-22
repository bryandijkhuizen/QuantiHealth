import SwiftData
import XCTest
@testable import VitaplateNative

final class PlanDraftTests: XCTestCase {
    private let facts = PersonFacts(weightKg: 77.9, heightCm: 182, birthYear: 1994, sex: .male, activity: .light)

    private func designDraft(setByHand: Bool = false) -> PlanDraft {
        PlanDraft(
            kind: .buildMuscle, goalWeight: 80, pace: 0.15,
            settings: PlanSettings(
                restDayMaximum: 0, trainingExtra: 200, trainingDays: [.monday, .tuesday, .wednesday, .friday],
                proteinGrams: 140, fatGrams: 80
            ),
            maximumSetByHand: setByHand
        )
    }

    func testPersonFacts() {
        // 10 × 77.9 + 6.25 × 182 − 5 × 32 + 5
        XCTAssertEqual(facts.restingEnergy(in: 2026), 1761.5, accuracy: 0.001)
        XCTAssertEqual(facts.planFloor(in: 2026), 1800)
        XCTAssertEqual(facts.expenditure(in: 2026).kcal, 1761.5 * 1.375, accuracy: 0.001)
        // BMI 18.5 at 1.82 m is 61.28 kg; the limit rounds up, never under.
        XCTAssertEqual(facts.minimumGoalWeight, 61.3, accuracy: 0.0001)
        XCTAssertGreaterThanOrEqual(SafetyRule.bmi(weightKg: facts.minimumGoalWeight, heightCm: 182), 18.5)
    }

    func testThePlanFollowsTheGoal() {
        var draft = designDraft()
        draft.follow(currentWeight: 77.9, expenditure: 2550, floor: 1850)
        XCTAssertEqual(draft.settings.restDayMaximum, 2600)

        // Fewer training days: the same average has to come from the rest days.
        draft.settings.trainingDays = [.monday]
        draft.follow(currentWeight: 77.9, expenditure: 2550, floor: 1850)
        XCTAssertEqual(draft.settings.restDayMaximum, 2700)
    }

    func testAMaximumSetByHandStays() {
        var draft = designDraft()
        draft.follow(currentWeight: 77.9, expenditure: 2550, floor: 1850)
        draft.setMaximum(2400)
        XCTAssertTrue(draft.maximumSetByHand)
        draft.settings.trainingDays = []
        draft.follow(currentWeight: 77.9, expenditure: 2550, floor: 1850)
        XCTAssertEqual(draft.settings.restDayMaximum, 2400)
        // The effect of that choice in kg per week.
        XCTAssertEqual(PlanRule.weeklyWeightChange(draft.settings, expenditure: 2550), -150 * 7 / 7700, accuracy: 0.0001)
    }

    func testSettingTheSameMaximumIsNotAChoice() {
        var draft = designDraft()
        draft.follow(currentWeight: 77.9, expenditure: 2550, floor: 1850)
        draft.setMaximum(2600)
        XCTAssertFalse(draft.maximumSetByHand)
    }

    func testThePlanStopsAtTheFloor() {
        var draft = designDraft()
        draft.kind = .loseWeight
        draft.goalWeight = 70
        draft.pace = 1
        draft.follow(currentWeight: 77.9, expenditure: 2550, floor: 1850)
        XCTAssertEqual(draft.settings.restDayMaximum, 1850)
        XCTAssertTrue(draft.outcome(currentWeight: 77.9, expenditure: 2550, floor: 1850).hitsFloor)
    }

    func testChoosingAGoalMovesAGoalWeightOnTheWrongSide() {
        var draft = PlanDraft.starting(weightKg: 77.9)
        XCTAssertEqual(draft.settings.proteinGrams, 140)
        XCTAssertEqual(draft.settings.fatGrams, 80)

        draft.choose(.loseWeight, currentWeight: 77.9, minimumGoalWeight: 61.3)
        XCTAssertEqual(draft.goalWeight, 72.9, accuracy: 0.0001)
        draft.choose(.buildMuscle, currentWeight: 77.9, minimumGoalWeight: 61.3)
        XCTAssertEqual(draft.goalWeight, 79.9, accuracy: 0.0001)
        draft.goalWeight = 82
        draft.choose(.buildMuscle, currentWeight: 77.9, minimumGoalWeight: 61.3)
        XCTAssertEqual(draft.goalWeight, 82)

        draft.choose(.loseWeight, currentWeight: 63, minimumGoalWeight: 61.3)
        XCTAssertEqual(draft.goalWeight, 61.3)
        draft.pace = 0.8
        draft.choose(.buildMuscle, currentWeight: 63, minimumGoalWeight: 61.3)
        XCTAssertEqual(draft.pace, 0.25)
    }

    @MainActor
    func testSavingAChangedPlanKeepsOlderDaysAsTheyWere() throws {
        let container = try VitaplateStore.container(inMemory: true)
        let context = container.mainContext
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: .now)
        let lastWeek = calendar.date(byAdding: .day, value: -7, to: today)!

        var draft = designDraft()
        draft.follow(currentWeight: 77.9, expenditure: 2550, floor: 1850)
        try context.savePlan(draft, today: lastWeek)
        draft.setMaximum(2400)
        try context.savePlan(draft, today: today)
        // A second change on the same day changes that plan and adds none.
        draft.setMaximum(2450)
        try context.savePlan(draft, today: today)

        let plans = try context.fetch(FetchDescriptor<Plan>())
        XCTAssertEqual(plans.count, 2)
        XCTAssertEqual(plans.plan(for: calendar.date(byAdding: .day, value: -3, to: today)!)?.restDayMaximum, 2600)
        XCTAssertEqual(plans.plan(for: today)?.restDayMaximum, 2450)
        XCTAssertEqual(plans.plan(for: today)?.maximumSetByHand, true)
        XCTAssertEqual(plans.plan(for: today)?.draft(currentWeight: 77.9), draft)
    }
}

final class WeekRuleTests: XCTestCase {
    private func day(_ offset: Int, kcal: Double?, maximum: Double? = 2600, carbs: Double = 330, isToday: Bool = false) -> WeekDay {
        WeekDay(
            date: Date(timeIntervalSince1970: Double(offset) * 86400),
            eaten: kcal.map { Nutrients(kcal: $0, protein: 130, carbs: 300, fat: 80) },
            maximum: maximum,
            targets: maximum.map { _ in MacroTargets(protein: 140, carbs: carbs, fat: 80) },
            isTrainingDay: maximum == 2800, isToday: isToday
        )
    }

    func testAveragesLeaveOutTodayAndDaysWithoutFood() {
        let summary = WeekRule.summary([
            day(0, kcal: 2700, maximum: 2800, carbs: 380),
            day(1, kcal: 2500),
            day(2, kcal: nil),
            day(3, kcal: 1200, maximum: 2800, carbs: 380, isToday: true),
        ])
        XCTAssertEqual(summary.fullDays, 2)
        XCTAssertEqual(summary.averageEaten?.kcal, 2600)
        XCTAssertEqual(summary.averageEaten?.protein, 130)
        XCTAssertEqual(summary.averageMaximum, 2700)
        XCTAssertEqual(summary.belowMaximum, 100)
        XCTAssertEqual(summary.averageTargets, MacroTargets(protein: 140, carbs: 355, fat: 80))
    }

    func testNoFullDaysGivesNoAverages() {
        let summary = WeekRule.summary([day(0, kcal: nil), day(1, kcal: 900, isToday: true)])
        XCTAssertEqual(summary.fullDays, 0)
        XCTAssertNil(summary.averageEaten)
        XCTAssertNil(summary.belowMaximum)
    }

    func testWithoutAPlanThereIsNothingToCompareWith() {
        let summary = WeekRule.summary([day(0, kcal: 2000, maximum: nil)])
        XCTAssertEqual(summary.averageEaten?.kcal, 2000)
        XCTAssertNil(summary.averageMaximum)
        XCTAssertNil(summary.averageTargets)
    }

    func testOverIsOnlyANumber() {
        XCTAssertEqual(day(0, kcal: 2890, maximum: 2800).over, 90)
        XCTAssertNil(day(0, kcal: 2800, maximum: 2800).over)
        XCTAssertNil(day(0, kcal: 3000, maximum: nil).over)
    }

    func testChartTopIsTheHighestBarOrMaximum() {
        XCTAssertEqual(WeekRule.chartTop([day(0, kcal: 2890, maximum: 2800), day(1, kcal: 1000)]), 2890)
        XCTAssertEqual(WeekRule.chartTop([day(0, kcal: 1000), day(1, kcal: nil, maximum: 2800)]), 2800)
        XCTAssertEqual(WeekRule.chartTop([]), 0)
    }

    func testFitsGoal() {
        XCTAssertTrue(WeekRule.fitsGoal(.buildMuscle, eatenMinusBurned: 97))
        XCTAssertFalse(WeekRule.fitsGoal(.buildMuscle, eatenMinusBurned: -50))
        XCTAssertTrue(WeekRule.fitsGoal(.loseWeight, eatenMinusBurned: -300))
        XCTAssertTrue(WeekRule.fitsGoal(.maintain, eatenMinusBurned: -80))
        XCTAssertFalse(WeekRule.fitsGoal(.maintain, eatenMinusBurned: 250))
    }
}
