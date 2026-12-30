import XCTest
@testable import ProgressaNative

final class StrengthPlateauTests: XCTestCase {
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Amsterdam")!
        return calendar
    }()
    private lazy var now = calendar.date(from: DateComponents(year: 2026, month: 12, day: 19, hour: 12))!

    func testNoNewBestForSixWeeksIsAPlateau() throws {
        let found = plateaus([(100, 97.5), (60, 100), (35, 100), (25, 97.5), (14, 100), (3, 100)])
        let plateau = try XCTUnwrap(found.first)
        XCTAssertEqual(found.count, 1)
        XCTAssertEqual(plateau.name, "Bench press")
        XCTAssertEqual(plateau.bestE1rm, 100 * (1 + 5.0 / 30), accuracy: 0.001)
        XCTAssertEqual(plateau.bestDate, day(60))
        XCTAssertEqual(plateau.change, 0, accuracy: 0.0001)
        XCTAssertEqual(plateau.recentSessions, 4)
        XCTAssertEqual(plateau.weeksSinceBest(now: now), 8)
    }

    func testANewBestIsNoPlateauButARoundingDifferenceIs() {
        XCTAssertTrue(plateaus([(60, 100), (35, 100), (25, 100), (14, 102.5), (3, 100)]).isEmpty)
        XCTAssertEqual(plateaus([(60, 100), (35, 100), (25, 100), (14, 100.5), (3, 100)]).count, 1)
    }

    func testGettingWeakerCountsAsStalled() throws {
        let plateau = try XCTUnwrap(plateaus([(60, 100), (35, 95), (25, 95), (14, 92.5), (3, 90)]).first)
        XCTAssertEqual(plateau.change, -0.05, accuracy: 0.0001)
    }

    func testComingBackAfterABreakIsNoPlateau() {
        XCTAssertTrue(plateaus([(80, 100), (35, 80), (25, 84), (14, 88), (3, 92)]).isEmpty)
    }

    func testNeedsEnoughRecentWorkoutsAndSomethingToCompareWith() {
        XCTAssertTrue(plateaus([(60, 100), (25, 100), (14, 100), (3, 100)]).isEmpty, "three workouts")
        XCTAssertTrue(plateaus([(35, 100), (25, 100), (14, 100), (3, 100)]).isEmpty, "nothing before")
        XCTAssertTrue(plateaus([(200, 120), (35, 100), (25, 100), (14, 100), (3, 100)]).isEmpty, "the old best is too long ago")
        XCTAssertTrue(plateaus([(60, 100), (40, 100), (35, 100), (30, 100), (25, 100)]).isEmpty, "no longer trained")
    }

    func testSetsOverTenRepsAndWarmupsDoNotCount() {
        let workouts = [workout(60, 100), workout(35, 100), workout(25, 100), workout(14, 100), workout(3, 100, reps: 15)]
        XCTAssertTrue(StrengthPlateauMath.plateaus(workouts, now: now, calendar: calendar).isEmpty)
    }

    func testTheLongestStallComesFirst() {
        let bench = [60, 35, 25, 14, 3].map { workout($0, 100) }, squat = [90, 34, 24, 13, 2].map { workout($0, 140, name: "Squat") }
        XCTAssertEqual(StrengthPlateauMath.plateaus(bench + squat, now: now, calendar: calendar).map(\.name), ["Squat", "Bench press"])
    }

    func testVolumePerMuscleGroupComparesFourWeeks() {
        let workouts = [workout(3, 100), workout(5, 50, name: "Squat", muscle: "legs"), workout(35, 80), workout(80, 200)]
        let volume = StrengthProgressMath.volumePerMuscleGroup(workouts, now: now, calendar: calendar)
        XCTAssertEqual(volume.map(\.name), ["Chest", "Legs"])
        XCTAssertEqual(volume.map(\.currentKg), [500, 250])
        XCTAssertEqual(volume.map(\.previousKg), [400, 0])
        XCTAssertEqual(volume[0].change ?? 0, 0.25, accuracy: 0.0001)
        XCTAssertNil(volume[1].change)
    }

    private func plateaus(_ days: [(Int, Double)]) -> [StrengthPlateauMath.Plateau] {
        StrengthPlateauMath.plateaus(days.map { workout($0.0, $0.1) }, now: now, calendar: calendar)
    }

    private func day(_ ago: Int) -> Date { calendar.date(byAdding: .day, value: -ago, to: now)! }

    private func workout(_ daysAgo: Int, _ weight: Double, reps: Int = 5, name: String = "Bench press", muscle: String = "chest") -> AnalysisWorkout {
        let sets = [StrengthSet(weightKg: weight * 2, reps: 5, isWarmup: true), StrengthSet(weightKg: weight, reps: reps)]
        return AnalysisWorkout(id: "\(name)\(daysAgo)", title: "Strength", startTime: day(daysAgo), durationMinutes: 45,
                               details: .init(exercises: [StrengthExercise(name: name, muscleGroup: muscle, sets: sets)]))
    }
}
