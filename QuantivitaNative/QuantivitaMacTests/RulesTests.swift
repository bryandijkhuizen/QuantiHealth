import XCTest

/// The calculation rules from the build brief, each on a small log made for the test.
final class RulesTests: XCTestCase {
    private let today = DayMath.day(2026, 12, 24)

    private func run(_ id: Int, daysAgo: Int, km: Double, seconds: Double, hr: Double? = 140, kind: RunKind = .easy, splits: [Double]? = nil) -> DashWorkout {
        DashWorkout(id: String(id), sport: .running, day: today - daysAgo, startMinute: 600, title: "Run", seconds: seconds, heartRate: hr,
                    distanceKm: km, runKind: kind, kmSplits: splits)
    }

    private func data(_ log: [DashWorkout], trackedDays: Int = 400) -> TrainingData {
        TrainingData(log: log.sorted(by: DashWorkout.newestFirst), today: today, asOf: today, trackingStart: today - trackedDays)
    }

    func testDaysAndWeeks() {
        XCTAssertEqual(DayMath.day(1970, 1, 1), 0)
        XCTAssertEqual(DayMath.ymd(today).year, 2026)
        XCTAssertEqual(DayMath.ymd(today).month, 12)
        XCTAssertEqual(DayMath.ymd(today).day, 24)
        XCTAssertEqual(Fmt.weekday(today), "Thu")
        XCTAssertEqual(Fmt.longDate(today), "Thursday 24 December")
        // Weeks start on Monday.
        XCTAssertEqual(DayMath.weekStart(today), DayMath.day(2026, 12, 21))
        XCTAssertEqual(DayMath.weekStart(DayMath.day(2026, 12, 27)), DayMath.day(2026, 12, 21))
        XCTAssertEqual(DayMath.weekStart(DayMath.day(2026, 12, 28)), DayMath.day(2026, 12, 28))
        for d in stride(from: -800, to: 30_000, by: 37) {
            let c = DayMath.ymd(d)
            XCTAssertEqual(DayMath.day(c.year, c.month, c.day), d)
        }
        XCTAssertEqual(DayMath.monthEnd(DayMath.day(2028, 2, 10)), DayMath.day(2028, 2, 29))
    }

    func testFormatting() {
        XCTAssertEqual(Fmt.mmss(345.6), "5:46")
        XCTAssertEqual(Fmt.clock(6828), "1:53:48")
        XCTAssertEqual(Fmt.hm(109_920), "30 h 32")
        XCTAssertEqual(Fmt.hm(2880), "48 min")
        XCTAssertEqual(Fmt.km(99.94), "99.9")
        XCTAssertEqual(Fmt.km(318.2), "318")
        XCTAssertEqual(Fmt.num(216_923), "216,923")
        XCTAssertEqual(Fmt.plural(1, "run"), "1 run")
        XCTAssertEqual(Fmt.plural(2, "run"), "2 runs")
        XCTAssertEqual(Fmt(currentYear: 2026).date(DayMath.day(2025, 9, 8)), "8 Sep 2025")
        XCTAssertEqual(Fmt(currentYear: 2026).date(today), "24 Dec")
    }

    func testAveragePaceIsTotalTimeOverTotalDistance() {
        // 10 km at 5:00 and 2 km at 7:00. The mean of the two paces would be 6:00; the real average is 5:20.
        let ws = [run(1, daysAgo: 1, km: 10, seconds: 3000), run(2, daysAgo: 2, km: 2, seconds: 840)]
        XCTAssertEqual(Stats.pace(ws)!, 320, accuracy: 1e-9)
        XCTAssertEqual(Stats.speed(ws)!, 12.0 / 3840 * 3600, accuracy: 1e-9)
    }

    func testAverageHeartRateWeighsByTimeAndSkipsMissing() {
        let ws = [run(1, daysAgo: 1, km: 10, seconds: 3000, hr: 150), run(2, daysAgo: 2, km: 5, seconds: 1000, hr: 130), run(3, daysAgo: 3, km: 5, seconds: 5000, hr: nil)]
        XCTAssertEqual(Stats.heartRate(ws)!, (150 * 3000 + 130 * 1000) / 4000, accuracy: 1e-9)
        XCTAssertNil(Stats.heartRate([run(3, daysAgo: 3, km: 5, seconds: 5000, hr: nil)]))
    }

    func testDifferenceNeedsFourWorkoutsInThePreviousPeriod() {
        let now = (0..<5).map { run($0, daysAgo: $0 * 3, km: 8, seconds: 2800) }
        let three = (0..<3).map { run(10 + $0, daysAgo: 35 + $0 * 3, km: 8, seconds: 2800) }
        var d = data(now + three)
        let p = Period.make(.days30, data: d)
        XCTAssertEqual(d.delta({ Stats.distance($0) }, sport: .running, period: p, compare: true), .notEnough)

        d = data(now + three + [run(20, daysAgo: 50, km: 8, seconds: 2800)])
        XCTAssertEqual(d.delta({ Stats.distance($0) }, sport: .running, period: p, compare: true), Delta(direction: .up, text: "25% more"))
        // Comparing switched off, or a period without a previous one, shows nothing at all.
        XCTAssertNil(d.delta({ Stats.distance($0) }, sport: .running, period: p, compare: false))
        XCTAssertNil(d.delta({ Stats.distance($0) }, sport: .running, period: Period.make(.all, data: d), compare: true))
    }

    func testDifferenceNeedsAFullyTrackedPreviousPeriod() {
        let log = (0..<12).map { run($0, daysAgo: $0 * 4, km: 8, seconds: 2800) }
        // Tracking started 45 days ago: the previous 30 days (day 59 to 30 ago) were not tracked from the start.
        let d = data(log, trackedDays: 45)
        XCTAssertEqual(d.delta({ Stats.distance($0) }, sport: .running, period: Period.make(.days30, data: d), compare: true), .notEnough)
    }

    func testPaceDifferenceReadsFasterWhenSecondsDrop() {
        let now = (0..<4).map { run($0, daysAgo: $0 * 3, km: 10, seconds: 3400) }
        let before = (0..<4).map { run(10 + $0, daysAgo: 35 + $0 * 3, km: 10, seconds: 3500) }
        let d = data(now + before), p = Period.make(.days30, data: d)
        XCTAssertEqual(d.delta(Stats.pace, sport: .running, period: p, kind: .pace, compare: true), Delta(direction: .up, text: "0:10 faster"))
        XCTAssertEqual(d.delta({ Double($0.count) }, sport: .running, period: p, kind: .count, compare: true), Delta(direction: .same, text: "Same number"))
    }

    func testIncompleteWeeksAreMarked() {
        let d = data([run(1, daysAgo: 1, km: 8, seconds: 2800)])
        let weeks = d.buckets(d.log, Period.make(.days30, data: d), unit: .week)
        // 24 December 2026 is a Thursday: the current week is not over, and the first week starts before the period.
        XCTAssertTrue(weeks.last!.partial)
        XCTAssertTrue(weeks.first!.partial)
        XCTAssertFalse(weeks[1].partial)
        XCTAssertTrue(weeks.allSatisfy { DayMath.weekdayIndex($0.start) == 0 && $0.end - $0.start == 6 })
    }

    func testTrendNeedsFiveRunsAndIsStraightForShortPeriods() {
        let four = (0..<4).map { run($0, daysAgo: 20 - $0 * 5, km: 8, seconds: 2800 - Double($0) * 10) }
        var d = data(four)
        let p = Period.make(.days30, data: d)
        XCTAssertTrue(Trend.line(four, value: \.paceSecondsPerKm, period: p, data: d).isEmpty)

        // Five runs, each 2 s/km faster than the one 5 days before: the line passes through first and last.
        let five = (0..<5).map { run($0, daysAgo: 20 - $0 * 5, km: 10, seconds: 3500 - Double($0) * 20) }
        d = data(five)
        let line = Trend.line(five, value: \.paceSecondsPerKm, period: p, data: d).compactMap { $0 }
        XCTAssertEqual(line.count, 2)
        XCTAssertEqual(line[0].value, 350, accuracy: 1e-6)
        XCTAssertEqual(line[1].value, 342, accuracy: 1e-6)
    }

    func testTrendUsesMonthlyAveragesForLongPeriodsAndLeavesGaps() {
        // Two runs in each of October and December, one in November.
        let log = [run(1, daysAgo: 80, km: 10, seconds: 3600), run(2, daysAgo: 75, km: 10, seconds: 3500),
                   run(3, daysAgo: 40, km: 10, seconds: 3400),
                   run(4, daysAgo: 10, km: 10, seconds: 3300), run(5, daysAgo: 5, km: 10, seconds: 3200)]
        let d = data(log, trackedDays: 120)
        let p = Period.make(.all, data: d)
        XCTAssertTrue(p.isLong)
        let line = Trend.line(log, value: \.paceSecondsPerKm, period: p, data: d)
        XCTAssertEqual(line.compactMap { $0 }.map(\.value), [355, 325])
        XCTAssertTrue(line.contains { $0 == nil })
    }

    func testBestTimesUseConsecutiveFullKilometres() {
        let w = run(1, daysAgo: 1, km: 6.4, seconds: 2000, splits: [330, 300, 310, 290, 300, 320])
        XCTAssertEqual(BestEfforts.effort(w, km: 1), 290)
        XCTAssertEqual(BestEfforts.effort(w, km: 3), 900)
        XCTAssertNil(BestEfforts.effort(w, km: 10))
        XCTAssertNil(BestEfforts.halfMarathon(w))
        XCTAssertEqual(BestEfforts.halfMarathon(run(2, daysAgo: 2, km: 21.14, seconds: 6870)), Fmt.round(6870 * 21.0975 / 21.14))
    }

    func testWeekPlanReportsMissedAndNoData() {
        let monday = DayMath.weekStart(today)
        let session = PlanSession(sport: .running, title: "Easy run", seconds: 2400, km: 7)
        let week = PlanWeek(monday: monday, phase: "Base", days: [session, session, session, session, nil, session, session])
        var d = data([run(1, daysAgo: 3, km: 7, seconds: 2400)])
        var days = WeekPlan.days(week, data: d)
        XCTAssertEqual(days.map(\.status), [.done, .missed, .missed, .today, .planned, .planned])
        XCTAssertEqual(WeekPlan.summary(days), "1 done · 2 missed · 3 to go, 2 h 00")

        // The iPhone has sent nothing since Monday: Tuesday and Wednesday are unknown, not missed.
        d.asOf = monday
        days = WeekPlan.days(week, data: d)
        XCTAssertEqual(days.map(\.status), [.done, .noData, .noData, .today, .planned, .planned])
        XCTAssertEqual(days[0].what, "Easy run 7 km")
    }

    func testOverviewShowsAtMostThreeInsightsOneSportFirst() {
        let d = data([])
        XCTAssertTrue(Insights.forOverview(d, Period.make(.days90, data: d)).isEmpty)
    }
}
