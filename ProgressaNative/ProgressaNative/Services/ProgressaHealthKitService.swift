import HealthKit
import CoreLocation

final class ProgressaHealthKitService {
    private let store: HKHealthStore
    init(store: HKHealthStore = HKHealthStore()) { self.store = store }

    func requestAuthorization() async throws {
        guard HKHealthStore.isHealthDataAvailable() else { throw ProgressaClientError.invalidResponse }
        var read: Set<HKObjectType> = [HKObjectType.workoutType()]
        if let heartRate = HKObjectType.quantityType(forIdentifier: .heartRate) { read.insert(heartRate) }
        if let energy = HKObjectType.quantityType(forIdentifier: .activeEnergyBurned) { read.insert(energy) }
        if let route = HKSeriesType.workoutRoute() as HKObjectType? { read.insert(route) }
        try await store.requestAuthorization(toShare: [], read: read)
    }

    func sessions(around: Date, days: Int = 2) async throws -> [ProgressaHealthSession] {
        let start = Calendar.current.date(byAdding: .day, value: -days, to: around) ?? around.addingTimeInterval(-172_800)
        let end = Calendar.current.date(byAdding: .day, value: days, to: around) ?? around.addingTimeInterval(172_800)
        let predicate = HKQuery.predicateForSamples(withStart: start, end: end)
        let workouts: [HKWorkout] = try await withCheckedThrowingContinuation { continuation in
            let query = HKSampleQuery(
                sampleType: .workoutType(), predicate: predicate, limit: HKObjectQueryNoLimit,
                sortDescriptors: [NSSortDescriptor(key: HKSampleSortIdentifierStartDate, ascending: false)]
            ) { _, samples, error in
                if let error { continuation.resume(throwing: error) }
                else { continuation.resume(returning: samples as? [HKWorkout] ?? []) }
            }
            store.execute(query)
        }
        // A strength workout Progressa wrote itself is already in Progressa.
        return workouts.filter { !StrengthHealthStore.isWrittenByProgressa($0) }.map(Self.session)
    }

    static func session(_ workout: HKWorkout) -> ProgressaHealthSession {
        ProgressaHealthSession(
            workoutUUID: workout.uuid, start: workout.startDate, end: workout.endDate,
            activityType: activityName(workout.workoutActivityType),
            calories: workout.totalEnergyBurned?.doubleValue(for: .kilocalorie()),
            distanceMeters: workout.totalDistance?.doubleValue(for: .meter()),
            activeSeconds: workout.duration > 0 ? Int(workout.duration) : nil
        )
    }

    func heartRate(start: Date, end: Date) async throws -> (average: Double?, maximum: Double?) {
        guard let type = HKObjectType.quantityType(forIdentifier: .heartRate) else { return (nil, nil) }
        let predicate = HKQuery.predicateForSamples(withStart: start, end: end, options: .strictStartDate)
        let values: [Double] = try await withCheckedThrowingContinuation { continuation in
            let query = HKSampleQuery(sampleType: type, predicate: predicate, limit: HKObjectQueryNoLimit, sortDescriptors: nil) { _, samples, error in
                if let error { continuation.resume(throwing: error); return }
                let unit = HKUnit.count().unitDivided(by: .minute())
                continuation.resume(returning: (samples as? [HKQuantitySample] ?? []).map { $0.quantity.doubleValue(for: unit) })
            }
            store.execute(query)
        }
        guard !values.isEmpty else { return (nil, nil) }
        return (values.reduce(0, +) / Double(values.count), values.max())
    }

    /// Authorization to write a recorded workout (and its route) back to Apple Health.
    func requestRecordingAuthorization() async throws {
        guard HKHealthStore.isHealthDataAvailable() else { throw ProgressaClientError.invalidResponse }
        var share: Set<HKSampleType> = [HKObjectType.workoutType(), HKSeriesType.workoutRoute()]
        for identifier in [HKQuantityTypeIdentifier.distanceWalkingRunning, .distanceCycling] {
            if let type = HKQuantityType.quantityType(forIdentifier: identifier) { share.insert(type) }
        }
        var read: Set<HKObjectType> = [HKObjectType.workoutType()]
        if let route = HKSeriesType.workoutRoute() as HKObjectType? { read.insert(route) }
        for identifier in [HKQuantityTypeIdentifier.heartRate, .activeEnergyBurned] {
            if let type = HKQuantityType.quantityType(forIdentifier: identifier) { read.insert(type) }
        }
        try await store.requestAuthorization(toShare: share, read: read)
    }

    /// Saves a recorded outdoor workout with its pauses and GPS route to Apple Health.
    func saveRecordedWorkout(_ recording: OutdoorRecording) async throws -> ProgressaHealthSession {
        let activity = recording.activity, start = recording.track.startedAt, end = recording.end
        let distanceMeters = recording.track.distanceMeters, locations = recording.track.locations
        let configuration = HKWorkoutConfiguration()
        configuration.activityType = activity.hkType
        configuration.locationType = .outdoor
        let builder = HKWorkoutBuilder(healthStore: store, configuration: configuration, device: nil)
        try await builder.beginCollection(at: start)
        if distanceMeters > 0, let type = Self.distanceType(for: activity.hkType) {
            try await builder.addSamples([HKQuantitySample(
                type: type, quantity: HKQuantity(unit: .meter(), doubleValue: distanceMeters), start: start, end: end
            )])
        }
        // Pauses, so Apple Health shows the same active time as Progressa.
        let events = recording.track.pauses.filter { $0.start < end }.flatMap { pause in
            [HKWorkoutEvent(type: .pause, dateInterval: DateInterval(start: pause.start, duration: 0), metadata: nil)]
                + (pause.end.map { [HKWorkoutEvent(type: .resume, dateInterval: DateInterval(start: min($0, end), duration: 0), metadata: nil)] } ?? [])
        }
        if !events.isEmpty { try await builder.addWorkoutEvents(events) }
        try await builder.endCollection(at: end)
        guard let workout = try await builder.finishWorkout() else { throw ProgressaClientError.invalidResponse }
        if locations.count > 1 {
            // The workout is saved. A refused route must not make the user save it a second time.
            let routeBuilder = HKWorkoutRouteBuilder(healthStore: store, device: nil)
            do {
                try await routeBuilder.insertRouteData(locations)
                try await routeBuilder.finishRoute(with: workout, metadata: nil)
            } catch {}
        }
        return ProgressaHealthSession(
            workoutUUID: workout.uuid, start: start, end: end, activityType: Self.activityName(activity.hkType),
            calories: nil, distanceMeters: distanceMeters > 0 ? distanceMeters : nil, activeSeconds: Int(recording.activeSeconds)
        )
    }

    private static func distanceType(for activity: HKWorkoutActivityType) -> HKQuantityType? {
        switch activity {
        case .cycling: return HKQuantityType.quantityType(forIdentifier: .distanceCycling)
        default: return HKQuantityType.quantityType(forIdentifier: .distanceWalkingRunning)
        }
    }

    /// GPS route of the workout that best matches the given time window, if recorded locally.
    func routeCoordinates(matching start: Date, end: Date) async -> [CLLocationCoordinate2D] {
        let padding: TimeInterval = 120
        let predicate = HKQuery.predicateForSamples(withStart: start.addingTimeInterval(-padding), end: end.addingTimeInterval(padding))
        let workouts: [HKWorkout] = (try? await withCheckedThrowingContinuation { continuation in
            let query = HKSampleQuery(sampleType: .workoutType(), predicate: predicate, limit: HKObjectQueryNoLimit, sortDescriptors: nil) { _, samples, error in
                if let error { continuation.resume(throwing: error) } else { continuation.resume(returning: samples as? [HKWorkout] ?? []) }
            }
            store.execute(query)
        }) ?? []
        guard let workout = workouts.min(by: { abs($0.startDate.timeIntervalSince(start)) < abs($1.startDate.timeIntervalSince(start)) }) else { return [] }
        return await routeCoordinates(for: workout)
    }

    private func routeCoordinates(for workout: HKWorkout) async -> [CLLocationCoordinate2D] {
        let routes: [HKWorkoutRoute] = (try? await withCheckedThrowingContinuation { continuation in
            let query = HKSampleQuery(sampleType: HKSeriesType.workoutRoute(), predicate: HKQuery.predicateForObjects(from: workout), limit: HKObjectQueryNoLimit, sortDescriptors: nil) { _, samples, error in
                if let error { continuation.resume(throwing: error) } else { continuation.resume(returning: samples as? [HKWorkoutRoute] ?? []) }
            }
            store.execute(query)
        }) ?? []
        var coordinates: [CLLocationCoordinate2D] = []
        for route in routes {
            let locations = (try? await self.locations(for: route)) ?? []
            coordinates.append(contentsOf: locations.map(\.coordinate))
        }
        return coordinates
    }

    private func locations(for route: HKWorkoutRoute) async throws -> [CLLocation] {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<[CLLocation], Error>) in
            var collected: [CLLocation] = []
            let query = HKWorkoutRouteQuery(route: route) { _, chunk, done, error in
                if let chunk { collected.append(contentsOf: chunk) }
                if let error { continuation.resume(throwing: error) }
                else if done { continuation.resume(returning: collected) }
            }
            store.execute(query)
        }
    }

    static func activityName(_ value: HKWorkoutActivityType) -> String {
        switch value {
        case .traditionalStrengthTraining, .functionalStrengthTraining: return "Strength Training"
        case .running: return "Running"
        case .walking: return "Walking"
        case .cycling: return "Cycling"
        case .swimming: return "Swimming"
        case .highIntensityIntervalTraining: return "HIIT"
        case .rowing: return "Rowing"
        case .yoga: return "Yoga"
        case .hiking: return "Hiking"
        default: return "Workout"
        }
    }

    // MARK: Body measurements

    /// Apple Health has a type for weight, body fat and waist; the other circumferences have none.
    static func healthQuantity(for measurement: ProgressaMeasurement) -> (HKQuantityTypeIdentifier, HKQuantity)? {
        switch measurement.type {
        case .weight: return (.bodyMass, HKQuantity(unit: .gramUnit(with: .kilo), doubleValue: measurement.value))
        case .bodyFat: return (.bodyFatPercentage, HKQuantity(unit: .percent(), doubleValue: measurement.value / 100))
        case .waist: return (.waistCircumference, HKQuantity(unit: .meterUnit(with: .centi), doubleValue: measurement.value))
        default: return nil
        }
    }

    /// Writes a logged measurement to Apple Health. Returns false when Apple Health has no type
    /// for it. iOS asks for permission the first time; a refusal throws.
    @discardableResult
    func saveMeasurement(_ measurement: ProgressaMeasurement) async throws -> Bool {
        guard HKHealthStore.isHealthDataAvailable(), let (identifier, quantity) = Self.healthQuantity(for: measurement),
              let type = HKQuantityType.quantityType(forIdentifier: identifier) else { return false }
        try await store.requestAuthorization(toShare: [type], read: [])
        try await store.save(HKQuantitySample(
            type: type, quantity: quantity, start: measurement.measuredAt, end: measurement.measuredAt,
            metadata: [HKMetadataKeyExternalUUID: measurement.id, HKMetadataKeyWasUserEntered: true]
        ))
        return true
    }

    /// Removes the Apple Health sample Progressa wrote for a deleted measurement.
    func deleteMeasurement(_ measurement: ProgressaMeasurement) async {
        guard HKHealthStore.isHealthDataAvailable(), let (identifier, _) = Self.healthQuantity(for: measurement),
              let type = HKQuantityType.quantityType(forIdentifier: identifier) else { return }
        let predicate = HKQuery.predicateForObjects(withMetadataKey: HKMetadataKeyExternalUUID, allowedValues: [measurement.id])
        _ = try? await store.deleteObjects(of: type, predicate: predicate)
    }
}
