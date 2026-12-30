import XCTest

/// Reading what the server sends, and the sync line under the sidebar.
final class ServerDashboardTests: XCTestCase {
    private var calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/Amsterdam")!
        return c
    }()

    private func date(_ text: String) -> Date { try! Date(text, strategy: .iso8601) }

    private let json = """
    {"revision":"r1","serverTime":"2026-12-24T12:00:00.000Z","timeZone":"Europe/Amsterdam",
     "workouts":[
      {"id":"run-2","sourceIds":["run-2","strava-9"],"sport":"running","title":"Easy run","startTime":"2026-12-22T07:00:00.000Z","localDate":"2026-12-22","startMinute":480,
       "seconds":2465,"distanceKm":7.17,"heartRate":139,"climbMeters":null,"zoneSeconds":[0,1800,665,0,0],"kmSplits":[340,345,350,341,338,344,342],
       "powerWatts":null,"normalizedPowerWatts":null,"cadence":null,"strength":null,"sources":["Apple Watch"],"strava":true,"runKind":"easy","runKindSource":"plan"},
      {"id":"gym","sourceIds":["gym"],"sport":"strength","title":"Upper body","startTime":"2026-12-21T17:00:00.000Z","localDate":"2026-12-21","startMinute":1080,
       "seconds":3840,"distanceKm":null,"heartRate":null,"climbMeters":null,"zoneSeconds":null,"kmSplits":null,"powerWatts":null,"normalizedPowerWatts":null,"cadence":null,
       "strength":{"sets":20,"volumeKg":8250,"exercises":[{"name":"Bench press","muscle":"Chest","sets":4,"reps":6,"kg":70,"estimatedMax":84},{"name":"Pushups","muscle":"Chest","sets":2,"reps":20,"kg":null,"estimatedMax":null}]},"sources":["progressa"],"strava":false},
      {"id":"vitaskate-1","sourceIds":["hk","vitaskate-1"],"sport":"skating","title":"Ice skating","startTime":"2026-12-20T12:40:00.000Z","localDate":"2026-12-20","startMinute":820,
       "seconds":3317,"distanceKm":22.8,"heartRate":138,"climbMeters":null,"zoneSeconds":null,"kmSplits":null,"powerWatts":null,"normalizedPowerWatts":null,"cadence":null,"indoor":null,"strength":null,
       "onIce":true,"lapMeters":400,"lapSeconds":[46.2,44.4,45.1],"bestLapSeconds":44.4,"sources":["Vitaskate","Apple Watch"],"strava":false,"vitaskate":true},
      {"id":"walk","sourceIds":["walk"],"sport":"other","title":"Walking","startTime":"2026-12-20T10:00:00.000Z","localDate":"2026-12-20","startMinute":660,
       "seconds":1800,"distanceKm":2.5,"heartRate":95,"climbMeters":null,"zoneSeconds":null,"kmSplits":null,"powerWatts":null,"normalizedPowerWatts":null,"cadence":null,"strength":null,"sources":["Apple Watch"],"strava":false}
     ],
     "days":[{"date":"2026-12-23","computedAt":null,"steps":9100,"restingHeartBpm":51},{"date":"2026-12-24","computedAt":"2026-12-24T11:40:00.000Z","steps":6412,"activeEnergyKcal":486,"restingHeartBpm":50}],
     "plan":[{"date":"2026-12-22","sport":"running","title":"Easy run","seconds":2400,"km":7},{"date":"2026-12-23","sport":"cycling","title":"Indoor ride","seconds":null,"km":null},
             {"date":"2026-12-26","sport":"running","title":"Long run","seconds":5400,"km":14}],
     "zones":[{"zone":1,"minBpm":null,"maxBpm":124},{"zone":2,"minBpm":125,"maxBpm":143},{"zone":5,"minBpm":173,"maxBpm":null}],
     "sources":{"iphone":{"connected":true,"lastReceivedAt":"2026-12-24T11:40:00.000Z"},"watch":{"connected":true,"lastReceivedAt":"2026-12-22T07:41:05.000Z"},
                "strava":{"connected":false,"lastReceivedAt":null},"progressa":{"connected":true,"lastReceivedAt":"2026-12-21T18:04:00.000Z"}}}
    """

    func testServerRowsBecomeTheDashboard() throws {
        let server = try ServerDashboard.decode(Data(json.utf8))
        let dashboard = server.dashboard(now: date("2026-12-24T12:00:00Z"), calendar: calendar, newIDs: ["run-2"])
        let data = dashboard.data
        // A sport the dashboard has no page for is left out, not counted somewhere else.
        XCTAssertEqual(data.log.map(\.id), ["run-2", "gym", "vitaskate-1"])
        XCTAssertEqual(data.today, DayMath.day(2026, 12, 24))
        XCTAssertEqual(data.asOf, data.today)
        XCTAssertEqual(data.trackingStart, DayMath.day(2026, 12, 20))
        XCTAssertEqual(data.log[2].onIce, true)
        XCTAssertEqual(data.log[2].bestLapSeconds, 44.4)
        XCTAssertEqual(data.log[2].lapSeconds?.count, 3)
        // Not known whether the run's sport has an indoor flag: it stays nil, never false.
        XCTAssertNil(data.log[0].indoor)

        let run = data.log[0]
        XCTAssertEqual(run.day, DayMath.day(2026, 12, 22))
        XCTAssertEqual(run.runKind, .easy)
        XCTAssertEqual(run.kmSplits?.count, 7)
        XCTAssertTrue(run.isNew)
        XCTAssertEqual(BestEfforts.effort(run, km: 5), 340 + 345 + 350 + 341 + 338)

        let gym = data.log[1]
        // Not measured stays nil: a strength session has no distance and here no heart rate.
        XCTAssertNil(gym.distanceKm)
        XCTAssertNil(gym.heartRate)
        XCTAssertEqual(gym.volumeKg, 8250)
        XCTAssertEqual(gym.estimatedMax(of: "Bench press"), 84)
        // Push-ups have no weight: their sets count for the muscle group, but there is no 1RM.
        XCTAssertEqual(gym.exercises?.filter { $0.muscle == "Chest" }.reduce(0) { $0 + $1.sets }, 6)
        XCTAssertNil(gym.estimatedMax(of: "Pushups"))
        XCTAssertEqual(StrengthStats.lifts([gym]).map(\.bodyweight), [false, true])

        XCTAssertEqual(dashboard.today.steps, 6412)
        XCTAssertEqual(dashboard.today.energyKcal, 486)
        XCTAssertNil(dashboard.today.heartRate)
        XCTAssertEqual(dashboard.zones, [HeartZone(name: "Z1", range: "under 125"), HeartZone(name: "Z2", range: "125–143"), HeartZone(name: "Z5", range: "over 172")])
        XCTAssertEqual(dashboard.sources.map(\.name), ["Apple Watch", "Apple Health", "Strava", "Progressa", "Vitaplate", "Vitaskate"])
        XCTAssertEqual(dashboard.sources[2].connected, false)

        // Resting heart rate was measured today, but two days are too few to call anything normal.
        let resting = try XCTUnwrap(dashboard.health.first { $0.label == "Resting HR" })
        XCTAssertEqual(resting.value, "50")
        XCTAssertNil(resting.normal)
        XCTAssertNil(dashboard.health.first { $0.label == "Sleep" })
    }

    func testThisWeekComesFromThePlan() throws {
        let server = try ServerDashboard.decode(Data(json.utf8))
        let dashboard = server.dashboard(now: date("2026-12-24T12:00:00Z"), calendar: calendar)
        let week = try XCTUnwrap(dashboard.plan.first { $0.monday == DayMath.day(2026, 12, 21) })
        let days = WeekPlan.days(week, data: dashboard.data)
        XCTAssertEqual(days.map(\.status), [.done, .missed, .planned])
        XCTAssertEqual(WeekPlan.summary(days), "1 done · 1 missed · 1 to go, 1 h 30")
    }

    func testDaysAfterTheLastPhoneSyncAreUnknownNotMissed() throws {
        var server = try ServerDashboard.decode(Data(json.utf8))
        server.sources.iphone.lastReceivedAt = "2026-12-22T20:00:00.000Z"
        let dashboard = server.dashboard(now: date("2026-12-24T12:00:00Z"), calendar: calendar)
        XCTAssertEqual(dashboard.data.asOf, DayMath.day(2026, 12, 22))
        let week = try XCTUnwrap(dashboard.plan.first)
        XCTAssertEqual(WeekPlan.days(week, data: dashboard.data).map(\.status), [.done, .noData, .planned])
    }

    func testNormalRangeNeedsTwoWeeks() {
        XCTAssertNil(NormalRange.of(Array(repeating: 50, count: 13)))
        let range = NormalRange.of((1...21).map(Double.init))!
        XCTAssertEqual(range.lowerBound, 4, accuracy: 1e-9)
        XCTAssertEqual(range.upperBound, 18, accuracy: 1e-9)
    }

    func testSyncLine() {
        let now = date("2026-12-24T12:00:00Z")
        func line(_ reachable: Bool, _ last: String?, _ phone: String?) -> String {
            SyncLine.text(reachable: reachable, lastData: last.map(date), lastFromPhone: phone.map(date), now: now, calendar: calendar).0
        }
        XCTAssertEqual(line(true, "2026-12-24T11:59:40Z", "2026-12-24T11:59:40Z"), "Updated just now")
        XCTAssertEqual(line(true, "2026-12-24T11:58:00Z", "2026-12-24T11:58:00Z"), "Updated 2 min ago")
        XCTAssertEqual(line(true, "2026-12-24T09:00:00Z", "2026-12-24T09:00:00Z"), "Updated 3 h ago")
        // The connection to the server is gone: say so, with the time of the last data.
        XCTAssertEqual(line(false, "2026-12-24T11:58:00Z", "2026-12-24T11:58:00Z"), "Offline · last data 12:58")
        // The server answers, but the iPhone has been silent for more than a day.
        XCTAssertEqual(line(true, "2026-12-24T08:00:00Z", "2026-12-20T20:40:00Z"), "iPhone not reachable · last data 20 Dec, 21:40")
        XCTAssertEqual(line(true, nil, nil), "Connected · no data yet")
    }
}
