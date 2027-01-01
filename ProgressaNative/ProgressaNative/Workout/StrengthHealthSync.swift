import Foundation
import HealthKit

@MainActor
protocol StrengthHealthStoring: AnyObject {
    /// Apple Health is there and Progressa may write workouts. Never asks the user.
    var canWrite: Bool { get }
    /// Heart rate to read and, when Progressa saves workouts, permission to write them.
    func requestAccess(toSave: Bool) async
    /// Another recording that covers this time, without changing anything.
    func otherWorkout(start: Date, end: Date, workoutId: String) async -> ProgressaHealthSession?
    /// Makes sure the workout is there once. Returns the other recording when that is the one that stays.
    func sync(_ workout: ProgressaWorkout) async throws -> ProgressaHealthSession?
    func removeOwn(workoutId: String) async
}

@MainActor
final class StrengthHealthStore: StrengthHealthStoring {
    private let store = HKHealthStore()
    nonisolated static func isWrittenByProgressa(_ workout: HKWorkout) -> Bool {
        workout.metadata?[HKMetadataKeyExternalUUID] != nil
            && (workout.sourceRevision.source == .default() || WatchHealthKeys.isWatchRecording(workout.metadata))
    }

    var canWrite: Bool {
        HKHealthStore.isHealthDataAvailable() && store.authorizationStatus(for: .workoutType()) == .sharingAuthorized
    }

    func requestAccess(toSave: Bool) async {
        guard HKHealthStore.isHealthDataAvailable() else { return }
        var read: Set<HKObjectType> = [.workoutType()]
        for id in [HKQuantityTypeIdentifier.heartRate, .activeEnergyBurned] {
            if let type = HKQuantityType.quantityType(forIdentifier: id) { read.insert(type) }
        }
        try? await store.requestAuthorization(toShare: toSave ? [.workoutType()] : [], read: read)
    }

    func otherWorkout(start: Date, end: Date, workoutId: String) async -> ProgressaHealthSession? {
        let found = (try? await workouts(start: start, end: end)) ?? []
        guard case .link(let uuid) = StrengthHealthPlan.decide(start: start, end: end, candidates: found.map { .init($0, for: workoutId) }) else { return nil }
        return found.first { $0.uuid == uuid }.map(ProgressaHealthKitService.session)
    }

    func sync(_ workout: ProgressaWorkout) async throws -> ProgressaHealthSession? {
        guard canWrite, let start = workout.startedAt, let end = workout.endedAt, end > start else { return nil }
        let found = try await workouts(start: start, end: end)
        switch StrengthHealthPlan.decide(start: start, end: end, candidates: found.map { .init($0, for: workout.id) }) {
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
        // The watch's recording carries the same workout id and may count as the same source. It stays.
        let own = ((try? await workouts(matching: predicate)) ?? []).filter { !WatchHealthKeys.isWatchRecording($0.metadata) }
        if !own.isEmpty { try? await store.delete(own) }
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

    private func workouts(start: Date, end: Date) async throws -> [HKWorkout] {
        try await workouts(matching: HKQuery.predicateForSamples(withStart: start, end: end))
    }

    private func workouts(matching predicate: NSPredicate) async throws -> [HKWorkout] {
        try await withCheckedThrowingContinuation { continuation in
            store.execute(HKSampleQuery(
                sampleType: .workoutType(), predicate: predicate,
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
        /// The watch is recording this workout: nothing is written until it reports, or until this moment.
        var waitsForWatchUntil: Date?
        /// What the watch saved. Known before that workout arrives in this phone's Apple Health.
        var watch: WatchRecordingResult?
    }

    /// What finishing will do, shown on the finish screen.
    enum Outlook: Equatable { case off, notAllowed, write, watch, other(String) }

    /// Off unless the user turns it on: most people record with Apple Watch and link that recording.
    @Published var isEnabled: Bool { didSet { defaults.set(isEnabled, forKey: Self.enabledKey) } }
    var link: (_ found: ProgressaHealthSession, _ workoutId: String, _ replacing: Bool) async -> Bool = { _, _, _ in false }

    /// Whether the Apple Watch is recording this workout.
    var isOnWatch: (_ workoutId: String) -> Bool = { _ in false }

    static let enabledKey = "progressa.strength.saveToHealth"
    static let recordsKey = "progressa.strength.healthRecords"
    static let recheckPeriod: TimeInterval = 48 * 3_600
    /// A watch out of reach for longer than this gets the phone's entry replaced when it reports.
    static let watchPatience: TimeInterval = 3_600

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
        isEnabled = defaults.object(forKey: Self.enabledKey) as? Bool ?? false
        records = defaults.data(forKey: Self.recordsKey).flatMap { try? JSONDecoder().decode([String: Record].self, from: $0) } ?? [:]
    }

    func requestAccess() async { await store.requestAccess(toSave: isEnabled) }

    func outlook(start: Date, end: Date, workoutId: String) async -> Outlook {
        guard isEnabled else { return .off }
        if isOnWatch(workoutId) { return .watch }
        guard store.canWrite else { return .notAllowed }
        return await store.otherWorkout(start: start, end: end, workoutId: workoutId).map { .other($0.activityType) } ?? .write
    }

    func finished(_ workout: ProgressaWorkout) async {
        guard isEnabled, let end = workout.endedAt else { return }
        let watch = records[workout.id]?.watch
        records[workout.id] = Record(
            checkUntil: end.addingTimeInterval(Self.recheckPeriod),
            waitsForWatchUntil: watch == nil && isOnWatch(workout.id) ? now().addingTimeInterval(Self.watchPatience) : nil, watch: watch
        )
        await inTurn { await self.check(workout) }
    }

    /// The watch is done with a workout: it saved it, or it did not and the phone does it after all.
    func watchRecorded(_ result: WatchRecordingResult, for workout: ProgressaWorkout?) async {
        guard isEnabled else { return }
        var record = records[result.workoutId] ?? Record(checkUntil: result.end.addingTimeInterval(Self.recheckPeriod))
        record.waitsForWatchUntil = nil
        record.watch = result.healthUUID == nil ? nil : result
        records[result.workoutId] = record
        if let workout, workout.endedAt != nil { await inTurn { await self.check(workout) } }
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
        guard let record = records[workout.id], record.waitsForWatchUntil.map({ $0 <= now() }) ?? true else { return }
        let other: ProgressaHealthSession?
        if let watch = record.watch.flatMap(ProgressaHealthSession.init) {
            // Looking in Apple Health could miss it, because the watch's workout can still be on its way.
            other = watch
            if record.linked != watch.workoutUUID { await store.removeOwn(workoutId: workout.id) }
        } else {
            other = try? await store.sync(workout)
        }
        guard let other, other.workoutUUID != record.linked else { return }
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
