import Foundation

/// Training statistics and weekly goals of the signed-in user. Nothing is stored on the phone: the
/// numbers come from the server and Apple Health each time.
@MainActor
final class AnalysisModel: ObservableObject {
    enum LoadState: Equatable { case idle, loading, loaded, failed(String) }

    @Published private(set) var strength: [AnalysisWorkout] = []
    @Published private(set) var strengthState: LoadState = .idle
    @Published private(set) var progress: TrainingProgress?
    @Published private(set) var progressState: LoadState = .idle
    @Published private(set) var index: StrengthIndex?
    @Published private(set) var indexState: LoadState = .idle
    /// Tells the muscle group of an exercise.
    @Published private(set) var library: [ProgressaExerciseLibraryItem] = []
    @Published private(set) var performance = PerformanceData()
    @Published private(set) var performanceState: LoadState = .idle
    @Published private(set) var health: [AnalysisWorkout] = []
    @Published private(set) var isReadingHealth = false
    @Published private(set) var needsHealthPermission = false

    /// A usable sign-in; `true` asks for a new token after the server refused the current one.
    var session: (Bool) async -> ProgressaSession? = { _ in nil }

    var exerciseLibrary: () async -> [ProgressaExerciseLibraryItem] = { [] }

    private(set) var userId: String?
    private let service: any TrainingAnalysisServing
    private let healthService: any AnalysisHealthServing
    private var indexRequest = 0
    private var healthRequest = 0
    /// Looked up on Strava since the app started; a failed one is tried again next launch.
    private var askedStrava: Set<String> = []

    init(service: any TrainingAnalysisServing = TrainingAnalysisService(), healthService: any AnalysisHealthServing = AnalysisHealthKitService()) {
        self.service = service
        self.healthService = healthService
    }

    /// Called on every change of user: nobody sees numbers of the previous one.
    func open(userId next: String?) {
        guard next != userId else { return }
        userId = next
        strength = []; strengthState = .idle
        progress = nil; progressState = .idle
        index = nil; indexState = .idle; indexRequest += 1
        library = []
        performance = PerformanceData(); performanceState = .idle
        health = []; isReadingHealth = false; healthRequest += 1
        askedStrava = []
    }

    // MARK: Loading

    /// Always a year back, so another period needs no new request.
    func loadStrength() async {
        let since = Calendar.current.date(byAdding: .weekOfYear, value: -52, to: .now) ?? .distantPast
        await load(\.strengthState) { try await self.service.strengthHistory(since: since, session: $0) } store: { self.strength = $0.filter { $0.details != nil } }
    }

    func loadProgress() async {
        await load(\.progressState) { try await self.service.trainingProgress(session: $0) } store: { self.progress = $0 }
    }

    /// The newest period wins when the user changes it during a request.
    func loadIndex(from: String?, to: String?) async {
        indexRequest += 1
        let request = indexRequest
        await load(\.indexState, isCurrent: { self.indexRequest == request }) {
            try await self.service.progressIndex(from: from, to: to, session: $0)
        } store: { self.index = $0 }
    }

    func loadLibrary() async {
        guard library.isEmpty, let userId else { return }
        let found = await exerciseLibrary()
        if self.userId == userId { library = found }
    }

    /// Performance of the last `days` days: Apple Health on this phone plus what the server adds.
    func loadPerformance(days: Int) async {
        async let server: Void = loadServerPerformance()
        await readHealth(days: days)
        await server
        await matchStrava()
    }

    private func loadServerPerformance() async {
        await load(\.performanceState) { try await self.service.performance(session: $0) } store: { self.performance = $0 }
    }

    func allowHealth(days: Int) async {
        try? await healthService.requestPermission()
        await readHealth(days: days)
        await matchStrava()
    }

    var performanceWorkouts: [AnalysisWorkout] { performance.workouts(with: health) }

    private func readHealth(days: Int) async {
        healthRequest += 1
        let request = healthRequest
        needsHealthPermission = await healthService.needsPermission()
        guard !needsHealthPermission, healthRequest == request else { return }
        isReadingHealth = true
        let since = Calendar.current.date(byAdding: .day, value: -days, to: .now) ?? .distantPast
        let found = await healthService.activities(since: since)
        guard healthRequest == request else { return }
        isReadingHealth = false
        if !Task.isCancelled { health = found }
    }

    private func matchStrava() async {
        guard let userId, performanceState == .loaded else { return }
        while !Task.isCancelled {
            let batch = Array(performance.neverMatched(in: health).filter { !askedStrava.contains($0.id) }.prefix(TrainingAnalysisService.maxStravaMatches))
            guard !batch.isEmpty else { return }
            askedStrava.formUnion(batch.map(\.id))
            guard let found = try? await withSession(userId, { try await self.service.matchStrava(batch, session: $0) }), self.userId == userId else { return }
            performance.power.merge(found) { _, new in new }
        }
    }

    private func load<T>(_ state: ReferenceWritableKeyPath<AnalysisModel, LoadState>, isCurrent: () -> Bool = { true },
                         _ request: @escaping (ProgressaSession) async throws -> T, store: (T) -> Void) async {
        guard let userId else { return }
        self[keyPath: state] = .loading
        do {
            let value = try await withSession(userId, request)
            guard self.userId == userId, isCurrent() else { return }
            store(value)
            self[keyPath: state] = .loaded
        } catch {
            guard self.userId == userId, isCurrent() else { return }
            // Leaving the screen is not a failure; the next visit loads again.
            self[keyPath: state] = Task.isCancelled ? .idle : .failed(Self.text(for: error))
        }
    }

    private func withSession<T>(_ userId: String, _ request: (ProgressaSession) async throws -> T) async throws -> T {
        guard let current = await session(false), current.userId == userId else { throw URLError(.userAuthenticationRequired) }
        do { return try await request(current) }
        catch ProgressaClientError.server(401, _) {
            guard let renewed = await session(true), renewed.userId == userId else { throw URLError(.userAuthenticationRequired) }
            return try await request(renewed)
        }
    }

    private static func text(for error: Error) -> String {
        switch error {
        case let error as URLError where error.code == .userAuthenticationRequired: return "Your sign-in could not be renewed. Try again, or sign in again."
        case is URLError: return "No connection. Your statistics need the internet."
        case is DecodingError: return "The server gave an answer this version cannot read. Update Progressa and try again."
        default: return error.localizedDescription
        }
    }
}
