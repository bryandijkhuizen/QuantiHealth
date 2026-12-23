import XCTest
@testable import QuantivitaNative

final class VitalsWidgetStateTests: XCTestCase {
    private func state(
        at date: Date = Date(timeIntervalSince1970: 1_800_000_000), enough: Bool = true,
        stress: VitalsWidgetState.Stress? = .init(score: 31, level: "low", label: "Low"),
        active: Double = 540, resting: Double = 1720
    ) -> VitalsWidgetState {
        .make(
            updatedAt: date, hasEnoughRecoveryData: enough, bodyBattery: 72, bodyBatteryTitle: "Steady",
            recovery: 68, recoveryLabel: "Good", stress: stress, activeEnergyKcal: active, restingEnergyKcal: resting
        )
    }

    func testScoresAreHiddenWithoutEnoughData() {
        let empty = state(enough: false, stress: nil)
        XCTAssertNil(empty.bodyBattery)
        XCTAssertNil(empty.bodyBatteryTitle)
        XCTAssertNil(empty.recovery)
        XCTAssertNil(empty.recoveryLabel)
        XCTAssertNil(empty.stress)
        XCTAssertEqual(state().bodyBattery, 72)
        XCTAssertEqual(state().recovery, 68)
    }

    func testEnergyTotalsOnlyWhatHealthReported() {
        XCTAssertEqual(state().totalEnergyKcal, 2260)
        XCTAssertEqual(state(resting: 0).totalEnergyKcal, 540)
        XCTAssertNil(state(resting: 0).restingEnergyKcal)
        XCTAssertNil(state(active: 0, resting: 0).totalEnergyKcal)
    }

    func testValuesAreOnlyCurrentOnTheDayTheyWereWritten() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Amsterdam")!
        let written = calendar.date(from: DateComponents(year: 2026, month: 12, day: 23, hour: 22))!
        let value = state(at: written)
        XCTAssertTrue(value.isCurrent(at: written.addingTimeInterval(3600), calendar: calendar))
        XCTAssertFalse(value.isCurrent(at: written.addingTimeInterval(3 * 3600), calendar: calendar))
    }

    func testSameValuesIgnoresTheTimestamp() {
        let first = state()
        XCTAssertTrue(first.hasSameValues(as: state(at: first.updatedAt.addingTimeInterval(60))))
        XCTAssertFalse(first.hasSameValues(as: state(active: 541)))
    }

    func testRoundTripsThroughUserDefaults() throws {
        let suite = "VitalsWidgetStateTests"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        XCTAssertNil(VitalsWidgetState.load(from: defaults))
        state().save(to: defaults)
        XCTAssertEqual(VitalsWidgetState.load(from: defaults), state())
    }
}
