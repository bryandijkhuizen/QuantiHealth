import HealthKit

final class ProgressaHealthKitService {
    private let store: HKHealthStore
    init(store: HKHealthStore = HKHealthStore()) { self.store = store }

    func requestAuthorization() async throws {
        guard HKHealthStore.isHealthDataAvailable() else { throw ProgressaClientError.invalidResponse }
        var read: Set<HKObjectType> = [HKObjectType.workoutType()]
        if let heartRate = HKObjectType.quantityType(forIdentifier: .heartRate) { read.insert(heartRate) }
        if let energy = HKObjectType.quantityType(forIdentifier: .activeEnergyBurned) { read.insert(energy) }
        try await store.requestAuthorization(toShare: [], read: read)
    }

    /// Strength workouts only.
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
        // A strength workout Progressa wrote itself is already in Progressa, and Strava's is a copy.
        return workouts.filter {
            StrengthHealthPlan.strengthTypes.contains($0.workoutActivityType) && !StrengthHealthStore.isWrittenByProgressa($0)
                && !StrengthHealthPlan.isFromStrava($0.sourceRevision.source.bundleIdentifier)
        }.map(Self.session)
    }

    static func session(_ workout: HKWorkout) -> ProgressaHealthSession {
        ProgressaHealthSession(
            workoutUUID: workout.uuid, start: workout.startDate, end: workout.endDate,
            activityType: activityName(workout.workoutActivityType),
            calories: workout.totalEnergyBurned?.doubleValue(for: .kilocalorie()),
            activeSeconds: workout.duration > 0 ? Int(workout.duration) : nil
        )
    }

    func heartRate(start: Date, end: Date) async throws -> (average: Double?, maximum: Double?) {
        let values = try await heartRateSamples(start: start, end: end).map(\.bpm)
        guard !values.isEmpty else { return (nil, nil) }
        return (values.reduce(0, +) / Double(values.count), values.max())
    }

    func heartRateSamples(start: Date, end: Date) async throws -> [(date: Date, bpm: Double)] {
        guard HKHealthStore.isHealthDataAvailable(), let type = HKObjectType.quantityType(forIdentifier: .heartRate) else { return [] }
        let predicate = HKQuery.predicateForSamples(withStart: start, end: end, options: .strictStartDate)
        return try await withCheckedThrowingContinuation { continuation in
            let query = HKSampleQuery(sampleType: type, predicate: predicate, limit: HKObjectQueryNoLimit, sortDescriptors: nil) { _, samples, error in
                if let error { continuation.resume(throwing: error); return }
                let unit = HKUnit.count().unitDivided(by: .minute())
                continuation.resume(returning: (samples as? [HKQuantitySample] ?? []).map { ($0.startDate, $0.quantity.doubleValue(for: unit)) })
            }
            store.execute(query)
        }
    }

    static func activityName(_ value: HKWorkoutActivityType) -> String {
        switch value {
        case .traditionalStrengthTraining, .functionalStrengthTraining: return "Strength Training"
        case .highIntensityIntervalTraining: return "HIIT"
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
