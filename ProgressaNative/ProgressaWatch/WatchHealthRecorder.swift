import Foundation
import HealthKit

/// The sensors, and the one workout that ends up in Apple Health.
@MainActor
final class WatchHealthRecorder: NSObject, WatchRecording {
    private(set) var live: WatchLive?
    var onLive: () -> Void = {}
    var onEnded: (WatchRecordingResult) -> Void = { _ in }

    private let store = HKHealthStore()
    private var request: WatchRecordingRequest?
    private var session: HKWorkoutSession?
    private var builder: HKLiveWorkoutBuilder?
    private var clock: Task<Void, Never>?

    private static let bpm = HKUnit.count().unitDivided(by: .minute())
    private static let measured: Set = [HKQuantityType(.heartRate), HKQuantityType(.activeEnergyBurned)]

    // MARK: Starting

    func start(_ request: WatchRecordingRequest) async throws {
        try await askAccess()
        let configuration = HKWorkoutConfiguration()
        configuration.activityType = request.activity.hkType
        configuration.locationType = request.isIndoor ? .indoor : .outdoor
        let session = try HKWorkoutSession(healthStore: store, configuration: configuration)
        let builder = session.associatedWorkoutBuilder()
        builder.dataSource = HKLiveWorkoutDataSource(healthStore: store, workoutConfiguration: configuration)
        use(session, builder, for: request)
        // From the start of the workout, so there is one duration everywhere, also when the watch joined later.
        session.startActivity(with: request.startedAt)
        do {
            try await builder.beginCollection(at: request.startedAt)
            // Right away: it also tells whose recording it is after a restart.
            try await builder.addMetadata(metadata(request))
        } catch {
            session.end()
            builder.discardWorkout()
            forget()
            throw WatchRecordingError(message: "The watch could not start measuring. \(error.localizedDescription)")
        }
        measure()
    }

    private func askAccess() async throws {
        guard HKHealthStore.isHealthDataAvailable() else { throw WatchRecordingError(message: "Apple Health is not available on this watch.") }
        try? await store.requestAuthorization(toShare: Set<HKSampleType>(Self.measured).union([.workoutType()]),
                                              read: Set<HKObjectType>(Self.measured).union([.workoutType()]))
        guard store.authorizationStatus(for: .workoutType()) == .sharingAuthorized else {
            throw WatchRecordingError(message: "Progressa may not save workouts in Apple Health. Allow it on your watch in Settings › Health › Apps.")
        }
    }

    private func use(_ session: HKWorkoutSession, _ builder: HKLiveWorkoutBuilder, for request: WatchRecordingRequest) {
        session.delegate = self
        builder.delegate = self
        self.session = session
        self.builder = builder
        self.request = request
        clock = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(5))
                self?.measure()
            }
        }
    }

    func recover(_ request: WatchRecordingRequest) async -> Bool {
        if session != nil { return true }
        guard let session = try? await store.recoverActiveWorkoutSession() else { return false }
        let builder = session.associatedWorkoutBuilder()
        if let id = builder.metadata[HKMetadataKeyExternalUUID] as? String, id != request.workoutId { return false }
        builder.dataSource = HKLiveWorkoutDataSource(healthStore: store, workoutConfiguration: session.workoutConfiguration)
        use(session, builder, for: request)
        measure()
        return true
    }

    private func metadata(_ request: WatchRecordingRequest) -> [String: Any] {
        [HKMetadataKeyExternalUUID: request.workoutId, HKMetadataKeyWorkoutBrandName: "Progressa", HKMetadataKeyIndoorWorkout: request.isIndoor,
         WatchHealthKeys.recordedBy: WatchHealthKeys.watch, "com.progressa.workoutName": request.title]
    }

    // MARK: Measuring

    private func measure() {
        guard let request, let builder else { return }
        let heartRate = builder.statistics(for: HKQuantityType(.heartRate))
        live = WatchLive(
            workoutId: request.workoutId, activity: request.activity, date: .now, activeSeconds: builder.elapsedTime(at: .now),
            heartRate: heartRate?.mostRecentQuantity()?.doubleValue(for: Self.bpm), heartRateDate: heartRate?.mostRecentQuantityDateInterval()?.end,
            energyKcal: builder.statistics(for: HKQuantityType(.activeEnergyBurned))?.sumQuantity()?.doubleValue(for: .kilocalorie())
        )
        onLive()
    }

    // MARK: Finishing

    func finish(_ request: WatchRecordingRequest, at end: Date, details: WatchRecordingDetails) async -> WatchRecordingResult {
        guard let session, let builder else { return nothing(request, at: end) }
        // From here on the end of the session is ours and not one to report.
        self.session = nil; self.builder = nil
        var end = max(end, request.startedAt.addingTimeInterval(1))
        if session.state == .paused {
            // Only a run or ride of version 2.9.0. Ending while paused would count the pause as active time.
            session.resume()
            try? await Task.sleep(for: .milliseconds(300))
            end = max(end, .now)
        }
        session.stopActivity(with: end)
        session.end()
        defer { forget() }
        if request.activity == .strength, let found = await alreadySaved(request, until: end) {
            builder.discardWorkout()
            return found
        }
        do {
            try await builder.endCollection(at: end)
            var extra = metadata(request)
            extra["com.progressa.workoutName"] = details.title
            if request.activity == .strength {
                extra["com.progressa.totalSets"] = details.setCount
                extra["com.progressa.totalVolumeKg"] = details.volumeKg
            }
            try await builder.addMetadata(extra)
            guard let workout = try await builder.finishWorkout() else { return nothing(request, at: end) }
            return result(workout, request)
        } catch {
            builder.discardWorkout()
            return nothing(request, at: end)
        }
    }

    /// Something else covers this workout: a recording of another app, or an earlier save of this one.
    private func alreadySaved(_ request: WatchRecordingRequest, until end: Date) async -> WatchRecordingResult? {
        let query = HKSampleQueryDescriptor(predicates: [.workout(HKQuery.predicateForSamples(withStart: request.startedAt, end: end))], sortDescriptors: [])
        guard let found = try? await query.result(for: store),
              case .link(let uuid) = StrengthHealthPlan.decide(start: request.startedAt, end: end, candidates: found.map { .init($0, for: request.workoutId) }) else { return nil }
        if let own = found.first(where: { $0.uuid == uuid && WatchHealthKeys.isWatchRecording($0.metadata) }) { return result(own, request) }
        return nothing(request, at: end) // the phone links the other one
    }

    private func result(_ workout: HKWorkout, _ request: WatchRecordingRequest) -> WatchRecordingResult {
        let heartRate = workout.statistics(for: HKQuantityType(.heartRate))
        return WatchRecordingResult(
            workoutId: request.workoutId, healthUUID: workout.uuid, activity: request.activity, start: workout.startDate, end: workout.endDate,
            activeSeconds: workout.duration,
            energyKcal: workout.statistics(for: HKQuantityType(.activeEnergyBurned))?.sumQuantity()?.doubleValue(for: .kilocalorie()),
            averageHeartRate: heartRate?.averageQuantity()?.doubleValue(for: Self.bpm), maxHeartRate: heartRate?.maximumQuantity()?.doubleValue(for: Self.bpm)
        )
    }

    /// Not in Apple Health, but with what was measured.
    private func nothing(_ request: WatchRecordingRequest, at end: Date) -> WatchRecordingResult {
        WatchRecordingResult(workoutId: request.workoutId, activity: request.activity, start: request.startedAt, end: end,
                             activeSeconds: live?.activeSeconds ?? end.timeIntervalSince(request.startedAt), energyKcal: live?.energyKcal)
    }

    func discard() async {
        let session = session, builder = builder
        self.session = nil; self.builder = nil
        session?.end()
        builder?.discardWorkout()
        forget()
    }

    private func forget() {
        clock?.cancel(); clock = nil
        session = nil; builder = nil; request = nil; live = nil
    }

    func delete(_ recordings: [UUID]) async {
        let predicate = HKQuery.predicateForObjects(with: Set(recordings))
        let query = HKSampleQueryDescriptor(predicates: [.workout(predicate)], sortDescriptors: [])
        let found = ((try? await query.result(for: store)) ?? []).filter { WatchHealthKeys.isWatchRecording($0.metadata) }
        if !found.isEmpty { try? await store.delete(found) }
    }

    /// watchOS allows one workout at a time: another app took over, or the system stopped it.
    private func endedByItself(at date: Date) async {
        guard let request, session != nil else { return }
        await discard()
        onEnded(WatchRecordingResult(workoutId: request.workoutId, activity: request.activity, start: request.startedAt, end: date, activeSeconds: 0))
    }
}

extension WatchHealthRecorder: HKWorkoutSessionDelegate {
    nonisolated func workoutSession(_ session: HKWorkoutSession, didChangeTo state: HKWorkoutSessionState, from: HKWorkoutSessionState, date: Date) {
        Task { @MainActor in
            guard session === self.session else { return }
            if state == .ended || state == .stopped { await self.endedByItself(at: date) } else { self.measure() }
        }
    }

    nonisolated func workoutSession(_ session: HKWorkoutSession, didFailWithError error: Error) {
        Task { @MainActor in if session === self.session { await self.endedByItself(at: .now) } }
    }
}

extension WatchHealthRecorder: HKLiveWorkoutBuilderDelegate {
    nonisolated func workoutBuilderDidCollectEvent(_ builder: HKLiveWorkoutBuilder) {}
    nonisolated func workoutBuilder(_ builder: HKLiveWorkoutBuilder, didCollectDataOf types: Set<HKSampleType>) { Task { @MainActor in self.measure() } }
}
