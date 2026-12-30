import CoreLocation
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
    private var route: HKWorkoutRouteBuilder?
    private var routePoints = 0
    private var lastRouteSave: Task<Void, Never>?
    private var clock: Task<Void, Never>?
    private lazy var location: CLLocationManager = {
        let manager = CLLocationManager()
        manager.delegate = self
        manager.activityType = .fitness
        manager.desiredAccuracy = kCLLocationAccuracyBest
        manager.distanceFilter = 5
        return manager
    }()

    private static let bpm = HKUnit.count().unitDivided(by: .minute())
    private static let measured: Set<HKQuantityType> = [
        HKQuantityType(.heartRate), HKQuantityType(.activeEnergyBurned), HKQuantityType(.distanceWalkingRunning), HKQuantityType(.distanceCycling),
    ]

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
        startRoute()
        measure()
    }

    private func askAccess() async throws {
        guard HKHealthStore.isHealthDataAvailable() else { throw WatchRecordingError(message: "Apple Health is not available on this watch.") }
        try? await store.requestAuthorization(toShare: Set<HKSampleType>(Self.measured).union([.workoutType(), HKSeriesType.workoutRoute()]),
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
        startRoute()
        measure()
        return true
    }

    private func metadata(_ request: WatchRecordingRequest) -> [String: Any] {
        [HKMetadataKeyExternalUUID: request.workoutId, HKMetadataKeyWorkoutBrandName: "Progressa", HKMetadataKeyIndoorWorkout: request.isIndoor,
         WatchHealthKeys.recordedBy: WatchHealthKeys.watch, "com.progressa.workoutName": request.title]
    }

    // MARK: Measuring

    func setPaused(_ paused: Bool) {
        if paused { session?.pause() } else { session?.resume() }
    }

    private func distanceType(_ activity: WatchActivity) -> HKQuantityType? {
        switch activity {
        case .strength: nil
        case .ride: HKQuantityType(.distanceCycling)
        case .run, .walk, .hike: HKQuantityType(.distanceWalkingRunning)
        }
    }

    private func measure() {
        guard let request, let session, let builder else { return }
        let heartRate = builder.statistics(for: HKQuantityType(.heartRate))
        live = WatchLive(
            workoutId: request.workoutId, activity: request.activity, date: .now, activeSeconds: builder.elapsedTime(at: .now),
            isPaused: session.state == .paused,
            heartRate: heartRate?.mostRecentQuantity()?.doubleValue(for: Self.bpm), heartRateDate: heartRate?.mostRecentQuantityDateInterval()?.end,
            distanceMeters: distanceType(request.activity).flatMap { builder.statistics(for: $0)?.sumQuantity()?.doubleValue(for: .meter()) },
            energyKcal: builder.statistics(for: HKQuantityType(.activeEnergyBurned))?.sumQuantity()?.doubleValue(for: .kilocalorie())
        )
        onLive()
    }

    private func startRoute() {
        guard let request, request.activity != .strength, !request.isIndoor else { return }
        route = HKWorkoutRouteBuilder(healthStore: store, device: nil)
        routePoints = 0
        if location.authorizationStatus == .notDetermined { location.requestWhenInUseAuthorization() }
        location.startUpdatingLocation()
    }

    // MARK: Finishing

    func finish(_ request: WatchRecordingRequest, at end: Date, details: WatchRecordingDetails) async -> WatchRecordingResult {
        guard let session, let builder else { return nothing(request, at: end) }
        let route = route
        // From here on the end of the session is ours and not one to report.
        self.session = nil; self.builder = nil
        location.stopUpdatingLocation()
        var end = max(end, request.startedAt.addingTimeInterval(1))
        if session.state == .paused {
            // Ending while paused would count the pause as active time.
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
            await lastRouteSave?.value
            if routePoints > 0 { _ = try? await route?.finishRoute(with: workout, metadata: nil) } else { route?.discard() }
            return result(workout, request)
        } catch {
            builder.discardWorkout()
            route?.discard()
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
            distanceMeters: distanceType(request.activity).flatMap { workout.statistics(for: $0)?.sumQuantity()?.doubleValue(for: .meter()) },
            averageHeartRate: heartRate?.averageQuantity()?.doubleValue(for: Self.bpm), maxHeartRate: heartRate?.maximumQuantity()?.doubleValue(for: Self.bpm)
        )
    }

    /// Not in Apple Health, but with what was measured.
    private func nothing(_ request: WatchRecordingRequest, at end: Date) -> WatchRecordingResult {
        WatchRecordingResult(workoutId: request.workoutId, activity: request.activity, start: request.startedAt, end: end,
                             activeSeconds: live?.activeSeconds ?? end.timeIntervalSince(request.startedAt), energyKcal: live?.energyKcal, distanceMeters: live?.distanceMeters)
    }

    func discard() async {
        let session = session, builder = builder
        self.session = nil; self.builder = nil
        session?.end()
        builder?.discardWorkout()
        route?.discard()
        location.stopUpdatingLocation()
        forget()
    }

    private func forget() {
        clock?.cancel(); clock = nil
        session = nil; builder = nil; route = nil; request = nil; live = nil; lastRouteSave = nil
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
        guard request.activity != .strength else {
            await discard()
            return onEnded(WatchRecordingResult(workoutId: request.workoutId, activity: .strength, start: request.startedAt, end: date, activeSeconds: 0))
        }
        onEnded(await finish(request, at: date, details: .init(title: request.title)))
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

extension WatchHealthRecorder: CLLocationManagerDelegate {
    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        let usable = locations.filter { $0.horizontalAccuracy >= 0 && $0.horizontalAccuracy <= 50 }
        guard !usable.isEmpty else { return }
        Task { @MainActor in
            guard let route = self.route, self.session?.state == .running else { return }
            self.routePoints += usable.count
            let earlier = self.lastRouteSave
            self.lastRouteSave = Task { await earlier?.value; try? await route.insertRouteData(usable) }
        }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        Task { @MainActor in if self.route != nil { self.location.startUpdatingLocation() } }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {}
}
