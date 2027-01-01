#if DEBUG
import Foundation

/// Made-up data behind `--live-preview`, to look at the workout screens without an account or a server.
@MainActor
enum LiveWorkoutPreview {
    static let isActive = ProcessInfo.processInfo.arguments.contains("--live-preview")
    /// `--watch` connects the made-up workout to the Apple Watch app on a paired simulator, with the real Apple Health there.
    static let usesWatch = ProcessInfo.processInfo.arguments.contains("--watch")

    private static let session = ProgressaSession(accessToken: "preview", refreshToken: "preview", userId: "preview", expiresAt: .distantFuture)

    static func makeModel() -> ProgressaModel {
        // Other tabs have services of their own; nothing in a preview may reach a server.
        URLProtocol.registerClass(NoNetwork.self)
        let defaults = UserDefaults(suiteName: "progressa.live-preview")!
        defaults.removePersistentDomain(forName: "progressa.live-preview")
        let cache = WorkoutCache(directory: FileManager.default.temporaryDirectory.appendingPathComponent("live-preview"))
        let live = LiveWorkoutModel(
            defaults: defaults, heartRateSource: usesWatch ? nil : PreviewHeartRate(), healthStore: usesWatch ? StrengthHealthStore() : PreviewHealthStore(),
            watch: usesWatch ? PhoneWatchLink(transport: WatchConnectivityTransport.shared, defaults: defaults) : nil
        )
        let model = ProgressaModel(workoutService: PreviewWorkoutService(), workoutCache: cache, live: live, strava: makeStrava())
        model.session = session // at once: the watch can ask before the first screen is there
        return model
    }

    /// Strava made up: `--strava-off` starts without a connection, `--strava-waiting` as if it does not have the recording yet.
    private static func makeStrava() -> StravaModel {
        let strava = StravaModel(service: PreviewStrava())
        strava.authorize = { page in URL(string: "progressa://quantivita.app/strava-auth?code=preview&scope=read&state=\(page.lastPathComponent)") }
        return strava
    }

    static func start(_ model: ProgressaModel) async {
        model.session = session
        model.profile = ProgressaProfile(userId: "preview", fullName: "Sam Example", country: "NL", birthdate: Date(timeIntervalSince1970: 0))
        model.profileState = .complete
        await model.refreshWorkouts()
        model.statsSets = [ProgressaSetStat(
            id: "old", workoutId: "last", exerciseId: "bench", exerciseName: "Bench Press", weightType: .standard, weightKg: 80, reps: 8,
            createdAt: .now.addingTimeInterval(-600_000), workoutCreatedAt: nil
        )]
        model.workoutRoute = "now"
    }
}

private final class PreviewStrava: StravaServing {
    private static let arguments = ProcessInfo.processInfo.arguments
    private var status = StravaStatus(available: true, connected: !arguments.contains("--strava-off"), viaQuantivita: false, shared: [:])

    func status(session: ProgressaSession) async throws -> StravaStatus { status }
    func authorizeURL(state: String, session: ProgressaSession) async throws -> URL { URL(string: "https://preview.invalid/\(state)")! }
    func exchange(code: String, scope: String, session: ProgressaSession) async throws -> StravaStatus { status.connected = true; return status }
    func disconnect(session: ProgressaSession) async throws -> StravaStatus { status.connected = false; return status }
    func share(_ request: StravaShareRequest, session: ProgressaSession) async throws -> StravaShareResult {
        try await Task.sleep(for: .seconds(1))
        if request.onlyExisting, Self.arguments.contains("--strava-waiting") { return StravaShareResult(activityId: nil, result: .waiting) }
        status.shared[request.workoutId] = "1"
        return StravaShareResult(activityId: "1", result: request.onlyExisting ? .added : .created)
    }
}

private final class NoNetwork: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() { client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet)) }
    override func stopLoading() {}
}

private final class PreviewWorkoutService: ProgressaWorkoutServing {
    private var workouts: [ProgressaWorkout] = {
        let bench = ProgressaExercise(id: "bench-block", exerciseId: "bench", name: "Bench Press", sets: [
            ProgressaWorkoutSet(id: "a", baseWeightKg: 20, weightKg: 60, reps: 10, isWarmup: true),
            ProgressaWorkoutSet(id: "b", baseWeightKg: 20, weightKg: 82.5, reps: 8, rir: 2, isWarmup: false),
        ])
        let dips = ProgressaExercise(id: "dips-block", exerciseId: "dips", name: "Dips", weightType: .bodyweight, sortOrder: 1, sets: [
            ProgressaWorkoutSet(id: "c", weightKg: 10, reps: 9, rir: 1.5, isWarmup: false),
        ])
        let running = ProgressaWorkout(id: "now", title: "Push Day", createdAt: .now.addingTimeInterval(-1_260), exercises: [bench, dips], startedAt: .now.addingTimeInterval(-1_260))
        let last = ProgressaWorkout(id: "last", title: "Push Day", createdAt: .now.addingTimeInterval(-600_000), exercises: [bench], startedAt: .now.addingTimeInterval(-600_000), endedAt: .now.addingTimeInterval(-596_000))
        return [running, last]
    }()

    /// Turn the connection off with `--offline` to see how unsaved sets look.
    private func connect() throws { if ProcessInfo.processInfo.arguments.contains("--offline") { throw URLError(.notConnectedToInternet) } }

    func fetchWorkouts(session: ProgressaSession) async throws -> [ProgressaWorkout] { workouts }
    func fetchWorkout(id: String, session: ProgressaSession) async throws -> ProgressaWorkout? { workouts.first { $0.id == id } }

    func createWorkout(title: String, createdAt: Date, session: ProgressaSession) async throws -> ProgressaWorkout {
        try await createWorkout(id: UUID().uuidString, title: title, createdAt: createdAt, session: session)
    }

    func addExercise(_ input: ProgressaExerciseInput, workoutId: String, sortOrder: Int, session: ProgressaSession) async throws -> ProgressaExercise {
        try connect()
        guard let index = workouts.firstIndex(where: { $0.id == workoutId }) else { throw ProgressaClientError.invalidResponse }
        let exercise = ProgressaExercise(id: input.blockId ?? UUID().uuidString, exerciseId: input.exercise.id, name: input.exercise.name, weightType: input.exercise.weightType, sortOrder: sortOrder, sets: [])
        workouts[index].exercises.append(exercise)
        return exercise
    }

    func createWorkout(id: String, title: String, createdAt: Date, session: ProgressaSession) async throws -> ProgressaWorkout {
        let workout = ProgressaWorkout(id: id, title: title, createdAt: createdAt, exercises: [], startedAt: createdAt)
        workouts.append(workout)
        return workout
    }

    func updateWorkout(id: String, title: String, createdAt: Date, session: ProgressaSession) async throws -> ProgressaWorkout { throw ProgressaClientError.configuration }

    func updateWorkoutTiming(id: String, startedAt: Date, endedAt: Date?, session: ProgressaSession) async throws -> ProgressaWorkout {
        try connect()
        guard let index = workouts.firstIndex(where: { $0.id == id }) else { throw ProgressaClientError.invalidResponse }
        workouts[index].startedAt = startedAt
        workouts[index].endedAt = endedAt
        return workouts[index]
    }

    func deleteWorkout(id: String, session: ProgressaSession) async throws { workouts.removeAll { $0.id == id } }

    func previousSets(_ exerciseId: String, before workout: ProgressaWorkout, session: ProgressaSession) async throws -> [ProgressaSetInput] {
        [ProgressaSetInput(weightKg: 40, reps: 10, isWarmup: true), ProgressaSetInput(weightKg: 60, reps: 8, rir: 2), ProgressaSetInput(weightKg: 62.5, reps: 7, rir: 1)]
    }

    func addSet(_ input: ProgressaSetInput, workoutId: String, block: ProgressaExercise, session: ProgressaSession) async throws -> ProgressaWorkoutSet {
        try connect()
        let base: Double? = block.exerciseId == "bench" ? 20 : nil
        let set = ProgressaWorkoutSet(
            id: input.id ?? UUID().uuidString, baseWeightKg: base, weightKg: base.map { $0 + (input.weightKg ?? 0) } ?? input.weightKg,
            reps: input.reps, rir: input.rir, side: input.side, isWarmup: input.isWarmup
        )
        change(block.id) { $0.append(set) }
        return set
    }

    func updateSet(_ input: ProgressaSetInput, setId: String, session: ProgressaSession) async throws -> ProgressaWorkoutSet {
        try connect()
        let old = workouts.flatMap(\.exercises).flatMap(\.sets).first { $0.id == setId }
        let set = ProgressaWorkoutSet(id: setId, baseWeightKg: old?.baseWeightKg, weightKg: input.weightKg, reps: input.reps, rir: input.rir, side: input.side, isWarmup: input.isWarmup)
        for block in Set(workouts.flatMap(\.exercises).map(\.id)) { change(block) { sets in sets.indices.filter { sets[$0].id == setId }.forEach { sets[$0] = set } } }
        return set
    }

    func deleteSet(id: String, session: ProgressaSession) async throws {
        for block in Set(workouts.flatMap(\.exercises).map(\.id)) { change(block) { $0.removeAll { $0.id == id } } }
    }

    private func change(_ block: String, _ edit: (inout [ProgressaWorkoutSet]) -> Void) {
        guard let index = workouts.firstIndex(where: \.isInProgress), let exercise = workouts[index].exercises.firstIndex(where: { $0.id == block }) else { return }
        edit(&workouts[index].exercises[exercise].sets)
    }
}

@MainActor
private final class PreviewHeartRate: HeartRateSource {
    private var task: Task<Void, Never>?
    func start(since: Date, onReading: @escaping @MainActor (Double, Date) -> Void) {
        task = Task {
            while !Task.isCancelled {
                onReading(Double.random(in: 126...134), .now)
                try? await Task.sleep(for: .seconds(4))
            }
        }
    }
    func stop() { task?.cancel() }
}

@MainActor
private final class PreviewHealthStore: StrengthHealthStoring {
    let canWrite = true
    func requestAccess(toSave: Bool) async {}
    func otherWorkout(start: Date, end: Date, workoutId: String) async -> ProgressaHealthSession? { nil }
    func sync(_ workout: ProgressaWorkout) async throws -> ProgressaHealthSession? { nil }
    func removeOwn(workoutId: String) async {}
}
#endif
