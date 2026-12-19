import XCTest
@testable import QuantivitaNative

final class StrengthProgressMathTests: XCTestCase {
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Amsterdam")!
        calendar.firstWeekday = 2
        return calendar
    }()
    private lazy var now = calendar.date(from: DateComponents(year: 2026, month: 12, day: 19, hour: 12))!

    private func workout(daysAgo: Int, exercises: [ProgressaExercise]) -> Workout {
        let date = calendar.date(byAdding: .day, value: -daysAgo, to: now)!
        let sets = exercises.reduce(0) { $0 + $1.sets.count }
        return Workout(id: "w\(daysAgo)", title: "Strength", startTime: date, durationMinutes: 45, energyKcal: 200, typeCode: 5,
                       progressaDetails: ProgressaDetails(exerciseCount: exercises.count, totalSets: sets, totalVolumeKg: 0, hasVolumeData: true, exercises: exercises))
    }

    private func bench(_ sets: [(Double, Int, Bool)]) -> ProgressaExercise {
        ProgressaExercise(id: "bench", name: "Bench press", muscleGroup: "chest", sets: sets.map { ProgressaSet(weightKg: $0.0, reps: $0.1, isWarmup: $0.2) })
    }

    func testBestSetPerSessionSkipsWarmupsAndPrefersReliableReps() {
        let workouts = [workout(daysAgo: 3, exercises: [bench([(40, 10, true), (80, 5, false), (60, 15, false)])])]
        let points = StrengthProgressMath.sessions(for: "bench press", in: workouts)
        XCTAssertEqual(points.count, 1)
        XCTAssertEqual(points[0].weightKg, 80)
        XCTAssertEqual(points[0].e1rm, 80 * (1 + 5.0 / 30), accuracy: 0.001)
        XCTAssertFalse(points[0].isHighRep)
    }

    func testHighRepOnlySessionIsFlaggedAndNeverAPersonalBest() {
        let workouts = [
            workout(daysAgo: 10, exercises: [bench([(70, 5, false)])]),
            workout(daysAgo: 5, exercises: [bench([(60, 20, false)])]),
            workout(daysAgo: 1, exercises: [bench([(75, 5, false)])]),
        ]
        let points = StrengthProgressMath.sessions(for: "bench press", in: workouts)
        XCTAssertEqual(points.map(\.isHighRep), [false, true, false])
        XCTAssertEqual(points.map(\.isPersonalBest), [false, false, true])
    }

    func testSetsPerMuscleGroupCountsHardSetsPerWeekAgainstFourWeekAverage() {
        var workouts: [Workout] = []
        for week in 1...4 { workouts.append(workout(daysAgo: week * 7, exercises: [bench([(80, 5, false), (80, 5, false), (80, 5, false), (80, 5, false)])])) }
        workouts.append(workout(daysAgo: 0, exercises: [bench([(80, 5, false), (40, 10, true)])]))
        let groups = StrengthProgressMath.setsPerMuscleGroup(workouts, weeks: 12, now: now, calendar: calendar)
        XCTAssertEqual(groups.count, 1)
        XCTAssertEqual(groups[0].name, "Chest")
        XCTAssertEqual(groups[0].thisWeek, 1)
        XCTAssertEqual(groups[0].average, 4, accuracy: 0.001)
    }

    func testVolumeComparesLastFourWeeksWithTheFourBefore() {
        let workouts = [
            workout(daysAgo: 3, exercises: [bench([(100, 5, false)])]),
            workout(daysAgo: 35, exercises: [bench([(80, 5, false)])]),
        ]
        let volume = StrengthProgressMath.volume(workouts, now: now, calendar: calendar)
        XCTAssertEqual(volume.currentKg, 500)
        XCTAssertEqual(volume.previousKg, 400)
        XCTAssertEqual(volume.change ?? 0, 0.25, accuracy: 0.001)
    }
}
