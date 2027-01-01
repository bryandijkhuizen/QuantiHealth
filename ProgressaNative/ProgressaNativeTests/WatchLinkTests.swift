import HealthKit
import XCTest
@testable import ProgressaNative

/// Both sides of the Apple Watch link at once: the real phone and watch models, with a connection that
/// can drop, a server that refuses doubles and one Apple Health for both.
@MainActor
final class WatchLinkTests: XCTestCase {
    private var devices: Devices!

    override func setUp() async throws { devices = Devices(); await devices.connect() }
    override func tearDown() async throws { devices = nil }

    private var phone: ProgressaModel { devices.phone }
    private var watch: WatchSessionModel { devices.watch }
    private var server: WatchServer { devices.server }

    // MARK: Sets, both ways

    func testASetFromTheWatchIsOnThePhoneAndTheServerOnce() async throws {
        await watch.startStrength(title: "Push", exercises: [devices.bench])
        await devices.settle()
        XCTAssertEqual(phone.activeWorkout?.title, "Push")
        let block = try XCTUnwrap(watch.workout?.exercises.first)
        XCTAssertTrue(watch.logSet(SetValues(weightKg: 60, reps: 8, rir: 2), in: block.id))
        await devices.settle()

        XCTAssertEqual(server.sets.map(\.reps), [8])
        XCTAssertEqual(phone.activeWorkout?.exercises.first?.sets.first?.rir, 2)
        XCTAssertEqual(watch.workout?.setCount, 1)
        XCTAssertEqual(watch.pendingCount, 0, "the phone confirmed everything")
        XCTAssertFalse(phone.live.sets.hasWatchSets)
    }

    func testASetFromThePhoneIsOnTheWatchAndAnUnloggedOneIsOnlyCounted() async throws {
        let id = await devices.startOnPhone()
        let exercise = try XCTUnwrap(phone.workout(id: id)?.exercises.first)
        phone.live.sets.addSet(to: exercise, in: id)
        await devices.settle()
        XCTAssertEqual(watch.workout?.setCount, 0)
        XCTAssertEqual(watch.workout?.unloggedSets, 1)

        let row = try XCTUnwrap(phone.live.sets.rows(for: exercise, in: id).first)
        await phone.live.sets.commit(SetValues(weightKg: 70, reps: 5), to: row)
        await devices.settle()
        XCTAssertEqual(watch.workout?.exercises.first?.sets.map(\.values.weightKg), [70])
        XCTAssertEqual(watch.workout?.unloggedSets, 0)
    }

    func testEditingAndDeletingOnTheWatchChangesTheSameSet() async throws {
        let id = await devices.startOnPhone()
        let block = try XCTUnwrap(watch.workout?.exercises.first?.id)
        watch.logSet(SetValues(weightKg: 60, reps: 8), in: block)
        watch.logSet(SetValues(weightKg: 60, reps: 7), in: block)
        let sets = try XCTUnwrap(watch.workout?.exercises.first?.sets)
        watch.editSet(sets[0].id, in: block, to: SetValues(weightKg: 62.5, reps: 8))
        watch.deleteSet(sets[1].id, in: block)
        await devices.settle()
        XCTAssertEqual(server.sets.map(\.weightKg), [62.5])
        XCTAssertEqual(phone.workout(id: id)?.totalSets, 1)
        XCTAssertEqual(watch.workout?.setCount, 1)
    }

    func testAnExerciseAddedOnTheWatchKeepsItsSets() async throws {
        await devices.startOnPhone()
        watch.addExercise(WatchExercise(id: "row", exerciseId: "row", name: "Row"))
        let block = try XCTUnwrap(watch.workout?.exercises.last?.id)
        watch.logSet(SetValues(weightKg: 50, reps: 10), in: block)
        await devices.settle()
        XCTAssertEqual(phone.activeWorkout?.exercises.map(\.name), ["Bench", "Row"])
        XCTAssertEqual(phone.activeWorkout?.exercises.last?.sets.count, 1)
    }

    // MARK: Losing and regaining the connection

    func testAWholeWorkoutWithoutThePhoneArrivesLaterOnceAndInOrder() async throws {
        devices.isConnected = false
        await watch.startStrength(title: "Push", exercises: [devices.bench])
        let block = try XCTUnwrap(watch.workout?.exercises.first?.id)
        for reps in [8, 7, 6] { devices.now += 60; watch.logSet(SetValues(weightKg: 60, reps: reps), in: block) }
        XCTAssertEqual(watch.workout?.setCount, 3)
        devices.now += 600
        await watch.finish()
        XCTAssertNil(watch.workout)
        XCTAssertTrue(server.workouts.isEmpty)

        await devices.connect()
        await devices.settle()
        XCTAssertEqual(server.workouts.count, 1)
        XCTAssertEqual(server.sets.map(\.reps), [8, 7, 6])
        XCTAssertEqual(try XCTUnwrap(server.workouts.first?.endedAt).timeIntervalSince(try XCTUnwrap(server.workouts.first?.startedAt)), 780, accuracy: 1)
        XCTAssertEqual(watch.pendingCount, 0)
        XCTAssertEqual(devices.health.entries.count, 1)
        XCTAssertEqual(devices.links, [devices.health.entries[0].uuid])
    }

    func testTheSameEventsDeliveredTwiceAndThroughTwoRoadsAddNothing() async throws {
        await devices.startOnPhone()
        let block = try XCTUnwrap(watch.workout?.exercises.first?.id)
        devices.isConnected = false
        watch.logSet(SetValues(weightKg: 60, reps: 8), in: block)
        let queued = devices.queued
        XCTAssertFalse(queued.isEmpty, "handed to the system for later")
        await devices.connect()
        await devices.settle()
        for packet in queued + queued { devices.deliverToPhone(packet) }
        await devices.settle()
        XCTAssertEqual(server.sets.count, 1)
        XCTAssertEqual(server.addSetCalls, 1)
    }

    func testALostConfirmationDoesNotDoubleTheSet() async throws {
        await devices.startOnPhone()
        let block = try XCTUnwrap(watch.workout?.exercises.first?.id)
        devices.losesAnswers = true
        watch.logSet(SetValues(weightKg: 60, reps: 8), in: block)
        await devices.settle()
        XCTAssertEqual(server.sets.count, 1)
        XCTAssertEqual(watch.pendingCount, 1)
        XCTAssertEqual(watch.workout?.setCount, 1)

        devices.losesAnswers = false
        await devices.connect()
        await devices.settle()
        XCTAssertEqual(watch.pendingCount, 0)
        XCTAssertEqual(server.sets.count, 1)
        XCTAssertEqual(watch.workout?.setCount, 1)
    }

    func testSetsSurviveAServerThatIsAwayAndARestartOfBothApps() async throws {
        await devices.startOnPhone()
        let block = try XCTUnwrap(watch.workout?.exercises.first?.id)
        server.isOffline = true
        watch.logSet(SetValues(weightKg: 60, reps: 8), in: block)
        await devices.settle()
        XCTAssertTrue(server.sets.isEmpty)
        XCTAssertEqual(watch.workout?.setCount, 1)

        devices.restart()
        server.isOffline = false
        await devices.connect()
        await devices.settle()
        XCTAssertEqual(server.sets.map(\.reps), [8])
        XCTAssertEqual(watch.workout?.setCount, 1)
    }

    func testAnUndeliveredSetSurvivesARestartOfTheWatch() async throws {
        await devices.startOnPhone()
        let block = try XCTUnwrap(watch.workout?.exercises.first?.id)
        devices.isConnected = false
        watch.logSet(SetValues(weightKg: 60, reps: 8), in: block)
        devices.restart()
        XCTAssertEqual(watch.workout?.setCount, 1)
        await devices.connect()
        await devices.settle()
        XCTAssertEqual(server.sets.count, 1)
    }

    func testFinishingWaitsUntilEverySetIsSaved() async throws {
        let id = await devices.startOnPhone()
        let block = try XCTUnwrap(watch.workout?.exercises.first?.id)
        server.isOffline = true
        watch.logSet(SetValues(weightKg: 60, reps: 8), in: block)
        await watch.finish()
        await devices.settle()
        XCTAssertNotNil(phone.activeWorkout)
        XCTAssertNil(watch.workout, "for the user it is finished")

        server.isOffline = false
        phone.live.watch?.process()
        await devices.settle()
        XCTAssertEqual(server.sets.count, 1)
        XCTAssertNotNil(phone.workout(id: id)?.endedAt)
        XCTAssertNil(phone.message)
    }

    func testAWorkoutOnThePhoneKeepsTheWatchWorkoutWaitingAndLosesNothing() async throws {
        devices.isConnected = false
        await watch.startStrength(title: "On watch", exercises: [devices.bench])
        watch.logSet(SetValues(weightKg: 60, reps: 8), in: try XCTUnwrap(watch.workout?.exercises.first?.id))
        let onPhone = await devices.startOnPhone(settle: false)
        await devices.connect()
        await devices.settle()
        XCTAssertEqual(phone.activeWorkout?.id, onPhone)
        XCTAssertEqual(watch.workout?.title, "On watch")
        XCTAssertGreaterThan(watch.pendingCount, 0)

        _ = await phone.live.finish(onPhone, at: .now)
        await devices.settle()
        XCTAssertEqual(phone.activeWorkout?.title, "On watch")
        XCTAssertEqual(phone.activeWorkout?.totalSets, 1)
        XCTAssertEqual(watch.pendingCount, 0)
    }

    func testEventsOfAnotherUserAreLeftAlone() async throws {
        devices.isConnected = false
        await watch.startStrength(title: "First user", exercises: [devices.bench])
        phone.signOut()
        phone.session = Devices.session("other")
        await devices.connect()
        await devices.settle()
        XCTAssertTrue(server.workouts.isEmpty)
        XCTAssertNil(watch.workout)
    }

    // MARK: One entry in Apple Health

    func testTheWatchRecordingIsTheOnlyEntryWhoeverFinishes() async throws {
        for finishesOnWatch in [true, false] {
            devices = Devices()
            await devices.connect()
            let id = await devices.startOnPhone()
            XCTAssertEqual(devices.woken, [.strength])
            await watch.launchedByPhone()
            XCTAssertEqual(devices.recorder.request?.startedAt, watch.workout?.startedAt, "one duration")
            await devices.measure(bpm: 120)
            if finishesOnWatch { await watch.finish() } else { _ = await phone.live.finish(id, at: .now) }
            await devices.settle()

            XCTAssertEqual(devices.health.entries.count, 1)
            XCTAssertTrue(try XCTUnwrap(devices.health.entries.first).isWatchRecording)
            XCTAssertEqual(devices.links, [devices.health.entries[0].uuid])
            XCTAssertNil(watch.recording)
            await phone.live.cameToFront()
            XCTAssertEqual(devices.health.entries.count, 1)
        }
    }

    func testAWatchThatStaysAwayTooLongReplacesThePhonesEntryWhenItReports() async throws {
        let id = await devices.startOnPhone()
        await watch.launchedByPhone()
        await devices.measure(bpm: 120)
        devices.isConnected = false
        _ = await phone.live.finish(id, at: .now)
        await devices.settle()
        XCTAssertTrue(devices.health.entries.isEmpty, "the phone waits for the watch")

        devices.phoneDelay = StrengthHealthSync.watchPatience + 60
        await phone.live.cameToFront()
        XCTAssertEqual(devices.health.entries.map(\.isWatchRecording), [false])

        await devices.connect()
        await devices.settle()
        XCTAssertEqual(devices.health.entries.map(\.isWatchRecording), [true])
        XCTAssertEqual(devices.links, [devices.health.entries[0].uuid])
    }

    func testAnotherAppTakingOverLeavesTheEntryToThePhone() async throws {
        let id = await devices.startOnPhone()
        await watch.launchedByPhone()
        await devices.measure(bpm: 120)
        devices.recorder.isTakenOver()
        await devices.settle()
        XCTAssertNil(watch.recording)
        XCTAssertNotNil(watch.workout, "the workout itself goes on")
        // Quantivita recorded the same workout.
        let other = StrengthHealthPlan.Candidate(uuid: UUID(), start: .distantPast, end: .distantFuture, isStrength: true, isOwn: false)
        devices.health.entries.append(other)
        _ = await phone.live.finish(id, at: .now)
        await devices.settle()
        XCTAssertEqual(devices.health.entries, [other])
        XCTAssertEqual(devices.links, [other.uuid])
    }

    func testNothingIsSavedInAppleHealthWhenTheUserTurnedThatOff() async throws {
        phone.live.health.isEnabled = false
        let id = await devices.startOnPhone()
        await watch.launchedByPhone()
        await devices.measure(bpm: 120)
        _ = await phone.live.finish(id, at: .now)
        await devices.settle()
        XCTAssertTrue(devices.health.entries.isEmpty)
        XCTAssertNil(watch.recording)
    }

    /// Starting a recording on the watch would stop the one of the Workout app.
    func testWithoutSavingAStartDoesNotRecordOnTheWatch() async throws {
        phone.live.health.isEnabled = false
        let first = await devices.startOnPhone()
        XCTAssertTrue(devices.woken.isEmpty)
        _ = await phone.live.finish(first, at: .now)
        await devices.settle()
        await watch.startStrength(title: "From the watch")
        await devices.settle()
        XCTAssertEqual(watch.workout?.title, "From the watch")
        XCTAssertNil(watch.recording)
        XCTAssertTrue(devices.health.entries.isEmpty)
    }

    func testDeletingTheWorkoutStopsTheWatchWithoutSaving() async throws {
        let id = await devices.startOnPhone()
        await watch.launchedByPhone()
        await devices.measure(bpm: 120)
        _ = await phone.deleteWorkout(id: id)
        await devices.settle()
        XCTAssertNil(watch.workout)
        XCTAssertNil(watch.recording)
        XCTAssertTrue(devices.health.entries.isEmpty)
    }

    func testTheWatchRecordingIsNeverThePhonesOwnEntry() {
        let start = Date(timeIntervalSince1970: 1_750_000_000), end = start.addingTimeInterval(3_600)
        let watch = StrengthHealthPlan.Candidate(uuid: UUID(), start: start, end: end, isStrength: true, isOwn: false, isWatchRecording: true)
        let own = StrengthHealthPlan.Candidate(uuid: UUID(), start: start, end: end, isStrength: true, isOwn: true)
        XCTAssertEqual(StrengthHealthPlan.decide(start: start, end: end, candidates: [own, watch]), .link(watch.uuid))
        // Also when the user made the workout much longer afterwards.
        XCTAssertEqual(StrengthHealthPlan.decide(start: start, end: end.addingTimeInterval(9_000), candidates: [own, watch]), .link(watch.uuid))

        func workout(_ metadata: [String: Any]) -> HKWorkout { HKWorkout(activityType: .traditionalStrengthTraining, start: start, end: end, duration: 3_600, totalEnergyBurned: nil, totalDistance: nil, metadata: metadata) }
        let recorded = StrengthHealthPlan.Candidate(workout([HKMetadataKeyExternalUUID: "w", WatchHealthKeys.recordedBy: WatchHealthKeys.watch]), for: "w")
        XCTAssertTrue(recorded.isWatchRecording)
        XCTAssertFalse(recorded.isOwn)
        XCTAssertFalse(StrengthHealthPlan.Candidate(workout([HKMetadataKeyExternalUUID: "x", WatchHealthKeys.recordedBy: WatchHealthKeys.watch]), for: "w").isWatchRecording)
    }

    // MARK: One workout at a time

    func testAStartOnThePhoneRightAfterOneOnTheWatchOpensThatWorkout() async throws {
        await watch.startStrength(title: "On watch", exercises: [devices.bench])
        let opened = await phone.createWorkout(title: "Workout", createdAt: .now, exercises: [])
        XCTAssertEqual(opened, watch.workout?.id)
        XCTAssertEqual(server.workouts.map(\.title), ["On watch"])

        let routine = await phone.createWorkout(title: "Routine", createdAt: .now, exercises: [input])
        XCTAssertNil(routine)
        XCTAssertEqual(phone.message, "Finish your current workout before starting a routine.")
        await devices.settle()
        XCTAssertEqual(server.workouts.count, 1)
        XCTAssertEqual(watch.pendingCount, 0)
    }

    func testAPlannedWorkoutAlsoWaitsForAStartOnTheWatch() async throws {
        await watch.startStrength(title: "On watch")
        let training = PlannedTraining(title: "Planned", subtitle: "", exercises: [], notes: nil, planId: nil)
        let planned = await phone.startPlannedWorkout(training, exercises: [:])
        XCTAssertNil(planned)
        XCTAssertEqual(phone.message, "Finish your current workout before starting a planned one.")
        XCTAssertEqual(server.workouts.map(\.title), ["On watch"])
    }

    func testAStartOnTheWatchThatCannotBeLoadedStopsThePhoneUntilThereIsAConnection() async throws {
        server.isOffline = true
        await watch.startStrength(title: "On watch", exercises: [devices.bench])
        await devices.settle()
        let refused = await phone.createWorkout(title: "Workout", createdAt: .now, exercises: [])
        XCTAssertNil(refused)
        XCTAssertEqual(phone.message, "Your Apple Watch started a workout, but it could not be loaded. Check your connection and try again.")
        XCTAssertNil(phone.activeWorkout)

        server.isOffline = false
        let opened = await phone.createWorkout(title: "Workout", createdAt: .now, exercises: [])
        XCTAssertEqual(opened, watch.workout?.id)
        XCTAssertEqual(server.workouts.count, 1)
    }

    func testAnOldStartFromTheWatchDoesNotBlockThePhoneForever() async throws {
        server.isOffline = true
        devices.now = -13 * 3_600
        await watch.startStrength(title: "Long ago")
        await devices.settle()
        devices.phoneDelay = WatchLive.lifetime + 1 // and nothing measured since
        let problem = await phone.live.watch?.settleWatchStart()
        XCTAssertNil(problem)
    }

    func testAStartThatWasAlsoFinishedDoesNotStopThePhone() async throws {
        server.isOffline = true
        await watch.startStrength(title: "Done already")
        devices.now += 60
        await watch.finish()
        await devices.settle()
        let problem = await phone.live.watch?.settleWatchStart()
        XCTAssertNil(problem)
    }

    func testMeasurementsOfAWorkoutThePhoneDoesNotKnowStopItForAMinute() async throws {
        devices.deliverToPhone(.live(WatchLive(workoutId: "unknown", activity: .strength, date: .now, activeSeconds: 60)))
        let refused = await phone.createWorkout(title: "Workout", createdAt: .now, exercises: [])
        XCTAssertNil(refused)
        XCTAssertEqual(phone.message, "A workout is going on on your Apple Watch. Finish it there first.")
        devices.phoneDelay = WatchLive.lifetime + 1
        let started = await phone.createWorkout(title: "Workout", createdAt: .now, exercises: [])
        XCTAssertNotNil(started)
    }

    func testTheWatchShowsAWorkoutOfThePhoneItDidNotKnowInsteadOfStarting() async throws {
        devices.isWatchStale = true
        let id = await devices.startOnPhone()
        XCTAssertNil(watch.workout, "the watch does not know yet")
        await watch.startStrength(title: "On watch")
        XCTAssertEqual(watch.workout?.id, id)
        XCTAssertEqual(watch.message, "“Push” is already going on. Finish it first.")
        XCTAssertEqual(watch.pendingCount, 0)
        await devices.settle()
        XCTAssertEqual(server.workouts.map(\.title), ["Push"])
    }

    func testTheWatchWaitsForAStartThatIsStillGoingOnOnThePhone() async throws {
        server.delay = .milliseconds(150)
        let starting = Task { await phone.createWorkout(title: "Push", createdAt: .now, exercises: []) }
        while !phone.isChangingWorkout { await Task.yield() }
        await watch.startStrength(title: "On watch")
        let id = await starting.value
        XCTAssertEqual(watch.workout?.id, id)
        await devices.settle()
        XCTAssertEqual(server.workouts.map(\.title), ["Push"])
    }

    func testTheWatchStartsWhenThePhoneDoesNotAnswer() async throws {
        devices.isPhoneSilent = true
        let asked = Date.now
        await watch.startStrength(title: "On watch")
        XCTAssertEqual(watch.workout?.title, "On watch")
        XCTAssertGreaterThanOrEqual(Date.now.timeIntervalSince(asked), 0.3)
        XCTAssertFalse(watch.isAskingPhone)
    }

    func testTappingTwiceStartsOnce() async throws {
        async let first: Void = watch.startStrength(title: "One")
        async let second: Void = watch.startStrength(title: "Two")
        _ = await (first, second)
        await devices.settle()
        XCTAssertEqual(server.workouts.count, 1)
        XCTAssertNil(watch.message)

        await watch.finish()
        await devices.settle()
        async let third = phone.createWorkout(title: "Three", createdAt: .now, exercises: [])
        async let fourth = phone.createWorkout(title: "Four", createdAt: .now, exercises: [])
        _ = await (third, fourth)
        XCTAssertEqual(server.workouts.count, 2)
    }

    private var input: ProgressaExerciseInput {
        ProgressaExerciseInput(exercise: ProgressaExerciseLibraryItem(id: "row", name: "Row", muscleGroup: nil, weightType: .standard, isBuiltin: true), sets: [])
    }

    // MARK: After version 2.9.0, which also recorded runs and rides

    private static let oldSettings = #"{"rest":{"seconds":120,"alertEnabled":true,"startsAfterSet":false},"weightUnit":"kg","weightStepKg":2.5,"repsStep":1,"hapticsEnabled":true,"recordsWithWatch":true,"watchHasControls":true,"changedAt":5}"#
    private static let runResult = #"{"workoutId":"RUN","healthUUID":"00000000-0000-0000-0000-0000000000AA","activity":"run","start":START,"end":END,"activeSeconds":600,"energyKcal":80,"distanceMeters":2100.5,"averageHeartRate":150,"maxHeartRate":170}"#

    private func old(_ text: String, run: String = "own-run") -> String {
        let start = Date.now.addingTimeInterval(-1_800).timeIntervalSinceReferenceDate
        return text.replacingOccurrences(of: "RESULT", with: Self.runResult).replacingOccurrences(of: "SETTINGS", with: Self.oldSettings)
            .replacingOccurrences(of: "RUN", with: run).replacingOccurrences(of: "START", with: "\(start)").replacingOccurrences(of: "END", with: "\(start + 600)")
    }

    /// A set, between events about a run of the phone and one of the watch.
    private static let oldEvents = #"""
    [{"id":"00000000-0000-0000-0000-000000000001","userId":"user","workoutId":"phone-run","date":START,"action":{"pause":{"_0":true}}},
     {"id":"00000000-0000-0000-0000-000000000002","userId":"user","workoutId":"phone-run","date":START,"action":{"finish":{"end":END,"isRecorded":true}}},
     {"id":"00000000-0000-0000-0000-000000000003","userId":"user","workoutId":"own-run","date":START,"action":{"recorded":{"_0":RESULT}}},
     {"id":"00000000-0000-0000-0000-000000000004","userId":"user","workoutId":"gym","date":END,"action":{"start":{"title":"Push","startedAt":END,"exercises":[{"id":"bench","exerciseId":"bench","name":"Bench","weightType":"standard","sets":[],"previous":[]}]}}},
     {"id":"00000000-0000-0000-0000-000000000005","userId":"user","workoutId":"gym","date":END,"action":{"logSet":{"blockId":"bench","setId":"set","values":{"weightKg":60,"reps":8,"isWarmup":false}}}}]
    """#

    func testAnUpdatedPhoneKeepsTheSetsAndIgnoresTheRuns() async throws {
        devices.update(phone: old(#"""
        {"inbox":\#(Self.oldEvents),"handled":[],"settings":SETTINGS,"restChangedAt":0,"ended":[],"recordingsToDelete":["00000000-0000-0000-0000-0000000000BB"],
         "planned":[{"id":"p","date":START,"title":"Easy run","subtitle":"","activity":"run","isIndoor":false,"target":"8 km","exercises":[],"needsPhone":false}],
         "onWatch":["own-run"],"results":[RESULT],"phoneOutdoors":["phone-run"],"savedByPhone":[],"knownToWatch":["phone-run"],
         "lastWorkout":{"id":"phone-run","activity":"run","title":"Run","startedAt":START,"exercises":[],"unloggedSets":0,"isPaused":true,"target":"8 km"}}
        """#))
        XCTAssertEqual(phone.live.watch?.settings.rest.seconds, 120, "what was saved could be read")
        await devices.connect()
        await devices.settle()
        XCTAssertEqual(server.workouts.map(\.title), ["Push"])
        XCTAssertEqual(server.sets.map(\.reps), [8])
        XCTAssertEqual(watch.phone.handled.count, 5)
        XCTAssertEqual(watch.phone.ended, [], "a watch that still records the run is not told to throw it away")
        XCTAssertEqual(watch.phone.recordingsToDelete.count, 1)
        XCTAssertEqual(watch.workout?.id, "gym")
        XCTAssertTrue(watch.plannedToday.isEmpty)
    }

    func testAnUpdatedWatchSavesItsRunInAppleHealthAndKeepsTheSets() async throws {
        for isStillRunning in [true, false] {
            devices = Devices()
            let request = #"{"workoutId":"running","userId":"user","activity":"run","isIndoor":false,"startedAt":START,"title":"Easy run","isOwnOutdoor":true,"target":"8 km","isDiscarded":false}"#
            devices.update(watch: old(#"""
            {"phone":{"sentAt":0,"userId":"user","usesPounds":false,"savesStrengthToHealth":true,"settings":SETTINGS,"rest":{"changedAt":0},"recentExercises":[],"ended":[],"recordingsToDelete":[],"handled":[],
              "workout":{"id":"phone-run","activity":"run","title":"Run","startedAt":START,"exercises":[],"unloggedSets":0,"isPaused":false,"target":"8 km"},
              "planned":[{"id":"p","date":\#(Date.now.timeIntervalSinceReferenceDate),"title":"Easy run","subtitle":"","activity":"run","isIndoor":false,"target":"8 km","exercises":[],"needsPhone":false}]},
             "settings":SETTINGS,"restChangedAt":0,"outbox":\#(Self.oldEvents),"queued":[],"recording":\#(request)}
            """#))
            XCTAssertEqual(watch.workout?.title, "Push")
            XCTAssertEqual(watch.workout?.setCount, 1)
            XCTAssertTrue(watch.plannedToday.isEmpty)
            let running = try XCTUnwrap(watch.recording)
            if isStillRunning { devices.recorder.wasRecording(running) }

            await devices.connect()
            await devices.settle()
            XCTAssertNil(watch.recording)
            XCTAssertEqual(devices.recorder.finished?.workoutId, isStillRunning ? "running" : nil)
            XCTAssertEqual(devices.health.entries.count, isStillRunning ? 1 : 0)
            XCTAssertTrue(try XCTUnwrap(watch.message).hasPrefix("Progressa now records strength workouts only."))
            XCTAssertEqual(server.workouts.map(\.title), ["Push"])
            XCTAssertEqual(server.sets.map(\.reps), [8])
            XCTAssertEqual(watch.pendingCount, 0, "nothing about the run stays behind")
        }
    }

    func testVersion290CanStillReadWhatIsSent() throws {
        func object(_ value: some Encodable) throws -> [String: Any] { try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(value)) as? [String: Any]) }
        XCTAssertNotNil(try object(WatchActiveWorkout(id: "w", activity: .strength, title: "Push", startedAt: .now))["isPaused"])
        XCTAssertNotNil(try object(WatchPlannedSession(id: "p", date: .now, title: "Push", subtitle: "", activity: .strength))["isIndoor"])
        XCTAssertNotNil(try object(WatchLive(workoutId: "w", activity: .strength, date: .now, activeSeconds: 1))["isPaused"])
        XCTAssertNotNil(try object(PhoneState())["recordingsToDelete"])
    }

    func testARunOfAWatchWithVersion290IsIgnoredButStopsAStart() async throws {
        devices.deliverToPhone(.live(WatchLive(workoutId: "run", activity: .run, date: .now, activeSeconds: 60, heartRate: 150, heartRateDate: .now)))
        XCTAssertFalse(phone.live.watch?.watchAlertsRest ?? true)
        let refused = await phone.createWorkout(title: "Workout", createdAt: .now, exercises: [])
        XCTAssertNil(refused)
        let result = WatchRecordingResult(workoutId: "run", healthUUID: UUID(), activity: .run, start: .now, end: .now, activeSeconds: 60)
        devices.deliverToPhone(.events([WatchEvent(id: UUID(), userId: "user", workoutId: "run", date: .now, action: .recorded(result))]))
        await devices.settle()
        XCTAssertTrue(phone.workouts.isEmpty)
        let started = await phone.createWorkout(title: "Workout", createdAt: .now, exercises: [])
        XCTAssertNotNil(started)
    }

    // MARK: Heart rate, rest and settings

    func testHeartRateFromTheWatchIsShownOnThePhone() async {
        await devices.startOnPhone()
        await watch.launchedByPhone()
        await devices.measure(bpm: 141)
        XCTAssertEqual(phone.live.heartRate.reading?.bpm, 141)
        await devices.measure(bpm: 99, at: Date.now.addingTimeInterval(-600))
        XCTAssertEqual(phone.live.heartRate.reading?.bpm, 141, "older than what is shown")
    }

    func testARestRunsOnBothAndStartsOnceAfterASetFromTheWatch() async throws {
        phone.live.rest.settings.startsAfterSet = true
        await devices.startOnPhone()
        XCTAssertTrue(watch.settings.rest.startsAfterSet)
        watch.logSet(SetValues(weightKg: 60, reps: 8), in: try XCTUnwrap(watch.workout?.exercises.first?.id))
        let started = try XCTUnwrap(watch.rest.countdown)
        await devices.settle()
        XCTAssertEqual(phone.live.rest.countdown, started)
        phone.live.rest.add(30)
        await devices.settle()
        XCTAssertEqual(watch.rest.countdown?.endsAt, started.endsAt.addingTimeInterval(30))
        watch.rest.stop()
        await devices.settle()
        XCTAssertNil(phone.live.rest.countdown)
    }

    func testTheNewestSettingWinsAlsoAfterBeingApart() async {
        devices.now = 1
        phone.live.rest.settings.seconds = 120
        await devices.settle()
        XCTAssertEqual(watch.settings.rest.seconds, 120)
        XCTAssertEqual(watch.rest.settings.seconds, 120)

        devices.isConnected = false
        watch.change { $0.rest.seconds = 60; $0.weightUnit = .lb }
        devices.now += 5
        watch.change { $0.rest.seconds = 75 }
        await devices.connect()
        await devices.settle()
        XCTAssertEqual(phone.live.rest.settings.seconds, 75)
        XCTAssertEqual(phone.live.watch?.settings.weightUnit, .lb)
        XCTAssertEqual(watch.pendingCount, 0)
    }

    func testTheWatchCanLogWithoutThePhoneEvenWithItsControlsOff() async {
        phone.live.watch?.change { $0.watchHasControls = false }
        await devices.settle()
        XCTAssertFalse(watch.hasControls)
        devices.isConnected = false
        watch.cameToFront()
        XCTAssertTrue(watch.hasControls)
    }

    func testTurningTheCrown() {
        var settings = WatchSettings()
        let kg = SetFieldRules(usesPounds: false), lb = SetFieldRules(usesPounds: true)
        XCTAssertEqual(settings.stepped(SetValues(weightKg: 61, reps: 8), .weight, by: 2, rules: kg).weightKg, 66)
        XCTAssertEqual(settings.stepped(SetValues(weightKg: 1, reps: 8), .weight, by: -3, rules: kg).weightKg, 0)
        XCTAssertEqual(lb.text(.weight, of: settings.stepped(SetValues(weightKg: lb.kilograms(135)), .weight, by: 1, rules: lb)), "140")
        XCTAssertEqual(settings.stepped(SetValues(), .rir, by: 1, rules: kg).rir, 0)
        XCTAssertEqual(settings.stepped(SetValues(rir: 1.5), .rir, by: 1, rules: kg).rir, 2)
        XCTAssertNil(settings.stepped(SetValues(rir: 0), .rir, by: -1, rules: kg).rir)
        settings.repsStep = 2
        XCTAssertEqual(settings.stepped(SetValues(reps: 8), .reps, by: 1, rules: kg).reps, 10)
    }

    func testWithoutAWatchNothingIsSentOrChanged() async {
        devices.isInstalled = false
        devices.sent = 0
        await devices.startOnPhone()
        XCTAssertEqual(devices.sent, 0)
        XCTAssertTrue(devices.woken.isEmpty)
        _ = await phone.live.finish(try! XCTUnwrap(phone.activeWorkout?.id), at: .now)
        await devices.settle()
        XCTAssertEqual(devices.health.entries.map(\.isWatchRecording), [false], "the phone writes its own entry, as before")
    }
}

// MARK: The two devices

@MainActor
private final class Devices {
    let server = WatchServer(), health = SharedHealth()
    private(set) var phone: ProgressaModel!
    private(set) var watch: WatchSessionModel!
    private(set) var recorder: FakeRecorder!
    private var phoneEnd = LinkEnd(), watchEnd = LinkEnd()
    private let phoneDefaults = UserDefaults(suiteName: "phone-\(UUID())")!, watchDefaults = UserDefaults(suiteName: "watch-\(UUID())")!
    private let cache = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)

    /// The watch's clock runs ahead of the test, so events have an order.
    var now: TimeInterval = 0
    var phoneDelay: TimeInterval = 0
    var isConnected = false { didSet { if !isConnected { phoneEnd.onChange(); watchEnd.onChange() } } }
    var isInstalled = true { didSet { phoneEnd.onChange() } }
    var losesAnswers = false
    /// The watch hears nothing new by itself, only answers.
    var isWatchStale = false
    /// The phone takes everything and never answers.
    var isPhoneSilent = false
    var sent = 0
    private(set) var queued: [WatchPacket] = []
    private var context: WatchPacket?
    private(set) var woken: [WatchActivity] = []
    private(set) var links: [UUID] = []
    private var isTiming = true

    let bench = WatchExercise(id: "bench", exerciseId: "bench", name: "Bench")
    static func session(_ user: String) -> ProgressaSession { ProgressaSession(accessToken: "a", refreshToken: "r", userId: user, expiresAt: .distantFuture) }

    init() {
        // Workouts start in the past, so an end later in the test is not in the future.
        now = -3_600
        recorder = FakeRecorder(health: health)
        restart()
    }

    /// Both apps are quit and opened again; what they saved is still there.
    func restart() {
        phoneEnd = LinkEnd(); watchEnd = LinkEnd()
        phoneEnd.devices = self; watchEnd.devices = self
        phoneEnd.isPhone = true
        let link = PhoneWatchLink(transport: phoneEnd, defaults: phoneDefaults, now: { [weak self] in Date().addingTimeInterval(self?.phoneDelay ?? 0) },
                                  wakeWatch: { [weak self] in self?.woken.append($0) })
        if phoneDefaults.object(forKey: StrengthHealthSync.enabledKey) == nil { phoneDefaults.set(true, forKey: StrengthHealthSync.enabledKey) }
        let live = LiveWorkoutModel(defaults: phoneDefaults, alerts: FakeAlerts(), heartRateSource: WatchHeartRateSource(), healthStore: health,
                                    watch: link, now: { [weak self] in Date().addingTimeInterval(self?.phoneDelay ?? 0) })
        phone = ProgressaModel(
            workoutService: server, workoutCache: WorkoutCache(directory: cache),
            plans: PlansModel(store: TrainingPlanStore(directory: cache)), live: live
        )
        let model = phone!
        live.health.link = { [weak self, weak model] found, _, _ in
            guard model != nil else { return false }
            self?.links.append(found.workoutUUID)
            return true
        }
        phone.session = Self.session("user")
        watch = WatchSessionModel(transport: watchEnd, recorder: recorder, alerts: FakeAlerts(), defaults: watchDefaults, askTimeout: 0.3, now: { [weak self] in Date().addingTimeInterval(self?.now ?? 0) })
        isTiming = true
    }

    func connect() async {
        isConnected = true
        if isTiming { isTiming = false; await phone.refreshWorkouts(); await watch.launched() }
        let waiting = queued
        queued = []
        waiting.forEach(deliverToPhone)
        if let context { watchEnd.receive(context, nil) }
        phoneEnd.onChange(); watchEnd.onChange()
        await settle()
    }

    /// Until both sides have nothing left to say.
    func settle() async {
        for _ in 0..<12 {
            try? await Task.sleep(for: .milliseconds(25))
            await phone.live.watch?.settle()
        }
    }

    @discardableResult
    func startOnPhone(settle: Bool = true) async -> String {
        let item = ProgressaExerciseLibraryItem(id: "bench", name: "Bench", muscleGroup: nil, weightType: .standard, isBuiltin: true)
        let id = await phone.createWorkout(title: "Push", createdAt: .now.addingTimeInterval(-60), exercises: [ProgressaExerciseInput(exercise: item, sets: [])])
        now = 0
        if settle { await self.settle() }
        return id ?? ""
    }

    func measure(bpm: Double, at date: Date = .now) async {
        if now < 0 { now += 600 } else { now += WatchSessionModel.liveInterval + 1 }
        recorder.measure(bpm: bpm, at: date)
        await settle()
    }

    /// What version 2.9.0 left on the devices; both apps are then opened as this version.
    func update(phone: String? = nil, watch: String? = nil) {
        if let phone { phoneDefaults.set(Data(phone.utf8), forKey: PhoneWatchLink.storageKey) }
        if let watch { watchDefaults.set(Data(watch.utf8), forKey: WatchSessionModel.storageKey) }
        isConnected = false
        restart()
    }

    func deliverToPhone(_ packet: WatchPacket) { phoneEnd.receive(packet, nil) }

    fileprivate func send(_ packet: WatchPacket, fromPhone: Bool, reply: ((WatchPacket?) -> Void)?) {
        // Through data, as between real devices.
        guard isConnected, let packet = packet.data.flatMap(WatchPacket.init) else { reply?(nil); return }
        sent += 1
        let loses = losesAnswers
        guard !(fromPhone && (loses || isWatchStale)) else { return }
        if !fromPhone, isPhoneSilent { return phoneEnd.receive(packet, nil) }
        (fromPhone ? watchEnd : phoneEnd).receive(packet, reply.map { reply in { answer in reply(loses ? nil : answer.data.flatMap(WatchPacket.init)) } })
    }

    fileprivate func queue(_ packet: WatchPacket) { queued.append(packet) }
    fileprivate func publish(_ packet: WatchPacket) {
        sent += 1
        guard !losesAnswers, !isWatchStale else { return }
        context = packet
    }
}

@MainActor
private final class LinkEnd: WatchTransport {
    weak var devices: Devices?
    var isPhone = false
    var isReachable: Bool { devices?.isConnected == true && devices?.isInstalled == true }
    var isCounterpartInstalled: Bool { devices?.isInstalled == true }
    var onPacket: (WatchPacket, ((WatchPacket) -> Void)?) -> Void = { _, _ in }
    var onChange: () -> Void = {}
    func receive(_ packet: WatchPacket, _ reply: ((WatchPacket) -> Void)?) { onPacket(packet, reply) }
    func send(_ packet: WatchPacket, reply: ((WatchPacket?) -> Void)?) { devices?.send(packet, fromPhone: isPhone, reply: reply) }
    func queue(_ packet: WatchPacket) -> Bool { devices?.queue(packet); return true }
    func publish(_ packet: WatchPacket) { devices?.publish(packet) }
}

/// One Apple Health for both devices, with the real rule for what the phone writes.
@MainActor
private final class SharedHealth: StrengthHealthStoring {
    var entries: [StrengthHealthPlan.Candidate] = []
    let canWrite = true
    func requestAccess(toSave: Bool) async {}
    func otherWorkout(start: Date, end: Date, workoutId: String) async -> ProgressaHealthSession? { nil }
    func sync(_ workout: ProgressaWorkout) async throws -> ProgressaHealthSession? {
        guard let start = workout.startedAt, let end = workout.endedAt else { return nil }
        switch StrengthHealthPlan.decide(start: start, end: end, candidates: entries) {
        case .link(let uuid):
            await removeOwn(workoutId: workout.id)
            return ProgressaHealthSession(workoutUUID: uuid, start: start, end: end, activityType: "Strength Training", calories: nil)
        case .keep: return nil
        case .write:
            await removeOwn(workoutId: workout.id)
            entries.append(.init(uuid: UUID(), start: start, end: end, isStrength: true, isOwn: true))
            return nil
        }
    }
    func removeOwn(workoutId: String) async { entries.removeAll(where: \.isOwn) }
}

@MainActor
private final class FakeRecorder: WatchRecording {
    private let health: SharedHealth
    private(set) var request: WatchRecordingRequest?
    private(set) var finished: WatchRecordingResult?
    private(set) var deleted: [UUID] = []
    var live: WatchLive?
    var onLive: () -> Void = {}
    var onEnded: (WatchRecordingResult) -> Void = { _ in }

    init(health: SharedHealth) { self.health = health }

    func start(_ request: WatchRecordingRequest) async throws {
        self.request = request
        live = WatchLive(workoutId: request.workoutId, activity: request.activity, date: .now, activeSeconds: 0)
    }
    /// A recording that was running before the app was updated.
    func wasRecording(_ request: WatchRecordingRequest) { self.request = request }
    func recover(_ request: WatchRecordingRequest) async -> Bool { self.request?.workoutId == request.workoutId }
    func measure(bpm: Double, at date: Date) {
        live?.date = .now; live?.heartRate = bpm; live?.heartRateDate = date; live?.activeSeconds = 600
        onLive()
    }
    func finish(_ request: WatchRecordingRequest, at end: Date, details: WatchRecordingDetails) async -> WatchRecordingResult {
        let result = WatchRecordingResult(workoutId: request.workoutId, healthUUID: UUID(), activity: request.activity, start: request.startedAt, end: end,
                                          activeSeconds: end.timeIntervalSince(request.startedAt), energyKcal: 100, averageHeartRate: live?.heartRate)
        health.entries.append(.init(uuid: result.healthUUID!, start: result.start, end: end, isStrength: request.activity == .strength, isOwn: false, isWatchRecording: true))
        finished = result
        self.request = nil; live = nil
        return result
    }
    func discard() async { request = nil; live = nil }
    func delete(_ recordings: [UUID]) async {
        deleted += recordings
        health.entries.removeAll { recordings.contains($0.uuid) }
    }
    func isTakenOver() {
        guard let request else { return }
        self.request = nil; live = nil
        onEnded(WatchRecordingResult(workoutId: request.workoutId, activity: request.activity, start: request.startedAt, end: .now, activeSeconds: 0))
    }
}

/// Keeps the rules of the real server: ids are unique and one workout at a time is in progress.
@MainActor
private final class WatchServer: ProgressaWorkoutServing {
    var workouts: [ProgressaWorkout] = []
    var isOffline = false
    var delay: Duration?
    private(set) var addSetCalls = 0
    var sets: [ProgressaWorkoutSet] { workouts.flatMap(\.exercises).flatMap(\.sets) }
    private func connect() throws { if isOffline { throw URLError(.notConnectedToInternet) } }

    func fetchWorkouts(session: ProgressaSession) async throws -> [ProgressaWorkout] { try connect(); return workouts }
    func fetchWorkout(id: String, session: ProgressaSession) async throws -> ProgressaWorkout? { try connect(); return workouts.first { $0.id == id } }
    func createWorkout(title: String, createdAt: Date, session: ProgressaSession) async throws -> ProgressaWorkout {
        try await createWorkout(id: WatchLinkID.new(), title: title, createdAt: createdAt, session: session)
    }
    func createWorkout(id: String, title: String, createdAt: Date, session: ProgressaSession) async throws -> ProgressaWorkout {
        if let delay { try? await Task.sleep(for: delay) }
        try connect()
        guard !workouts.contains(where: { $0.id == id || $0.isInProgress }) else { throw ProgressaClientError.server(409, "duplicate") }
        let workout = ProgressaWorkout(id: id, title: title, createdAt: createdAt, exercises: [], startedAt: createdAt)
        workouts.append(workout)
        return workout
    }
    func updateWorkout(id: String, title: String, createdAt: Date, session: ProgressaSession) async throws -> ProgressaWorkout { throw ProgressaClientError.configuration }
    func updateWorkoutTiming(id: String, startedAt: Date, endedAt: Date?, session: ProgressaSession) async throws -> ProgressaWorkout {
        try connect()
        guard let index = workouts.firstIndex(where: { $0.id == id }) else { throw ProgressaClientError.invalidResponse }
        workouts[index].startedAt = startedAt; workouts[index].endedAt = endedAt
        return workouts[index]
    }
    func deleteWorkout(id: String, session: ProgressaSession) async throws { try connect(); workouts.removeAll { $0.id == id } }
    func previousSets(_ exerciseId: String, before workout: ProgressaWorkout, session: ProgressaSession) async throws -> [ProgressaSetInput] { [] }
    func addExercise(_ input: ProgressaExerciseInput, workoutId: String, sortOrder: Int, session: ProgressaSession) async throws -> ProgressaExercise {
        try connect()
        guard let index = workouts.firstIndex(where: { $0.id == workoutId }) else { throw ProgressaClientError.invalidResponse }
        let id = input.blockId ?? WatchLinkID.new()
        guard !workouts[index].exercises.contains(where: { $0.id == id }) else { throw ProgressaClientError.server(409, "duplicate") }
        let exercise = ProgressaExercise(id: id, exerciseId: input.exercise.id, name: input.exercise.name, sortOrder: sortOrder, sets: [])
        workouts[index].exercises.append(exercise)
        return exercise
    }
    func addSet(_ input: ProgressaSetInput, workoutId: String, block: ProgressaExercise, session: ProgressaSession) async throws -> ProgressaWorkoutSet {
        try connect()
        addSetCalls += 1
        guard let id = input.id, !sets.contains(where: { $0.id == id }) else { throw ProgressaClientError.server(409, "duplicate") }
        let set = ProgressaWorkoutSet(id: id, weightKg: input.weightKg, reps: input.reps, rir: input.rir, side: input.side, isWarmup: input.isWarmup)
        change(block.id) { $0.append(set) }
        return set
    }
    func updateSet(_ input: ProgressaSetInput, setId: String, session: ProgressaSession) async throws -> ProgressaWorkoutSet {
        try connect()
        let set = ProgressaWorkoutSet(id: setId, weightKg: input.weightKg, reps: input.reps, rir: input.rir, side: input.side, isWarmup: input.isWarmup)
        workouts.flatMap(\.exercises).map(\.id).forEach { change($0) { sets in if let index = sets.firstIndex(where: { $0.id == setId }) { sets[index] = set } } }
        return set
    }
    func deleteSet(id: String, session: ProgressaSession) async throws {
        try connect()
        workouts.flatMap(\.exercises).map(\.id).forEach { change($0) { $0.removeAll { $0.id == id } } }
    }
    private func change(_ block: String, _ edit: (inout [ProgressaWorkoutSet]) -> Void) {
        for workout in workouts.indices { for exercise in workouts[workout].exercises.indices where workouts[workout].exercises[exercise].id == block { edit(&workouts[workout].exercises[exercise].sets) } }
    }
}
