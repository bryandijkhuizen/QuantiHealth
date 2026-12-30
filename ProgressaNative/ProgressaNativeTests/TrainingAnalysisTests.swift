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

        AnalysisURLProtocol.response = (200, #"{"goals":{"trackingStart":"2026-11-09","timeZone":"Europe/Amsterdam","minStrengthSessions":2,"strengthMinMinutes":20,"longRunKm":10,"shortRunKm":5,"shortRunsNeeded":2},"weeks":[{"week":1,"start":"2026-12-28","current":true,"days":[{"weekday":"ma","date":"2026-12-28","status":"done","planned":null},{"weekday":"di","date":"2026-12-29","status":"done","planned":null,"strengthDone":false}],"strengthSessions":1,"runs":[10.02],"rideCount":0,"rideMinutes":0,"strengthOk":false,"runOk":true,"weekOk":false}],"strengthStreak":3,"weeksOk":2,"weeksCompleted":7}"#)
        let progress = try await service.trainingProgress(session: session)
        XCTAssertEqual(progress.currentWeek?.days.first?.state, .done)
        XCTAssertEqual(progress.currentWeek?.days.map(\.strengthDone), [nil, false])

        AnalysisURLProtocol.response = (502, #"{"error":"Your training data could not be read. Try again later."}"#)
        do { _ = try await service.progressIndex(from: "2026-11-01", to: nil, session: session); XCTFail("Expected an error") }
        catch { XCTAssertEqual(error.localizedDescription, "Your training data could not be read. Try again later.") }
        XCTAssertEqual(AnalysisURLProtocol.requests.last?.url?.query, "from=2026-11-01")
    }

    // MARK: Whose numbers

    func testAnotherUserNeverSeesTheNumbersOfThePrevious() async {
        let service = FakeAnalysisService(), analysis = makeAnalysis(service)
        analysis.open(userId: "user-a")
        await analysis.loadStrength(); await analysis.loadProgress()
        XCTAssertEqual(analysis.strength.count, 1)
        XCTAssertNotNil(analysis.progress)

        // Signed out and in as someone else while an answer for the first user is on its way.
        service.beforeAnswer = { analysis.open(userId: "user-b") }
        await analysis.loadStrength()
        XCTAssertTrue(analysis.strength.isEmpty)
        XCTAssertNil(analysis.progress)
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

    // MARK: Helpers

    private func strength(daysAgo: Int, _ sets: [(Double, Int, Bool)]) -> AnalysisWorkout {
        AnalysisWorkout(id: "w\(daysAgo)", title: "Strength", startTime: calendar.date(byAdding: .day, value: -daysAgo, to: now)!, durationMinutes: 45,
                        details: .init(exercises: [StrengthExercise(name: "Bench press", muscleGroup: "chest", sets: sets.map { StrengthSet(weightKg: $0.0, reps: $0.1, isWarmup: $0.2) })]))
    }

    private func makeAnalysis(_ service: FakeAnalysisService) -> AnalysisModel {
        let analysis = AnalysisModel(service: service)
        analysis.session = { [session] _ in session }
        return analysis
    }
}

@MainActor
private final class FakeAnalysisService: TrainingAnalysisServing {
    var errors: [Error] = []
    var beforeAnswer: (() -> Void)?

    private func check() throws {
        if !errors.isEmpty { throw errors.removeFirst() }
        if let beforeAnswer { self.beforeAnswer = nil; beforeAnswer() }
    }

    func strengthHistory(since: Date, session: ProgressaSession) async throws -> [AnalysisWorkout] {
        try check()
        return [AnalysisWorkout(id: "1", title: "Strength", startTime: .now, durationMinutes: 40, details: .init(exercises: []))]
    }
    func progressIndex(from: String?, to: String?, session: ProgressaSession) async throws -> StrengthIndex { try check(); return StrengthIndex(loggedDates: [], exercises: []) }
    func trainingProgress(session: ProgressaSession) async throws -> TrainingProgress {
        try check()
        return TrainingProgress(goals: .init(minStrengthSessions: 2), weeks: [], strengthStreak: 0)
    }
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
