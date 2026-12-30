import Foundation
import HealthKit

/// What to do with a finished strength workout in Apple Health, so it is there exactly once.
enum StrengthHealthPlan: Equatable {
    /// Another recording (such as the Workout app on Apple Watch) covers it: link that one, write nothing.
    case link(UUID)
    /// Progressa's own entry is there with the right times.
    case keep(UUID)
    case write

    struct Candidate: Equatable {
        let uuid: UUID
        let start: Date
        let end: Date
        let isStrength: Bool
        /// Written for this Progressa workout.
        let isOwn: Bool
    }

    static func decide(start: Date, end: Date, candidates: [Candidate]) -> StrengthHealthPlan {
        let duration = end.timeIntervalSince(start)
        func overlap(_ other: Candidate) -> TimeInterval { min(end, other.end).timeIntervalSince(max(start, other.start)) }
        // Half of the workout or more: a watch started a bit late still counts, a five-minute test does not.
        let other = candidates.filter { !$0.isOwn && $0.isStrength && overlap($0) > 0 && overlap($0) >= duration / 2 }
            .max { overlap($0) < overlap($1) }
        if let other { return .link(other.uuid) }
        let own = candidates.first { $0.isOwn && abs($0.start.timeIntervalSince(start)) < 2 && abs($0.end.timeIntervalSince(end)) < 2 }
        return own.map { .keep($0.uuid) } ?? .write
    }
}

@MainActor
protocol StrengthHealthStoring: AnyObject {
    /// Apple Health is there and Progressa may write workouts. Never asks the user.
    var canWrite: Bool { get }
    func requestAccess() async
    /// Another recording that covers this time, without changing anything.
    func otherWorkout(start: Date, end: Date, workoutId: String) async -> ProgressaHealthSession?
    /// Makes sure the workout is there once. Returns the other recording when that is the one that stays.
    func sync(_ workout: ProgressaWorkout) async throws -> ProgressaHealthSession?
    func removeOwn(workoutId: String) async
}

@MainActor
final class StrengthHealthStore: StrengthHealthStoring {
    private let store = HKHealthStore()
    private static let strengthTypes: Set<HKWorkoutActivityType> = [
        .traditionalStrengthTraining, .functionalStrengthTraining, .coreTraining, .crossTraining, .highIntensityIntervalTraining,
    ]

    nonisolated static func isWrittenByProgressa(_ workout: HKWorkout) -> Bool {
        workout.sourceRevision.source == .default() && workout.metadata?[HKMetadataKeyExternalUUID] != nil
    }

    var canWrite: Bool {
        HKHealthStore.isHealthDataAvailable() && store.authorizationStatus(for: .workoutType()) == .sharingAuthorized
    }

    func requestAccess() async {
        guard HKHealthStore.isHealthDataAvailable() else { return }
        var read: Set<HKObjectType> = [.workoutType()]
        for id in [HKQuantityTypeIdentifier.heartRate, .activeEnergyBurned] {
            if let type = HKQuantityType.quantityType(forIdentifier: id) { read.insert(type) }
        }
        try? await store.requestAuthorization(toShare: [.workoutType()], read: read)
    }

    func otherWorkout(start: Date, end: Date, workoutId: String) async -> ProgressaHealthSession? {
        let found = (try? await workouts(start: start, end: end)) ?? []
        guard case .link(let uuid) = StrengthHealthPlan.decide(start: start, end: end, candidates: found.map { candidate($0, workoutId) }) else { return nil }
        return found.first { $0.uuid == uuid }.map(ProgressaHealthKitService.session)
    }

    func sync(_ workout: ProgressaWorkout) async throws -> ProgressaHealthSession? {
        guard canWrite, let start = workout.startedAt, let end = workout.endedAt, end > start else { return nil }
        let found = try await workouts(start: start, end: end)
        switch StrengthHealthPlan.decide(start: start, end: end, candidates: found.map { candidate($0, workout.id) }) {
        case .link(let uuid):
            await removeOwn(workoutId: workout.id)
            return found.first { $0.uuid == uuid }.map(ProgressaHealthKitService.session)
        case .keep:
            return nil
        case .write:
            await removeOwn(workoutId: workout.id)
            try await write(workout, start: start, end: end)
            return nil
        }
    }

    func removeOwn(workoutId: String) async {
        guard canWrite else { return }
        let predicate = NSCompoundPredicate(andPredicateWithSubpredicates: [
            HKQuery.predicateForObjects(withMetadataKey: HKMetadataKeyExternalUUID, allowedValues: [workoutId]),
            HKQuery.predicateForObjects(from: HKSource.default()),
        ])
        _ = try? await store.deleteObjects(of: .workoutType(), predicate: predicate)
    }

    private func write(_ workout: ProgressaWorkout, start: Date, end: Date) async throws {
        let configuration = HKWorkoutConfiguration()
        configuration.activityType = .traditionalStrengthTraining
        configuration.locationType = .indoor
        let builder = HKWorkoutBuilder(healthStore: store, configuration: configuration, device: nil)
        try await builder.beginCollection(at: start)
        try await builder.addMetadata([
            HKMetadataKeyExternalUUID: workout.id, HKMetadataKeyWorkoutBrandName: "Progressa", HKMetadataKeyIndoorWorkout: true,
            "com.progressa.workoutName": workout.title, "com.progressa.totalSets": workout.totalSets,
            "com.progressa.totalVolumeKg": WorkoutSummary.volumeKg(of: workout),
        ])
        try await builder.endCollection(at: end)
        guard try await builder.finishWorkout() != nil else { throw ProgressaClientError.invalidResponse }
    }

    private func candidate(_ workout: HKWorkout, _ workoutId: String) -> StrengthHealthPlan.Candidate {
        .init(uuid: workout.uuid, start: workout.startDate, end: workout.endDate,
              isStrength: Self.strengthTypes.contains(workout.workoutActivityType),
              isOwn: workout.sourceRevision.source == .default() && workout.metadata?[HKMetadataKeyExternalUUID] as? String == workoutId)
    }

    private func workouts(start: Date, end: Date) async throws -> [HKWorkout] {
        try await withCheckedThrowingContinuation { continuation in
            store.execute(HKSampleQuery(
                sampleType: .workoutType(), predicate: HKQuery.predicateForSamples(withStart: start, end: end),
                limit: HKObjectQueryNoLimit, sortDescriptors: nil
            ) { _, samples, error in
                if let error { continuation.resume(throwing: error) } else { continuation.resume(returning: samples as? [HKWorkout] ?? []) }
            })
        }
    }
}

/// Keeps Apple Health in step with the strength workouts finished in Progressa. A watch can deliver
/// its recording hours later, so a workout is looked at again for two days.
@MainActor
final class StrengthHealthSync: ObservableObject {
    private struct Record: Codable, Equatable {
        var checkUntil: Date
        /// The recording Progressa linked by itself.
        var linked: UUID?
    }

    /// What finishing will do, shown on the finish screen.
    enum Outlook: Equatable { case off, notAllowed, write, other(String) }

    @Published var isEnabled: Bool { didSet { defaults.set(isEnabled, forKey: Self.enabledKey) } }
    var link: (_ found: ProgressaHealthSession, _ workoutId: String, _ replacing: Bool) async -> Bool = { _, _, _ in false }

    static let enabledKey = "progressa.strength.saveToHealth"
    static let recordsKey = "progressa.strength.healthRecords"
    static let recheckPeriod: TimeInterval = 48 * 3_600

    private let store: any StrengthHealthStoring
    private let defaults: UserDefaults
    private let now: () -> Date
    private var last: Task<Void, Never>?
    private var records: [String: Record] {
        didSet { if records != oldValue, let data = try? JSONEncoder().encode(records) { defaults.set(data, forKey: Self.recordsKey) } }
    }

    init(store: any StrengthHealthStoring, defaults: UserDefaults = .standard, now: @escaping () -> Date = { Date() }) {
        self.store = store
        self.defaults = defaults
        self.now = now
        isEnabled = defaults.object(forKey: Self.enabledKey) as? Bool ?? true
        records = defaults.data(forKey: Self.recordsKey).flatMap { try? JSONDecoder().decode([String: Record].self, from: $0) } ?? [:]
    }

    func requestAccess() async { if isEnabled { await store.requestAccess() } }

    func outlook(start: Date, end: Date, workoutId: String) async -> Outlook {
        guard isEnabled else { return .off }
        guard store.canWrite else { return .notAllowed }
        return await store.otherWorkout(start: start, end: end, workoutId: workoutId).map { .other($0.activityType) } ?? .write
    }

    func finished(_ workout: ProgressaWorkout) async {
        guard isEnabled, let end = workout.endedAt else { return }
        records[workout.id] = Record(checkUntil: end.addingTimeInterval(Self.recheckPeriod))
        await inTurn { await self.check(workout) }
    }

    /// New times for a workout handled here before; older workouts are left alone.
    func timesChanged(_ workout: ProgressaWorkout) async {
        guard records[workout.id] != nil else { return }
        guard workout.endedAt != nil else { return await removed(workoutId: workout.id) }
        await inTurn { await self.check(workout) }
    }

    /// Deleted, or in progress again.
    func removed(workoutId: String) async {
        guard records[workoutId] != nil else { return }
        records[workoutId] = nil
        await inTurn { await self.store.removeOwn(workoutId: workoutId) }
    }

    func recheck(_ workouts: [ProgressaWorkout]) async {
        guard isEnabled else { return }
        for workout in workouts where workout.endedAt != nil && (records[workout.id]?.checkUntil ?? .distantPast) > now() {
            await inTurn { await self.check(workout) }
        }
    }

    func forgetEverything() { records = [:] }

    private func check(_ workout: ProgressaWorkout) async {
        guard let record = records[workout.id], let other = try? await store.sync(workout), other.workoutUUID != record.linked else { return }
        if await link(other, workout.id, record.linked != nil) { records[workout.id]?.linked = other.workoutUUID }
    }

    /// One at a time: two checks at once could both write the workout.
    private func inTurn(_ work: @escaping @MainActor () async -> Void) async {
        let earlier = last
        let task = Task { await earlier?.value; await work() }
        last = task
        await task.value
    }
}
