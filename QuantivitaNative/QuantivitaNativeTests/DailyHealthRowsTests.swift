import XCTest
@testable import QuantivitaNative

final class DailyHealthRowsTests: XCTestCase {
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Amsterdam")!
        return calendar
    }()

    /// A wall-clock time in Amsterdam.
    private func local(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 0, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
    }

    private func row(_ rows: [[String: Any]], _ date: String) -> [String: Any]? {
        rows.first { $0["date"] as? String == date }
    }

    // MARK: Date key

    func testDayKeyIsTheLocalDayJustAfterMidnight() {
        // 00:30 in Amsterdam on 23 December is still 22 December in UTC.
        let justAfterMidnight = local(2026, 12, 23, 0, 30)
        XCTAssertEqual(justAfterMidnight.formatted(.iso8601.year().month().day().dateSeparator(.dash)), "2026-12-22")
        XCTAssertEqual(DailyHealthRows.dayKey(justAfterMidnight, calendar: calendar), "2026-12-23")
        XCTAssertEqual(DailyHealthRows.dayKey(local(2026, 12, 22, 23, 59), calendar: calendar), "2026-12-22")
    }

    func testSyncJustAfterMidnightKeepsYesterdayAndTodayApart() {
        var input = DayRowInput()
        input.totals[.steps] = [local(2026, 12, 22): 9000, local(2026, 12, 23): 40]
        input.samples[.hrvMs] = [DatedValue(date: local(2026, 12, 22, 23, 50), value: 60), DatedValue(date: local(2026, 12, 23, 0, 10), value: 40)]
        let rows = DailyHealthRows.rows(from: input, from: local(2026, 12, 22), now: local(2026, 12, 23, 0, 30), calendar: calendar)
        XCTAssertEqual(rows.map { $0["date"] as? String }, ["2026-12-22", "2026-12-23"])
        XCTAssertEqual(row(rows, "2026-12-22")?["steps"] as? Double, 9000)
        XCTAssertEqual(row(rows, "2026-12-22")?["hrvMs"] as? Double, 60)
        XCTAssertEqual(row(rows, "2026-12-23")?["steps"] as? Double, 40)
        XCTAssertEqual(row(rows, "2026-12-23")?["hrvMs"] as? Double, 40)
        XCTAssertEqual(row(rows, "2026-12-23")?["timeZone"] as? String, "Europe/Amsterdam")
        XCTAssertEqual(row(rows, "2026-12-23")?["scoreVersion"] as? Int, ScoreHistory.scoreVersion)
        XCTAssertNotNil(row(rows, "2026-12-23")?["computedAt"] as? String)
    }

    func testDaylightSavingDaysEachGetOneRow() {
        // 29 March 2026 has 23 hours in Amsterdam, 25 October 2026 has 25.
        for (month, day) in [(3, 29), (10, 25)] {
            var input = DayRowInput()
            input.totals[.steps] = [local(2026, month, day - 1): 1000, local(2026, month, day): 2000, local(2026, month, day + 1): 3000]
            input.samples[.restingHeartBpm] = [
                DatedValue(date: local(2026, month, day, 0, 30), value: 50),
                DatedValue(date: local(2026, month, day, 23, 30), value: 54),
                DatedValue(date: local(2026, month, day + 1, 0, 30), value: 60),
            ]
            let rows = DailyHealthRows.rows(from: input, from: local(2026, month, day - 1), now: local(2026, month, day + 1, 12), calendar: calendar)
            XCTAssertEqual(rows.count, 3)
            XCTAssertEqual(Set(rows.compactMap { $0["date"] as? String }).count, 3)
            let key = String(format: "2026-%02d-%02d", month, day)
            XCTAssertEqual(row(rows, key)?["steps"] as? Double, 2000)
            XCTAssertEqual(row(rows, key)?["restingHeartBpm"] as? Double, 52)
        }
    }

    // MARK: Aggregation

    func testAveragesTotalsAndLastMeasurementPerDay() {
        var input = DayRowInput()
        input.totals[.activeEnergyKcal] = [local(2026, 12, 20): 512.345]
        input.samples[.hrvMs] = [
            DatedValue(date: local(2026, 12, 20, 3), value: 40), DatedValue(date: local(2026, 12, 20, 5), value: 60),
            DatedValue(date: local(2026, 12, 19, 4), value: 80),
        ]
        input.samples[.bodyMassKg] = [
            DatedValue(date: local(2026, 12, 20, 7), value: 80.4), DatedValue(date: local(2026, 12, 20, 21), value: 81.1),
        ]
        input.samples[.vo2Max] = [DatedValue(date: local(2026, 12, 20, 18), value: 47.3)]
        let days = DailyHealthRows.days(from: input, calendar: calendar)
        let day = days.first { $0.date == local(2026, 12, 20) }
        XCTAssertEqual(day?.values[.hrvMs], 50)
        XCTAssertEqual(day?.values[.bodyMassKg], 81.1)
        XCTAssertEqual(day?.values[.vo2Max], 47.3)
        XCTAssertEqual(day?.vo2MaxMeasuredAt, local(2026, 12, 20, 18))
        XCTAssertEqual(days.first { $0.date == local(2026, 12, 19) }?.values[.hrvMs], 80)

        let rows = DailyHealthRows.rows(from: input, from: nil, now: local(2026, 12, 20, 22), calendar: calendar)
        XCTAssertEqual(row(rows, "2026-12-20")?["activeEnergyKcal"] as? Double, 512.35)
        XCTAssertEqual(row(rows, "2026-12-20")?["vo2MaxSource"] as? String, "healthkit")
        // A weigh-in at 00:30 local belongs to that local day, not the UTC day before.
        input.samples[.bodyMassKg] = [DatedValue(date: local(2026, 12, 21, 0, 30), value: 80)]
        let late = DailyHealthRows.rows(from: input, from: nil, now: local(2026, 12, 21, 9), calendar: calendar)
        XCTAssertEqual(row(late, "2026-12-21")?["bodyMassKg"] as? Double, 80)
        XCTAssertTrue(row(late, "2026-12-20")?["bodyMassKg"] is NSNull)
    }

    func testSleepIsTheMainSessionOfTheNightOnTheMorningDate() {
        var input = DayRowInput()
        input.sleep = [
            // An afternoon nap the day before, then the night, then nothing.
            SleepInterval(stage: .core, start: local(2026, 12, 19, 14), end: local(2026, 12, 19, 14, 40)),
            SleepInterval(stage: .core, start: local(2026, 12, 19, 23), end: local(2026, 12, 20, 2)),
            SleepInterval(stage: .deep, start: local(2026, 12, 20, 2), end: local(2026, 12, 20, 3)),
            SleepInterval(stage: .awake, start: local(2026, 12, 20, 3), end: local(2026, 12, 20, 3, 15)),
            SleepInterval(stage: .rem, start: local(2026, 12, 20, 3, 15), end: local(2026, 12, 20, 5)),
            // A nap after waking the same morning must not replace the night.
            SleepInterval(stage: .core, start: local(2026, 12, 20, 12), end: local(2026, 12, 20, 12, 30)),
        ]
        let rows = DailyHealthRows.rows(from: input, from: nil, now: local(2026, 12, 20, 20), calendar: calendar)
        let night = row(rows, "2026-12-20")
        XCTAssertEqual(night?["sleepMinutes"] as? Double, 345)
        XCTAssertEqual(night?["sleepDeepMinutes"] as? Double, 60)
        XCTAssertEqual(night?["sleepREMMinutes"] as? Double, 105)
        XCTAssertEqual(night?["sleepAwakeMinutes"] as? Double, 15)
        XCTAssertEqual(night?["sleepStart"] as? String, local(2026, 12, 19, 23).ISO8601Format())
        XCTAssertEqual(night?["sleepEnd"] as? String, local(2026, 12, 20, 5).ISO8601Format())
        XCTAssertNotNil(night?["sleepScore"] as? Double)
        XCTAssertEqual(row(rows, "2026-12-19")?["sleepMinutes"] as? Double, 40)
    }

    // MARK: Missing is not zero

    func testMissingValuesAreNullOrLeftOutNeverZero() {
        var input = DayRowInput()
        input.totals[.steps] = [local(2026, 12, 18): 5000, local(2026, 12, 20): 7000]
        input.totals[.dietaryEnergyKcal] = [local(2026, 12, 18): 0]
        input.samples[.hrvMs] = [DatedValue(date: local(2026, 12, 18, 4), value: 55), DatedValue(date: local(2026, 12, 20, 4), value: 0)]
        input.samples[.wristTemperatureC] = []
        let rows = DailyHealthRows.rows(from: input, from: nil, now: local(2026, 12, 20, 12), calendar: calendar)
        XCTAssertEqual(rows.count, 3)
        // Measured on another day in the window: null clears the server value.
        XCTAssertTrue(row(rows, "2026-12-20")?["hrvMs"] is NSNull)
        // The day in between has nothing at all and is still sent, with nulls.
        XCTAssertTrue(row(rows, "2026-12-19")?["steps"] is NSNull)
        XCTAssertTrue(row(rows, "2026-12-19")?["recoveryScore"] is NSNull)
        // Never measured in the window (maybe not readable): left out entirely.
        for key in ["wristTemperatureC", "dietaryEnergyKcal", "sleepMinutes", "bodyMassKg", "vo2Max", "sleepStart"] {
            XCTAssertTrue(rows.allSatisfy { $0[key] == nil }, key)
        }
        for row in rows {
            for (key, value) in row where key != "scoreVersion" {
                if let number = value as? Double { XCTAssertGreaterThan(number, 0, key) }
            }
            XCTAssertNoThrow(try JSONSerialization.data(withJSONObject: row))
        }
    }

    func testNothingReadSendsNothing() {
        XCTAssertTrue(DailyHealthRows.rows(from: DayRowInput(), from: local(2026, 11, 20), now: local(2026, 12, 20), calendar: calendar).isEmpty)
    }

    func testTodayWithoutAnyMeasurementIsNotSent() {
        var input = DayRowInput()
        input.totals[.steps] = [local(2026, 12, 18): 5000]
        let rows = DailyHealthRows.rows(from: input, from: nil, now: local(2026, 12, 20, 0, 5), calendar: calendar)
        // The empty day in between is sent to clear old values; empty today is not.
        XCTAssertEqual(rows.map { $0["date"] as? String }, ["2026-12-18", "2026-12-19"])
    }

    func testAFullHistoryIsSplitIntoSmallBatches() throws {
        var input = DayRowInput()
        let start = local(2020, 1, 1)
        for offset in 0..<2500 {
            let day = calendar.date(byAdding: .day, value: offset, to: start)!
            input.totals[.steps, default: [:]][day] = 8000
            input.totals[.activeEnergyKcal, default: [:]][day] = 512.25
            input.samples[.hrvMs, default: []].append(DatedValue(date: day.addingTimeInterval(4 * 3600), value: 55.5))
        }
        let now = calendar.date(byAdding: .day, value: 2499, to: start)!.addingTimeInterval(12 * 3600)
        let rows = DailyHealthRows.rows(from: input, from: nil, now: now, calendar: calendar)
        XCTAssertEqual(rows.count, 2500)
        let base: [String: Any] = ["profile": [:], "daily": [], "workouts": []]
        let batches = try APIClient.workoutBatches(rows, base: base, limit: APIClient.dayRowBatchLimit)
        XCTAssertGreaterThan(batches.count, 1)
        XCTAssertEqual(batches.reduce(0) { $0 + $1.count }, 2500)
        for batch in batches {
            XCTAssertLessThanOrEqual(try JSONSerialization.data(withJSONObject: batch).count, APIClient.dayRowBatchLimit)
        }
    }

    func testRowsStartAtTheWindowAndUseEarlierDaysOnlyForBaselines() {
        var input = DayRowInput()
        input.samples[.hrvMs] = (0..<50).map { DatedValue(date: local(2026, 12, 20 - $0, 4), value: 50 + Double($0 % 7)) }
        let rows = DailyHealthRows.rows(from: input, from: local(2026, 12, 14), now: local(2026, 12, 20, 9), calendar: calendar)
        XCTAssertEqual(rows.first?["date"] as? String, "2026-12-14")
        XCTAssertEqual(rows.count, 7)
        // A future-dated sample never produces a row beyond today.
        input.samples[.hrvMs]?.append(DatedValue(date: local(2026, 12, 25, 4), value: 50))
        XCTAssertEqual(DailyHealthRows.rows(from: input, from: local(2026, 12, 14), now: local(2026, 12, 20, 9), calendar: calendar).count, 7)
    }

    func testWindowGrowsAfterAGapSinceTheLastSync() {
        let now = local(2026, 12, 20, 9)
        XCTAssertEqual(DailyHealthRows.windowDays(lastSync: nil, now: now, calendar: calendar), 30)
        XCTAssertEqual(DailyHealthRows.windowDays(lastSync: local(2026, 12, 19, 8), now: now, calendar: calendar), 30)
        XCTAssertEqual(DailyHealthRows.windowDays(lastSync: local(2026, 10, 1, 8), now: now, calendar: calendar), 82)
    }

    // MARK: Scores

    func testUploadedScoresEqualTheAppsScoreHistory() {
        let input = seventyDaysOfReadings()
        let now = local(2026, 12, 20, 12)
        let days = DailyHealthRows.days(from: input, calendar: calendar)
        let rows = DailyHealthRows.rows(from: input, from: local(2026, 12, 7), now: now, calendar: calendar)
        let points = ScoreHistory.build(days: 14, endingOn: now, history: DailyHealthRows.baselineHistory(days), workouts: [], calendar: calendar)
        XCTAssertEqual(rows.count, 14)
        XCTAssertEqual(rows.map { ($0["recoveryScore"] as? Double).map(Int.init) }, points.map(\.recovery))
        XCTAssertGreaterThan(Set(points.compactMap(\.recovery)).count, 3)
    }

    /// On 8 December these readings give a weighted total of exactly 71.5, or 71.49999… when
    /// the parts are added in another order. The order is fixed, so it is always 72.
    func testAScoreOnTheRoundingEdgeIsAlwaysTheSame() {
        let history = DailyHealthRows.baselineHistory(DailyHealthRows.days(from: seventyDaysOfReadings(), calendar: calendar))
        for _ in 0..<50 {
            let points = ScoreHistory.build(days: 1, endingOn: local(2026, 12, 8, 12), history: history, workouts: [], calendar: calendar)
            XCTAssertEqual(points.map(\.recovery), [72])
        }
    }

    private func seventyDaysOfReadings() -> DayRowInput {
        var input = DayRowInput()
        for offset in 0..<70 {
            let day = calendar.date(byAdding: .day, value: -offset, to: local(2026, 12, 20))!
            let at = { (hour: Int, minute: Int) in self.calendar.date(byAdding: DateComponents(hour: hour, minute: minute), to: day)! }
            input.samples[.hrvMs, default: []].append(DatedValue(date: at(4, 0), value: 45 + Double((offset * 7) % 23)))
            input.samples[.restingHeartBpm, default: []].append(DatedValue(date: at(5, 0), value: 50 + Double((offset * 3) % 9)))
            input.samples[.respiratoryRate, default: []].append(DatedValue(date: at(4, 0), value: 14 + Double(offset % 3)))
            input.samples[.wristTemperatureC, default: []].append(DatedValue(date: at(7, 0), value: 35.5 + Double(offset % 5) / 10))
            guard offset % 6 != 0 else { continue } // some nights without sleep data
            input.sleep += [
                SleepInterval(stage: .core, start: at(-1, 0), end: at(3, offset % 40)),
                SleepInterval(stage: .deep, start: at(3, offset % 40), end: at(4, 30)),
                SleepInterval(stage: .awake, start: at(4, 30), end: at(4, 40)),
                SleepInterval(stage: .rem, start: at(4, 40), end: at(6, 30)),
            ]
        }
        return input
    }
}
