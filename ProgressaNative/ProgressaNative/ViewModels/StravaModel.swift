import AuthenticationServices
import UIKit

/// The user's Strava connection, and which workouts are on Strava.
@MainActor
final class StravaModel: ObservableObject {
    enum ShareState: Equatable { case sharing, done(StravaShareResult), failed(String) }

    @Published private(set) var status: StravaStatus?
    @Published private(set) var shares: [String: ShareState] = [:]
    @Published private(set) var isBusy = false
    @Published var problem: String?
    /// Shared, but Strava does not have the recording yet. Tried again whenever the app opens.
    @Published private var waiting: [String: Waiting] = [:] {
        didSet { if let userId { defaults.set(try? JSONEncoder().encode(waiting), forKey: Self.key(userId)) } }
    }

    /// A usable sign-in; `true` asks for a new token after the server refused the current one.
    var session: (Bool) async -> ProgressaSession? = { _ in nil }
    /// Shows Strava's own page and gives back the address it ends on. Nil when the user closes it.
    var authorize: (URL) async throws -> URL? = { try await StravaSignIn().run($0) }
    /// Heart rate from Apple Health during a workout.
    var heartRate: (_ start: Date, _ end: Date) async -> [(date: Date, bpm: Double)] = { _, _ in [] }

    private struct Waiting: Codable { var request: StravaShareRequest; var until: Date }
    static let patience: TimeInterval = 48 * 3_600

    private let service: any StravaServing
    private let defaults: UserDefaults
    private let now: () -> Date
    private var userId: String?
    private var isAddingWaiting = false

    init(service: any StravaServing = StravaService(), defaults: UserDefaults = .standard, now: @escaping () -> Date = { Date() }) {
        self.service = service
        self.defaults = defaults
        self.now = now
    }

    var isAvailable: Bool { status?.available == true }
    var isConnected: Bool { status?.connected == true }

    func open(userId next: String?) {
        guard next != userId else { return }
        userId = next
        status = nil; shares = [:]; problem = nil
        waiting = next.flatMap { defaults.data(forKey: Self.key($0)) }.flatMap { try? JSONDecoder().decode([String: Waiting].self, from: $0) } ?? [:]
    }

    func activityURL(workoutId: String) -> URL? {
        status?.shared[workoutId.lowercased()].flatMap { URL(string: "https://www.strava.com/activities/\($0)") }
    }

    /// Quiet: without a connection Strava is simply not shown yet.
    func refresh() async {
        guard let user = userId, let found = try? await request({ try await self.service.status(session: $0) }), user == userId else { return }
        status = found
        await addWaiting()
    }

    func isWaiting(workoutId: String) -> Bool { waiting[workoutId] != nil }
    func stopWaiting(workoutId: String) { waiting[workoutId] = nil }

    private func addWaiting() async {
        guard isConnected, !isAddingWaiting, let user = userId else { return }
        isAddingWaiting = true
        defer { isAddingWaiting = false }
        for (id, item) in waiting where shares[id] != .sharing {
            guard item.until > now() else { waiting[id] = nil; continue }
            let result = try? await request { try await self.service.share(item.request, session: $0) }
            guard user == userId else { return }
            // One that fails, such as a deleted workout, does not hold up the others.
            if let result, result.result != .waiting { finish(id, result) }
        }
    }

    private func finish(_ workoutId: String, _ result: StravaShareResult) {
        waiting[workoutId] = nil
        if shares[workoutId] != nil { shares[workoutId] = .done(result) }
        if let activity = result.activityId { status?.shared[workoutId.lowercased()] = activity }
    }

    private static func key(_ userId: String) -> String { "progressa.strava.waiting.\(userId)" }

    @discardableResult
    func connect() async -> Bool {
        await change {
            let state = UUID().uuidString
            let page = try await self.request { try await self.service.authorizeURL(state: state, session: $0) }
            guard let back = try await self.authorize(page) else { return nil }
            let items = URLComponents(url: back, resolvingAgainstBaseURL: false)?.queryItems ?? []
            func value(_ name: String) -> String? { items.first { $0.name == name }?.value }
            if value("error") == "access_denied" { return nil }
            guard value("state") == state, let code = value("code") else { throw StravaError.unexpected }
            return try await self.request { try await self.service.exchange(code: code, scope: value("scope") ?? "", session: $0) }
        }
        return isConnected
    }

    func disconnect() async { await change { try await self.request { try await self.service.disconnect(session: $0) } } }

    /// `asNew`: make an activity when Strava has none. Strava may put that one in Apple Health.
    func share(_ workout: ProgressaWorkout, title: String, usesPounds: Bool, calories: Double?, asNew: Bool = false) async {
        guard let user = userId, shares[workout.id] != .sharing, let start = workout.startedAt, let end = workout.endedAt else { return }
        shares[workout.id] = .sharing
        let body = StravaShareRequest(
            workoutId: workout.id, title: title.trimmingCharacters(in: .whitespacesAndNewlines), usesPounds: usesPounds,
            utcOffset: TimeZone.current.secondsFromGMT(for: start), calories: calories, heartRate: asNew ? Self.thinned(await heartRate(start, end), since: start) : [], onlyExisting: !asNew
        )
        do {
            let result = try await request { try await self.service.share(body, session: $0) }
            guard user == userId else { return }
            guard result.result == .waiting else { return finish(workout.id, result) }
            shares[workout.id] = .done(result)
            waiting[workout.id] = Waiting(request: body, until: now().addingTimeInterval(Self.patience))
        } catch {
            guard user == userId else { return }
            if error as? StravaError == .notConnected { status?.connected = false }
            shares[workout.id] = .failed(Self.text(for: error))
        }
    }

    /// Opening the share screen starts clean after an earlier attempt.
    func clearShare(_ workoutId: String) { if shares[workoutId] != .sharing { shares[workoutId] = nil } }

    /// At most one reading per five seconds: enough for a graph, small to send.
    static func thinned(_ samples: [(date: Date, bpm: Double)], since start: Date) -> [[Int]] {
        var result: [[Int]] = []
        for sample in samples.sorted(by: { $0.date < $1.date }) {
            let second = Int(sample.date.timeIntervalSince(start).rounded())
            guard second >= 0, second - (result.last?[0] ?? -5) >= 5 else { continue }
            result.append([second, Int(sample.bpm.rounded())])
        }
        return result
    }

    private func change(_ work: @escaping () async throws -> StravaStatus?) async {
        guard !isBusy, let user = userId else { return }
        isBusy = true; problem = nil
        defer { isBusy = false }
        do {
            let next = try await work()
            if let next, user == userId { status = next }
        } catch { if user == userId { problem = Self.text(for: error) } }
    }

    private func request<T>(_ run: (ProgressaSession) async throws -> T) async throws -> T {
        guard let user = userId, let current = await session(false), current.userId == user else { throw URLError(.userAuthenticationRequired) }
        do { return try await run(current) }
        catch ProgressaClientError.server(401, _) {
            guard let renewed = await session(true), renewed.userId == user else { throw URLError(.userAuthenticationRequired) }
            return try await run(renewed)
        }
    }

    private static func text(for error: Error) -> String {
        if let error = error as? StravaError { return error.localizedDescription }
        if let error = error as? URLError, error.code != .userAuthenticationRequired { return "No connection. Try again when you are online." }
        return "This did not work. Try again later."
    }
}

@MainActor
private final class StravaSignIn: NSObject, ASWebAuthenticationPresentationContextProviding {
    private var web: ASWebAuthenticationSession?

    func run(_ url: URL) async throws -> URL? {
        defer { web = nil }
        do {
            return try await withCheckedThrowingContinuation { (done: CheckedContinuation<URL, Error>) in
                let web = ASWebAuthenticationSession(url: url, callbackURLScheme: "progressa") { back, error in
                    if let back { done.resume(returning: back) } else { done.resume(throwing: error ?? StravaError.unexpected) }
                }
                web.presentationContextProvider = self
                self.web = web
                web.start() // A failed start also ends in the handler above.
            }
        } catch let error as ASWebAuthenticationSessionError where error.code == .canceledLogin { return nil }
    }

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let scene = scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
        return scene?.windows.first(where: \.isKeyWindow) ?? scene?.windows.first ?? ASPresentationAnchor()
    }
}
