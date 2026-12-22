import XCTest
@testable import VitaplateNative

/// The control values from the build brief: expenditure 2,550, weight 77.9 kg, goal 80.0 kg,
/// pace 0.15 kg and 4 training days with 200 extra.
final class ControlValuesTests: XCTestCase {
    private let input = GoalInput(
        kind: .buildMuscle, currentWeight: 77.9, goalWeight: 80.0, pace: 0.15,
        expenditure: 2550, trainingDayCount: 4, trainingExtra: 200
    )

    private var plan: PlanSettings {
        let outcome = GoalRule.outcome(input)
        return PlanSettings(
            restDayMaximum: outcome.restDayMaximum, trainingExtra: 200,
            trainingDays: [.monday, .tuesday, .wednesday, .friday],
            proteinGrams: 140, fatGrams: 80
        )
    }

    func testAverageNeeded() {
        XCTAssertEqual(DisplayFormat.whole(GoalRule.averageNeeded(input), locale: Locale(identifier: "nl_NL")), "2.715")
        XCTAssertEqual(GoalRule.averageNeeded(input), 2715, accuracy: 0.001)
    }

    func testRestDayMaximum() {
        XCTAssertEqual(GoalRule.outcome(input).restDayMaximum, 2600)
    }

    func testTrainingDayMaximum() {
        XCTAssertEqual(GoalRule.outcome(input).trainingDayMaximum, 2800)
        XCTAssertEqual(PlanRule.dayMaximum(plan, on: .tuesday), 2800)
        XCTAssertEqual(PlanRule.dayMaximum(plan, on: .thursday), 2600)
    }

    func testRealWeeklyAverage() {
        XCTAssertEqual(DisplayFormat.whole(PlanRule.weeklyAverage(plan), locale: Locale(identifier: "en_US")), "2,714")
    }

    func testCarbs() {
        XCTAssertEqual(PlanRule.macros(plan, on: .monday).carbs, 380)
        XCTAssertEqual(PlanRule.macros(plan, on: .sunday).carbs, 330)
    }

    func testDuration() {
        XCTAssertEqual(GoalRule.weeks(input), 14)
    }

    /// Plan screen: "164 kcal more than you burn, about 0.15 kg up a week".
    func testEffectOfPlan() {
        XCTAssertEqual(DisplayFormat.whole(PlanRule.weeklyAverage(plan) - 2550), "164")
        XCTAssertEqual(DisplayFormat.pace(PlanRule.weeklyWeightChange(plan, expenditure: 2550), locale: Locale(identifier: "en_US")), "0.15")
    }

    /// Goal screen warning state: pace 0.80 gives 3,430 kcal and 3 weeks.
    func testFastPaceState() {
        var fast = input
        fast.pace = 0.8
        XCTAssertEqual(GoalRule.averageNeeded(fast), 3430, accuracy: 0.001)
        XCTAssertEqual(GoalRule.weeks(fast), 3)
        XCTAssertEqual(SafetyRule.paceWarning(kind: .buildMuscle, pace: 0.8, hitsFloor: false), .gainingTooFast)
    }
}
