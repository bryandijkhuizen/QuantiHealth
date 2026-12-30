import CoreLocation
import XCTest
@testable import ProgressaNative

/// The calculation tests came along from Quantivita (StrengthProgressMathTests, InsightsAnalysisTests)
/// with the same data and results.
@MainActor
final class TrainingAnalysisTests: XCTestCase {
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Amsterdam")!
        calendar.firstWeekday = 2
        return calendar
    }()
    private lazy var now = calendar.date(from: DateComponents(year: 2026, month: 12, day: 19, hour: 12))!
    private let session = ProgressaSession(accessToken: "access-a", refreshToken: "refresh", userId: "user-a", expiresAt: .distantFuture)
    private let otherSession = ProgressaSession(accessToken: "access-b", refreshToken: "refresh", userId: "user-b", expiresAt: .distantFuture)

    // MARK: Strength progress

    func testBestSetPerSessionSkipsWarmupsAndPrefersReliableReps() {
        let points = StrengthProgressMath.sessions(for: "bench press", in: [strength(daysAgo: 3, [(40, 10, true), (80, 5, false), (60, 15, false)])])
        XCTAssertEqual(points.count, 1)
        XCTAssertEqual(points[0].weightKg, 80)
        XCTAssertEqual(points[0].e1rm, 80 * (1 + 5.0 / 30), accuracy: 0.001)
        XCTAssertFalse(points[0].isHighRep)
    }

    func testHighRepOnlySessionIsFlaggedAndNeverAPersonalBest() {
        let workouts = [strength(daysAgo: 10, [(70, 5, false)]), strength(daysAgo: 5, [(60, 20, false)]), strength(daysAgo: 1, [(75, 5, false)])]
        let points = StrengthProgressMath.sessions(for: "bench press", in: workouts)
        XCTAssertEqual(points.map(\.isHighRep), [false, true, false])
        XCTAssertEqual(points.map(\.isPersonalBest), [false, false, true])
    }

    func testSetsPerMuscleGroupCountsHardSetsPerWeekAgainstFourWeekAverage() {
        let four = Array(repeating: (80.0, 5, false), count: 4)
        let workouts = (1...4).map { strength(daysAgo: $0 * 7, four) } + [strength(daysAgo: 0, [(80, 5, false), (40, 10, true)])]
        let groups = StrengthProgressMath.setsPerMuscleGroup(workouts, weeks: 12, now: now, calendar: calendar)
        XCTAssertEqual(groups.map(\.name), ["Chest"])
        XCTAssertEqual(groups[0].thisWeek, 1)
        XCTAssertEqual(groups[0].average, 4, accuracy: 0.001)
    }

    func testVolumeComparesLastFourWeeksWithTheFourBefore() {
        let volume = StrengthProgressMath.volume([strength(daysAgo: 3, [(100, 5, false)]), strength(daysAgo: 35, [(80, 5, false)])], now: now, calendar: calendar)
        XCTAssertEqual(volume.currentKg, 500)
        XCTAssertEqual(volume.previousKg, 400)
        XCTAssertEqual(volume.change ?? 0, 0.25, accuracy: 0.001)
    }

    // MARK: Performance

    func testFastestSplitWindowSkipsPartialSplits() {
        let splits = [(1000.0, 300.0), (1000, 290), (1000, 280), (1000, 310), (400, 100)].map { KilometerSplit(distanceMeters: $0.0, durationSeconds: $0.1) }
        XCTAssertEqual(PerformanceMath.fastestSplitWindow(splits, kilometers: 2), 570)
        XCTAssertNil(PerformanceMath.fastestSplitWindow(splits, kilometers: 5))
    }

    func testPaceBestsFallBackToWholeRunAverage() throws {
        let bests = PerformanceMath.paceBests([AnalysisWorkout(id: "run", title: "Run", startTime: now, durationMinutes: 50, distanceMeters: 10_000, typeCode: 1)])
        let tenK = try XCTUnwrap(bests.first { $0.kilometers == 10 })
        XCTAssertEqual(tenK.seconds, 3000, accuracy: 0.01)
        XCTAssertTrue(tenK.isEstimate)
        XCTAssertNil(bests.first { $0.kilometers == 21 })
    }

    func testPowerCurveTakesBestRidePerWindow() {
        func ride(_ id: String, _ fiveMinutes: Double) -> AnalysisWorkout {
            AnalysisWorkout(id: id, title: "Ride", startTime: now, durationMinutes: 60, typeCode: 3,
                            stravaPower: StravaPower(status: "matched", bestPowerWatts: ["300": fiveMinutes, "3600": nil]))
        }
        let curve = PerformanceMath.powerCurve([ride("a", 250), ride("b", 280)])
        XCTAssertEqual(curve.map(\.seconds), [300])
        XCTAssertEqual(curve.first?.watts, 280)
    }

    func testEfficiencyTrendRisesWhenSpeedPerBeatImproves() {
        let runs = (0..<5).map { index in
            AnalysisWorkout(id: "r\(index)", title: "Run", startTime: calendar.date(byAdding: .day, value: index * 7, to: now)!,
                            durationMinutes: 50, distanceMeters: 10_000 + Double(index) * 200, averageHeartRate: 150, typeCode: 1)
        }
        let points = PerformanceMath.efficiency(runs, rides: false)
        XCTAssertEqual(points.count, 5)
        XCTAssertEqual(points[0].value, 200.0 / 150, accuracy: 0.0001)
        XCTAssertGreaterThan(PerformanceMath.trendPercent(points)!, 5)
    }

    func testRideEfficiencyPrefersStravaPowerAndHeartRateFromAppleHealth() {
        var ride = AnalysisWorkout(id: "a", title: "Ride", startTime: now, durationMinutes: 60, averageHeartRate: 140, typeCode: 3, avgPowerWatts: 150, normalizedPowerWatts: 170,
                                   stravaPower: StravaPower(status: "matched", normalizedPowerWatts: 210, averageHeartRate: 100))
        XCTAssertEqual(PerformanceMath.efficiency([ride], rides: true).first?.value, 1.5)
        ride.stravaPower = nil
        XCTAssertEqual(PerformanceMath.efficiency([ride], rides: true).first?.value ?? 0, 170.0 / 140, accuracy: 0.0001)
    }

    func testSplitsComeFromTheRouteAndNeverBridgeAGap() {
        // 3 m/s: 1 km in 333.3 s.
        func route(_ seconds: [Int]) -> [CLLocation] {
            seconds.map { CLLocation(coordinate: .init(latitude: 52 + Double($0) * 3 / 111_194.93, longitude: 5), altitude: 0, horizontalAccuracy: 5, verticalAccuracy: 5, timestamp: now.addingTimeInterval(Double($0))) }
        }
        let splits = ActivityReadings.splits(route(Array(stride(from: 0, through: 700, by: 5))), events: [])
        XCTAssertEqual(splits.count, 2)
        XCTAssertEqual(splits[0].durationSeconds, 333.3, accuracy: 3)
        XCTAssertTrue(ActivityReadings.splits(route([0, 5, 60, 65]), events: []).isEmpty)
        let doubled = route([0, 5, 5, 10])
        XCTAssertEqual(ActivityReadings.withoutDuplicates(doubled).count, 3)
    }

    func testNormalizedPowerNeedsEverySecond() {
        func samples(_ count: Int) -> [ActivityReadings.PowerSample] {
            (0..<count).map { .init(start: now.addingTimeInterval(Double($0)), end: now.addingTimeInterval(Double($0 + 1)), watts: 200) }
        }
        XCTAssertEqual(ActivityReadings.normalizedPower(samples(60), start: now, end: now.addingTimeInterval(60)) ?? 0, 200, accuracy: 0.001)
        XCTAssertEqual(ActivityReadings.normalizedPower(samples(30), start: now, end: now.addingTimeInterval(30)) ?? 0, 200, accuracy: 0.001)
        XCTAssertNil(ActivityReadings.normalizedPower(samples(60), start: now, end: now.addingTimeInterval(120)))
        var gap = samples(60); gap.remove(at: 20)
        XCTAssertNil(ActivityReadings.normalizedPower(gap, start: now, end: now.addingTimeInterval(59)))
    }

    func testCombinedWorkoutsReplaceTheirParts() {
        func run(_ id: String, strava: Bool = false) -> AnalysisWorkout {
            var run = AnalysisWorkout(id: id, title: "Run", startTime: now, durationMinutes: 30, distanceMeters: 5000, typeCode: 1)
            run.isFromStrava = strava
            return run
        }
        let data = PerformanceData(stravaConnected: true, power: ["A": StravaPower(status: "matched", normalizedPowerWatts: 200), "B": StravaPower(status: "unmatched")],
                                   merged: [run("M")], hiddenWorkoutIds: ["P1", "P2"])
        let health = [run("A", strava: true), run("B", strava: true), run("C", strava: true), run("D"), run("P1", strava: true), run("P2")]
        let workouts = data.workouts(with: health)
        XCTAssertEqual(Set(workouts.map(\.id)), ["A", "B", "C", "D", "M"])
        XCTAssertEqual(workouts.first { $0.id == "A" }?.stravaPower?.normalizedPowerWatts, 200)
        XCTAssertNil(workouts.first { $0.id == "B" }?.stravaPower)
        XCTAssertEqual(data.neverMatched(in: health).map(\.id), ["C"])
    }

    // MARK: Progress Index

    func testIndexSummaryAveragesTheChosenExercisesPerMuscleGroup() {
        func row(_ id: String, _ name: String, _ index: Double) -> StrengthIndex.Exercise {
            .init(id: id, name: name, days: 2, baseline: .init(day: "2026-11-01", total: 50, reps: 5), current: .init(day: "2026-12-01", total: 60, reps: 5), index: index)
        }
        let rows = [row("1", "Bench", 1.2), row("2", "Fly", 1.0), row("3", "Squat", 1.5), row("4", "Unknown", 0.9)]
        let library = [("1", "Bench", "Chest"), ("x", "fly", "Chest"), ("3", "Squat", "Legs")].map {
            ProgressaExerciseLibraryItem(id: $0.0, name: $0.1, muscleGroup: $0.2, weightType: .standard, isBuiltin: true)
        }
        let all = IndexSummary(rows, chosen: nil, library: library)
        XCTAssertEqual(all.overall ?? 0, 1.15, accuracy: 0.0001)
        XCTAssertEqual(all.muscleGroups.map(\.name), ["Legs", "Chest", "Other"])
        XCTAssertEqual(all.muscleGroups[1].index, 1.1, accuracy: 0.0001)
        XCTAssertEqual(all.exercises.map(\.id), ["3", "1", "2", "4"])
        XCTAssertEqual(IndexSummary(rows, chosen: ["1"], library: library).overall, 1.2)
        XCTAssertNil(IndexSummary(rows, chosen: [], library: library).overall)
    }

    // MARK: Server

    func testAnswersOfTheServerAreRead() async throws {
        let service = TrainingAnalysisService(baseURL: URL(string: "https://example.test")!, urlSession: AnalysisURLProtocol.session())
        AnalysisURLProtocol.requests = []
        AnalysisURLProtocol.response = (200, #"""
        {"workouts":[{"id":"progressa:1","title":"Push","startTime":"2026-12-01T10:00:00.123456+00:00","durationMinutes":null,"energyKcal":0,"typeCode":5,"averageHeartRate":null,
        "progressaDetails":{"exerciseCount":1,"exercises":[{"id":"b","name":"Bench Press","muscleGroup":null,"sets":[{"weightKg":null,"totalWeightKg":80,"reps":5,"rir":1.5,"isWarmup":false,"createdAt":"2026-12-01T10:05:00Z"}]}]}},
        {"id":"progressa:2","title":null,"startTime":"2026-12-02T10:00:00Z","durationMinutes":40.5,"typeCode":5}]}
        """#)
        let history = try await service.strengthHistory(since: now, session: session)
        XCTAssertEqual(history.count, 2)
        XCTAssertEqual(history[0].startTime.timeIntervalSince1970, 1_796_119_200, accuracy: 1)
        XCTAssertEqual(StrengthProgressMath.sessions(for: "bench press", in: history).first?.weightKg, 80)
        let request = try XCTUnwrap(AnalysisURLProtocol.requests.last)
        XCTAssertEqual(request.url?.path, "/api/progressa/strength-history")
        XCTAssertEqual(request.value(forHTTPHeaderField: "authorization"), "Bearer access-a")
        XCTAssertFalse(request.url?.absoluteString.contains("user-a") ?? true, "The sign-in alone says whose data it is")

        AnalysisURLProtocol.response = (200, #"{"stravaConnected":true,"ftpWatts":null,"power":{"R":{"status":"matched","bestPowerWatts":{"300":280,"3600":null},"normalizedPowerWatts":230,"averageHeartRate":null},"X":{"status":"unmatched"}},"merged":[],"hiddenWorkoutIds":["P"]}"#)
        let performance = try await service.performance(session: session)
        XCTAssertEqual(performance.power["R"]?.bestPowerWatts?["300"], 280)
        XCTAssertNil(performance.ftpWatts)

        AnalysisURLProtocol.response = (200, #"{"goals":{"trackingStart":"2026-11-09","timeZone":"Europe/Amsterdam","minStrengthSessions":2,"strengthMinMinutes":20,"longRunKm":10,"shortRunKm":5,"shortRunsNeeded":2},"weeks":[{"week":1,"start":"2026-12-28","current":true,"days":[{"weekday":"ma","date":"2026-12-28","status":"done","planned":null}],"strengthSessions":1,"runs":[10.02],"rideCount":0,"rideMinutes":0,"strengthOk":false,"runOk":true,"weekOk":false}],"strengthStreak":3,"weeksOk":2,"weeksCompleted":7}"#)
        let progress = try await service.trainingProgress(session: session)
        XCTAssertEqual(progress.currentWeek?.days.first?.state, .done)

        AnalysisURLProtocol.response = (502, #"{"error":"Your training data could not be read. Try again later."}"#)
        do { _ = try await service.progressIndex(from: "2026-11-01", to: nil, session: session); XCTFail("Expected an error") }
        catch { XCTAssertEqual(error.localizedDescription, "Your training data could not be read. Try again later.") }
        XCTAssertEqual(AnalysisURLProtocol.requests.last?.url?.query, "from=2026-11-01")
    }

    // MARK: Whose numbers

    func testAnotherUserNeverSeesTheNumbersOfThePrevious() async {
        let service = FakeAnalysisService(), analysis = makeAnalysis(service)
        analysis.open(userId: "user-a")
        await analysis.loadStrength(); await analysis.loadProgress(); await analysis.loadPerformance(days: 90)
        XCTAssertEqual(analysis.strength.count, 1)
        XCTAssertNotNil(analysis.progress)

        // Signed out and in as someone else while an answer for the first user is on its way.
        service.beforeAnswer = { analysis.open(userId: "user-b") }
        await analysis.loadStrength()
        XCTAssertTrue(analysis.strength.isEmpty)
        XCTAssertNil(analysis.progress)
        XCTAssertTrue(analysis.health.isEmpty)
        XCTAssertEqual(analysis.strengthState, .idle)
    }

    func testARefusedSignInIsRenewedOnce() async {
        let service = FakeAnalysisService(), analysis = makeAnalysis(service)
        var renewals = 0
        analysis.session = { [session] refresh in if refresh { renewals += 1 }; return session }
        analysis.open(userId: "user-a")
        service.errors = [ProgressaClientError.server(401, "")]
        await analysis.loadStrength()
        XCTAssertEqual(renewals, 1)
        XCTAssertEqual(analysis.strengthState, .loaded)

        analysis.session = { [otherSession] _ in otherSession }
        await analysis.loadProgress()
        XCTAssertNil(analysis.progress, "A sign-in of someone else is never used")
        service.errors = [URLError(.notConnectedToInternet)]
        analysis.session = { [session] _ in session }
        await analysis.loadProgress()
        XCTAssertEqual(analysis.progressState, .failed("No connection. Your statistics need the internet."))
    }

    func testStravaIsAskedInSmallGroupsAndOnlyOnce() async {
        let service = FakeAnalysisService(), health = FakeHealthService()
        health.workouts = (0..<23).map { index in
            var ride = AnalysisWorkout(id: "R\(index)", title: "Ride", startTime: .now, durationMinutes: 60, typeCode: 3)
            ride.isFromStrava = true
            return ride
        }
        service.performanceData = PerformanceData(stravaConnected: true)
        let analysis = makeAnalysis(service, health)
        analysis.open(userId: "user-a")
        await analysis.loadPerformance(days: 90)
        XCTAssertEqual(service.matched.map(\.count), [10, 10, 3])
        XCTAssertEqual(PerformanceMath.powerCurve(analysis.performanceWorkouts).first?.watts, 250)
        await analysis.loadPerformance(days: 30)
        XCTAssertEqual(service.matched.count, 3)
    }

    func testAppleHealthIsOnlyReadAfterItWasAskedFor() async {
        let health = FakeHealthService(), analysis = makeAnalysis(FakeAnalysisService(), health)
        health.asks = true
        health.workouts = [AnalysisWorkout(id: "R", title: "Run", startTime: .now, durationMinutes: 30, distanceMeters: 5000, typeCode: 1)]
        analysis.open(userId: "user-a")
        await analysis.loadPerformance(days: 90)
        XCTAssertTrue(analysis.needsHealthPermission)
        XCTAssertTrue(analysis.health.isEmpty)
        await analysis.allowHealth(days: 90)
        XCTAssertFalse(analysis.needsHealthPermission)
        XCTAssertEqual(analysis.health.map(\.id), ["R"])
    }

    // MARK: Helpers

    private func strength(daysAgo: Int, _ sets: [(Double, Int, Bool)]) -> AnalysisWorkout {
        AnalysisWorkout(id: "w\(daysAgo)", title: "Strength", startTime: calendar.date(byAdding: .day, value: -daysAgo, to: now)!, durationMinutes: 45, typeCode: 5,
                        details: .init(exercises: [StrengthExercise(name: "Bench press", muscleGroup: "chest", sets: sets.map { StrengthSet(weightKg: $0.0, reps: $0.1, isWarmup: $0.2) })]))
    }

    private func makeAnalysis(_ service: FakeAnalysisService, _ health: FakeHealthService? = nil) -> AnalysisModel {
        let analysis = AnalysisModel(service: service, healthService: health ?? FakeHealthService())
        analysis.session = { [session] _ in session }
        return analysis
    }
}

@MainActor
private final class FakeAnalysisService: TrainingAnalysisServing {
    var errors: [Error] = []
    var beforeAnswer: (() -> Void)?
    var performanceData = PerformanceData()
    var matched: [[String]] = []

    private func check() throws {
        if !errors.isEmpty { throw errors.removeFirst() }
        if let beforeAnswer { self.beforeAnswer = nil; beforeAnswer() }
    }

    func strengthHistory(since: Date, session: ProgressaSession) async throws -> [AnalysisWorkout] {
        try check()
        return [AnalysisWorkout(id: "1", title: "Strength", startTime: .now, durationMinutes: 40, typeCode: 5, details: .init(exercises: []))]
    }
    func progressIndex(from: String?, to: String?, session: ProgressaSession) async throws -> StrengthIndex { try check(); return StrengthIndex(loggedDates: [], exercises: []) }
    func trainingProgress(session: ProgressaSession) async throws -> TrainingProgress {
        try check()
        return TrainingProgress(goals: .init(minStrengthSessions: 2, longRunKm: 10, shortRunKm: 5, shortRunsNeeded: 2), weeks: [], strengthStreak: 0, weeksOk: 0, weeksCompleted: 0)
    }
    func performance(session: ProgressaSession) async throws -> PerformanceData { try check(); return performanceData }
    func matchStrava(_ workouts: [AnalysisWorkout], session: ProgressaSession) async throws -> [String: StravaPower] {
        try check()
        matched.append(workouts.map(\.id))
        return Dictionary(uniqueKeysWithValues: workouts.map { ($0.id, StravaPower(status: "matched", bestPowerWatts: ["300": 250])) })
    }
}

@MainActor
private final class FakeHealthService: AnalysisHealthServing {
    var asks = false
    var workouts: [AnalysisWorkout] = []
    func needsPermission() async -> Bool { asks }
    func requestPermission() async throws { asks = false }
    func activities(since: Date) async -> [AnalysisWorkout] { workouts }
}

private final class AnalysisURLProtocol: URLProtocol {
    static var requests: [URLRequest] = []
    static var response = (200, "{}")

    static func session() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [AnalysisURLProtocol.self]
        return URLSession(configuration: configuration)
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        Self.requests.append(request)
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: Self.response.0, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(Self.response.1.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}
