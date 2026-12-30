import XCTest
@testable import ProgressaNative

@MainActor
final class LiveWorkoutTests: XCTestCase {
    private let defaults = UserDefaults(suiteName: "live-\(UUID())")!
    private let start = Date(timeIntervalSince1970: 1_750_000_000)

    private func workout(_ id: String = "w", from: Date, to: Date? = nil, kg: Double = 60) -> ProgressaWorkout {
        ProgressaWorkout(id: id, title: "Push", createdAt: from, exercises: [
            ProgressaExercise(id: "block", exerciseId: "bench", name: "Bench", sets: [ProgressaWorkoutSet(id: "one", weightKg: kg, reps: 8, isWarmup: false)]),
        ], startedAt: from, endedAt: to)
    }

    // MARK: Apple Health

    private func candidate(_ from: TimeInterval, _ to: TimeInterval, strength: Bool = true, own: Bool = false) -> StrengthHealthPlan.Candidate {
        .init(uuid: UUID(), start: start.addingTimeInterval(from), end: start.addingTimeInterval(to), isStrength: strength, isOwn: own)
    }

    func testAWatchRecordingOfTheSameWorkoutIsLinkedAndNotWrittenAgain() {
        let end = start.addingTimeInterval(3_600)
        let watch = candidate(120, 3_500), own = candidate(0, 3_600, own: true), run = candidate(0, 3_600, strength: false), short = candidate(0, 300)
        XCTAssertEqual(StrengthHealthPlan.decide(start: start, end: end, candidates: [own, watch]), .link(watch.uuid))
        XCTAssertEqual(StrengthHealthPlan.decide(start: start, end: end, candidates: [own, run]), .keep(own.uuid))
        XCTAssertEqual(StrengthHealthPlan.decide(start: start, end: end, candidates: [run, short]), .write)
        XCTAssertEqual(StrengthHealthPlan.decide(start: start, end: end.addingTimeInterval(-600), candidates: [own]), .write, "new times")
    }

    func testAWatchRecordingThatArrivesLaterIsLinkedOnce() async {
        let store = FakeHealthStore()
        var now = start.addingTimeInterval(3_600)
        let sync = StrengthHealthSync(store: store, defaults: defaults, now: { now })
        var links: [String] = []
        sync.link = { _, id, _ in links.append(id); return true }
        let done = workout(from: start, to: start.addingTimeInterval(3_600))

        await sync.finished(done)
        XCTAssertEqual(store.synced, ["w"])
        store.other = ProgressaHealthSession(workoutUUID: UUID(), start: start, end: now, activityType: "Strength Training", calories: nil, distanceMeters: nil)
        await sync.recheck([done]); await sync.recheck([done])
        XCTAssertEqual(links, ["w"])

        now += 50 * 3_600
        await sync.recheck([done])
        XCTAssertEqual(store.synced.count, 3, "after two days it is left alone")
    }

    func testOlderWorkoutsAndADisabledSettingNeverTouchAppleHealth() async {
        let store = FakeHealthStore()
        let sync = StrengthHealthSync(store: store, defaults: defaults)
        await sync.timesChanged(workout(from: start, to: start.addingTimeInterval(60)))
        sync.isEnabled = false
        await sync.finished(workout(from: start, to: start.addingTimeInterval(60)))
        await sync.removed(workoutId: "w")
        XCTAssertTrue(store.synced.isEmpty && store.removed.isEmpty)
    }

    // MARK: Finishing

    func testFinishingKeepsOneRealDurationAndStopsTheRest() async throws {
        let store = FakeHealthStore(), alerts = FakeAlerts()
        let live = LiveWorkoutModel(defaults: defaults, alerts: alerts, heartRateSource: FakeHeartRate(), healthStore: store, outdoor: OutdoorSession(usesGPS: false))
        let service = FakeWorkoutService()
        let model = ProgressaModel(workoutService: service, workoutCache: WorkoutCache(directory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)), live: live)
        model.session = ProgressaSession(accessToken: "a", refreshToken: "r", userId: "u", expiresAt: .distantFuture)
        let began = Date.now.addingTimeInterval(-3_000)
        model.workouts = [workout(from: began)]
        live.rest.start(seconds: 90)
        let end = began.addingTimeInterval(2_400)

        service.error = URLError(.notConnectedToInternet)
        let problem = await live.finish("w", at: end)
        XCTAssertNotNil(problem)
        XCTAssertNil(model.message, "shown on the finish screen, not in a second alert")
        XCTAssertNotNil(model.activeWorkout)

        service.error = nil
        let second = await live.finish("w", at: end)
        XCTAssertNil(second)
        XCTAssertNil(model.activeWorkout)
        XCTAssertNil(live.rest.countdown)
        XCTAssertEqual(model.workouts.first?.endedAt, end)
        for _ in 0..<50 where store.synced.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(store.synced, ["w"])
        XCTAssertEqual(store.lastDuration, 2_400)
    }

    func testTheRestStartsAfterASetOnlyWhenAsked() async {
        let live = LiveWorkoutModel(defaults: defaults, alerts: FakeAlerts(), heartRateSource: FakeHeartRate(), healthStore: FakeHealthStore(), outdoor: OutdoorSession(usesGPS: false))
        live.sets.onSetLogged()
        XCTAssertNil(live.rest.countdown)
        live.rest.settings.startsAfterSet = true
        live.sets.onSetLogged()
        XCTAssertNotNil(live.rest.countdown)
    }

    func testOnlyHeavierThanEverIsARecord() {
        func stat(_ id: String, _ kg: Double, _ date: Date) -> ProgressaSetStat {
            .init(id: UUID().uuidString, workoutId: id, exerciseId: "bench", exerciseName: "Bench", weightType: .standard, weightKg: kg, reps: 5, createdAt: date, workoutCreatedAt: nil)
        }
        let now = workout(from: start, kg: 60), before = start.addingTimeInterval(-86_400)
        func records(_ history: [ProgressaSetStat]) -> [WorkoutSummary.Record] {
            WorkoutSummary(workout: now, endedAt: start.addingTimeInterval(1_800), history: history).records
        }
        XCTAssertEqual(records([]), [], "a first time is not a record")
        XCTAssertEqual(records([stat("old", 60, before)]), [])
        XCTAssertEqual(records([stat("old", 57.5, before), stat("w", 60, start)]).map(\.weightKg), [60])
    }

    // MARK: Live Activity

    func testThePausedLiveActivityStandsStillAndContinuesWhereItWas() {
        var track = OutdoorTrack(startedAt: start)
        track.pause(at: start.addingTimeInterval(100))
        let now = start.addingTimeInterval(400)
        let paused = LiveActivityItem.outdoor(id: "o", activity: .run, track: track, isPaused: true, heartRate: nil, now: now)
        XCTAssertEqual(paused.pausedElapsed, 100)
        track.resume(at: now)
        let resumed = LiveActivityItem.outdoor(id: "o", activity: .run, track: track, isPaused: false, heartRate: nil, now: now)
        XCTAssertNil(resumed.pausedElapsed)
        XCTAssertEqual(now.timeIntervalSince(resumed.timerStart), 100)
    }

    func testHeartRateIsDroppedWhenOldAndMeasurementsDoNotFloodTheActivity() throws {
        let reading = HeartRateReading(bpm: 128, date: start)
        let fresh = try XCTUnwrap(LiveActivityItem.strength(workout(from: start), rest: nil, heartRate: reading, now: start.addingTimeInterval(10)))
        let old = try XCTUnwrap(LiveActivityItem.strength(workout(from: start), rest: nil, heartRate: reading, now: start.addingTimeInterval(121)))
        XCTAssertEqual(fresh.heartRate, 128)
        XCTAssertNil(old.heartRate)
        XCTAssertEqual(WorkoutLiveActivity.delay(from: [old], to: [fresh], shownAt: start, now: start.addingTimeInterval(1)), 4)
        var newSet = fresh; newSet.loggedSets += 1
        XCTAssertEqual(WorkoutLiveActivity.delay(from: [fresh], to: [newSet], shownAt: start, now: start), 0)
    }
}

@MainActor
private final class FakeHealthStore: StrengthHealthStoring {
    var canWrite = true
    var other: ProgressaHealthSession?
    var synced: [String] = []
    var removed: [String] = []
    var lastDuration: TimeInterval?
    func requestAccess() async {}
    func otherWorkout(start: Date, end: Date, workoutId: String) async -> ProgressaHealthSession? { other }
    func sync(_ workout: ProgressaWorkout) async throws -> ProgressaHealthSession? {
        synced.append(workout.id)
        lastDuration = workout.endedAt!.timeIntervalSince(workout.startedAt!)
        return other
    }
    func removeOwn(workoutId: String) async { removed.append(workoutId) }
}

@MainActor
private final class FakeHeartRate: HeartRateSource {
    func start(since: Date, onReading: @escaping @MainActor (Double, Date) -> Void) {}
    func stop() {}
}
