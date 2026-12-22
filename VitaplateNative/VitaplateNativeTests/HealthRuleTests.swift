import SwiftData
import XCTest
@testable import VitaplateNative

final class HealthRuleTests: XCTestCase {
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Amsterdam")!
        return calendar
    }()

    private func day(_ offset: Int) -> Date {
        calendar.date(byAdding: .day, value: offset, to: calendar.date(from: DateComponents(year: 2026, month: 3, day: 10))!)!
    }

    private func entry(_ id: UUID = UUID(), day offset: Int = 0, kcal: Double = 100, name: String = "Skyr", hour: Int = 8) -> HealthEntry {
        HealthEntry(
            id: id, day: day(offset), loggedAt: calendar.date(byAdding: .hour, value: hour, to: day(offset))!,
            name: name, nutrients: Nutrients(kcal: kcal, protein: 10, carbs: 5, fat: 1, salt: 0.5)
        )
    }

    func testMarkFollowsWhatHealthStores() {
        let id = UUID()
        XCTAssertEqual(entry(id).mark, entry(id).mark)
        XCTAssertNotEqual(entry(id).mark, entry(id, kcal: 101).mark)
        XCTAssertNotEqual(entry(id).mark, entry(id, name: "Kwark").mark)
        XCTAssertNotEqual(entry(id).mark, entry(id, day: 1).mark)
        // The time of logging alone is not a change.
        XCTAssertEqual(entry(id, hour: 8).mark, entry(id, hour: 9).mark)
    }

    func testDateIsTheLoggedMomentOrNoonOfAnotherDay() {
        let same = entry(hour: 8)
        XCTAssertEqual(same.date(calendar: calendar), same.loggedAt)
        let later = HealthEntry(id: UUID(), day: day(0), loggedAt: day(2), name: "Skyr", nutrients: .zero)
        XCTAssertEqual(later.date(calendar: calendar), calendar.date(byAdding: .hour, value: 12, to: day(0)))
    }

    func testSodiumFromSalt() {
        XCTAssertEqual(HealthSyncRule.sodiumGrams(saltGrams: 2.5), 1, accuracy: 0.0001)
    }

    func testPlanWritesNewRemovesDeletedAndReplacesChanged() {
        let same = entry(), changed = entry(kcal: 200), new = entry(), gone = UUID()
        let saved = [
            HealthSyncRule.Saved(id: same.id, mark: same.mark),
            HealthSyncRule.Saved(id: changed.id, mark: entry(changed.id, kcal: 150).mark),
            HealthSyncRule.Saved(id: gone, mark: "x"),
        ]
        let plan = HealthSyncRule.plan(entries: [same, changed, new], saved: saved)
        XCTAssertEqual(plan.write, [changed.id, new.id])
        XCTAssertEqual(plan.remove, [changed.id, gone])
    }

    func testPlanNeverLeavesAnEntryTwice() {
        let twice = entry()
        let saved = [HealthSyncRule.Saved(id: twice.id, mark: twice.mark), HealthSyncRule.Saved(id: twice.id, mark: twice.mark)]
        let plan = HealthSyncRule.plan(entries: [twice], saved: saved)
        XCTAssertEqual(plan.remove, [twice.id])
        XCTAssertEqual(plan.write, [twice.id])
        // In step: nothing to do.
        XCTAssertEqual(
            HealthSyncRule.plan(entries: [twice], saved: [saved[0]]), HealthSyncRule.Plan(write: [], remove: [])
        )
    }

    func testChangedDays() {
        let kept = entry(day: 0), edited = entry(day: 1), moved = entry(day: 2), deleted = entry(day: 3), added = entry(day: 4)
        let after = [kept, entry(edited.id, day: 1, kcal: 300), entry(moved.id, day: 5), added]
        XCTAssertEqual(
            HealthSyncRule.changedDays(before: [kept, edited, moved, deleted], after: after),
            [day(1), day(2), day(5), day(3), day(4)]
        )
        XCTAssertTrue(HealthSyncRule.changedDays(before: after, after: after).isEmpty)
    }

    func testBestExpenditurePrefersEnoughMeasuredDays() {
        let fallback = Expenditure.estimated(kcal: 2400)
        let seven = (1...7).map { EnergyDay(date: day(-$0), active: 750, resting: 1800) }
        XCTAssertEqual(
            ExpenditureRule.best(days: seven, today: day(0), fallback: fallback, calendar: calendar), .measured(kcal: 2550, days: 7)
        )
        XCTAssertEqual(
            ExpenditureRule.best(days: Array(seven.dropLast()), today: day(0), fallback: fallback, calendar: calendar), fallback
        )
        // A day without resting energy is not a full day.
        let gap = seven.dropLast() + [EnergyDay(date: day(-7), active: 750, resting: nil)]
        XCTAssertEqual(ExpenditureRule.best(days: Array(gap), today: day(0), fallback: fallback, calendar: calendar), fallback)
    }

    func testWeekAverageNeedsThreeDays() {
        let days = [
            EnergyDay(date: day(-3), active: 600, resting: 1800), EnergyDay(date: day(-2), active: 800, resting: 1800),
            EnergyDay(date: day(-1), active: 1000, resting: 1800), EnergyDay(date: day(-9), active: 3000, resting: 1800),
        ]
        XCTAssertEqual(ExpenditureRule.average(days, from: day(-6), through: day(0)) ?? 0, 2600, accuracy: 0.001)
        XCTAssertNil(ExpenditureRule.average(Array(days.prefix(2)), from: day(-6), through: day(0)))
    }

    @MainActor
    func testProfileTakesANewerWeightFromHealth() throws {
        let container = try VitaplateStore.container(inMemory: true)
        let profile = Profile(
            facts: PersonFacts(weightKg: 78, heightCm: 182, birthYear: 1994, sex: .male, activity: .light), weightDate: day(0)
        )
        container.mainContext.insert(profile)
        profile.take(HealthSnapshot(weightKg: 77, weightDate: day(-1)))
        XCTAssertEqual(profile.weightKg, 78)
        XCTAssertFalse(profile.weightFromHealth)
        profile.take(HealthSnapshot(weightKg: 77.4, weightDate: day(1)))
        XCTAssertEqual(profile.weightKg, 77.4)
        XCTAssertEqual(profile.weightDate, day(1))
        XCTAssertTrue(profile.weightFromHealth)
        // Typing a weight afterwards makes it the user's own again.
        var facts = profile.facts
        facts.weightKg = 76.9
        profile.facts = facts
        XCTAssertFalse(profile.weightFromHealth)
    }
}
