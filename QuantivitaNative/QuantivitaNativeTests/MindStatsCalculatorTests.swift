import XCTest
@testable import QuantivitaNative

final class MindStatsCalculatorTests: XCTestCase {
    private let calendar = Calendar(identifier: .gregorian)

    private func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 12, _ minute: Int = 0) -> Date {
        var components = DateComponents()
        components.year = year; components.month = month; components.day = day
        components.hour = hour; components.minute = minute
        return calendar.date(from: components)!
    }

    private func moment(start: Date, minutes: Double) -> MindMoment {
        MindMoment(id: UUID().uuidString, date: start, endDate: start.addingTimeInterval(minutes * 60), source: .quantivita, kind: .session(durationMinutes: minutes))
    }

    func testSessionCrossingMidnightCountsTowardTheDayItStarted() {
        // Starts 23:50 on the 10th, runs 20 minutes — ends 00:10 on the 11th.
        let session = moment(start: date(2026, 3, 10, 23, 50), minutes: 20)
        let perDay = MindStatsCalculator.minutesPerDay(moments: [session], calendar: calendar)
        XCTAssertEqual(perDay[MindStatsCalculator.dayKey(for: date(2026, 3, 10), calendar: calendar)], 20)
        XCTAssertNil(perDay[MindStatsCalculator.dayKey(for: date(2026, 3, 11), calendar: calendar)])
    }

    func testMinutesPerDaySumsMultipleSourcesOnTheSameDay() {
        let moments = [
            moment(start: date(2026, 3, 10, 8, 0), minutes: 5),
            moment(start: date(2026, 3, 10, 20, 0), minutes: 7),
        ]
        let perDay = MindStatsCalculator.minutesPerDay(moments: moments, calendar: calendar)
        XCTAssertEqual(perDay[MindStatsCalculator.dayKey(for: date(2026, 3, 10), calendar: calendar)], 12)
    }

    func testStreakCountsConsecutiveDaysEndingToday() {
        let today = date(2026, 3, 10)
        var perDay: [Date: Double] = [:]
        for offset in 0...2 {
            perDay[calendar.date(byAdding: .day, value: -offset, to: calendar.startOfDay(for: today))!] = 10
        }
        XCTAssertEqual(MindStatsCalculator.streak(minutesPerDay: perDay, asOf: today, calendar: calendar), 3)
    }

    func testStreakIsNotBrokenByTodayHavingNoSessionYet() {
        let today = date(2026, 3, 10)
        let yesterday = calendar.date(byAdding: .day, value: -1, to: calendar.startOfDay(for: today))!
        let perDay = [yesterday: 10.0]
        XCTAssertEqual(MindStatsCalculator.streak(minutesPerDay: perDay, asOf: today, calendar: calendar), 1)
    }

    func testStreakIsZeroAfterAGapDay() {
        let today = date(2026, 3, 10)
        let twoDaysAgo = calendar.date(byAdding: .day, value: -2, to: calendar.startOfDay(for: today))!
        let perDay = [twoDaysAgo: 10.0] // Yesterday is missing, so today can't extend anything.
        XCTAssertEqual(MindStatsCalculator.streak(minutesPerDay: perDay, asOf: today, calendar: calendar), 0)
    }

    func testTotalMinutesThisWeekOnlySumsTheMondayStartedWeek() {
        // 2026-03-09 is a Monday.
        let monday = date(2026, 3, 9)
        let perDay: [Date: Double] = [
            calendar.startOfDay(for: monday): 10,
            calendar.startOfDay(for: date(2026, 3, 11)): 5, // Wednesday, same week
            calendar.startOfDay(for: date(2026, 3, 2)): 100, // previous week — must be excluded
        ]
        let total = MindStatsCalculator.totalMinutesThisWeek(minutesPerDay: perDay, asOf: date(2026, 3, 12), calendar: calendar)
        XCTAssertEqual(total, 15)
    }

    func testWeekDaysReturnsSevenConsecutiveDaysStartingMonday() {
        let days = MindStatsCalculator.weekDays(containing: date(2026, 3, 12), calendar: calendar)
        XCTAssertEqual(days.count, 7)
        XCTAssertEqual(calendar.component(.weekday, from: days[0]), 2) // Monday
    }
}
