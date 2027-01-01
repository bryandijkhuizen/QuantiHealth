import XCTest
@testable import ProgressaNative

@MainActor
final class StravaTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_798_800_000)
    private let defaults = UserDefaults(suiteName: "strava-\(UUID())")!
    private var now = Date()
    private lazy var workout = ProgressaWorkout(
        id: "AAAA-1", title: "Push Day", createdAt: start,
        exercises: [ProgressaExercise(id: "b", name: "Bench Press", sets: [ProgressaWorkoutSet(id: "s", weightKg: 80, reps: 8, isWarmup: false)])],
        startedAt: start, endedAt: start.addingTimeInterval(3_000)
    )

    private func model(_ service: FakeStrava, user: String = "user") async -> StravaModel {
        let model = StravaModel(service: service, defaults: defaults, now: { [unowned self] in now })
        model.session = { renewed in ProgressaSession(accessToken: renewed ? "new" : "old", refreshToken: "", userId: user, expiresAt: .distantFuture) }
        model.open(userId: user)
        await model.refresh()
        return model
    }

    func testConnectingChecksTheAnswerOfStrava() async {
        let service = FakeStrava(connected: false)
        let model = await model(service)
        XCTAssertTrue(model.isAvailable)
        XCTAssertFalse(model.isConnected)

        model.authorize = { _ in nil } // closed by the user
        var connected = await model.connect()
        XCTAssertFalse(connected)
        XCTAssertNil(model.problem)

        model.authorize = { _ in URL(string: "progressa://quantivita.app/strava-auth?code=c&state=someone-else") }
        connected = await model.connect()
        XCTAssertFalse(connected)
        XCTAssertNotNil(model.problem)
        XCTAssertTrue(service.exchanged.isEmpty)

        model.authorize = { page in URL(string: "progressa://quantivita.app/strava-auth?code=c&scope=read,activity:write&state=\(page.lastPathComponent)") }
        connected = await model.connect()
        XCTAssertTrue(connected)
        XCTAssertNil(model.problem)
        XCTAssertEqual(service.exchanged, ["c read,activity:write"])
    }

    func testSharingSendsTheWorkoutAndRemembersTheActivity() async {
        let service = FakeStrava()
        let model = await model(service)
        model.heartRate = { [start] _, _ in [(start.addingTimeInterval(12), 120.4), (start, 90), (start.addingTimeInterval(2), 95), (start.addingTimeInterval(-9), 80)] }
        XCTAssertNil(model.activityURL(workoutId: workout.id))
        await model.share(workout, title: " Chest ", usesPounds: true, calories: 210, asNew: true)
        XCTAssertEqual(service.requests, [StravaShareRequest(
            workoutId: "AAAA-1", title: "Chest", usesPounds: true, utcOffset: TimeZone.current.secondsFromGMT(for: start), calories: 210, heartRate: [[0, 90], [12, 120]], onlyExisting: false
        )])
        XCTAssertEqual(model.shares[workout.id], .done(StravaShareResult(activityId: "55", result: .created)))
        XCTAssertEqual(model.activityURL(workoutId: workout.id)?.absoluteString, "https://www.strava.com/activities/55")

        var open = workout
        open.endedAt = nil
        await model.share(open, title: "", usesPounds: false, calories: nil)
        XCTAssertEqual(service.requests.count, 1, "a workout in progress is not sent")
    }

    func testExercisesAreAddedOnceStravaHasTheRecording() async {
        let service = FakeStrava()
        let model = await model(service)
        service.result = StravaShareResult(activityId: nil, result: .waiting)
        await model.share(workout, title: "", usesPounds: false, calories: nil)
        XCTAssertEqual(service.requests.last?.onlyExisting, true, "never a new activity by itself")
        XCTAssertTrue(model.isWaiting(workoutId: workout.id))
        XCTAssertNil(model.activityURL(workoutId: workout.id))

        // The app was closed in between.
        let later = await self.model(service)
        XCTAssertTrue(later.isWaiting(workoutId: workout.id))
        service.result = StravaShareResult(activityId: "55", result: .added)
        await later.refresh()
        XCTAssertFalse(later.isWaiting(workoutId: workout.id))
        XCTAssertNotNil(later.activityURL(workoutId: workout.id))
        let count = service.requests.count
        await later.refresh()
        XCTAssertEqual(service.requests.count, count)
    }

    func testWaitingEndsAfterTwoDaysAndStaysWithItsUser() async {
        let service = FakeStrava()
        let model = await model(service)
        service.result = StravaShareResult(activityId: nil, result: .waiting)
        await model.share(workout, title: "", usesPounds: false, calories: nil)
        model.open(userId: "other")
        XCTAssertFalse(model.isWaiting(workoutId: workout.id))
        model.open(userId: "user")
        XCTAssertTrue(model.isWaiting(workoutId: workout.id))
        now += StravaModel.patience + 1
        let count = service.requests.count
        await model.refresh()
        XCTAssertFalse(model.isWaiting(workoutId: workout.id))
        XCTAssertEqual(service.requests.count, count)
    }

    func testAWithdrawnConnectionAsksToConnectAgain() async {
        let service = FakeStrava()
        let model = await model(service)
        service.failure = StravaError.notConnected
        await model.share(workout, title: "", usesPounds: false, calories: nil)
        XCTAssertFalse(model.isConnected)
        XCTAssertEqual(model.shares[workout.id], .failed("Connect Strava again to share this workout."))
        model.clearShare(workout.id)
        XCTAssertNil(model.shares[workout.id])
    }

    func testAnotherUserSeesNothingOfThePreviousOne() async {
        let model = await model(FakeStrava())
        await model.share(workout, title: "", usesPounds: false, calories: nil)
        model.open(userId: "other")
        XCTAssertNil(model.status)
        XCTAssertTrue(model.shares.isEmpty)
    }

    func testTheServerRequestsAndItsRefusals() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StravaURLProtocol.self]
        let service = StravaService(baseURL: URL(string: "https://server.test")!, urlSession: URLSession(configuration: configuration))
        let session = ProgressaSession(accessToken: "token", refreshToken: "", userId: "user", expiresAt: .distantFuture)
        StravaURLProtocol.response = (200, #"{"available":true,"connected":true,"viaQuantivita":true,"shared":{"w":"9"}}"#)
        let status = try await service.status(session: session)
        XCTAssertEqual(status, StravaStatus(available: true, connected: true, viaQuantivita: true, shared: ["w": "9"]))
        _ = try await service.disconnect(session: session)
        XCTAssertEqual(StravaURLProtocol.requests.map { "\($0.httpMethod ?? "") \($0.url?.path ?? "")" }, ["GET /api/progressa/strava", "DELETE /api/progressa/strava"])
        XCTAssertEqual(StravaURLProtocol.requests.last?.value(forHTTPHeaderField: "authorization"), "Bearer token")

        StravaURLProtocol.response = (200, #"{"activityId":null,"result":"processing"}"#)
        let request = StravaShareRequest(workoutId: "w", title: "", usesPounds: false, utcOffset: 0, calories: nil, heartRate: [])
        let result = try await service.share(request, session: session)
        XCTAssertEqual(result, StravaShareResult(activityId: nil, result: .processing))

        StravaURLProtocol.response = (409, #"{"error":"x","code":"strava_not_connected"}"#)
        do { _ = try await service.share(request, session: session); XCTFail("Expected a refusal") } catch { XCTAssertEqual(error as? StravaError, .notConnected) }
        StravaURLProtocol.response = (409, #"{"error":"Finish the workout first.","code":"workout_open"}"#)
        do { _ = try await service.share(request, session: session); XCTFail("Expected a refusal") } catch { XCTAssertEqual(error.localizedDescription, "Finish the workout first.") }
        StravaURLProtocol.response = (401, #"{"error":"Unauthorized"}"#)
        do { _ = try await service.share(request, session: session); XCTFail("Expected a refusal") }
        catch { guard case ProgressaClientError.server(401, _) = error else { return XCTFail("\(error)") } }
    }
}

private final class FakeStrava: StravaServing {
    var connected: Bool
    var failure: Error?
    var exchanged: [String] = []
    var requests: [StravaShareRequest] = []
    var result = StravaShareResult(activityId: "55", result: .created)
    init(connected: Bool = true) { self.connected = connected }

    private var current: StravaStatus { StravaStatus(available: true, connected: connected, viaQuantivita: false, shared: [:]) }
    func status(session: ProgressaSession) async throws -> StravaStatus { current }
    func authorizeURL(state: String, session: ProgressaSession) async throws -> URL { URL(string: "https://strava.test/\(state)")! }
    func exchange(code: String, scope: String, session: ProgressaSession) async throws -> StravaStatus { exchanged.append("\(code) \(scope)"); connected = true; return current }
    func disconnect(session: ProgressaSession) async throws -> StravaStatus { connected = false; return current }
    func share(_ request: StravaShareRequest, session: ProgressaSession) async throws -> StravaShareResult {
        if let failure { throw failure }
        requests.append(request)
        return result
    }
}

private final class StravaURLProtocol: URLProtocol {
    static var requests: [URLRequest] = []
    static var response = (200, "{}")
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
