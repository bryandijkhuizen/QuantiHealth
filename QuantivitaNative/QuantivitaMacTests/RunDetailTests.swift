import XCTest

final class RunDetailTests: XCTestCase {
    private func run(_ id: String, day: Day, km: Double, seconds: Double, hr: Double? = 140, kind: RunKind = .easy, splits: [Double]? = nil) -> DashWorkout {
        DashWorkout(id: id, sport: .running, day: day, startMinute: 480, title: id, seconds: seconds, heartRate: hr, distanceKm: km, runKind: kind, kmSplits: splits)
    }

    func testSegmentsPerKilometreAndTheRest() {
        let w = run("r", day: 100, km: 3.5, seconds: 1230, splits: [340, 350, 360])
        // Heart rate once a minute: 130 in the first kilometre, 150 after.
        let beats = stride(from: 0.0, through: 1230, by: 60).map { WorkoutDetail.Beat(second: $0, bpm: $0 <= 340 ? 130 : 150) }
        let segments = RunDetail.segments(w, WorkoutDetail(heartRate: beats))
        XCTAssertEqual(segments.map(\.label), ["1", "2", "3", "3.50"])
        XCTAssertEqual(segments.map(\.paceSecondsPerKm), [340, 350, 360, 360])
        XCTAssertEqual(segments[0].heartRate, 130)
        XCTAssertEqual(segments[2].heartRate, 150)
        // No route: the height is unknown, not zero.
        XCTAssertNil(segments[0].heightChange)
        // Without detail only the pace is known.
        XCTAssertNil(RunDetail.segments(w, nil)[0].heartRate)
        XCTAssertEqual(RunDetail.segments(run("none", day: 1, km: 0.6, seconds: 200), nil), [KmSegment(label: "0.60", startKm: 0, endKm: 0.6, seconds: 200, paceSecondsPerKm: 200 / 0.6)])
    }

    func testHeightFollowsTheRoute() {
        let w = run("r", day: 100, km: 2, seconds: 700, splits: [350, 350])
        // Three points, equally far apart: 10 m, 30 m, 20 m.
        let route = [(0.0, 10.0), (0.001, 30.0), (0.002, 20.0)].map { WorkoutDetail.RoutePoint(latitude: $0.0, longitude: 5, altitude: $0.1) }
        let segments = RunDetail.segments(w, WorkoutDetail(route: route))
        XCTAssertEqual(segments[0].heightChange!, 20, accuracy: 0.01)
        XCTAssertEqual(segments[1].heightChange!, -10, accuracy: 0.01)
        XCTAssertEqual(RunDetail.distance(route[0], route[1]), 111.19, accuracy: 0.1)
    }

    func testSimilarRunsAreEarlierSameKindAndCloseInDistance() {
        let this = run("this", day: 100, km: 8, seconds: 2760, hr: 141)
        let log = [
            run("later", day: 101, km: 8, seconds: 2800), this,
            run("a", day: 90, km: 8.4, seconds: 2940), run("b", day: 80, km: 7.5, seconds: 2640), run("c", day: 70, km: 9.2, seconds: 3200),
            run("far", day: 60, km: 9.3, seconds: 3300), run("tempo", day: 50, km: 8, seconds: 2500, kind: .quality),
        ]
        let similar = RunDetail.similar(this, in: log)
        XCTAssertEqual(similar.map(\.id), ["a", "b", "c"])
        // 345 s/km against an average of 350: 0:05 faster, at one beat higher, which counts as the same.
        XCTAssertEqual(RunDetail.comparison(this, similar: similar),
                       "This run was 0:05 /km faster than the average of 3 earlier easy runs between 7.5 and 9.2 km, at about the same heart rate.")
        XCTAssertEqual(RunDetail.comparison(this, similar: Array(similar.prefix(2))), "Not enough data yet for a comparison.")
        XCTAssertNil(RunDetail.comparison(this, similar: []))
        var silent = this; silent.heartRate = nil
        XCTAssertTrue(RunDetail.comparison(silent, similar: similar)!.hasSuffix("9.2 km. Heart rate was not recorded."))
    }

    func testDetailFromTheServer() throws {
        let detail = try WorkoutDetail.decode(Data(#"{"id":"x","heartRate":[[0,118],[30,131]],"route":[[52.1,5.1,4.5],[52.2,5.2,null]],"routeSource":"apple"}"#.utf8))
        XCTAssertEqual(detail.heartRate, [.init(second: 0, bpm: 118), .init(second: 30, bpm: 131)])
        XCTAssertEqual(detail.route[1], .init(latitude: 52.2, longitude: 5.2, altitude: nil))
        XCTAssertFalse(detail.isSample)
        XCTAssertEqual(try WorkoutDetail.decode(Data("{}".utf8)), WorkoutDetail())
    }

    func testPlanProgressAndWeekNumber() {
        let sessions: [PlanSession?] = [PlanSession(sport: .strength, title: "Upper body", seconds: 3600), PlanSession(sport: .running, title: "Easy run", seconds: 2400, km: 7),
                                        nil, PlanSession(sport: .running, title: "Tempo run", seconds: 2700, km: 8), nil, nil, nil]
        let monday = DayMath.day(2026, 12, 21)
        let done = DashWorkout(id: "run", sport: .running, day: monday + 1, startMinute: 480, title: "Easy run", seconds: 2465, distanceKm: 7.1)
        let data = TrainingData(log: [done], today: monday + 3, asOf: monday + 3, trackingStart: monday - 100)
        let week = PlanWeek(monday: monday, phase: "Base", days: sessions)
        let progress = PlanStats.progress(WeekPlan.days(week, data: data))
        XCTAssertEqual(progress.map(\.sport), [.strength, .running])
        XCTAssertEqual(progress[1], .init(sport: .running, plannedSeconds: 5100, doneSeconds: 2465, sessions: 2, doneSessions: 1))
        XCTAssertEqual(progress[0].doneSeconds, 0)
        XCTAssertEqual(PlanStats.seconds(week), 8700)

        let goal = PlanGoal(name: "Half marathon", raceDay: monday + 118, targetSeconds: 6600, startDay: monday, phases: [.init(name: "Base", weeks: 4), .init(name: "Build", weeks: 6)])
        XCTAssertEqual(PlanStats.weekNumber(goal, today: monday + 3), 1)
        XCTAssertEqual(PlanStats.weekNumber(goal, today: monday + 7), 2)
        XCTAssertNil(PlanStats.weekNumber(goal, today: monday - 1))
        XCTAssertNil(PlanStats.weekNumber(goal, today: monday + 70))
        // No half marathon was run yet: there is nothing to compare the goal with.
        XCTAssertNil(PlanStats.gap(goal, data: data))
    }
}
