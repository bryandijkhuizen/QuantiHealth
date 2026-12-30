import XCTest
@testable import QuantivitaNative

final class ProgressaWorkoutLinkerTests: XCTestCase {
    private let start = ISO8601DateFormatter().date(from: "2026-06-18T18:00:00Z")!

    func testOnlyExplicitlyLinkedWorkoutAttachesToHealthActivity() {
        let health = healthWorkout(id: "health-1")
        let linked = progressaWorkout(id: "progressa-1", linked: true)
        let unlinked = progressaWorkout(id: "progressa-2", linked: false)

        let result = ProgressaWorkoutLinker.attach([unlinked, linked], to: [health])

        XCTAssertEqual(result.count, 1)
        XCTAssertEqual(result[0].id, "health-1")
        XCTAssertEqual(result[0].externalWorkoutId, "progressa-1")
        XCTAssertEqual(result[0].progressaDetails?.totalSets, 1)
        XCTAssertFalse(result[0].isProgressa)
    }

    func testLinkedWorkoutWithoutMatchingHealthActivityIsNotShown() {
        let linked = progressaWorkout(id: "progressa-1", linked: true)
        let otherHealth = healthWorkout(id: "health-2", start: start.addingTimeInterval(3_600))

        let result = ProgressaWorkoutLinker.attach([linked], to: [otherHealth])

        XCTAssertEqual(result.count, 1)
        XCTAssertNil(result[0].progressaDetails)
        XCTAssertNil(result[0].externalWorkoutId)
    }

    func testRemovedLinkClearsPreviouslyCachedDetails() {
        var health = healthWorkout(id: "health-1")
        health.externalWorkoutId = "deleted-progressa"
        health.progressaDetails = details

        let result = ProgressaWorkoutLinker.attach([], to: [health])

        XCTAssertNil(result[0].externalWorkoutId)
        XCTAssertNil(result[0].progressaDetails)
    }

    func testDuplicateLinksCannotCreateStandaloneOrDuplicateHealthRows() {
        let links = [
            progressaWorkout(id: "z-workout", linked: true),
            progressaWorkout(id: "a-workout", linked: true),
        ]

        let result = ProgressaWorkoutLinker.attach(links, to: [healthWorkout(id: "health-1")])

        XCTAssertEqual(result.count, 1)
        XCTAssertEqual(result[0].externalWorkoutId, "a-workout")
    }

    func testEmptyProgressaLogDoesNotLabelHealthActivity() {
        var empty = progressaWorkout(id: "empty-log", linked: true)
        empty.progressaDetails = emptyDetails

        let result = ProgressaWorkoutLinker.attach([empty], to: [healthWorkout(id: "ride")])

        XCTAssertEqual(result.map(\.id), ["ride"])
        let ride = result.first { $0.id == "ride" }
        XCTAssertNil(ride?.progressaDetails)
        XCTAssertNil(ride?.externalWorkoutId)
    }

    func testLogShowsEveryProgressaWorkoutOnce() {
        let unlinked = progressaWorkout(id: "legs", linked: false)
        let linkedRow = progressaWorkout(id: "chest", linked: true)
        let mergedAwayRow = progressaWorkout(id: "back", linked: true)
        var empty = progressaWorkout(id: "empty", linked: false)
        empty.progressaDetails = emptyDetails
        var chest = healthWorkout(id: "health-chest")
        chest.externalWorkoutId = "chest"
        var mergedAway = healthWorkout(id: "health-back")
        mergedAway.externalWorkoutId = "back"
        let walk = healthWorkout(id: "walk")

        // A linked workout shows as its Health activity, one hidden by a merge stays hidden, an
        // empty log is left out, and one without a Health activity gets a row of its own.
        let log = AppModel.logWorkouts(display: [chest, walk], all: [chest, walk, mergedAway], training: [unlinked, linkedRow, mergedAwayRow, empty])

        XCTAssertEqual(log.count, 3)
        XCTAssertEqual(Set(log.map(\.id)), ["health-chest", "walk", "progressa:legs"])
        XCTAssertEqual(log.first { $0.isProgressa }?.sourceLabel, "Progressa")
    }

    func testUniqueTrainingWorkoutsDropsRepeatedRows() {
        let row = progressaWorkout(id: "same", linked: false)
        XCTAssertEqual(AppModel.uniqueTrainingWorkouts([row, row]).map(\.id), ["progressa:same"])
    }

    // 21-12-2026: a kettlebell log (11:06:40–11:50:50) and the Watch's strength workout
    // (11:06:48–11:50:53) were never paired: the log had no stored link, so it was skipped.
    func testUnlinkedLogMatchesStrengthWorkoutStartedSecondsApart() {
        var log = progressaWorkout(id: "kettlebell", linked: false)
        log.startTime = start
        log.durationMinutes = 44 + 10.0 / 60
        var watch = healthWorkout(id: "F729EDC0", start: start.addingTimeInterval(8))
        watch.typeCode = 5
        watch.durationMinutes = 44 + 5.0 / 60

        let result = ProgressaWorkoutLinker.attach([log], to: [watch])

        XCTAssertEqual(result.map(\.id), ["F729EDC0"])
        XCTAssertEqual(result[0].externalWorkoutId, "kettlebell")
        XCTAssertNotNil(result[0].progressaDetails)
        XCTAssertNotNil(result[0].healthActivityLink)
    }

    func testUnlinkedLogDoesNotMatchANonStrengthActivity() {
        let log = progressaWorkout(id: "kettlebell", linked: false)
        var walk = healthWorkout(id: "walk")
        walk.typeCode = 2
        let result = ProgressaWorkoutLinker.attach([log], to: [walk])
        XCTAssertEqual(result.map(\.id), ["walk"])
        XCTAssertNil(result[0].progressaDetails)
    }

    func testUnlinkedLogDoesNotMatchAStrengthWorkoutMinutesOff() {
        let log = progressaWorkout(id: "kettlebell", linked: false)
        var other = healthWorkout(id: "later", start: start.addingTimeInterval(5 * 60))
        other.typeCode = 5
        let result = ProgressaWorkoutLinker.attach([log], to: [other])
        XCTAssertNil(result.first { $0.id == "later" }?.progressaDetails)
    }

    func testCachedEmptyLogLinkIsNotPreserved() {
        var cached = healthWorkout(id: "ride")
        cached.externalWorkoutId = "empty-log"
        cached.progressaDetails = emptyDetails

        let result = ProgressaWorkoutLinker.preserveLinks(from: [cached], on: [healthWorkout(id: "ride")])

        XCTAssertNil(result[0].progressaDetails)
        XCTAssertNil(result[0].externalWorkoutId)
    }

    private var emptyDetails: ProgressaDetails {
        ProgressaDetails(
            exerciseCount: 1, totalSets: 1, totalVolumeKg: 0, hasVolumeData: false,
            exercises: [ProgressaExercise(
                id: "ride", name: "Cycling", muscleGroup: nil,
                sets: [ProgressaSet(weightKg: nil, reps: nil, rir: nil, side: nil, isWarmup: false, createdAt: nil)]
            )]
        )
    }

    func testManualLinkWithHealthTimesAttachesTrainingToThatHealthWorkout() {
        let health = healthWorkout(id: "health-1", start: start.addingTimeInterval(45))
        var training = progressaWorkout(id: "progressa-1", linked: false)
        let end = health.startTime.addingTimeInterval(health.effectiveDurationMinutes * 60)
        training.healthActivityLink = HealthActivityLink(
            healthStart: health.startTime.ISO8601Format(), healthEnd: end.ISO8601Format(),
            activityType: "50", durationSeconds: 3_600
        )
        let result = ProgressaWorkoutLinker.attach([training], to: [health])
        XCTAssertEqual(result.map(\.id), ["health-1"])
        XCTAssertEqual(result.first?.externalWorkoutId, "progressa-1")
    }

    private func healthWorkout(id: String, start: Date? = nil) -> Workout {
        Workout(id: id, title: "Strength Training", startTime: start ?? self.start, durationMinutes: 60, energyKcal: 300, typeCode: 50)
    }

    private func progressaWorkout(id: String, linked: Bool) -> Workout {
        Workout(
            id: "progressa:\(id)", source: "progressa", externalWorkoutId: id,
            title: "Upper Body", startTime: start, durationMinutes: 60, energyKcal: 0,
            healthActivityLink: linked ? HealthActivityLink(
                healthStart: "2026-06-18T18:00:00Z", healthEnd: "2026-06-18T19:00:00Z",
                activityType: "Traditional Strength Training", durationSeconds: 3_600
            ) : nil,
            progressaDetails: details
        )
    }

    private var details: ProgressaDetails {
        ProgressaDetails(
            exerciseCount: 1, totalSets: 1, totalVolumeKg: 800, hasVolumeData: true,
            exercises: [ProgressaExercise(
                id: "bench", name: "Bench Press", muscleGroup: "Chest",
                sets: [ProgressaSet(weightKg: 80, reps: 10, rir: 2, side: nil, isWarmup: false, createdAt: nil)]
            )]
        )
    }
}

final class HeartRateBackfillTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_798_000_000)

    func testWorkoutUploadedWithoutHeartRateIsRememberedForBackfill() {
        let watch = Workout(id: "F729EDC0", title: "Strength training", startTime: now, durationMinutes: 44, energyKcal: 265, typeCode: 5)
        XCTAssertTrue(HealthWorkoutSync.lacksHeartRate(watch))

        var withHeartRate = watch
        withHeartRate.averageHeartRate = 112
        XCTAssertFalse(HealthWorkoutSync.lacksHeartRate(withHeartRate))

        let blip = Workout(id: "blip", title: "Walk", startTime: now, durationMinutes: 1, energyKcal: 2, typeCode: 2)
        XCTAssertFalse(HealthWorkoutSync.lacksHeartRate(blip))
    }

    func testBackfillRetriesRecentWorkoutsAndDropsOldOnes() {
        let plan = HealthWorkoutSync.heartRateBackfillPlan([
            "today": now.addingTimeInterval(-3600),
            "old": now.addingTimeInterval(-49 * 3600),
        ], now: now)
        XCTAssertEqual(plan.retry, ["today"])
        XCTAssertEqual(plan.expired, ["old"])
    }
}
