import XCTest
import CoreLocation
import HealthKit
import WorkoutKit
@testable import QuantivitaNative

final class WorkoutDecodingTests: XCTestCase {
    func testCyclingMissingAndZeroMetricsSurviveWireAndCache() throws {
        var ride = Workout(id: "ride", title: "Cycling", startTime: .now, durationMinutes: 20, energyKcal: 0)
        ride.avgPowerWatts = 0
        ride.energyAvailable = false
        let payload = APIClient().workoutPayload(ride)
        XCTAssertTrue(payload["averageHeartRate"] is NSNull)
        XCTAssertTrue(payload["maxHeartRate"] is NSNull)
        XCTAssertEqual(payload["avgPowerWatts"] as? Double, 0)
        XCTAssertTrue(payload["avgCadenceRpm"] is NSNull)
        let decoded = try JSONDecoder().decode(Workout.self, from: JSONEncoder().encode(ride))
        XCTAssertEqual(decoded.avgPowerWatts, 0)
        XCTAssertNil(decoded.avgCadenceRpm)
        XCTAssertEqual(decoded.energyAvailable, false)
    }
    func testMergeProjectionHidesSourcesAndSurvivesCache() throws {
        let start = Date.now
        let a = Workout(id: "a", title: "Cycling", startTime: start, durationMinutes: 20, energyKcal: 200)
        let b = Workout(id: "b", title: "Cycling", startTime: start, durationMinutes: 20, energyKcal: 200)
        let merged = Workout(id: "merge:1", title: "Combined", startTime: start, durationMinutes: 40, energyKcal: 400)
        let state = WorkoutMergeState(workouts: [merged], hiddenWorkoutIds: ["a", "b"])
        let decoded = try JSONDecoder().decode(WorkoutMergeState.self, from: JSONEncoder().encode(state))
        XCTAssertEqual(decoded.applying(to: [a,b]).map(\.id), ["merge:1"])
        XCTAssertEqual(WorkoutMergeState().applying(to: [a,b]).count, 2)
    }
    func testNormalizedPowerRequiresCompleteOneSecondRecords() throws {
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        let rows: [WorkoutTelemetry.CyclingSample] = (0..<60).map { i in
            .init(time: start.addingTimeInterval(Double(i)).ISO8601Format(), endTime: start.addingTimeInterval(Double(i+1)).ISO8601Format(), value: 200)
        }
        XCTAssertEqual(try XCTUnwrap(HealthKitService.normalizedCyclingPower(rows, start: start, end: start.addingTimeInterval(60))), 200, accuracy: 0.01)
        XCTAssertNil(HealthKitService.normalizedCyclingPower(Array(rows.dropFirst()), start: start, end: start.addingTimeInterval(60)))
    }

    func testRecordedActivityExportPreservesDurationWithoutInventingDistance() throws {
        let config = HKWorkoutConfiguration()
        config.activityType = .running
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        let activity = HKWorkoutActivity(workoutConfiguration: config, start: start, end: start.addingTimeInterval(360), metadata: ["IntervalPurpose": "work", "UnrelatedPrivateField": "omit"])
        let unfinished = HKWorkoutActivity(workoutConfiguration: config, start: start, end: nil, metadata: nil)
        let rows = HealthKitService.exportWorkoutActivities([unfinished, activity])
        XCTAssertEqual(rows.count, 1)
        let row = try XCTUnwrap(rows.first)
        XCTAssertEqual(row.durationSeconds, 360)
        XCTAssertNil(row.distanceMeters)
        XCTAssertEqual(row.metadata?["IntervalPurpose"], "work")
        XCTAssertNil(row.metadata?["UnrelatedPrivateField"])
        var telemetry = WorkoutTelemetry()
        telemetry.appleWorkoutActivities = rows
        telemetry.workoutEvents = [.init(type: "marker", startTime: start.ISO8601Format(), endTime: start.ISO8601Format(), metadata: ["IntervalPurpose":"work"])]
        let data = try JSONEncoder().encode(telemetry)
        XCTAssertEqual(try JSONDecoder().decode(WorkoutTelemetry.self, from: data), telemetry)
    }

    func testAppleIntervalPlanPreservesPurposesGoalsAndRepeats() throws {
        guard #available(iOS 17.0, *) else { throw XCTSkip("WorkoutKit requires iOS 17") }
        let custom = CustomWorkout(activity: .running,
            warmup: WorkoutStep(goal: .distance(4, .kilometers)),
            blocks: [IntervalBlock(steps: [IntervalStep(.recovery, goal: .time(1, .minutes)), IntervalStep(.work, goal: .time(6, .minutes))], iterations: 2)],
            cooldown: WorkoutStep(goal: .open))
        let plan = WorkoutPlan(.custom(custom))
        let exported = try XCTUnwrap(HealthKitService.exportWorkoutPlan(plan))
        XCTAssertEqual(exported.id, plan.id.uuidString)
        XCTAssertEqual(exported.warmup?.purpose, "warmup")
        XCTAssertEqual(exported.warmup?.targetDistanceMeters, 4000)
        XCTAssertEqual(exported.blocks.first?.iterations, 2)
        XCTAssertEqual(exported.blocks.first?.steps.map(\.purpose), ["recovery", "work"])
        XCTAssertEqual(exported.blocks.first?.steps.last?.targetSeconds, 360)
        XCTAssertNil(exported.cooldown?.targetSeconds)
        var workout = Workout(id: "planned", title: "Run", startTime: .now, durationMinutes: 48, energyKcal: 500)
        var telemetry = WorkoutTelemetry()
        telemetry.appleWorkoutPlan = exported
        workout.telemetry = telemetry
        let payload = APIClient().workoutPayload(workout)
        let data = try JSONSerialization.data(withJSONObject: payload)
        let wire = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let fields = try XCTUnwrap(wire["appleWorkoutPlan"] as? [String: Any])
        XCTAssertEqual(fields["source"] as? String, "healthkit-workout-plan")
        XCTAssertNil(fields["actualDurationSeconds"])
        XCTAssertEqual(try JSONDecoder().decode(AppleWorkoutPlan.self, from: JSONEncoder().encode(exported)), exported)
    }

    func testAppleWarmupCooldownOnlyIsNotAnIntervalBlock() throws {
        guard #available(iOS 17.0, *) else { throw XCTSkip("WorkoutKit requires iOS 17") }
        let plan = WorkoutPlan(.custom(CustomWorkout(activity: .running, warmup: WorkoutStep(goal: .open))))
        XCTAssertTrue(try XCTUnwrap(HealthKitService.exportWorkoutPlan(plan)).blocks.isEmpty)
    }

    func testDashboardCacheRoundTripWithOptionalHealthMetrics() throws {
        var summary = HealthSummary()
        summary.steps = 111
        let cache = DashboardCache(summary: summary, workouts: [], savedAt: .now)
        let data = try JSONEncoder().encode(cache)
        XCTAssertEqual(try JSONDecoder().decode(DashboardCache.self, from: data).summary.steps, 111)
    }

    func testIngestBatchesPreserveEveryWorkoutUnderByteLimit() throws {
        let base: [String: Any] = ["workouts": [], "daily": [["date": "2026-10-29"]]]
        let rows: [[String: Any]] = (0..<20).map { ["id": "run-\($0)", "title": String(repeating: "é", count: 100)] }
        let batches = try APIClient.workoutBatches(rows, base: base, limit: 1000)
        XCTAssertGreaterThan(batches.count, 1)
        XCTAssertEqual(batches.flatMap { $0 }.compactMap { $0["id"] as? String }, rows.compactMap { $0["id"] as? String })
        for batch in batches {
            var body = base
            body["workouts"] = batch
            XCTAssertLessThanOrEqual(try JSONSerialization.data(withJSONObject: body).count, 1000)
        }
        XCTAssertThrowsError(try APIClient.workoutBatches(rows, base: base, limit: 100))
        XCTAssertEqual(try APIClient.workoutBatches([], base: base).count, 1)
    }

    func testRouteSplitsUseMeasuredDistanceAndRejectSparseRoutes() {
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        let route = (0...400).map { index in
            CLLocation(coordinate: .init(latitude: 52 + Double(index) * 0.00005, longitude: 5),
                       altitude: 0, horizontalAccuracy: 5, verticalAccuracy: 5,
                       timestamp: start.addingTimeInterval(Double(index) * 2))
        }
        let splits = HealthKitService.routeSplits(route, events: [])
        XCTAssertEqual(splits.count, 2)
        XCTAssertEqual(splits[0].distanceMeters, 1000)
        XCTAssertGreaterThan(splits[0].durationSeconds, 350)
        XCTAssertLessThan(splits[0].durationSeconds, 370)
        XCTAssertTrue(HealthKitService.routeSplits([route[0], route[100]], events: []).isEmpty)
        let pause = HKWorkoutEvent(type: .pause, dateInterval: .init(start: start.addingTimeInterval(101), duration: 0), metadata: nil)
        XCTAssertTrue(HealthKitService.routeSplits(route, events: [pause]).isEmpty)
    }

    func testTelemetrySurvivesCacheRoundTripWithoutInventingMissingMetrics() throws {
        var workout = Workout(id: "run", title: "Run", startTime: .now, durationMinutes: 40, energyKcal: 300)
        var telemetry = WorkoutTelemetry()
        telemetry.heartRateSamples = [.init(time: "2026-10-29T08:00:00Z", bpm: 145)]
        telemetry.workoutEvents = [.init(type: "lap", startTime: "2026-10-29T08:00:00Z", endTime: "2026-10-29T08:05:00Z")]
        workout.telemetry = telemetry
        let data = try JSONEncoder().encode(workout)
        let decoded = try JSONDecoder().decode(Workout.self, from: data)
        XCTAssertEqual(decoded.telemetry, telemetry)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let fields = try XCTUnwrap(object["telemetry"] as? [String: Any])
        XCTAssertNil(fields["runningPowerWatts"])
        let payload = APIClient().workoutPayload(decoded)
        let wireData = try JSONSerialization.data(withJSONObject: payload)
        let wire = try XCTUnwrap(JSONSerialization.jsonObject(with: wireData) as? [String: Any])
        XCTAssertEqual((wire["heartRateSamples"] as? [[String: Any]])?.first?["bpm"] as? Double, 145)
        XCTAssertEqual(wire["id"] as? String, "run")
        XCTAssertNil(wire["telemetry"])
        XCTAssertNil(wire["runningPowerWatts"])
    }

    func testSwimLapsCarryStrokeStyleAndOnlyMeasuredStrokes() throws {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        func lap(_ offset: TimeInterval, style: Int?) -> HKWorkoutEvent {
            HKWorkoutEvent(type: .lap, dateInterval: .init(start: start.addingTimeInterval(offset), duration: 30),
                           metadata: style.map { [HKMetadataKeySwimmingStrokeStyle: NSNumber(value: $0)] })
        }
        let pause = HKWorkoutEvent(type: .pause, dateInterval: .init(start: start.addingTimeInterval(60), duration: 0), metadata: nil)
        let laps = HealthKitService.swimLaps(
            events: [lap(30, style: 4), pause, lap(0, style: 2), lap(90, style: nil)],
            strokes: [(start.addingTimeInterval(1), 8), (start.addingTimeInterval(15), 7), (start.addingTimeInterval(31), 12)]
        )
        XCTAssertEqual(laps.map(\.strokeStyle), ["freestyle", "breaststroke", nil])
        XCTAssertEqual(laps.map(\.strokeCount), [15, 12, nil])
        XCTAssertEqual(laps.map(\.durationSeconds), [30, 30, 30])
        XCTAssertEqual(HealthKitService.swimmingLocationType([HKMetadataKeySwimmingLocationType: NSNumber(value: 1)]), "pool")
        XCTAssertNil(HealthKitService.swimmingLocationType(nil))
    }

    func testRunningAndSwimmingTelemetryReachTheUploadPayload() throws {
        var workout = Workout(id: "swim", title: "Swimming", startTime: .now, durationMinutes: 30, energyKcal: 250)
        var telemetry = WorkoutTelemetry()
        telemetry.runningSpeedMetersPerSecond = 3.1
        telemetry.runningPowerSamples = [.init(time: "2026-10-29T08:00:00Z", endTime: "2026-10-29T08:00:03Z", value: 240)]
        telemetry.swimmingStrokeCount = 620
        telemetry.swimmingLapLengthMeters = 25
        telemetry.swimLaps = [.init(startTime: "2026-10-29T08:00:00Z", endTime: "2026-10-29T08:00:30Z", durationSeconds: 30, strokeStyle: "freestyle", strokeCount: 15)]
        workout.telemetry = telemetry
        let decoded = try JSONDecoder().decode(Workout.self, from: JSONEncoder().encode(workout))
        XCTAssertEqual(decoded.telemetry, telemetry)
        let wire = APIClient().workoutPayload(decoded)
        XCTAssertEqual(wire["runningSpeedMetersPerSecond"] as? Double, 3.1)
        XCTAssertEqual(wire["swimmingStrokeCount"] as? Double, 620)
        XCTAssertEqual((wire["swimLaps"] as? [[String: Any]])?.first?["strokeStyle"] as? String, "freestyle")
        XCTAssertEqual((wire["runningPowerSamples"] as? [[String: Any]])?.first?["value"] as? Double, 240)
        XCTAssertNil(wire["swimmingDistanceMeters"])
    }

    func testProgressaDetailDecodesWithoutLosingSetMetadata() throws {
        let json = #"""
        {
          "id":"progressa:p-123","source":"progressa","externalWorkoutId":"p-123",
          "title":"Strength","startTime":"2026-06-18T08:30:00Z","durationMinutes":0,"energyKcal":0,
          "progressaDetails":{"exerciseCount":1,"totalSets":2,"totalVolumeKg":540,"hasVolumeData":true,
            "exercises":[{"id":"bench","name":"Bench Press","muscleGroup":"Chest","sets":[
              {"weightKg":20,"reps":10,"rir":null,"side":null,"isWarmup":true,"createdAt":"a"},
              {"weightKg":60,"reps":8,"rir":2,"side":"left","isWarmup":false,"createdAt":"b"}
            ]}]}
        }
        """#.data(using: .utf8)!

        let workout = try JSONDecoder().decode(Workout.self, from: json)

        XCTAssertEqual(workout.progressaDetails?.exercises.first?.sets.count, 2)
        XCTAssertEqual(workout.progressaDetails?.exercises.first?.sets.last?.rir, 2)
        XCTAssertEqual(workout.progressaDetails?.exercises.first?.sets.last?.side, "left")
        XCTAssertEqual(workout.effectiveDurationMinutes, 9, accuracy: 0.01)
        XCTAssertGreaterThan(workout.effectiveEnergyKcal, 0)
    }

    func testEpochDateDecodes() throws {
        let json = #"{"id":"x","title":"Run","startTime":1750235400,"durationMinutes":30,"energyKcal":250}"#.data(using: .utf8)!
        let workout = try JSONDecoder().decode(Workout.self, from: json)
        XCTAssertEqual(workout.startTime.timeIntervalSince1970, 1_750_235_400, accuracy: 0.1)
        XCTAssertNil(workout.telemetry)
    }

    func testSwiftReferenceDateDecodesFromCache() throws {
        let start = ISO8601DateFormatter().date(from: "2026-07-04T16:32:00Z")!
        let cached = try JSONEncoder().encode(Workout(id: "x", title: "Swim", startTime: start, durationMinutes: 9, energyKcal: 62))
        let workout = try JSONDecoder().decode(Workout.self, from: cached)
        XCTAssertEqual(workout.startTime.timeIntervalSince1970, start.timeIntervalSince1970, accuracy: 0.1)
    }

    // --- Training tab write parity (§2.10): decode the shared-db.js /training/* response shapes exactly ---

    func testTrainingWorkoutDecodesSnakeCaseFields() throws {
        let json = #"{"id":"w1","user_id":"prog-user","title":"Push day","start_time":"2026-01-01T10:00:00.000Z","created_at":"2026-01-01T10:00:00.000Z"}"#.data(using: .utf8)!
        let workout = try JSONDecoder().decode(TrainingWorkout.self, from: json)
        XCTAssertEqual(workout.id, "w1")
        XCTAssertEqual(workout.title, "Push day")
        XCTAssertEqual(workout.startTime, "2026-01-01T10:00:00.000Z")
    }

    func testTrainingExerciseOptionDecodesSearchAndCreateShapes() throws {
        let search = #"{"id":"e1","name":"Bench Press","is_builtin":true,"primary_muscle_name":"Chest","weight_type":"standard"}"#.data(using: .utf8)!
        let option = try JSONDecoder().decode(TrainingExerciseOption.self, from: search)
        XCTAssertEqual(option.isBuiltin, true)
        XCTAssertEqual(option.primaryMuscleName, "Chest")

        let created = #"{"id":"e2","name":"Cable Fly","is_builtin":false,"weight_type":"standard"}"#.data(using: .utf8)!
        let custom = try JSONDecoder().decode(TrainingExerciseOption.self, from: created)
        XCTAssertNil(custom.primaryMuscleName)
        XCTAssertEqual(custom.isBuiltin, false)
    }

    func testTrainingExerciseResultDecodesBlockAndSets() throws {
        let json = #"{"block":{"id":"b1","workout_id":"w1","exercise_id":"e1","sort_order":0},"sets":[{"id":"s1","base_weight_kg":null,"weight_kg":60,"reps":8,"rir":2,"side":null,"is_warmup":false,"created_at":"2026-01-01T10:00:00.000Z"}]}"#.data(using: .utf8)!
        let result = try JSONDecoder().decode(TrainingExerciseResult.self, from: json)
        XCTAssertEqual(result.block.id, "b1")
        XCTAssertEqual(result.sets.first?.weightKg, 60)
        XCTAssertEqual(result.sets.first?.reps, 8)
        XCTAssertEqual(result.sets.first?.isWarmup, false)
    }

    func testTrainingSetInputValidForEntryMatchesProgressaNativeRule() {
        XCTAssertTrue(TrainingSetInput(weightKg: 60, reps: 8, rir: 2).isValidForEntry)
        XCTAssertTrue(TrainingSetInput(weightKg: 0, reps: 1, rir: nil).isValidForEntry)
        XCTAssertFalse(TrainingSetInput(weightKg: 60, reps: 0, rir: nil).isValidForEntry)
        XCTAssertFalse(TrainingSetInput(weightKg: nil, reps: 8, rir: nil).isValidForEntry)
        XCTAssertFalse(TrainingSetInput(weightKg: 60, reps: 8, rir: 11).isValidForEntry)
    }
}

/// Training plans sync with services/quantivita-mcp/server/src/training-plans.js (ISO-8601 dates,
/// the Swift enum shape for session sources). Plans libraries saved before sync must still load.
final class TrainingPlanSyncDecodingTests: XCTestCase {
    func testServerLibraryWithMcpPlanAndProposalDecodes() throws {
        let json = """
        {"revision":4,"plans":[{"id":"P1","name":"Upper / Lower","type":"strength","weeksCount":1,"sessionsPerWeek":1,
          "status":"draft","source":"mcp","sourceClient":"Claude","createdAt":"2026-12-15T12:00:00Z","revision":2,
          "updatedAt":"2026-12-15T12:01:00Z","updatedBy":"mcp","unmappedExercises":["Pendlay Row"],
          "days":[{"id":"D1","week":1,"index":0,"name":"Upper","kind":"strength",
            "exercises":[{"id":"E1","order":0,"exerciseName":"Bench Press","targetSets":3,"repRangeLow":6,"repRangeHigh":8}]}]}],
         "sessions":[{"id":"S1","date":"2026-12-17T07:00:00Z","weekNumber":1,"source":{"plan":{"planId":"P1","dayId":"D1"}}}],
         "templates":[],
         "proposals":[{"id":"X1","planId":"P1","baseRevision":2,"descriptions":["Week 1 · Upper: remove Row"],
           "changeSummaries":["Week 1 · Upper: remove Row"],"summary":"Lighter","sourceClient":"Claude",
           "createdAt":"2026-12-15T12:02:00Z","status":"open","changeCount":1,"undoAvailable":false}]}
        """
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let library = try decoder.decode(TrainingPlanSyncResponse.self, from: Data(json.utf8)).library
        XCTAssertEqual(library.plans.first?.revision, 2)
        XCTAssertEqual(library.plans.first?.unmappedExercises, ["Pendlay Row"])
        XCTAssertTrue(library.plans.first?.isUnreviewedAIDraft == true)
        XCTAssertEqual(library.resolvedPlanDay(for: library.sessions[0])?.day.name, "Upper")
        XCTAssertEqual(library.openProposal(forPlan: "P1")?.reviewItems, ["Week 1 · Upper: remove Row"])
    }

    func testLocalLibraryFromBeforeSyncStillDecodes() throws {
        let old = TrainingPlanLibrary(plans: [], sessions: [], templates: [])
        var data = try JSONEncoder().encode(old)
        var object = try JSONSerialization.jsonObject(with: data) as! [String: Any]
        object.removeValue(forKey: "proposals")
        object.removeValue(forKey: "deletedPlanIds")
        data = try JSONSerialization.data(withJSONObject: object)
        XCTAssertNoThrow(try JSONDecoder().decode(TrainingPlanLibrary.self, from: data))
    }

    func testStructuredRunAndRideTargetsRoundTrip() throws {
        let json = """
        {"id":"D5","week":5,"index":3,"weekday":"thu","name":"Tempo","kind":"running","exercises":[],
         "runTarget":{"style":"tempo","distanceKm":7,"description":"2 km in","structure":[
           {"kind":"warmup","distanceKm":2},
           {"kind":"repeat","repeat":3,"segments":[{"kind":"work","distanceKm":1.5,"paceMin":"6:20","paceMax":"6:30"},{"kind":"recovery","durationMin":2}]},
           {"kind":"cooldown","distanceKm":1}]}}
        """
        let day = try JSONDecoder().decode(PlanDay.self, from: Data(json.utf8))
        XCTAssertEqual(day.weekdayIndex, 3)
        XCTAssertEqual(day.runTarget?.structure?[1].repeatCount, 3)
        XCTAssertEqual(PlanSegment.flattened(day.runTarget?.structure ?? []).count, 8)
        let encoded = try JSONSerialization.jsonObject(with: JSONEncoder().encode(day)) as? [String: Any]
        let target = try XCTUnwrap(encoded?["runTarget"] as? [String: Any])
        XCTAssertEqual(((target["structure"] as? [[String: Any]])?[1])?["repeat"] as? Int, 3)

        let ride = PlanDay(id: "R", week: 1, index: 2, name: "Fiets Z2", kind: .cycling,
                           runTarget: RunTarget(distanceKm: nil, style: "endurance", durationMin: 60, powerWMin: 85, powerWMax: 110, indoor: true),
                           notes: nil, exercises: [], weekday: "wed")
        XCTAssertEqual(ride.runTarget?.targetLabels, ["85–110 W"])
        XCTAssertFalse(TrainingPlan(id: "P", name: "P", type: .hybrid, weeksCount: 1, sessionsPerWeek: 1, progressionNote: nil, status: .draft,
                                    source: .mcp, sourceClient: nil, createdAt: .now, reviewedAt: nil,
                                    days: [PlanDay(id: "H", week: 1, index: 0, name: "Ride", kind: .hybrid, runTarget: ride.runTarget, notes: nil, exercises: [])]).hasIncompleteDays)

        guard #available(iOS 17.0, *) else { return }
        let tempo = try XCTUnwrap(PlanWatchWorkout.customWorkout(for: day))
        XCTAssertNotNil(tempo.warmup)
        XCTAssertNotNil(tempo.cooldown)
        XCTAssertEqual(tempo.blocks.first?.iterations, 3)
        XCTAssertEqual(tempo.blocks.first?.steps.count, 2)
        XCTAssertNotNil(PlanWatchWorkout.customWorkout(for: ride))
        XCTAssertEqual(PlanWatchWorkout.speedKmh("6:00") ?? 0, 10, accuracy: 0.001)
    }
}

final class HealthWorkoutSyncTests: XCTestCase {
    private func workout(_ id: String, _ title: String = "Run") -> Workout {
        Workout(id: id, title: title, startTime: Date(timeIntervalSince1970: 1_000), durationMinutes: 30, energyKcal: 100, typeCode: 1)
    }

    func testOnlyWorkoutsNotOnScreenAreNew() {
        let shown = [workout("a", "with details"), workout("b")]
        XCTAssertEqual(WorkoutArrivals.missing(from: shown, in: [workout("a"), workout("c")]).map(\.id), ["c"])
        XCTAssertTrue(WorkoutArrivals.missing(from: shown, in: [workout("a")]).isEmpty)
        XCTAssertTrue(WorkoutArrivals.missing(from: shown, in: []).isEmpty)
    }

    func testAWorkoutThatArrivesDuringARefreshStaysOnScreen() {
        let shown = [workout("new"), workout("read"), workout("deleted")]
        let late = WorkoutArrivals.late(["new", "read"], shown: shown, fresh: [workout("read")])
        // "read" comes from the refresh itself; "deleted" is gone from Health and must go.
        XCTAssertEqual(late.map(\.id), ["new"])
    }

    func testSyncLabelShowsEachSourceState() {
        let state = WorkoutSyncState(id: "a", health: "synced", strava: "pending", progressa: "pending")
        XCTAssertEqual(WorkoutSyncLabel.text(state: state, pendingUpload: false), "Health ✓ · Strava ⏳ · Progressa ⏳")
        XCTAssertFalse(WorkoutSyncLabel.isComplete(state: state, pendingUpload: false))
        let done = WorkoutSyncState(id: "a", health: "synced", strava: "linked", progressa: nil)
        XCTAssertEqual(WorkoutSyncLabel.text(state: done, pendingUpload: false), "Health ✓ · Strava ✓")
        XCTAssertTrue(WorkoutSyncLabel.isComplete(state: done, pendingUpload: false))
        XCTAssertEqual(WorkoutSyncLabel.text(state: nil, pendingUpload: true), "Health ⏳")
        XCTAssertEqual(WorkoutSyncLabel.text(state: WorkoutSyncState(id: "a", health: "synced", strava: "none"), pendingUpload: false), "Health ✓ · Strava –")
        XCTAssertNil(WorkoutSyncLabel.text(state: nil, pendingUpload: false))
    }

    func testSyncStatusResponseParsesServerTimestamp() throws {
        let json = #"{"lastHealthSyncAt":"2026-12-19T10:00:00.123Z","workouts":[{"id":"x","health":"synced","healthReceivedAt":null,"strava":null,"progressa":"pending"}]}"#
        let response = try JSONDecoder().decode(HealthSyncStatusResponse.self, from: Data(json.utf8))
        XCTAssertEqual(response.workouts.first?.progressa, "pending")
        XCTAssertEqual(response.lastHealthSyncDate?.timeIntervalSince1970 ?? 0, 1_797_674_400.123, accuracy: 0.01)
    }

    func testUploadItemRoundTripsThroughTheQueueFile() throws {
        let item = HealthWorkoutSync.UploadItem(
            accountId: "acc", trigger: "observer", observedAt: Date(timeIntervalSince1970: 1_000),
            upserts: [["id": "HK-1", "distanceMeters": 5000.5, "averageHeartRate": NSNull()]], deletedIds: ["HK-0"]
        )
        let decoded = try JSONDecoder().decode(HealthWorkoutSync.UploadItem.self, from: JSONEncoder().encode(item))
        XCTAssertEqual(decoded.workoutIds, ["HK-1"])
        XCTAssertEqual(decoded.deletedIds, ["HK-0"])
        XCTAssertEqual(decoded.accountId, "acc")
        let body = try JSONSerialization.jsonObject(with: decoded.body()) as? [String: Any]
        XCTAssertEqual((body?["upserts"] as? [[String: Any]])?.first?["distanceMeters"] as? Double, 5000.5)
        XCTAssertEqual(body?["deletedIds"] as? [String], ["HK-0"])
        XCTAssertEqual(body?["trigger"] as? String, "observer")
    }

    func testWatchFinishedEventBecomesALogRowWithTheHealthKitId() throws {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let event = WatchFinishedWorkoutEvent(
            hkWorkoutUUID: "5A3F-UUID", externalId: "q-1", title: "Push day",
            activityTypeRaw: HKWorkoutActivityType.traditionalStrengthTraining.rawValue,
            start: start, end: start.addingTimeInterval(3000), durationSeconds: 2700,
            energyKcal: 320, distanceMeters: 0, averageHeartRate: 118, maxHeartRate: 160, finishedAt: start.addingTimeInterval(3001)
        )
        XCTAssertEqual(WatchFinishedWorkoutEvent.decode(from: event.asEventPayload), event)
        let workout = HealthKitService.watchFinishedWorkout(event)
        XCTAssertEqual(workout.id, "5A3F-UUID")
        XCTAssertEqual(workout.typeCode, 5)
        XCTAssertEqual(workout.durationMinutes, 45)
        XCTAssertEqual(workout.elapsedDurationMinutes, 50)
        XCTAssertEqual(workout.importedVia, "watch-direct")
        XCTAssertEqual(workout.distanceAvailable, false)
        XCTAssertEqual(APIClient().workoutPayload(workout)["id"] as? String, "5A3F-UUID")
    }

    func testWatchFinishedEventCarriesRoutePointsAndStaysCompatibleWithOlderWatches() throws {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let event = WatchFinishedWorkoutEvent(
            hkWorkoutUUID: "RUN-UUID", externalId: "q-run", title: nil,
            activityTypeRaw: HKWorkoutActivityType.running.rawValue,
            start: start, end: start.addingTimeInterval(1800), durationSeconds: 1800,
            energyKcal: 410, distanceMeters: 5200, averageHeartRate: 151, maxHeartRate: 178,
            finishedAt: start.addingTimeInterval(1801), routePointCount: 640
        )
        XCTAssertEqual(WatchFinishedWorkoutEvent.decode(from: event.asEventPayload)?.routePointCount, 640)

        // A watch on an older build sends no routePointCount: the iPhone treats that as
        // "no watch route" and attaches its own GPS track.
        var legacy = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(event)) as? [String: Any])
        legacy.removeValue(forKey: "routePointCount")
        let payload: [String: Any] = ["kind": WatchFinishedWorkoutEvent.kind, "payload": try JSONSerialization.data(withJSONObject: legacy)]
        let decoded = try XCTUnwrap(WatchFinishedWorkoutEvent.decode(from: payload))
        XCTAssertNil(decoded.routePointCount)
        XCTAssertEqual(decoded.hkWorkoutUUID, "RUN-UUID")
    }

    @MainActor
    func testLiveActivityKindPicksSymbolAndDistance() {
        XCTAssertEqual(WorkoutLiveActivityController.Kind.strength.symbol, "dumbbell.fill")
        XCTAssertFalse(WorkoutLiveActivityController.Kind.strength.showsDistance)
        XCTAssertEqual(WorkoutLiveActivityController.Kind.outdoor("cycling").symbol, "figure.outdoor.cycle")
        XCTAssertEqual(WorkoutLiveActivityController.Kind.outdoor("walking").symbol, "figure.walk")
        XCTAssertEqual(WorkoutLiveActivityController.Kind.outdoor("running").symbol, "figure.run")
        XCTAssertTrue(WorkoutLiveActivityController.Kind.outdoor("running").showsDistance)
    }

    func testWatchControlsDefaultToSilent() {
        let defaults = UserDefaults.standard
        let saved = defaults.object(forKey: "watchShowsControls")
        defer { defaults.set(saved, forKey: "watchShowsControls") }
        defaults.removeObject(forKey: "watchShowsControls")
        XCTAssertFalse(PhoneWorkoutMirroringService.watchShowsControls)
        defaults.set(true, forKey: "watchShowsControls")
        XCTAssertTrue(PhoneWorkoutMirroringService.watchShowsControls)
    }
}
