import XCTest
@testable import QuantivitaNative

/// What an older version can leave behind on a device: plan changes that never reached the
/// server, and a strength workout that was still running. The fixtures are frozen copies of what
/// that version wrote.
final class PlanHandoffTests: XCTestCase {
    private var directory: URL!
    private let now = ISO8601DateFormatter().date(from: "2026-12-30T12:00:00Z")!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: directory) }

    // 820152000 = 2026-12-28T12:00:00Z, 820497600 = 2027-01-01T12:00:00Z (seconds since 2001).
    private let local = """
    {"plans":[{"id":"P1","name":"Upper","revision":3,"createdAt":820152000,"reviewedAt":820152000,"days":[{"id":"D1","week":1,"index":0,"name":"Upper","exercises":[]}]}],
     "sessions":[{"id":"S1","date":820497600,"weekNumber":1,"source":{"plan":{"planId":"P1","dayId":"D1"}}},
                 {"id":"S-local","date":820497600,"weekNumber":1,"source":{"plan":{"planId":"P1","dayId":"D1"}}}],
     "templates":[{"id":"T-local","name":"Mine","createdAt":820152000}],
     "proposals":[{"id":"X","planId":"P1","createdAt":820152000}],
     "deletedPlanIds":["P-old"],"assistantMaySchedule":false}
    """
    private let server = """
    {"revision":9,"plans":[{"id":"P1","name":"Upper","revision":3,"days":[]}],
     "sessions":[{"id":"S1","date":"2027-01-02T12:00:00.000Z"},{"id":"S-progressa","date":"2027-01-03T12:00:00Z"}],
     "templates":[{"id":"T-server","name":"Theirs"}],"proposals":[],"assistantMaySchedule":true}
    """

    private func write(_ json: String, to handoff: PlanHandoff) throws -> URL {
        let url = handoff.fileURL(accountId: "acc")
        try Data(json.utf8).write(to: url)
        return url
    }

    func testTheFileNameMatchesTheOneOlderVersionsUsed() {
        XCTAssertEqual(PlanHandoff(directory: directory).fileURL(accountId: "abc").lastPathComponent,
                       "training-plans-ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad.json")
    }

    func testUploadsLocalPlansWithoutOverwritingWhatProgressaScheduled() async throws {
        let handoff = PlanHandoff(directory: directory)
        let file = try write(local, to: handoff)
        var uploaded: [String: Any] = [:]
        let outcome = try await handoff.run(accountId: "acc", api: .init(
            fetch: { Data(self.server.utf8) },
            upload: { uploaded = try JSONSerialization.jsonObject(with: $0) as! [String: Any] }
        ), now: now)

        let plan = try XCTUnwrap((uploaded["plans"] as? [[String: Any]])?.first)
        XCTAssertEqual(plan["createdAt"] as? String, "2026-12-28T12:00:00Z")
        XCTAssertEqual(plan["revision"] as? Int, 3)
        let sessions = try XCTUnwrap(uploaded["sessions"] as? [[String: Any]])
        XCTAssertEqual(sessions.compactMap { $0["id"] as? String }, ["S1", "S-progressa", "S-local"])
        XCTAssertEqual(sessions[0]["date"] as? String, "2027-01-02T12:00:00.000Z", "the server's date wins")
        XCTAssertEqual(sessions[2]["date"] as? String, "2027-01-01T12:00:00Z")
        XCTAssertEqual((uploaded["templates"] as? [[String: Any]])?.compactMap { $0["id"] as? String }, ["T-server", "T-local"])
        XCTAssertEqual(uploaded["deletedPlanIds"] as? [String], ["P-old"])
        XCTAssertNil(uploaded["proposals"])
        XCTAssertNil(uploaded["assistantMaySchedule"], "the server keeps its own setting")
        XCTAssertEqual(outcome, .init(calendarDiffers: true))
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
    }

    func testKeepsTheFileWhenTheServerCannotBeReachedOrRefuses() async throws {
        let handoff = PlanHandoff(directory: directory)
        let file = try write(local, to: handoff)
        for api in [
            PlanHandoff.API(fetch: { throw URLError(.notConnectedToInternet) }, upload: { _ in XCTFail("must not upload") }),
            PlanHandoff.API(fetch: { Data(self.server.utf8) }, upload: { _ in throw URLError(.timedOut) }),
        ] {
            do { _ = try await handoff.run(accountId: "acc", api: api, now: now); XCTFail("expected an error") } catch {}
            XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), local)
        }
    }

    func testKeepsAFileItCannotRead() async throws {
        let handoff = PlanHandoff(directory: directory)
        let file = try write("not json", to: handoff)
        let api = PlanHandoff.API(fetch: { XCTFail("must not fetch"); return Data() }, upload: { _ in XCTFail("must not upload") })
        do { _ = try await handoff.run(accountId: "acc", api: api); XCTFail("expected an error") } catch {}
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
    }

    func testAnEmptyLibraryGoesWithoutARequestAndOtherAccountsAreLeftAlone() async throws {
        let handoff = PlanHandoff(directory: directory)
        let file = try write(#"{"plans":[],"sessions":[],"templates":[]}"#, to: handoff)
        let api = PlanHandoff.API(fetch: { XCTFail("must not fetch"); return Data() }, upload: { _ in XCTFail("must not upload") })
        let other = try await handoff.run(accountId: "someone-else", api: api)
        XCTAssertNil(other)
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
        let outcome = try await handoff.run(accountId: "acc", api: api)
        XCTAssertNil(outcome)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
    }

    func testTheSameCalendarNeedsNoMessage() {
        let sessions: [[String: Any]] = [["id": "S1", "date": "2027-01-01T12:00:00Z"]]
        let old: [String: Any] = ["sessions": [["id": "S1", "date": 820497600.0], ["id": "past", "date": 0.0]]]
        XCTAssertFalse(PlanHandoff.merge(local: old, server: ["sessions": sessions], now: now).outcome.calendarDiffers)
    }
}

@MainActor
final class TrainingHandoffTests: XCTestCase {
    private var defaults: UserDefaults!
    private let suite = "TrainingHandoffTests"
    private let saved = "11111111-1111-1111-1111-111111111111"
    private let typed = "22222222-2222-2222-2222-222222222222"
    private let empty = "33333333-3333-3333-3333-333333333333"

    override func setUp() async throws {
        defaults = UserDefaults(suiteName: suite)
        defaults.removePersistentDomain(forName: suite)
        let json = """
        {"workout":{"id":"W1","title":"Push day","start_time":"2026-12-30T10:00:00Z","created_at":"2026-12-30T10:00:00Z"},
         "startedAt":820317600,"restEndDate":820317700,
         "exercises":[{"id":"B1","exerciseId":"E1","name":"Bench Press","weightType":"external","muscleGroup":"Chest","previousSets":["80 × 8"],
           "sets":[{"id":"\(saved)","serverId":"row-1","weightKg":80,"reps":8,"rir":2,"isWarmup":false},
                   {"id":"\(typed)","weightKg":82.5,"reps":6,"isWarmup":false},
                   {"id":"\(empty)","weightKg":0,"reps":0,"isWarmup":false}]}]}
        """
        defaults.set(Data(json.utf8), forKey: TrainingHandoff.snapshotKey)
    }

    override func tearDown() async throws { defaults.removePersistentDomain(forName: suite) }

    func testReadsAWorkoutLeftByAnOlderVersion() throws {
        let leftover = try XCTUnwrap(TrainingHandoff(defaults: defaults).leftover)
        XCTAssertEqual(leftover.workout.id, "W1")
        XCTAssertEqual(leftover.startedAt, Date(timeIntervalSinceReferenceDate: 820317600))
        XCTAssertEqual(leftover.savedSetCount, 1)
        XCTAssertEqual(leftover.unsaved.map(\.entry.id.uuidString), [typed], "an empty set is not offered")
    }

    func testASavedSetStaysSavedAfterARelaunch() throws {
        TrainingHandoff(defaults: defaults).markSaved(UUID(uuidString: typed)!)
        let leftover = try XCTUnwrap(TrainingHandoff(defaults: defaults).leftover)
        XCTAssertEqual(leftover.savedSetCount, 2)
        XCTAssertTrue(leftover.unsaved.isEmpty)
    }

    func testAWatchSetStillOnItsWayIsAddedOnce() throws {
        let handoff = TrainingHandoff(defaults: defaults)
        let payload: [String: Any] = ["clientId": UUID().uuidString, "workoutId": "W1", "exerciseId": "E1", "weightKg": 85, "reps": 5]
        let set = try XCTUnwrap(WatchLoggedSet(event: ["kind": "setLogged", "payload": payload]))
        handoff.add(set)
        handoff.add(set)
        XCTAssertEqual(handoff.leftover?.unsaved.map(\.entry.weightKg), [82.5, 85])
        var other = set
        other.clientId = UUID(); other.workoutId = "W2"
        handoff.add(other)
        XCTAssertEqual(handoff.leftover?.unsaved.count, 2)
        XCTAssertNil(WatchLoggedSet(event: ["kind": "workoutFinished", "payload": payload]))
    }

    func testClearingRemovesTheSavedState() {
        TrainingHandoff(defaults: defaults).clear()
        XCTAssertNil(TrainingHandoff(defaults: defaults).leftover)
    }
}
