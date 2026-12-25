import XCTest

final class LiveWorkoutTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func json(state: String = "running", receivedSecondsAgo: Double) -> Data {
        let iso = { (d: Date) in d.ISO8601Format(.iso8601.year().month().day().time(includingFractionalSeconds: true).timeZone(separator: .omitted)) }
        // The server's clock runs an hour ahead of this Mac: only the difference between its own times counts.
        let server = now.addingTimeInterval(3600)
        return Data("""
        {"serverTime":"\(iso(server))","live":{"id":"w1","sport":"running","state":"\(state)","startedAt":"\(iso(server.addingTimeInterval(-600)))",
        "receivedAt":"\(iso(server.addingTimeInterval(-receivedSecondsAgo)))","elapsedSeconds":590,"heartRate":142,"distanceMeters":1800,
        "speedMetersPerSecond":2.9,"powerWatts":null,"cadence":null,"trail":[[52.1,5.1],[52.2,5.2]],"heartRates":[[100,140],[105,142]]}}
        """.utf8)
    }

    func testAFreshReportIsLiveAndItsClockKeepsCounting() throws {
        let live = try XCTUnwrap(LiveWorkout.decode(json(receivedSecondsAgo: 2), now: now))
        XCTAssertEqual(live.sport, .running)
        XCTAssertTrue(live.isLive(now: now))
        XCTAssertEqual(live.elapsed(now: now), 592, accuracy: 0.01)
        XCTAssertEqual(live.elapsed(now: now.addingTimeInterval(3)), 595, accuracy: 0.01)
        XCTAssertEqual(live.distanceKm, 1.8)
        XCTAssertEqual(live.paceSecondsPerKm!, 344.8, accuracy: 0.1)
        XCTAssertEqual(live.heartRates, [140, 142])
        XCTAssertEqual(live.trail.count, 2)
        XCTAssertNil(live.powerWatts)
    }

    func testSilenceMeansLostAndTheClockStops() throws {
        let live = try XCTUnwrap(LiveWorkout.decode(json(receivedSecondsAgo: 2), now: now))
        let later = now.addingTimeInterval(60)
        XCTAssertTrue(live.isLost(now: later))
        XCTAssertFalse(live.isLive(now: later))
        XCTAssertEqual(live.elapsed(now: later), 590)
        // Already old when it was fetched.
        XCTAssertTrue(try XCTUnwrap(LiveWorkout.decode(json(receivedSecondsAgo: 45), now: now)).isLost(now: now))
    }

    func testPausedAndEnded() throws {
        let paused = try XCTUnwrap(LiveWorkout.decode(json(state: "paused", receivedSecondsAgo: 2), now: now))
        XCTAssertEqual(paused.elapsed(now: now.addingTimeInterval(10)), 590)
        XCTAssertTrue(paused.isLive(now: now))
        let ended = try XCTUnwrap(LiveWorkout.decode(json(state: "ended", receivedSecondsAgo: 2), now: now))
        XCTAssertFalse(ended.isLive(now: now))
        XCTAssertFalse(ended.isLost(now: now.addingTimeInterval(600)))
        XCTAssertNil(try LiveWorkout.decode(Data(#"{"serverTime":"2026-12-25T10:00:00.000Z","live":null}"#.utf8)))
    }

    func testPagesSayWhenTheIPhoneHasBeenSilentForDays() {
        XCTAssertNil(SyncLine.staleSince(lastFromPhone: nil, now: now))
        XCTAssertNil(SyncLine.staleSince(lastFromPhone: now.addingTimeInterval(-47 * 3600), now: now))
        let since = now.addingTimeInterval(-4 * 86400)
        XCTAssertEqual(SyncLine.staleSince(lastFromPhone: since, now: now), since)
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC")!
        // 1 800 000 000 is Friday 15 January 2027, 08:00 UTC.
        XCTAssertEqual(SyncLine.staleTitle(now, calendar: utc), "No new data since Friday 15 January, 08:00")
    }

    func testSyncLineSaysLiveOnlyWhileDataStreamsIn() {
        let last = now.addingTimeInterval(-300)
        XCTAssertEqual(SyncLine.text(reachable: true, lastData: last, lastFromPhone: last, live: .streaming, now: now).0, "Live")
        XCTAssertTrue(SyncLine.text(reachable: true, lastData: last, lastFromPhone: last, live: .lost(since: now.addingTimeInterval(-90)), now: now).0.hasPrefix("iPhone not reachable · last data "))
        XCTAssertEqual(SyncLine.text(reachable: true, lastData: last, lastFromPhone: last, now: now).0, "Updated 5 min ago")
        // After a sync the line counts from the sync, also when it brought nothing new.
        XCTAssertEqual(SyncLine.text(reachable: true, lastData: last, lastFromPhone: last, lastChecked: now, now: now).0, "Synced just now")
        // Without a connection to the server nothing streams in, whatever was last known.
        XCTAssertTrue(SyncLine.text(reachable: false, lastData: last, lastFromPhone: last, live: .streaming, now: now).0.hasPrefix("Offline"))
    }
}
