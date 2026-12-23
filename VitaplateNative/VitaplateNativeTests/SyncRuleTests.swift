import XCTest
@testable import VitaplateNative

final class SyncRuleTests: XCTestCase {
    private let settings = PlanSettings(
        restDayMaximum: 2400, trainingExtra: 300, trainingDays: [.friday, .monday, .wednesday], proteinGrams: 160, fatGrams: 70
    )

    private func entry(_ id: String, kcal: Double = 296, at seconds: TimeInterval = 0) -> SyncEntry {
        SyncEntry(
            id: id, meal: "breakfast", name: "Oats", amount: 80, unit: "g", kcal: kcal, protein: 10.4, carbs: 48, fat: 5.6,
            saturatedFat: nil, fibre: 8, salt: nil, loggedAt: Date(timeIntervalSince1970: seconds)
        )
    }

    func testAPlanGoesToTheServerAndBackUnchanged() {
        let remote = RemotePlan(settings)
        XCTAssertEqual(remote.trainingWeekdays, [1, 3, 5])
        XCTAssertEqual(remote.settings, settings)
    }

    func testTheDayKeyFollowsThePersonsCalendar() {
        var amsterdam = Calendar(identifier: .gregorian)
        amsterdam.timeZone = TimeZone(identifier: "Europe/Amsterdam")!
        // 22 December 23:30 UTC is already the 23rd in Amsterdam.
        let moment = Date(timeIntervalSince1970: 1_797_982_200)
        XCTAssertEqual(SyncRule.dayKey(moment, calendar: amsterdam), "2026-12-23")
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC")!
        XCTAssertEqual(SyncRule.dayKey(moment, calendar: utc), "2026-12-22")
    }

    func testTheFingerprintChangesWithTheEntriesAndNotWithTheirOrder() {
        let a = entry("a"), b = entry("b")
        XCTAssertEqual(SyncRule.fingerprint([a, b]), SyncRule.fingerprint([b, a]))
        XCTAssertNotEqual(SyncRule.fingerprint([a, b]), SyncRule.fingerprint([a]))
        XCTAssertNotEqual(SyncRule.fingerprint([a]), SyncRule.fingerprint([entry("a", kcal: 300)]))
        var renamed = a
        renamed.name = "Porridge"
        XCTAssertNotEqual(SyncRule.fingerprint([a]), SyncRule.fingerprint([renamed]))
    }

    func testOnlyChangedDaysAreSentAndADayThatBecameEmptyIsCleared() {
        let monday = [entry("a", at: 20), entry("b", at: 10)]
        let tuesday = [entry("c")]
        var sent: [String: String] = [:]

        let first = SyncRule.daysToSend(["2026-12-21": monday, "2026-12-22": tuesday], sent: sent)
        XCTAssertEqual(first.map(\.date), ["2026-12-22", "2026-12-21"], "newest first")
        XCTAssertEqual(first[1].entries.map(\.id), ["b", "a"], "in the order they were logged")
        sent = SyncRule.afterSending(first, sent: sent)

        XCTAssertTrue(SyncRule.daysToSend(["2026-12-21": monday, "2026-12-22": tuesday], sent: sent).isEmpty)

        let changed = SyncRule.daysToSend(["2026-12-21": monday + [entry("d")]], sent: sent)
        XCTAssertEqual(changed.map(\.date), ["2026-12-22", "2026-12-21"])
        XCTAssertEqual(changed.map(\.entries.count), [0, 3], "Tuesday is gone, so it is cleared")
        sent = SyncRule.afterSending(changed, sent: sent)
        XCTAssertEqual(Array(sent.keys), ["2026-12-21"])
    }

    func testABacklogIsSentInParts() {
        let days = Dictionary(uniqueKeysWithValues: (1...9).map { ("2026-12-0\($0)", [entry("e\($0)")]) })
        let part = SyncRule.daysToSend(days, sent: [:], limit: 4)
        XCTAssertEqual(part.map(\.date), ["2026-12-09", "2026-12-08", "2026-12-07", "2026-12-06"])
        let rest = SyncRule.daysToSend(days, sent: SyncRule.afterSending(part, sent: [:]), limit: 10)
        XCTAssertEqual(rest.count, 5)
    }

    func testAcceptingAProposalKeepsTheGoalAndFixesTheMaximum() {
        let draft = PlanDraft(kind: .loseWeight, goalWeight: 78, pace: 0.5, settings: settings, maximumSetByHand: false)
        var proposed = settings
        proposed.restDayMaximum = 2200
        proposed.trainingDays = [.tuesday]
        let proposal = PlanProposal(id: "p1", plan: RemotePlan(proposed), reason: "Slower pace.")

        let accepted = SyncRule.accepting(proposal, into: draft)
        XCTAssertEqual(accepted.settings, proposed)
        XCTAssertEqual(accepted.kind, .loseWeight)
        XCTAssertEqual(accepted.goalWeight, 78)
        XCTAssertTrue(accepted.maximumSetByHand, "the goal must not move the accepted maximum again")

        XCTAssertTrue(SyncRule.canAccept(proposal, floor: 2200))
        XCTAssertFalse(SyncRule.canAccept(proposal, floor: 2250), "never below what the body uses at rest")
    }
}
